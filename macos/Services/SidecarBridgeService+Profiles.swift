import CryptoKit
import Darwin
import Foundation

extension SidecarBridgeService {
    static func brandProfileKey(for brand: String, usedKeys: Set<String> = []) -> String {
        let trimmed = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "墨点实验室", !usedKeys.contains("modian") { return "modian" }
        if (trimmed == "莫扬" || trimmed == "莫扬Moyang"), !usedKeys.contains("moyang") { return "moyang" }

        let lowered = trimmed.lowercased()
        var slug = ""
        var lastHyphen = false
        for scalar in lowered.unicodeScalars {
            if scalar.isASCII && (CharacterSet.lowercaseLetters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)) {
                slug.unicodeScalars.append(scalar)
                lastHyphen = false
            } else if !lastHyphen && !slug.isEmpty {
                slug.append("-")
                lastHyphen = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }

        let digest = SHA256.hash(data: Data((trimmed.isEmpty ? "brand" : trimmed).utf8))
        let hash8 = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        let pureASCII = !trimmed.isEmpty && trimmed.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (
                CharacterSet.alphanumerics.contains(scalar)
                    || scalar == " " || scalar == "_" || scalar == "-"
            )
        }

        let base: String
        if pureASCII, (1...40).contains(slug.count) {
            base = slug
        } else if !slug.isEmpty {
            var prefix = String(slug.prefix(31))
            while prefix.hasSuffix("-") { prefix.removeLast() }
            base = "\(prefix)-\(hash8)"
        } else {
            base = "brand-\(hash8)"
        }

        if !usedKeys.contains(base) { return base }
        for index in 2..<1000 {
            let suffix = "-\(index)"
            var prefix = String(base.prefix(40 - suffix.count))
            while prefix.hasSuffix("-") { prefix.removeLast() }
            let candidate = prefix + suffix
            if !usedKeys.contains(candidate) { return candidate }
        }
        return "brand-\(hash8)"
    }

    static func isTCPPortFreeOnLocalhost(_ port: Int) -> Bool {
        guard (1...65535).contains(port) else { return false }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    static func allocateFreeChromePort(usedPorts: Set<Int>, startingAt: Int = 9335) -> Int {
        var port = max(9335, startingAt)
        while port < 65535 {
            if port != 9333 && port != 9334 && !usedPorts.contains(port) && isTCPPortFreeOnLocalhost(port) {
                return port
            }
            port += 1
        }
        return max(9335, startingAt)
    }

    static func exactProfileEntry(for brand: String, in profiles: [String: [String: Any]]) -> String? {
        let trimmed = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let sortedNames = profiles.keys.sorted()
        if let byName = exactProfile(for: trimmed, in: sortedNames) {
            return byName
        }
        let target = trimmed.lowercased()
        if let byKey = sortedNames.first(where: {
            (profiles[$0]?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == target
        }) {
            return byKey
        }
        if trimmed == "莫扬" || trimmed == "莫扬Moyang" {
            return sortedNames.first(where: {
                (profiles[$0]?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "moyang"
            })
        }
        return nil
    }

    @discardableResult
    func ensureBrandProfile(brand: String, in sidecarDir: URL? = nil) -> String? {
        let cleanBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBrand.isEmpty,
              let dir = sidecarDir ?? resolveSidecarDirectory(),
              let cfgURL = ensureConfigFile(in: dir),
              let data = try? Data(contentsOf: cfgURL),
              var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }

        var profiles = obj["profiles"] as? [String: [String: Any]] ?? [:]
        if let existing = Self.exactProfileEntry(for: cleanBrand, in: profiles) {
            return existing
        }

        let usedKeys = Set(profiles.values.compactMap { $0["key"] as? String })
        let usedPorts = Set(profiles.values.compactMap { ($0["chromePort"] as? NSNumber)?.intValue })
        let key = Self.brandProfileKey(for: cleanBrand, usedKeys: usedKeys)
        let port = Self.allocateFreeChromePort(usedPorts: usedPorts)
        profiles[cleanBrand] = [
            "key": key,
            "chromePort": port,
            "userDataDir": "~/Library/Application Support/Inchwise/sidecar/profiles/\(key)",
            "xHandle": "",
        ]
        obj["profiles"] = profiles

        guard let outData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return nil
        }
        do {
            try outData.write(to: cfgURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: cfgURL.path)
            clearProfileCache()
            return cleanBrand
        } catch {
            return nil
        }
    }
}
