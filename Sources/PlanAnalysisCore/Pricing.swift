import Foundation

public struct ModelPrice: Sendable, Equatable {
    public var inputPerM: Double
    public var outputPerM: Double
    public var cacheReadPerM: Double
    public var cacheCreatePerM: Double
    public var cacheCreate1hPerM: Double
    public var longContextThreshold: Int?
    public var longContextInclusive: Bool
    public var longContextInputMultiplier: Double
    public var longContextCacheMultiplier: Double
    public var longContextOutputMultiplier: Double

    public init(
        inputPerM: Double,
        outputPerM: Double,
        cacheReadPerM: Double,
        cacheCreatePerM: Double? = nil,
        cacheCreate1hPerM: Double? = nil,
        longContextThreshold: Int? = nil,
        longContextInclusive: Bool = false,
        longContextInputMultiplier: Double = 1.0,
        longContextCacheMultiplier: Double = 1.0,
        longContextOutputMultiplier: Double = 1.0
    ) {
        self.inputPerM = inputPerM
        self.outputPerM = outputPerM
        self.cacheReadPerM = cacheReadPerM
        let write5m = cacheCreatePerM ?? inputPerM
        self.cacheCreatePerM = write5m
        self.cacheCreate1hPerM = cacheCreate1hPerM ?? write5m
        self.longContextThreshold = longContextThreshold
        self.longContextInclusive = longContextInclusive
        self.longContextInputMultiplier = longContextInputMultiplier
        self.longContextCacheMultiplier = longContextCacheMultiplier
        self.longContextOutputMultiplier = longContextOutputMultiplier
    }

    public func costUsd(
        input: Int,
        output: Int,
        cacheRead: Int,
        cacheCreate: Int,
        cacheCreate1h: Int = 0
    ) -> Double {
        let inTok = max(0, input)
        let outTok = max(0, output)
        let crTok = max(0, cacheRead)
        let ccTok = max(0, cacheCreate)
        let c1hTok = min(max(0, cacheCreate1h), ccTok)
        let c5mTok = ccTok - c1hTok

        var inMul = 1.0
        var cacheMul = 1.0
        var outMul = 1.0
        if let threshold = longContextThreshold {
            let promptContext = inTok + crTok + ccTok
            let isLong = longContextInclusive ? (promptContext >= threshold) : (promptContext > threshold)
            if isLong {
                inMul = longContextInputMultiplier
                cacheMul = longContextCacheMultiplier
                outMul = longContextOutputMultiplier
            }
        }

        let m = 1_000_000.0
        return (Double(inTok) * inputPerM * inMul
            + Double(outTok) * outputPerM * outMul
            + Double(crTok) * cacheReadPerM * cacheMul
            + Double(c5mTok) * cacheCreatePerM * cacheMul
            + Double(c1hTok) * cacheCreate1hPerM * cacheMul) / m
    }
}

public enum Pricing {
    public static let version = "2026-12-19"
    public static let source = "Official vendor API list prices (Dec 2026)"

    private static let vendorPrefixes = [
        "anthropic/", "openai/", "google/", "x-ai/", "xai/",
        "zhipu/", "zai/", "z-ai/", "moonshot/", "moonshotai/",
        "minimax/", "alibaba/", "qwen/", "cursor/", "bedrock/",
        "vertex/", "openrouter/",
    ]

