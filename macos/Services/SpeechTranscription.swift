import AVFoundation
import Foundation

enum SpeechTranscription {
    static func run(source: URL, client: DeepSeekClient, progress: @Sendable (Int, Int) async -> Void) async throws -> String {
        let resolved = source.resolvingSymlinksInPath()
        guard source.isFileURL, try resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw IntegrationError.message("请选择本地音频或视频文件。")
        }
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("inchwise-speech-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        try await prepareSpeechAudio(at: resolved, in: directory)
        let chunks = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let lengths = try chunks.map { try AVAudioFile(forReading: $0).length }
        guard !lengths.isEmpty, lengths.allSatisfy({ (1...(120 * 16000)).contains($0) }) else {
            throw IntegrationError.message("没有可识别的音轨，或音频分段失败。")
        }
        guard lengths.reduce(0, +) <= 30 * 60 * 16000 else {
            throw IntegrationError.message("单次最多转写 30 分钟。请先拆分原文件；这次没有上传任何音频。")
        }
        var text: [String] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            await progress(index + 1, chunks.count)
            do {
                let part = try await client.transcribeWAV(Data(contentsOf: chunk))
                if !part.isEmpty { text.append(part) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw IntegrationError.message("第 \(index + 1)/\(chunks.count) 段未完成；这次没有生成完整转写。\(error.localizedDescription)")
            }
        }
        guard !text.isEmpty else { throw IntegrationError.message("音轨中未识别到语音。") }
        return text.joined(separator: "\n\n")
    }

    /// Splits the first audio track into 16 kHz mono WAV pieces of 110 s (at most 30 min) with FFmpeg.
    private static func prepareSpeechAudio(at source: URL, in directory: URL) async throws {
        try Task.checkCancellation()
        guard let ffmpeg = findBinary("ffmpeg") else {
            throw IntegrationError.message("没有找到 FFmpeg。请安装 FFmpeg 后再转写音频或视频。")
        }
        let args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-protocol_whitelist", "file",
                    "-format_whitelist", "wav,mp3,aac,mov,matroska,webm,flac,ogg,aiff,caf,mpegts,avi,mpeg,asf",
                    "-i", source.path, "-map", "0:a:0", "-vn", "-sn", "-dn",
                    "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-t", "1801", "-f", "segment",
                    "-segment_time", "110", "-reset_timestamps", "1", "-segment_format", "wav",
                    directory.appendingPathComponent("speech-%04d.wav").path]
        let ok = await Task.detached(priority: .userInitiated) { run(ffmpeg, args, timeoutSeconds: 150) }.value
        guard ok else {
            throw IntegrationError.message("无法提取音轨。请确认本地文件有可读音轨，或先导出为 WAV、MP3 或 MP4。")
        }
        try Task.checkCancellation()
    }

    static var hasFFmpeg: Bool { findBinary("ffmpeg") != nil }

    private static func findBinary(_ name: String) -> URL? {
        var dirs = [NSHomeDirectory() + "/homebrew/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        if let path = ProcessInfo.processInfo.environment["PATH"] { dirs += path.split(separator: ":").map(String.init) }
        return dirs.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func run(_ executable: URL, _ arguments: [String], timeoutSeconds: TimeInterval) -> Bool {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { return false }
        if done.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            process.terminate()
            return false
        }
        return process.terminationStatus == 0
    }
}
