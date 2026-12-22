import Foundation

enum JWT {
    static func payload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        var raw = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let pad = (4 - raw.count % 4) % 4
        raw += String(repeating: "=", count: pad)
        guard let data = Data(base64Encoded: raw),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj
    }

    static func isExpired(_ payload: [String: Any], now: Date = Date()) -> Bool {
        let ts = now.timeIntervalSince1970
        if let exp = number(payload["exp"]), exp <= ts {
            return true
        }
        if let nbf = number(payload["nbf"]), nbf > ts {
            return true
        }
        return false
    }

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let d as Double: return d.isFinite ? d : nil
        case let i as Int: return Double(i)
        case let n as NSNumber:
            let d = n.doubleValue
            return d.isFinite ? d : nil
        default: return nil
        }
    }
}
