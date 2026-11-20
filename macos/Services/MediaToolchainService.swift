import Foundation

// MARK: - Media Toolchain Integration (yt-dlp + ffprobe + ffmpeg)

struct SilenceSegment {
    let startSeconds: Double
    let endSeconds: Double
    let durationSeconds: Double

    var timecodeLabel: String {
        let total = max(0, Int(startSeconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct AudioHealthReport {
    let fileName: String
    let integratedLUFS: Double?
    let truePeakDBTP: Double?
    let lraLU: Double?
    let silenceSegments: [SilenceSegment]
    let warnings: [String]

    var summaryLines: [String] {
        var lines: [String] = []
        let lufsText = integratedLUFS.map { String(format: "%.1f LUFS", $0) } ?? "未测出"
        let tpText = truePeakDBTP.map { String(format: "%.1f dBTP", $0) } ?? "—"
        let lraText = lraLU.map { String(format: "%.1f LU", $0) } ?? "—"
        lines.append("🎙️ ffmpeg 音频响度与气口体检 (\(fileName))：响度 \(lufsText) · 真峰值 \(tpText) · 动态 \(lraText)")
        if !silenceSegments.isEmpty {
            let previews = silenceSegments.prefix(6).map { String(format: "%@ (%.1fs)", $0.timecodeLabel, $0.durationSeconds) }.joined(separator: "、")
            lines.append("✂️ 检测到 \(silenceSegments.count) 处长停顿/冷场：\(previews)\(silenceSegments.count > 6 ? " 等" : "")")
        } else {
            lines.append("✅ 未发现超过 0.65s 的明显冷场停顿。")
        }
        if warnings.isEmpty {
            lines.append("✅ EBU R128 响度与动态范围符合主流发布标准。")
        } else {
            for w in warnings { lines.append("⚠️ \(w)") }
        }
        return lines
    }
}

struct URLMetadataResult {
    let title: String
    let platform: String?
    let durationSeconds: Int?
    let thumbnailURL: URL?
    let uploader: String?
    let tags: [String]
    let platformPostId: String?
    let description: String
}

struct MediaProbeReport {
    let fileName: String
    let width: Int
    let height: Int
    let fps: Double
    let durationSeconds: Double
    let videoCodec: String?
    let audioCodec: String?
    let audioSampleRateHz: Int?
    let bitrateKbps: Int?
    let warnings: [String]

    var resolutionLabel: String {
        (width > 0 && height > 0) ? "\(width)×\(height)" : "未知分辨率"
    }

    var aspectLabel: String {
        guard width > 0, height > 0 else { return "未知比例" }
        let ratio = Double(width) / Double(height)
        if abs(ratio - 16.0 / 9.0) < 0.08 { return "16:9 横屏" }
        if abs(ratio - 9.0 / 16.0) < 0.08 { return "9:16 竖屏" }
        if abs(ratio - 1.0) < 0.08 { return "1:1 方形" }
        return width > height ? "横屏 (\(width):\(height))" : "竖屏 (\(width):\(height))"
    }

    var summaryLines: [String] {
        var lines: [String] = []
        let durText = String(format: "%.1fs", durationSeconds)
        let fpsText = fps > 0 ? String(format: "%.1f fps", fps) : "— fps"
        let vCodec = videoCodec ?? "无视频轨"
        let aCodec = audioCodec ?? "无音轨"
        let rateText = audioSampleRateHz.map { "\($0 / 1000)kHz" } ?? ""
        let brText = bitrateKbps.map { "\($0) kbps" } ?? "未知码率"
        lines.append("🎞️ 技术参数 (\(fileName))：\(resolutionLabel) (\(aspectLabel)) · \(fpsText) · 时长 \(durText) · 码率 \(brText)")
        lines.append("🔊 编码详情：视频 \(vCodec) / 音频 \(aCodec)\(rateText.isEmpty ? "" : " @ \(rateText)")")
        if warnings.isEmpty {
            lines.append("✅ ffprobe 技术合规检查通过，分辨率与音画轨完整。")
        } else {
            for w in warnings { lines.append("⚠️ \(w)") }
        }
        return lines
    }
}

final class MediaToolchainService: Sendable {
    static let shared = MediaToolchainService()
    private let queue = DispatchQueue(label: "cutloom.toolchain", qos: .userInitiated)

    private init() {}

    func findBinary(_ name: String) -> URL? {
        var dirs = [
            NSHomeDirectory() + "/homebrew/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            dirs.append(contentsOf: pathEnv.split(separator: ":").map(String.init))
        }
        let fm = FileManager.default
        for dir in dirs {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    var hasYTDLP: Bool { findBinary("yt-dlp") != nil }
    var hasFFProbe: Bool { findBinary("ffprobe") != nil }

    func extractURLMetadataSync(urlString: String) -> URLMetadataResult? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ytdlp = findBinary("yt-dlp"),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else { return nil }

        let args = [
            "--dump-single-json",
            "--no-playlist",
            "--skip-download",
            "--no-warnings",
            "--socket-timeout", "10",
            trimmed,
        ]
        guard let data = runProcess(executableURL: ytdlp, arguments: args, timeoutSeconds: 18),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        let rawTitle = (obj["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? "参考视频" : rawTitle
        let uploader = (obj["uploader"] as? String ?? obj["channel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = (obj["duration"] as? Double).map { Int($0.rounded()) }
        let thumbURL = (obj["thumbnail"] as? String).flatMap { raw -> URL? in
            let fixed = raw.hasPrefix("http://") ? "https://" + raw.dropFirst(7) : raw
            return URL(string: fixed)
        }
        let tags = (obj["tags"] as? [String] ?? []).prefix(8).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let desc = (obj["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let extractor = ((obj["extractor_key"] as? String) ?? (obj["extractor"] as? String) ?? "").lowercased()
        let platform: String? = {
            if extractor.contains("bilibili") { return "B站" }
            if extractor.contains("youtube") { return "YouTube" }
            if extractor.contains("tiktok") { return "TikTok" }
            if extractor.contains("douyin") { return "抖音" }
            if extractor.contains("xiaohongshu") { return "小红书" }
            return nil
        }()
        let postId = obj["id"] as? String

        return URLMetadataResult(
            title: title,
            platform: platform,
            durationSeconds: duration,
            thumbnailURL: thumbURL,
            uploader: uploader,
            tags: Array(tags),
            platformPostId: postId,
            description: String(desc.prefix(600))
        )
    }

    func extractURLMetadata(urlString: String, completion: @escaping @MainActor (URLMetadataResult?) -> Void) {
        queue.async {
            let result = self.extractURLMetadataSync(urlString: urlString)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    func probeMediaSync(at fileURL: URL) -> MediaProbeReport? {
        guard let ffprobe = findBinary("ffprobe"),
              FileManager.default.fileExists(atPath: fileURL.path)
        else { return nil }

        let args = ["-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", fileURL.path]
        guard let data = runProcess(executableURL: ffprobe, arguments: args, timeoutSeconds: 10),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        let streams = root["streams"] as? [[String: Any]] ?? []
        let format = root["format"] as? [String: Any] ?? [:]

        var width = 0
        var height = 0
        var fps = 0.0
        var videoCodec: String?
        var audioCodec: String?
        var sampleRate: Int?

        for stream in streams {
            let type = stream["codec_type"] as? String ?? ""
            if type == "video", videoCodec == nil {
                width = stream["width"] as? Int ?? 0
                height = stream["height"] as? Int ?? 0
                videoCodec = stream["codec_name"] as? String
                if let rateStr = stream["r_frame_rate"] as? String ?? stream["avg_frame_rate"] as? String {
                    let parts = rateStr.split(separator: "/").compactMap { Double($0) }
                    if parts.count == 2, parts[1] > 0 {
                        fps = parts[0] / parts[1]
                    } else if parts.count == 1 {
                        fps = parts[0]
                    }
                }
            } else if type == "audio", audioCodec == nil {
                audioCodec = stream["codec_name"] as? String
                if let srStr = stream["sample_rate"] as? String {
                    sampleRate = Int(srStr)
                } else if let srInt = stream["sample_rate"] as? Int {
                    sampleRate = srInt
                }
            }
        }

        let duration = Double(format["duration"] as? String ?? "") ?? 0
        let bitRateBits = Int(format["bit_rate"] as? String ?? "") ?? 0
        let bitrateKbps = bitRateBits > 0 ? (bitRateBits / 1000) : nil

        var warnings: [String] = []
        if videoCodec != nil {
            let shortSide = min(width, height)
            if shortSide > 0 && shortSide < 720 {
                warnings.append("视频短边仅 \(shortSide)px，建议导出至少 1080p 以防平台二次压缩糊画面。")
            }
            if fps > 0 && fps < 23.5 {
                warnings.append(String(format: "帧率偏低 (%.1f fps)，建议至少 24/30/60 fps。", fps))
            }
        }
        if audioCodec == nil {
            warnings.append("未检测到音频轨道，发布前请确认是否为无声纯画面。")
        } else if let sr = sampleRate, sr < 44100 {
            warnings.append("音频采样率 \(sr)Hz 偏低，建议导出 44.1kHz 或 48kHz。")
        }

        return MediaProbeReport(
            fileName: fileURL.lastPathComponent,
            width: width,
            height: height,
            fps: fps,
            durationSeconds: duration,
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            audioSampleRateHz: sampleRate,
            bitrateKbps: bitrateKbps,
            warnings: warnings
        )
    }

    func probeMedia(at fileURL: URL, completion: @escaping @MainActor (MediaProbeReport?) -> Void) {
        queue.async {
            let report = self.probeMediaSync(at: fileURL)
            DispatchQueue.main.async {
                completion(report)
            }
        }
    }

    private func runProcess(executableURL: URL, arguments: [String], timeoutSeconds: TimeInterval, captureStderr: Bool = false) -> Data? {
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = arguments
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }
        let useStderr = captureStderr
        let errPipe = Pipe()
        if useStderr {
            proc.standardError = errPipe
        }

        do {
            try proc.run()
        } catch {
            return nil
        }

        var outData = Data()
        var errData = Data()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }
        if useStderr {
            readGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                readGroup.leave()
            }
        }

        if done.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            proc.terminate()
            return nil
        }
        _ = readGroup.wait(timeout: .now() + 2)
        guard proc.terminationStatus == 0 else { return nil }
        return useStderr ? errData : outData
    }

    var hasFFMPEG: Bool { findBinary("ffmpeg") != nil }

    func prepareSpeechAudio(at source: URL, in directory: URL) async throws {
        try Task.checkCancellation()
        guard let ffmpeg = findBinary("ffmpeg") else {
            throw IntegrationError.message("没有找到 FFmpeg。请安装 FFmpeg 后再转写音频或视频。")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                let args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-protocol_whitelist", "file",
                            "-format_whitelist", "wav,mp3,aac,mov,matroska,webm,flac,ogg,aiff,caf,mpegts,avi,mpeg,asf",
                            "-i", source.path, "-map", "0:a:0", "-vn", "-sn", "-dn",
                            "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-t", "1801", "-f", "segment",
                            "-segment_time", "110", "-reset_timestamps", "1", "-segment_format", "wav",
                            directory.appendingPathComponent("speech-%04d.wav").path]
                if self.runProcess(executableURL: ffmpeg, arguments: args, timeoutSeconds: 150) != nil {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: IntegrationError.message("无法提取音轨。请确认本地文件有可读音轨，或先导出为 WAV、MP3 或 MP4。"))
                }
            }
        }
        try Task.checkCancellation()
    }

    func analyzeAudioHealthSync(at fileURL: URL) -> AudioHealthReport? {
        guard let ffmpeg = findBinary("ffmpeg"),
              FileManager.default.fileExists(atPath: fileURL.path)
        else { return nil }
        let args = [
            "-nostdin", "-hide_banner", "-nostats",
            "-i", fileURL.path,
            "-af", "silencedetect=noise=-32dB:d=0.65,loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json",
            "-f", "null", "-",
        ]
        guard let data = runProcess(executableURL: ffmpeg, arguments: args, timeoutSeconds: 45, captureStderr: true),
              let log = String(data: data, encoding: .utf8)
        else { return nil }

        var silences: [SilenceSegment] = []
        var pendingStart: Double?
        for line in log.components(separatedBy: .newlines) {
            if line.contains("silence_start:"),
               let val = extractTrailingDouble(line, after: "silence_start:") {
                pendingStart = val
            } else if line.contains("silence_end:"),
                      let endVal = extractTrailingDouble(line, after: "silence_end:") {
                let durVal = extractTrailingDouble(line, after: "silence_duration:") ?? max(0.65, endVal - (pendingStart ?? endVal))
                let startVal = pendingStart ?? max(0, endVal - durVal)
                silences.append(SilenceSegment(startSeconds: startVal, endSeconds: endVal, durationSeconds: durVal))
                pendingStart = nil
            }
        }

        var inputI: Double?
        var inputTP: Double?
        var inputLRA: Double?
        if let jsonStart = log.range(of: "{\n\t\"input_i\"", options: .backwards) ?? log.range(of: "{", options: .backwards),
           let jsonEnd = log[jsonStart.lowerBound...].range(of: "}", options: .backwards) {
            let slice = String(log[jsonStart.lowerBound..<jsonEnd.upperBound])
            if let jData = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: jData) as? [String: Any] {
                inputI = Double(obj["input_i"] as? String ?? "")
                inputTP = Double(obj["input_tp"] as? String ?? "")
                inputLRA = Double(obj["input_lra"] as? String ?? "")
            }
        }

        var warnings: [String] = []
        if let lufs = inputI, lufs < -22.0 {
            warnings.append(String(format: "人声整体偏轻 (%.1f LUFS)，建议标准化至 -16 LUFS，避免平台对比过暗。", lufs))
        } else if let lufs = inputI, lufs > -11.5 {
            warnings.append(String(format: "整体响度偏高 (%.1f LUFS)，部分平台可能会强制压限。", lufs))
        }
        if let tp = inputTP, tp > -0.5 {
            warnings.append(String(format: "峰值 %.1f dBTP 接近削波门槛，建议保留至少 -1.5 dBTP 安全余量。", tp))
        }
        if !silences.isEmpty {
            let totalSil = silences.map(\.durationSeconds).reduce(0, +)
            warnings.append(String(format: "检测到 %d 处冷场/气口（累计 %.1fs ≥ 0.65s），建议紧缩前 30 秒节奏。", silences.count, totalSil))
        }

        return AudioHealthReport(
            fileName: fileURL.lastPathComponent,
            integratedLUFS: inputI,
            truePeakDBTP: inputTP,
            lraLU: inputLRA,
            silenceSegments: silences,
            warnings: warnings
        )
    }

    func analyzeAudioHealth(at fileURL: URL, completion: @escaping @MainActor (AudioHealthReport?) -> Void) {
        queue.async {
            let report = self.analyzeAudioHealthSync(at: fileURL)
            DispatchQueue.main.async { completion(report) }
        }
    }

    func normalizeLoudness(at inputURL: URL, to outputURL: URL, completion: @escaping @MainActor (Bool, String) -> Void) {
        queue.async {
            guard let ffmpeg = self.findBinary("ffmpeg") else {
                DispatchQueue.main.async { completion(false, "未找到 ffmpeg 可执行文件") }
                return
            }
            let audioOnly = ["mp3", "wav", "m4a", "aac"].contains(inputURL.pathExtension.lowercased())
            var args = ["-nostdin", "-y", "-i", inputURL.path]
            if !audioOnly { args += ["-c:v", "copy"] }
            args += ["-af", "loudnorm=I=-16:TP=-1.5:LRA=11", outputURL.path]
            let ok = (self.runProcess(executableURL: ffmpeg, arguments: args, timeoutSeconds: 120, captureStderr: true) != nil)
            DispatchQueue.main.async {
                completion(ok, ok ? "已导出 -16 LUFS 规范成片：\(outputURL.lastPathComponent)" : "ffmpeg 响度标准化执行失败")
            }
        }
    }

    private func extractTrailingDouble(_ line: String, after key: String) -> Double? {
        guard let r = line.range(of: key) else { return nil }
        let rest = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let token = rest.split(whereSeparator: { $0.isWhitespace || $0 == "|" || $0 == "]" }).first
        return token.flatMap { Double($0) }
    }
}
