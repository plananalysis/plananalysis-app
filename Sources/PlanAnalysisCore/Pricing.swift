import Foundation

public struct ModelPrice: Sendable, Equatable {
    public var inputPerM: Double
    public var outputPerM: Double
    public var cacheReadPerM: Double
    public var cacheCreatePerM: Double

    public init(inputPerM: Double, outputPerM: Double, cacheReadPerM: Double, cacheCreatePerM: Double? = nil) {
        self.inputPerM = inputPerM
        self.outputPerM = outputPerM
        self.cacheReadPerM = cacheReadPerM
        self.cacheCreatePerM = cacheCreatePerM ?? inputPerM * 1.25
    }

    public func costUsd(input: Int, output: Int, cacheRead: Int, cacheCreate: Int) -> Double {
        let m = 1_000_000.0
        return (Double(input) * inputPerM
            + Double(output) * outputPerM
            + Double(cacheRead) * cacheReadPerM
            + Double(cacheCreate) * cacheCreatePerM) / m
    }
}

public enum Pricing {
    /// Official / OpenRouter list prices used for Equiv. API $. Unknown models cost 0.
    public static func price(for model: String?) -> ModelPrice? {
        guard let raw = model?.lowercased(), !raw.isEmpty else { return nil }
        let rows: [(String, ModelPrice)] = [
            // Current generation models (ordered before generic family fallbacks)
            ("claude-fable-5.2", ModelPrice(inputPerM: 5, outputPerM: 25, cacheReadPerM: 0.50)),
            ("claude-fable", ModelPrice(inputPerM: 5, outputPerM: 25, cacheReadPerM: 0.50)),
            ("claude-opus-5.5", ModelPrice(inputPerM: 4, outputPerM: 20, cacheReadPerM: 0.40)),
            ("claude-sonnet-5.5", ModelPrice(inputPerM: 2, outputPerM: 10, cacheReadPerM: 0.20)),
            ("claude-haiku-5.5", ModelPrice(inputPerM: 1, outputPerM: 5, cacheReadPerM: 0.10)),
            ("gpt-6.2-astra", ModelPrice(inputPerM: 2.50, outputPerM: 15, cacheReadPerM: 0.25)),
            ("gpt-6.2-sol", ModelPrice(inputPerM: 1.50, outputPerM: 12, cacheReadPerM: 0.15)),
            ("gemini-4-neon", ModelPrice(inputPerM: 2.00, outputPerM: 12, cacheReadPerM: 0.20)),
            ("gemini-4-carbon", ModelPrice(inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125)),
            ("gemini-4", ModelPrice(inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125)),
            ("grok-4.7", ModelPrice(inputPerM: 2.00, outputPerM: 10, cacheReadPerM: 0.20)),
            ("glm-5.3-flash", ModelPrice(inputPerM: 0.30, outputPerM: 1.20, cacheReadPerM: 0.06)),
            ("glm-5.4", ModelPrice(inputPerM: 1.40, outputPerM: 4.40, cacheReadPerM: 0.26)),
            ("glm-5.3", ModelPrice(inputPerM: 1.40, outputPerM: 4.40, cacheReadPerM: 0.26)),
            ("kimi-k3.1", ModelPrice(inputPerM: 0.60, outputPerM: 2.50, cacheReadPerM: 0.15)),
            ("qwen4-max", ModelPrice(inputPerM: 1.20, outputPerM: 4.80, cacheReadPerM: 0.12)),
            ("minimax-m3.1-flash", ModelPrice(inputPerM: 0.30, outputPerM: 1.20, cacheReadPerM: 0.03)),
            ("minimax-m3", ModelPrice(inputPerM: 0.80, outputPerM: 3.20, cacheReadPerM: 0.08)),
            // Legacy / generic family fallbacks
            ("claude-opus", ModelPrice(inputPerM: 15, outputPerM: 75, cacheReadPerM: 1.50)),
            ("claude-sonnet-5", ModelPrice(inputPerM: 2, outputPerM: 10, cacheReadPerM: 0.20)),
            ("claude-sonnet", ModelPrice(inputPerM: 3, outputPerM: 15, cacheReadPerM: 0.30)),
            ("claude-haiku", ModelPrice(inputPerM: 1, outputPerM: 5, cacheReadPerM: 0.10)),
            ("glm-5", ModelPrice(inputPerM: 1.40, outputPerM: 4.40, cacheReadPerM: 0.26)),
            ("glm-4", ModelPrice(inputPerM: 0.60, outputPerM: 2.20, cacheReadPerM: 0.11)),
            ("gpt-5.6-sol", ModelPrice(inputPerM: 1.75, outputPerM: 14, cacheReadPerM: 0.175)),
            ("gpt-5.6", ModelPrice(inputPerM: 1.75, outputPerM: 14, cacheReadPerM: 0.175)),
            ("gpt-5.5", ModelPrice(inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125)),
            ("gpt-5", ModelPrice(inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125)),
            ("o3", ModelPrice(inputPerM: 2, outputPerM: 8, cacheReadPerM: 0.50)),
        ]
        return rows.first(where: { raw.contains($0.0) })?.1
    }

    public static func costUsd(_ delta: TokenDelta) -> Double {
        guard let price = price(for: delta.model) else { return 0 }
        return price.costUsd(
            input: delta.input,
            output: delta.output,
            cacheRead: delta.cacheRead,
            cacheCreate: delta.cacheCreate
        )
    }
}
