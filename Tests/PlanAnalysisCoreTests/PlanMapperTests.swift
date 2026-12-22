import Foundation
import Testing
@testable import PlanAnalysisCore

@Suite
struct PlanMapperTests {
    @Test
    func claudeMaxAndTeamTiersAndWordBoundary() {
        #expect(PlanMapper.claude(subscriptionType: "max", rateLimitTier: "default_claude_max_20x")?.planId == "claude-max20")
        #expect(PlanMapper.claude(subscriptionType: "max", rateLimitTier: "default_claude_max_5x")?.planId == "claude-max5")
        // "2026" must NOT trigger "20" -> max20.
        #expect(PlanMapper.claude(subscriptionType: "max", rateLimitTier: "default_claude_max_2026")?.planId == "claude-max5")
        #expect(PlanMapper.claude(subscriptionType: "pro", rateLimitTier: nil)?.planId == "claude-pro")
        #expect(PlanMapper.claude(subscriptionType: "team", rateLimitTier: "standard")?.planId == "claude-team-standard")
        #expect(PlanMapper.claude(subscriptionType: "team", rateLimitTier: "premium")?.planId == "claude-team-premium")
        #expect(PlanMapper.claude(subscriptionType: "enterprise", rateLimitTier: nil)?.planId == "claude-enterprise")
        #expect(PlanMapper.monthlyPriceUsd(for: "claude-max20") == 200)
        #expect(PlanMapper.monthlyPriceUsd(for: "claude-team-premium") == 125)
    }

    @Test
    func chatgptAndCursorTiers() {
        #expect(PlanMapper.chatgpt(planType: "go")?.planId == "gpt-go")
        #expect(PlanMapper.chatgpt(planType: "plus")?.planId == "gpt-plus")
        #expect(PlanMapper.chatgpt(planType: "pro")?.planId == "gpt-pro-20x")
        #expect(PlanMapper.chatgpt(planType: "pro_100")?.planId == "gpt-pro-100")
        #expect(PlanMapper.chatgpt(planType: "pro_200")?.planId == "gpt-pro-200")
        #expect(PlanMapper.chatgpt(planType: "pro_500")?.planId == "gpt-pro-500")
        #expect(PlanMapper.chatgpt(planType: "business_premium")?.planId == "gpt-business-premium")
        #expect(PlanMapper.chatgpt(planType: "prolite") == nil)
        #expect(PlanMapper.chatgpt(planType: "free") == nil)

        #expect(PlanMapper.cursor(membership: "plus")?.planId == "cursor-plus")
        #expect(PlanMapper.cursor(membership: "premium")?.planId == "cursor-premium")
        #expect(PlanMapper.cursor(membership: "super")?.planId == "cursor-super")
        #expect(PlanMapper.cursor(membership: "ultra")?.planId == "cursor-ultra")
        #expect(PlanMapper.cursor(membership: "pro_plus")?.planId == "cursor-proplus")
        #expect(PlanMapper.cursor(membership: "teams")?.planId == "cursor-teams")
        #expect(PlanMapper.cursor(membership: "free_trial") == nil)
    }
}

@Suite
struct PricingTests {
    @Test
    func sonnetCostsPositiveAndPreserved() {
        let d = TokenDelta(at: Date(), input: 1_000_000, output: 0, cacheRead: 0, model: "claude-sonnet-4-6")
        #expect(Pricing.costUsd(d) == 3)
        let write5m = TokenDelta(at: Date(), input: 0, output: 0, cacheCreate: 1_000_000, cacheCreate1h: 0, model: "claude-sonnet-4-6")
        #expect(Pricing.costUsd(write5m) == 3.75)
        let write1h = TokenDelta(at: Date(), input: 0, output: 0, cacheCreate: 1_000_000, cacheCreate1h: 1_000_000, model: "claude-sonnet-4-6")
        #expect(Pricing.costUsd(write1h) == 6.0)
    }

    @Test
    func unknownModelIsZeroAndFlagged() {
        let d = TokenDelta(at: Date(), input: 1_000_000, output: 0, model: "mystery-model")
        #expect(Pricing.costUsd(d) == 0)
        #expect(Pricing.isKnown(model: "mystery-model") == false)
    }

