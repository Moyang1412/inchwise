import AVFoundation
import Foundation

enum SpeechTranscription {
    static func run(source: URL, client: DeepSeekClient, progress: @Sendable (Int, Int) async -> Void) async throws -> String {
        let resolved = source.resolvingSymlinksInPath()
        guard source.isFileURL, try resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw IntegrationError.message("请选择本地音频或视频文件。")
        }
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("cutloom-speech-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        try await MediaToolchainService.shared.prepareSpeechAudio(at: resolved, in: directory)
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
}
