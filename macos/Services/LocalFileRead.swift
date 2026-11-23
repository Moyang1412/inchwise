import Foundation
import ImageIO

enum LocalFileRead {
    static let queue = DispatchQueue(label: "inchwise.local-file-read", qos: .userInitiated, attributes: .concurrent)
    static let loadingDelay = 0.15

    static func csv(_ url: URL) throws -> DelimitedTable.Table {
        try DelimitedTable.parse(String(contentsOf: url, encoding: .utf8))
    }

    static func image(_ url: URL, maxPixels: Int = 2_048) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { return nil }
        return image
    }

    static func textPreview(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let limit = 160_000
        let bytes: Data
        do { bytes = try handle.read(upToCount: limit) ?? Data() }
        catch { return nil }
        for trim in 0...(bytes.count == limit ? 3 : 0) {
            if let text = String(data: bytes.dropLast(trim), encoding: .utf8) { return String(text.prefix(20_000)) }
        }
        return nil
    }

    @MainActor private final class LoadingTimer {
        let timer: Timer
        init(_ timer: Timer) { self.timer = timer }
    }

    @MainActor
    static func perform<Value: Sendable>(_ work: @escaping @Sendable () -> Value, loading: @escaping () -> Void,
                                         completion: @escaping (Value) -> Void) -> Timer {
        let timer = Timer(timeInterval: loadingDelay, repeats: false) { _ in MainActor.assumeIsolated { loading() } }
        let handle = LoadingTimer(timer)
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        queue.async {
            let value = work()
            RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                MainActor.assumeIsolated {
                    handle.timer.invalidate()
                    completion(value)
                }
            }
        }
        return timer
    }
}
