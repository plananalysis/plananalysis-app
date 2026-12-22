import Foundation

public struct PlanInfo: Sendable, Codable, Equatable {
    public var id: String
    public var label: String
    public var provider: ProviderID
    public var monthlyPriceUsd: Double?
    public var isLegacy: Bool

    public init(id: String, label: String, provider: ProviderID, monthlyPriceUsd: Double?, isLegacy: Bool = false) {
        self.id = id
        self.label = label
        self.provider = provider
        self.monthlyPriceUsd = monthlyPriceUsd
        self.isLegacy = isLegacy
    }
}

public enum PlanCatalog {
    public static let all: [PlanInfo] = [
        // Anthropic Claude
        PlanInfo(id: "claude-pro", label: "Claude Pro", provider: .claude, monthlyPriceUsd: 20),
        PlanInfo(id: "claude-max5", label: "Claude Max", provider: .claude, monthlyPriceUsd: 100),
        PlanInfo(id: "claude-max20", label: "Claude Ultra", provider: .claude, monthlyPriceUsd: 200),
        PlanInfo(id: "claude-team-standard", label: "Claude Team Std", provider: .claude, monthlyPriceUsd: 25),
        PlanInfo(id: "claude-team-premium", label: "Claude Team Prem", provider: .claude, monthlyPriceUsd: 125),
        PlanInfo(id: "claude-enterprise", label: "Claude Enterprise", provider: .claude, monthlyPriceUsd: 20),

        // OpenAI ChatGPT / Codex
        PlanInfo(id: "gpt-go", label: "ChatGPT Go", provider: .codex, monthlyPriceUsd: 8),
        PlanInfo(id: "gpt-plus", label: "ChatGPT Plus", provider: .codex, monthlyPriceUsd: 20),
        PlanInfo(id: "gpt-pro-100", label: "ChatGPT Pro 100", provider: .codex, monthlyPriceUsd: 100),
        PlanInfo(id: "gpt-pro-5x", label: "ChatGPT Pro 100", provider: .codex, monthlyPriceUsd: 100, isLegacy: true),
        PlanInfo(id: "gpt-pro-200", label: "ChatGPT Pro 200", provider: .codex, monthlyPriceUsd: 200),
        PlanInfo(id: "gpt-pro-20x", label: "ChatGPT Pro 200", provider: .codex, monthlyPriceUsd: 200, isLegacy: true),
        PlanInfo(id: "gpt-pro-500", label: "ChatGPT Pro 500", provider: .codex, monthlyPriceUsd: 500),
        PlanInfo(id: "gpt-business-standard", label: "ChatGPT Business Std", provider: .codex, monthlyPriceUsd: 25),
        PlanInfo(id: "gpt-business-premium", label: "ChatGPT Business Prem", provider: .codex, monthlyPriceUsd: 125),
        PlanInfo(id: "gpt-enterprise", label: "ChatGPT Enterprise", provider: .codex, monthlyPriceUsd: nil),

        // Cursor (The X Subscription + legacy grandfathered tiers)
        PlanInfo(id: "cursor-plus", label: "Cursor Plus", provider: .cursor, monthlyPriceUsd: 8),
        PlanInfo(id: "cursor-pro", label: "Cursor Pro", provider: .cursor, monthlyPriceUsd: 20, isLegacy: true),
        PlanInfo(id: "cursor-premium", label: "Cursor Premium", provider: .cursor, monthlyPriceUsd: 30),
        PlanInfo(id: "cursor-proplus", label: "Cursor Pro+", provider: .cursor, monthlyPriceUsd: 60, isLegacy: true),
        PlanInfo(id: "cursor-super", label: "Cursor Super", provider: .cursor, monthlyPriceUsd: 100),
        PlanInfo(id: "cursor-ultra", label: "Cursor Ultra", provider: .cursor, monthlyPriceUsd: 200),
        PlanInfo(id: "cursor-teams", label: "Cursor Teams", provider: .cursor, monthlyPriceUsd: 30),
        PlanInfo(id: "cursor-enterprise", label: "Cursor Enterprise", provider: .cursor, monthlyPriceUsd: nil),
    ]

    private static let byId: [String: PlanInfo] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func plan(id: String) -> PlanInfo? {
        byId[id]
    }

    public static func plans(for provider: ProviderID) -> [PlanInfo] {
        all.filter { $0.provider == provider }
    }

    public static func activePlans(for provider: ProviderID) -> [PlanInfo] {
        all.filter { $0.provider == provider && !$0.isLegacy }
    }

