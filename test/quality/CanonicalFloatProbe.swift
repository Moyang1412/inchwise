import Foundation

@main
struct CanonicalFloatProbe {
    static func main() throws {
        let direct: [Any] = [0.1, 0.2 + 0.1, 1e21, 1e-7, -0.0, 1.0, UInt64(9_007_199_254_740_993),
                             1e-6, 1e20, 1_000_000_000_000_000_100.0, Double.leastNonzeroMagnitude, Double.greatestFiniteMagnitude]
        let input = Data("[0.1,0.30000000000000004,1e21,1e-7,-0,1.0,9007199254740993,1e-6,1e20,1000000000000000100,5e-324,1.7976931348623157e308]".utf8)
        for fixture in [direct, try JSONSerialization.jsonObject(with: input)] {
            print(String(decoding: CanonicalJSON.encode(fixture), as: UTF8.self))
        }
    }
}
