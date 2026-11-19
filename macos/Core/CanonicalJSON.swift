import CryptoKit
import Foundation

enum CanonicalJSON {
    struct StatePayload {
        private enum Fragment {
            case value(Data)
            case rows([Data])
        }

        private var fragments: [String: Fragment]
        private static let rowKeys: Set<String> = ["items", "episodes", "releases"]

        init(_ state: [String: Any]) {
            fragments = [:]
            for (key, value) in state where key != "coreMeta" {
                if Self.rowKeys.contains(key), let rows = value as? [[String: Any]] {
                    fragments[key] = .rows(rows.map(CanonicalJSON.encode))
                } else {
                    fragments[key] = .value(CanonicalJSON.encode(value))
                }
            }
        }

        mutating func replaceRows(_ key: String, with rows: [[String: Any]], changed: IndexSet) {
            guard case .rows(var encoded) = fragments.removeValue(forKey: key), encoded.count <= rows.count else {
                fragments[key] = .rows(rows.map(CanonicalJSON.encode))
                return
            }
            for index in changed where index < encoded.count { encoded[index] = CanonicalJSON.encode(rows[index]) }
            encoded.append(contentsOf: rows.dropFirst(encoded.count).map(CanonicalJSON.encode))
            fragments[key] = .rows(encoded)
        }

        mutating func updateHeader(from state: [String: Any]) {
            for key in ["protocol", "schemaVersion", "hashAlgorithm", "stateId", "revision", "updatedAt"] {
                fragments[key] = state[key].map { .value(CanonicalJSON.encode($0)) }
            }
        }

        func hash() -> String {
            var digest = SHA256()
            let comma = Data([44])
            digest.update(data: Data([123]))
            for (index, key) in fragments.keys.sorted(by: CanonicalJSON.utf16Less).enumerated() {
                if index > 0 { digest.update(data: comma) }
                digest.update(data: CanonicalJSON.encode(key))
                digest.update(data: Data([58]))
                switch fragments[key]! {
                case .value(let bytes): digest.update(data: bytes)
                case .rows(let rows):
                    digest.update(data: Data([91]))
                    for (rowIndex, row) in rows.enumerated() {
                        if rowIndex > 0 { digest.update(data: comma) }
                        digest.update(data: row)
                    }
                    digest.update(data: Data([93]))
                }
            }
            digest.update(data: Data([125]))
            return "sha256:" + digest.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    static func hashText(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func stateHash(for state: [String: Any], legacy: Bool = false) -> String {
        var payload = state
        payload.removeValue(forKey: "coreMeta")
        let canonical = encode(payload, legacy: legacy)
        let digest = SHA256.hash(data: canonical)
        return "sha256:" + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func encode(_ value: Any) -> Data {
        encode(value, legacy: false)
    }

    private static func encode(_ value: Any, legacy: Bool) -> Data {
        var output = ""
        append(value, to: &output, legacy: legacy)
        return Data(output.utf8)
    }

    private static func append(_ value: Any, to output: inout String, legacy: Bool) {
        if value is NSNull {
            output += "null"
        } else if let value = value as? String {
            appendEscaped(value, to: &output)
        } else if let value = value as? NSNumber {
            switch value.objCType.pointee {
            case 99:
                output += value.boolValue ? "true" : "false"
            case 115, 105, 108, 113:
                output += legacy || (-9_007_199_254_740_991...9_007_199_254_740_991).contains(value.int64Value)
                    ? String(value.int64Value) : number(value.doubleValue)
            case 67, 83, 73, 76, 81:
                output += legacy || value.uint64Value <= 9_007_199_254_740_991
                    ? String(value.uint64Value) : number(value.doubleValue)
            default:
                if !legacy {
                    output += number(value.doubleValue)
                } else if let data = try? JSONSerialization.data(withJSONObject: [value]), let text = String(data: data, encoding: .utf8) {
                    output += String(text.dropFirst().dropLast())
                }
            }
        } else if let value = value as? Bool {
            output += value ? "true" : "false"
        } else if let value = value as? [Any] {
            output += "["
            for (index, element) in value.enumerated() {
                if index > 0 { output += "," }
                append(element, to: &output, legacy: legacy)
            }
            output += "]"
        } else if let value = value as? [String: Any] {
            output += "{"
            let keys = value.keys.sorted { utf16Less($0, $1) }
            for (index, key) in keys.enumerated() {
                if index > 0 { output += "," }
                appendEscaped(key, to: &output)
                output += ":"
                append(value[key] ?? NSNull(), to: &output, legacy: legacy)
            }
            output += "}"
        } else {
            output += "null"
        }
    }

    private static func number(_ value: Double) -> String {
        guard value.isFinite else { return "null" }
        guard value != 0 else { return "0" }
        let parts = String(abs(value)).split(separator: "e")
        let significand = parts[0].split(separator: ".")
        let digitsWithZeros = significand.joined()
        let leading = digitsWithZeros.prefix(while: { $0 == "0" }).count
        let trailing = digitsWithZeros.reversed().prefix(while: { $0 == "0" }).count
        let digits = digitsWithZeros.dropFirst(leading).dropLast(trailing)
        let point = significand[0].count + (parts.count == 2 ? Int(parts[1])! : 0) - leading
        let sign = value < 0 ? "-" : ""
        if point > 0 && point <= 21 {
            if point >= digits.count { return sign + digits + String(repeating: "0", count: point - digits.count) }
            return sign + digits.prefix(point) + "." + digits.dropFirst(point)
        }
        if point <= 0 && point > -6 { return sign + "0." + String(repeating: "0", count: -point) + digits }
        let mantissa = digits.count == 1 ? String(digits) : digits.prefix(1) + "." + digits.dropFirst()
        return sign + mantissa + "e" + (point > 0 ? "+" : "") + String(point - 1)
    }

    private static func utf16Less(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf16)
        let right = Array(rhs.utf16)
        for (leftUnit, rightUnit) in zip(left, right) where leftUnit != rightUnit { return leftUnit < rightUnit }
        return left.count < right.count
    }

    private static func appendEscaped(_ value: String, to output: inout String) {
        output += "\""
        if !value.utf8.contains(where: { $0 < 32 || $0 == 34 || $0 == 92 }) {
            output += value
            output += "\""
            return
        }
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x08: output += "\\b"
            case 0x09: output += "\\t"
            case 0x0A: output += "\\n"
            case 0x0C: output += "\\f"
            case 0x0D: output += "\\r"
            case 0x22: output += "\\\""
            case 0x5C: output += "\\\\"
            case 0...0x1F: output += String(format: "\\u%04x", scalar.value)
            default: output.unicodeScalars.append(scalar)
            }
        }
        output += "\""
    }
}