    /// Canonical keys are lowercased with dots in versions converted to hyphens.
    /// Matched by exact equality first, then longest token-boundary prefix (`key + "-"`).
    private static let table: [(String, ModelPrice)] = [
        // Anthropic Claude (5m write = 1.25x, 1h write = 2.0x)
        ("claude-fable-5-2", anthropic(input: 8.00, cacheRead: 0.20, output: 40.00)),
        ("claude-fable-5-1", anthropic(input: 10.00, cacheRead: 0.25, output: 50.00)),
        ("claude-opus-5-5", anthropic(input: 4.00, cacheRead: 0.20, output: 20.00)),
        ("claude-opus-4-6", anthropic(input: 5.00, cacheRead: 0.50, output: 25.00)),
        ("claude-opus-4-5", anthropic(input: 5.00, cacheRead: 0.50, output: 25.00)),
        ("claude-opus-4-1", anthropic(input: 15.00, cacheRead: 1.50, output: 75.00)),
        ("claude-opus-4", anthropic(input: 15.00, cacheRead: 1.50, output: 75.00)),
        ("claude-sonnet-5-5", anthropic(input: 2.00, cacheRead: 0.10, output: 10.00)),
        ("claude-sonnet-5", anthropic(input: 2.00, cacheRead: 0.20, output: 10.00)),
        ("claude-sonnet-4-6", anthropic(input: 3.00, cacheRead: 0.30, output: 15.00)),
        ("claude-sonnet-4-5", anthropic(input: 3.00, cacheRead: 0.30, output: 15.00)),
        ("claude-sonnet-4", anthropic(input: 3.00, cacheRead: 0.30, output: 15.00)),
        ("claude-haiku-5-5", ModelPrice(
            inputPerM: 0.10,
            outputPerM: 0.50,
            cacheReadPerM: 0.01,
            cacheCreatePerM: 0.125,
            cacheCreate1hPerM: 0.20,
            longContextThreshold: 100_000,
            longContextInputMultiplier: 5.0,
            longContextCacheMultiplier: 5.0,
            longContextOutputMultiplier: 5.0
        )),
        ("claude-haiku-4-5", anthropic(input: 1.00, cacheRead: 0.10, output: 5.00)),
        ("claude-haiku", anthropic(input: 1.00, cacheRead: 0.10, output: 5.00)),
        ("claude-3-7-sonnet", anthropic(input: 3.00, cacheRead: 0.30, output: 15.00)),
        ("claude-3-5-sonnet", anthropic(input: 3.00, cacheRead: 0.30, output: 15.00)),

        // OpenAI GPT-6 / GPT-5 / GPT-4.1 / o-series
        ("gpt-6-3-astra", openaiLong272(input: 8.00, cacheRead: 0.40, output: 40.00, write30m: 10.00, write12h: 20.00)),
        ("gpt-6-2-astra", openaiLong272(input: 8.00, cacheRead: 0.40, output: 40.00, write30m: 10.00, write12h: 20.00)),
        ("gpt-6-2-sol", openaiLong272(input: 2.00, cacheRead: 0.10, output: 10.00, write30m: 2.50, write12h: 5.00)),
        ("gpt-6-1-sol", openaiLong272(input: 2.00, cacheRead: 0.10, output: 10.00)),
        ("gpt-6-1-terra", openaiLong272(input: 1.00, cacheRead: 0.05, output: 5.00)),
        ("gpt-6-luna", ModelPrice(inputPerM: 0.10, outputPerM: 0.50, cacheReadPerM: 0.01)),
        ("gpt-5-6-sol", openaiLong272(input: 4.00, cacheRead: 0.40, output: 20.00)),
        ("gpt-5-6-terra", ModelPrice(inputPerM: 2.00, outputPerM: 12.00, cacheReadPerM: 0.20)),
        ("gpt-5-6-luna", ModelPrice(inputPerM: 0.20, outputPerM: 1.20, cacheReadPerM: 0.02)),
        ("gpt-5-5-pro", ModelPrice(inputPerM: 30.00, outputPerM: 180.00, cacheReadPerM: 3.00)),
        ("gpt-5-5", ModelPrice(inputPerM: 5.00, outputPerM: 30.00, cacheReadPerM: 0.50)),
        ("gpt-5-4", openaiLong272(input: 2.50, cacheRead: 0.25, output: 15.00)),
        ("gpt-5-3-codex", ModelPrice(inputPerM: 1.75, outputPerM: 14.00, cacheReadPerM: 0.175)),
        ("gpt-5-2-codex", ModelPrice(inputPerM: 1.75, outputPerM: 14.00, cacheReadPerM: 0.175)),
        ("gpt-5-2", ModelPrice(inputPerM: 1.75, outputPerM: 14.00, cacheReadPerM: 0.175)),
        ("gpt-5-1-codex", ModelPrice(inputPerM: 1.25, outputPerM: 10.00, cacheReadPerM: 0.125)),
        ("gpt-5-1", ModelPrice(inputPerM: 1.25, outputPerM: 10.00, cacheReadPerM: 0.125)),
        ("gpt-5-codex", ModelPrice(inputPerM: 1.25, outputPerM: 10.00, cacheReadPerM: 0.125)),
        ("gpt-5-mini", ModelPrice(inputPerM: 0.25, outputPerM: 2.00, cacheReadPerM: 0.025)),
        ("gpt-5-nano", ModelPrice(inputPerM: 0.05, outputPerM: 0.40, cacheReadPerM: 0.01)),
        ("gpt-5", ModelPrice(inputPerM: 1.25, outputPerM: 10.00, cacheReadPerM: 0.125)),
        ("gpt-4-1", ModelPrice(inputPerM: 2.00, outputPerM: 8.00, cacheReadPerM: 0.50)),
        ("o3-pro", ModelPrice(inputPerM: 20.00, outputPerM: 80.00, cacheReadPerM: 2.00)),
        ("o3-mini", ModelPrice(inputPerM: 1.10, outputPerM: 4.40, cacheReadPerM: 0.55)),
        ("o3", ModelPrice(inputPerM: 2.00, outputPerM: 8.00, cacheReadPerM: 0.50)),
        ("o4-mini", ModelPrice(inputPerM: 1.10, outputPerM: 4.40, cacheReadPerM: 0.275)),

        // Google Gemini (implicit cache write 1.0x through Jan 12, 2027)
        ("gemini-4-carbon", ModelPrice(inputPerM: 4.00, outputPerM: 20.00, cacheReadPerM: 0.20)),
        ("gemini-4-neon", ModelPrice(inputPerM: 3.00, outputPerM: 15.00, cacheReadPerM: 0.15)),
        ("gemini-4-hydrogen", ModelPrice(inputPerM: 1.50, outputPerM: 7.50, cacheReadPerM: 0.075)),
        ("gemini-3-1-pro", ModelPrice(
            inputPerM: 2.00,
            outputPerM: 12.00,
            cacheReadPerM: 0.20,
            longContextThreshold: 200_000,
            longContextInputMultiplier: 2.0,
            longContextCacheMultiplier: 2.0,
            longContextOutputMultiplier: 1.5
        )),
        ("gemini-3-8-flash", ModelPrice(inputPerM: 0.75, outputPerM: 3.75, cacheReadPerM: 0.075)),
        ("gemini-2-5-pro", ModelPrice(inputPerM: 1.25, outputPerM: 10.00, cacheReadPerM: 0.125)),

        // xAI Grok (>=200k = 2x)
        ("grok-4-7", ModelPrice(
            inputPerM: 2.00,
            outputPerM: 6.00,
            cacheReadPerM: 0.50,
            longContextThreshold: 200_000,
            longContextInclusive: true,
            longContextInputMultiplier: 2.0,
            longContextCacheMultiplier: 2.0,
            longContextOutputMultiplier: 2.0
        )),

        // Z.ai GLM
        ("glm-5-3-flashx", ModelPrice(inputPerM: 0.37, outputPerM: 1.25, cacheReadPerM: 0.075)),
        ("glm-5-3-flash", ModelPrice(inputPerM: 0.15, outputPerM: 0.50, cacheReadPerM: 0.03)),
        ("glm-5-4", ModelPrice(inputPerM: 1.40, outputPerM: 4.40, cacheReadPerM: 0.26)),
        ("glm-5-3", ModelPrice(inputPerM: 1.40, outputPerM: 4.40, cacheReadPerM: 0.26)),
        ("glm-5", ModelPrice(inputPerM: 1.40, outputPerM: 4.40, cacheReadPerM: 0.26)),
        ("glm-4-7-flash", ModelPrice(inputPerM: 0.0, outputPerM: 0.0, cacheReadPerM: 0.0)),
        ("glm-4-5-flash", ModelPrice(inputPerM: 0.0, outputPerM: 0.0, cacheReadPerM: 0.0)),
        ("glm-4-5-air", ModelPrice(inputPerM: 0.20, outputPerM: 1.10, cacheReadPerM: 0.03)),
        ("glm-4-7", ModelPrice(inputPerM: 0.60, outputPerM: 2.20, cacheReadPerM: 0.11)),
        ("glm-4-6", ModelPrice(inputPerM: 0.60, outputPerM: 2.20, cacheReadPerM: 0.11)),
        ("glm-4-5", ModelPrice(inputPerM: 0.60, outputPerM: 2.20, cacheReadPerM: 0.11)),

        // Moonshot Kimi / Alibaba Qwen / MiniMax / Cursor Composer
        ("kimi-k3-1-pro-highspeed", ModelPrice(inputPerM: 4.00, outputPerM: 20.00, cacheReadPerM: 0.20)),
        ("kimi-k3-1-pro", ModelPrice(inputPerM: 2.00, outputPerM: 10.00, cacheReadPerM: 0.20)),
        ("kimi-k3", ModelPrice(inputPerM: 3.00, outputPerM: 15.00, cacheReadPerM: 0.30)),
        ("qwen4-max", ModelPrice(inputPerM: 1.50, outputPerM: 4.50, cacheReadPerM: 0.075)),
        ("minimax-m3-1-flash", ModelPrice(inputPerM: 0.15, outputPerM: 0.60, cacheReadPerM: 0.015)),
        ("minimax-m3", ModelPrice(
            inputPerM: 0.30,
            outputPerM: 1.20,
            cacheReadPerM: 0.06,
            longContextThreshold: 512_000,
            longContextInputMultiplier: 2.0,
            longContextCacheMultiplier: 2.0,
            longContextOutputMultiplier: 2.0
        )),
        ("composer-2-5-fast", ModelPrice(inputPerM: 3.00, outputPerM: 15.00, cacheReadPerM: 0.30)),
        ("composer-2-5", ModelPrice(inputPerM: 0.50, outputPerM: 2.50, cacheReadPerM: 0.20)),
    ]