    public static func monthlyPriceUsd(for planId: String) -> Double? {
        byId[planId]?.monthlyPriceUsd
    }
}

public enum PlanMapper {
    public static func monthlyPriceUsd(for planId: String) -> Double? {
        PlanCatalog.monthlyPriceUsd(for: planId)
    }

    public static func claude(subscriptionType: String?, rateLimitTier: String?) -> Subscription? {
        let raw = [subscriptionType, rateLimitTier]
            .compactMap { $0?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !raw.isEmpty else { return nil }
        let tok = tokens(raw)
        if tok.contains("free") && !tok.contains("pro") && !tok.contains("max") && !tok.contains("ultra") && !tok.contains("team") && !tok.contains("enterprise") {
            return nil
        }
        if tok.contains("enterprise") {
            return sub("claude-enterprise", raw)
        }
        if tok.contains("team") {
            if tok.contains("premium") || tok.contains("prem") {
                return sub("claude-team-premium", raw)
            }
            return sub("claude-team-standard", raw)
        }
        if tok.contains("ultra") || tok.contains("max20") || tok.contains("max20x") || (tok.contains("max") && (tok.contains("20") || tok.contains("20x"))) {
            return sub("claude-max20", raw)
        }
        if tok.contains("max5") || tok.contains("max5x") || tok.contains("max") {
            return sub("claude-max5", raw)
        }
        if tok.contains("pro") {
            return sub("claude-pro", raw)
        }
        return nil
    }

    public static func chatgpt(planType: String?) -> Subscription? {
        let raw = (planType ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let tok = tokens(raw)
        if tok.contains("free") { return nil }
        if tok.contains("enterprise") {
            return sub("gpt-enterprise", raw)
        }
        if tok.contains("business") || tok.contains("team") {
            if tok.contains("premium") || tok.contains("prem") {
                return sub("gpt-business-premium", raw)
            }
            return sub("gpt-business-standard", raw)
        }
        if tok.contains("pro") && tok.contains("500") {
            return sub("gpt-pro-500", raw)
        }
        if tok.contains("pro500") {
            return sub("gpt-pro-500", raw)
        }
        if tok.contains("pro20x") || (tok.contains("pro") && tok.contains("20x")) {
            return sub("gpt-pro-20x", raw)
        }
        if tok.contains("pro200") || (tok.contains("pro") && tok.contains("200")) {
            return sub("gpt-pro-200", raw)
        }
        if tok.contains("pro5x") || (tok.contains("pro") && tok.contains("5x")) {
            return sub("gpt-pro-5x", raw)
        }
        if tok.contains("pro100") || (tok.contains("pro") && tok.contains("100")) {
            return sub("gpt-pro-100", raw)
        }
        if tok.contains("pro") {
            // Preserve historical alias ID for bare "pro" tier.
            return sub("gpt-pro-20x", raw)
        }
        if tok.contains("plus") {
            return sub("gpt-plus", raw)
        }
        if tok.contains("go") {
            return sub("gpt-go", raw)
        }
        return nil
    }

    public static func cursor(membership: String?) -> Subscription? {
        let raw = (membership ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let tok = tokens(raw)
        if tok.contains("free") || tok.contains("hobby") || tok.contains("trial") { return nil }
        if tok.contains("enterprise") {
            return sub("cursor-enterprise", raw)
        }
        if tok.contains("teams") || tok.contains("team") {
            return sub("cursor-teams", raw)
        }
        if tok.contains("ultra") {
            return sub("cursor-ultra", raw)
        }
        if tok.contains("super") {
            return sub("cursor-super", raw)
        }
        if tok.contains("proplus") || tok.contains("pro+") || (tok.contains("pro") && tok.contains("plus")) {
            return sub("cursor-proplus", raw)
        }
        if tok.contains("premium") {
            return sub("cursor-premium", raw)
        }
        if tok.contains("pro") {
            return sub("cursor-pro", raw)
        }
        if tok.contains("plus") {
            return sub("cursor-plus", raw)
        }
        return nil
    }

    private static func tokens(_ raw: String) -> Set<String> {
        let parts = raw.split { ch in
            !(ch.isLetter || ch.isNumber || ch == "+")
        }
        return Set(parts.map(String.init))
    }

    private static func sub(_ id: String, _ raw: String) -> Subscription? {
        guard let info = PlanCatalog.plan(id: id) else { return nil }
        return Subscription(
            provider: info.provider,
            planId: info.id,
            planLabel: info.label,
            email: nil,
            source: "",
            rawTier: raw,
            monthlyPriceUsd: info.monthlyPriceUsd,
            isLegacy: info.isLegacy
        )
    }
}
