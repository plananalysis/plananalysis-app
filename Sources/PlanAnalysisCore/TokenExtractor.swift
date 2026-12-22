import Foundation

public enum TokenExtractor {
    private static let assistantNeedle = Data("\"assistant\"".utf8)
    private static let usageNeedle = Data("\"usage\"".utf8)
    private static let tokenCountNeedle = Data("token_count".utf8)
    private static let turnContextNeedle = Data("turn_context".utf8)

    public struct CodexLineResult: Sendable, Equatable {
        public var deltas: [TokenDelta]
        public var newTotal: CodexTotalUsage?
        public var parseFailed: Bool

        public init(deltas: [TokenDelta] = [], newTotal: CodexTotalUsage? = nil, parseFailed: Bool = false) {
            self.deltas = deltas
            self.newTotal = newTotal
            self.parseFailed = parseFailed
        }
    }

    /// Cheap ASCII scan so transcript lines skip JSON parse.
    public static func maybeRelevant(_ line: Data, provider: ProviderID) -> Bool {
        switch provider {
        case .claude:
            return line.range(of: assistantNeedle) != nil && line.range(of: usageNeedle) != nil
        case .codex:
            return line.range(of: tokenCountNeedle) != nil || line.range(of: turnContextNeedle) != nil
        case .cursor:
            return false
        }
    }

    public static func deltas(fromJSONLine line: String, provider: ProviderID) -> [TokenDelta] {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        switch provider {
        case .claude:
            return claude(obj)
        case .codex:
            return codex(obj, previousTotal: nil).deltas
        case .cursor:
            return []
        }
    }

    public static func codexResult(fromJSONLine line: String, previousTotal: CodexTotalUsage?) -> CodexLineResult {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return CodexLineResult(parseFailed: true)
        }
        return codex(obj, previousTotal: previousTotal)
    }

    public static func claudeResult(fromJSONLine line: String) -> (deltas: [TokenDelta], parseFailed: Bool) {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return ([], true)
        }
        return (claude(obj), false)
    }

    public static func codexModel(fromJSONLine line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "turn_context",
              let payload = obj["payload"] as? [String: Any]
        else { return nil }
        return payload["model"] as? String
    }

    private static func claude(_ obj: [String: Any]) -> [TokenDelta] {
        guard obj["type"] as? String == "assistant" else { return [] }
        guard let message = obj["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any]
        else { return [] }
        guard let at = date(obj["timestamp"]) else { return [] }

        let model = message["model"] as? String
        let input = int(usage["input_tokens"])
        let output = int(usage["output_tokens"])
        let cacheRead = int(usage["cache_read_input_tokens"])
        let cacheCreate = int(usage["cache_creation_input_tokens"])
        var cacheCreate1h = 0
        if let cacheCreation = usage["cache_creation"] as? [String: Any] {
            cacheCreate1h = min(int(cacheCreation["ephemeral_1h_input_tokens"]), cacheCreate)
        }

        // Skip zero-token synthetic placeholders so they don't inflate event counts.
        if model == "<synthetic>" && input == 0 && output == 0 && cacheRead == 0 && cacheCreate == 0 {
            return []
        }

        var dedupKey: String?
        if let msgId = message["id"] as? String, !msgId.isEmpty {
            dedupKey = "claude:\(msgId)"
        }

        return [
            TokenDelta(
                at: at,
                input: input,
                output: output,
                cacheRead: cacheRead,
                cacheCreate: cacheCreate,
                cacheCreate1h: cacheCreate1h,
                reasoningOutput: 0,
                model: model,
                dedupKey: dedupKey
            )
        ]
    }

    private static func codex(_ obj: [String: Any], previousTotal: CodexTotalUsage?) -> CodexLineResult {
        guard obj["type"] as? String == "event_msg" else { return CodexLineResult() }
        guard let payload = obj["payload"] as? [String: Any],
              payload["type"] as? String == "token_count"
        else { return CodexLineResult() }
        guard let at = date(obj["timestamp"]) else { return CodexLineResult() }

        let info = payload["info"] as? [String: Any] ?? [:]
        let totalObj = info["total_token_usage"] as? [String: Any]
        let newTotal = totalObj.map {
            CodexTotalUsage(
                input: int($0["input_tokens"]),
                output: int($0["output_tokens"]),
                cacheRead: int($0["cached_input_tokens"]),
                reasoningOutput: int($0["reasoning_output_tokens"])
            )
        }

        // Suppress duplicate cumulative snapshots when total_token_usage hasn't advanced.
        if let newTotal, let previousTotal, newTotal == previousTotal {
            return CodexLineResult(deltas: [], newTotal: newTotal)
        }

        // OpenAI/Codex `input_tokens` INCLUDES `cached_input_tokens` and `output_tokens` INCLUDES `reasoning_output_tokens`.
        // Subtract cached from input and keep output as raw output to prevent double-counting.
        if let last = info["last_token_usage"] as? [String: Any] {
            let rawInput = int(last["input_tokens"])
            let cached = int(last["cached_input_tokens"])
            let rawOutput = int(last["output_tokens"])
            let reasoning = int(last["reasoning_output_tokens"])
            let delta = TokenDelta(
                at: at,
                input: max(0, rawInput - cached),
                output: max(0, rawOutput),
                cacheRead: cached,
                cacheCreate: 0,
                cacheCreate1h: 0,
                reasoningOutput: reasoning,
                model: nil,
                dedupKey: nil
            )
            return CodexLineResult(deltas: [delta], newTotal: newTotal ?? previousTotal)
        }

        // Fallback: compute increment from consecutive total_token_usage snapshots.
        if let newTotal, let previousTotal {
            let rawInputDiff = max(0, newTotal.input - previousTotal.input)
            let cachedDiff = max(0, newTotal.cacheRead - previousTotal.cacheRead)
            let outputDiff = max(0, newTotal.output - previousTotal.output)
            let reasoningDiff = max(0, newTotal.reasoningOutput - previousTotal.reasoningOutput)
            if rawInputDiff == 0 && cachedDiff == 0 && outputDiff == 0 {
                return CodexLineResult(deltas: [], newTotal: newTotal)
            }
            let delta = TokenDelta(
                at: at,
                input: max(0, rawInputDiff - cachedDiff),
                output: outputDiff,
                cacheRead: cachedDiff,
                cacheCreate: 0,
                cacheCreate1h: 0,
                reasoningOutput: reasoningDiff,
                model: nil,
                dedupKey: nil
            )
            return CodexLineResult(deltas: [delta], newTotal: newTotal)
        }

        return CodexLineResult(deltas: [], newTotal: newTotal ?? previousTotal)
    }

    private static func int(_ value: Any?) -> Int {
        switch value {
        case let n as Int:
            return max(0, n)
        case let n as Int64:
            return n <= 0 ? 0 : Int(min(n, Int64(Int.max)))
        case let n as Double:
            guard n.isFinite, n > 0 else { return 0 }
            if n >= Double(Int.max) { return Int.max }
            return Int(n)
        case let n as NSNumber:
            let d = n.doubleValue
            guard d.isFinite, d > 0 else { return 0 }
            if d >= Double(Int.max) { return Int.max }
            return Int(d)
        default:
            return 0
        }
    }

    private static func date(_ value: Any?) -> Date? {
        guard let s = value as? String, !s.isEmpty else { return nil }
        return ISO8601DateParser.date(from: s)
    }
}

enum ISO8601DateParser {
    private static let lock = NSLock()
    nonisolated(unsafe) private static let frac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func date(from string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if let d = frac.date(from: string) { return d }
        return plain.date(from: string)
    }
}