    private static let exactMap: [String: ModelPrice] = Dictionary(uniqueKeysWithValues: table)
    private static let sortedPrefixes: [(String, ModelPrice)] = table.sorted { $0.0.count > $1.0.count }

    /// Normalizes a raw model identifier for deterministic table lookup.
    public static func normalizeModelID(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in vendorPrefixes {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        // Strip bracketed context tags like "[1m]"
        if let bracket = s.range(of: #"\[[^\]]+\]$"#, options: .regularExpression) {
            s.removeSubrange(bracket)
        }
        // Strip trailing "-latest" or ISO/compact date stamps ("-20250514", "-2025-04-16")
        if s.hasSuffix("-latest") {
            s = String(s.dropLast("-latest".count))
        }
        if let dateRange = s.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) {
            s.removeSubrange(dateRange)
        } else if let dateRange = s.range(of: #"-\d{8}$"#, options: .regularExpression) {
            s.removeSubrange(dateRange)
        }
        // Normalize version dots to hyphens ("claude-opus-5.5" -> "claude-opus-5-5")
        s = s.replacingOccurrences(of: ".", with: "-")
        return s
    }

    public static func price(for model: String?) -> ModelPrice? {
        guard let raw = model, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let normalized = normalizeModelID(raw)
        if let exact = exactMap[normalized] {
            return exact
        }
        // Longest token-boundary prefix match only (key + "-") to prevent collisions like "o3" matching "o3-mini" or "foo3".
        // Reject explicit variant qualifiers that would drastically change pricing when unmatched.
        for (key, price) in sortedPrefixes {
            let prefix = key + "-"
            guard normalized.hasPrefix(prefix) else { continue }
            let suffix = String(normalized.dropFirst(prefix.count))
            // Do not collapse distinct priced tiers like "-mini", "-nano", "-pro", "-flash", "-air", "-fast", "-free" onto base models.
            let distinctTiers: Set<String> = ["mini", "nano", "pro", "flash", "flashx", "air", "fast", "free", "terra", "luna", "highspeed"]
            let suffixTokens = suffix.split(separator: "-").map(String.init)
            if suffixTokens.contains(where: { distinctTiers.contains($0) }) {
                return nil
            }
            return price
        }
        return nil
    }