    @Test
    func dotHyphenVendorPrefixAndDateNormalization() {
        let pDot = Pricing.price(for: "anthropic/claude-opus-5.5")
        let pHyphen = Pricing.price(for: "claude-opus-5-5-20261101")
        #expect(pDot != nil)
        #expect(pDot == pHyphen)
        #expect(pDot?.inputPerM == 4.0)
        #expect(pDot?.cacheReadPerM == 0.20)
        #expect(Pricing.price(for: "claude-fable-5-2")?.inputPerM == 8.0)
        #expect(Pricing.price(for: "claude-opus-4-6")?.inputPerM == 5.0)
    }

    @Test
    func tokenBoundaryPreventsSubstringCollisions() {
        #expect(Pricing.price(for: "foo3") == nil)
        #expect(Pricing.price(for: "pro3") == nil)
        #expect(Pricing.price(for: "o3")?.inputPerM == 2.0)
        #expect(Pricing.price(for: "o3-mini")?.inputPerM == 1.10)
        #expect(Pricing.price(for: "o3-pro")?.inputPerM == 20.0)
        #expect(Pricing.price(for: "gpt-5-mini")?.inputPerM == 0.25)
        #expect(Pricing.price(for: "gpt-5-nano")?.inputPerM == 0.05)
        #expect(Pricing.price(for: "gpt-5-4")?.inputPerM == 2.50)
        #expect(Pricing.price(for: "glm-5.3-flash")?.inputPerM == 0.15)
        #expect(Pricing.price(for: "glm-5.3-flashx")?.inputPerM == 0.37)
        #expect(Pricing.price(for: "gpt-5-unknown-mini") == nil)
    }

    @Test
    func longContextMultipliersApplyAboveThreshold() {
        // gpt-6-2-sol: <=272k $2 in / $10 out; >272k 2x in/cache, 1.5x out
        let short = TokenDelta(at: Date(), input: 100_000, output: 100_000, model: "gpt-6.2-sol")
        #expect(abs(Pricing.costUsd(short) - 1.20) < 0.0001)
        let long = TokenDelta(at: Date(), input: 300_000, output: 100_000, model: "gpt-6.2-sol")
        // 0.3M * $4 + 0.1M * $15 = $1.20 + $1.50 = $2.70
        #expect(abs(Pricing.costUsd(long) - 2.70) < 0.0001)

        // claude-haiku-5-5: <=100k $0.10 in; >100k $0.50 in (5x)
        let hShort = TokenDelta(at: Date(), input: 100_000, output: 0, model: "claude-haiku-5-5")
        let hLong = TokenDelta(at: Date(), input: 100_001, output: 0, model: "claude-haiku-5-5")
        #expect(abs(Pricing.costUsd(hShort) - 0.01) < 0.0001)
        #expect(abs(Pricing.costUsd(hLong) - 0.0500005) < 0.0001)
    }
}

@Suite
struct JWTTests {
    @Test
    func payloadReadsPlanClaimAndRejectsMalformedOrExpired() {
        let payload = #"{"https://api.openai.com/auth":{"chatgpt_plan_type":"plus"}}"#
        let b64 = Data(payload.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let token = "aaa.\(b64).ccc"
        let obj = JWT.payload(token)
        let auth = obj?["https://api.openai.com/auth"] as? [String: Any]
        #expect(auth?["chatgpt_plan_type"] as? String == "plus")

        // Reject 2-part token and empty header/payload segments.
        #expect(JWT.payload("aaa.\(b64)") == nil)
        #expect(JWT.payload(".\(b64).ccc") == nil)
        #expect(JWT.payload("aaa..ccc") == nil)

        #expect(JWT.isExpired(["exp": 100], now: Date(timeIntervalSince1970: 200)) == true)
        #expect(JWT.isExpired(["exp": 300], now: Date(timeIntervalSince1970: 200)) == false)
        #expect(JWT.isExpired(["nbf": 300], now: Date(timeIntervalSince1970: 200)) == true)
    }
}
