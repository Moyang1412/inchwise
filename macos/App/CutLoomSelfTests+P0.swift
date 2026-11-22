import AppKit
import Darwin
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyP0_8(store: WorkspaceStore, tmp: URL) -> String? {
        // 1. Dead-PID lock reclaim must succeed immediately without 15s wait
        let lockPath = store.appRoot.appendingPathComponent("state.lock").path
        try? "pid=999999\n".write(toFile: lockPath, atomically: true, encoding: .utf8)
        let lockStart = Date()
        do {
            try store.acquireLock()
            store.releaseLock()
        } catch {
            return "P0-8 acquireLock failed to reclaim dead PID lock: \(error.localizedDescription)"
        }
        let lockElapsed = Date().timeIntervalSince(lockStart)
        guard lockElapsed < 0.5 else {
            return "P0-8 acquireLock took too long on dead PID lock: \(lockElapsed)s"
        }

        // 2. Async import & video frame writeback must guard against item switching
        store.createItem(title: "P0-8 条目A", body: "", kind: "video", audienceMyth: "", coreHook: "")
        guard let itemA = store.selectedItem else { return "P0-8 failed creating itemA" }
        store.createItem(title: "P0-8 条目B", body: "", kind: "video", audienceMyth: "", coreHook: "")
        guard let itemB = store.selectedItem else { return "P0-8 failed creating itemB" }

        store.selectedID = itemA.id
        let dummyVideo = tmp.appendingPathComponent("p08-missing-video.mp4")
        FileManager.default.createFile(atPath: dummyVideo.path, contents: Data("not-a-valid-mp4".utf8))
        var frameMsg: String?
        store.extractVideoFrameAsCoverAsync(itemID: itemA.id, assetURL: dummyVideo, at: 0.5, requireSameSelection: true, completion: { msg in
            frameMsg = msg
        })
        // Switch immediately before async completes
        store.selectedID = itemB.id
        let deadlineFrame = Date().addingTimeInterval(3.0)
        while frameMsg == nil && Date() < deadlineFrame {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        guard frameMsg?.contains("已切换条目") == true else {
            return "P0-8 async frame extraction ignored item switch guard: \(frameMsg ?? "nil")"
        }
        guard (store.items.first(where: { $0.id == itemB.id })?.coverImagePath ?? "").isEmpty else {
            return "P0-8 async frame leaked onto newly selected itemB"
        }

        store.selectedID = itemA.id
        let dummyAsset = tmp.appendingPathComponent("p08-asset.txt")
        try? "large asset test\n".write(to: dummyAsset, atomically: true, encoding: .utf8)
        var importMsg: String?
        store.importAssetAsync(at: dummyAsset, forItemID: itemA.id) { msg in
            importMsg = msg
        }
        store.selectedID = itemB.id
        let deadlineImport = Date().addingTimeInterval(3.0)
        while importMsg == nil && Date() < deadlineImport {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        guard importMsg?.contains("已切换条目") == true,
              store.linkedAssets(for: itemA.id).isEmpty,
              store.linkedAssets(for: itemB.id).isEmpty else {
            return "P0-8 importAssetAsync leaked asset across item switch: msg=\(importMsg ?? "nil")"
        }

        // 3. Reject mkv/webm in CoverService.saveCoverImageFile per Decision 6
        do {
            _ = try CoverService.shared.saveCoverImageFile(itemID: itemA.id, sourceURL: tmp.appendingPathComponent("skip.mkv"), appRoot: store.appRoot)
            return "P0-8 expected saveCoverImageFile to reject .mkv"
        } catch {
            if !error.localizedDescription.contains("mkv") {
                return "P0-8 unexpected error for .mkv cover: \(error.localizedDescription)"
            }
        }

        // 4. Remote cover downloadBytes must report explicit timeout / HTTP status (not "空响应")
        guard let timeoutCheck = verifyLocalHTTPFailure(
            mode: .hang,
            expectSubstring: "超时",
            forbidExact: "空响应"
        ) else {
            guard let http504Check = verifyLocalHTTPFailure(
                mode: .status504,
                expectSubstring: "504",
                forbidExact: "空响应"
            ) else {
                store.selectedID = itemB.id
                return nil
            }
            return http504Check
        }
        return timeoutCheck
    }

    private enum LocalHTTPStubMode { case hang, status504 }

    @MainActor
    private static func verifyLocalHTTPFailure(mode: LocalHTTPStubMode, expectSubstring: String, forbidExact: String) -> String? {
        let listenFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listenFD >= 0 else { return "P0-8 failed creating local test socket" }
        var yes: Int32 = 1
        Darwin.setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(listenFD, 4) == 0 else {
            Darwin.close(listenFD)
            return "P0-8 failed binding/listening local HTTP stub socket"
        }

        var sinLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        var boundAddr = sockaddr_in()
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(listenFD, $0, &sinLen)
            }
        }
        let port = UInt16(bigEndian: boundAddr.sin_port)

        DispatchQueue.global(qos: .userInitiated).async {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD >= 0 {
                switch mode {
                case .hang:
                    var buf = [UInt8](repeating: 0, count: 512)
                    _ = Darwin.recv(clientFD, &buf, buf.count, 0)
                    usleep(600_000)
                case .status504:
                    var buf = [UInt8](repeating: 0, count: 512)
                    _ = Darwin.recv(clientFD, &buf, buf.count, 0)
                    let resp = "HTTP/1.1 504 Gateway Timeout\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    _ = resp.withCString { ptr in
                        Darwin.send(clientFD, ptr, strlen(ptr), 0)
                    }
                }
                Darwin.close(clientFD)
            }
            Darwin.close(listenFD)
        }

        guard let url = URL(string: "http://127.0.0.1:\(port)/cover.jpg") else { return "P0-8 invalid stub URL" }
        var capturedError: String?
        var completed = false
        Task {
            do {
                _ = try await CoverService.shared.downloadBytes(url: url, timeoutSeconds: 0.25)
            } catch {
                capturedError = error.localizedDescription
            }
            completed = true
        }
        let deadline = Date().addingTimeInterval(3.0)
        while !completed && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        guard completed, let errText = capturedError else {
            return "P0-8 remote cover download test did not fail as expected (\(mode))"
        }
        guard errText != forbidExact, errText.contains(expectSubstring) else {
            return "P0-8 remote cover error reported '\(errText)', expected '\(expectSubstring)' and not '\(forbidExact)'"
        }
        return nil
    }
}