    public static func isKnown(model: String?) -> Bool {
        price(for: model) != nil
    }

    public static func costUsd(_ delta: TokenDelta) -> Double {
        guard let price = price(for: delta.model) else { return 0 }
        return price.costUsd(
            input: delta.billedInput,
            output: delta.billedOutput,
            cacheRead: delta.billedCacheRead,
            cacheCreate: delta.billedCacheCreate,
            cacheCreate1h: delta.billedCacheCreate1h
        )
    }

    private static func anthropic(input: Double, cacheRead: Double, output: Double) -> ModelPrice {
        ModelPrice(
            inputPerM: input,
            outputPerM: output,
            cacheReadPerM: cacheRead,
            cacheCreatePerM: input * 1.25,
            cacheCreate1hPerM: input * 2.0
        )
    }

    private static func openaiLong272(
        input: Double,
        cacheRead: Double,
        output: Double,
        write30m: Double? = nil,
        write12h: Double? = nil
    ) -> ModelPrice {
        ModelPrice(
            inputPerM: input,
            outputPerM: output,
            cacheReadPerM: cacheRead,
            cacheCreatePerM: write30m ?? input,
            cacheCreate1hPerM: write12h ?? write30m ?? input,
            longContextThreshold: 272_000,
            longContextInputMultiplier: 2.0,
            longContextCacheMultiplier: 2.0,
            longContextOutputMultiplier: 1.5
        )
    }
}
