import Foundation
import Testing
@testable import PlanAnalysisCore

@Suite
struct UsageAggregatorTests {
    @Test
    func dropsFutureSkewedEventsAndComputesBreakdownsAndRates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let deltas = [
            TokenDelta(at: now.addingTimeInterval(-60), input: 100_000, output: 10_000, cacheRead: 900_000, cacheCreate: 100_000, cacheCreate1h: 40_000, model: "claude-sonnet-4-6"),
            TokenDelta(at: now.addingTimeInterval(-120), input: 500_000, output: 0, model: "unknown-proxy-model"),
            TokenDelta(at: now.addingTimeInterval(3600), input: 9_999_999, output: 0, model: "claude-sonnet-4-6"), // future skew
        ]
        let wins = UsageAggregator.windows(from: deltas, now: now)
        let month = wins.first(where: { $0.kind == .month })!
        #expect(month.eventCount == 2)
        #expect(month.inputTokens == 600_000)
        #expect(month.cacheCreateTokens == 100_000)
        #expect(month.cacheCreate1hTokens == 40_000)
        #expect(abs(month.cacheCreate1hShare - 0.4) < 0.0001)
        #expect(month.unpricedTokens == 500_000)
        #expect(month.unpricedModels == ["unknown-proxy-model"])
        #expect(month.modelBreakdown.count == 2)
        #expect(month.modelBreakdown[0].model == "claude-sonnet-4-6")
        #expect(month.modelBreakdown[1].priced == false)
    }

    @Test
    func recommendationsCoverKeepDowngradeApiAndUnmeasured() {
        let keepWin = UsageWindow(kind: .month, inputTokens: 1_000_000, outputTokens: 0, cacheReadTokens: 0, eventCount: 1, equivUsd: 250)
        let keep = UsageAggregator.recommend(provider: .claude, planId: "claude-max20", planLabel: "Claude Ultra", monthlyPriceUsd: 200, coverage: .measured, monthWindow: keepWin)
        #expect(keep.action == "keep")
        #expect(keep.monthlySavingsUsd == 0)

        let downWin = UsageWindow(kind: .month, inputTokens: 1_000_000, outputTokens: 0, cacheReadTokens: 0, eventCount: 1, equivUsd: 70)
        let down = UsageAggregator.recommend(provider: .claude, planId: "claude-max20", planLabel: "Claude Ultra", monthlyPriceUsd: 200, coverage: .measured, monthWindow: downWin)
        #expect(down.action == "downgrade")
        #expect(down.recommendedPlanId == "claude-max5")
        #expect(down.monthlySavingsUsd == 100)

        let apiWin = UsageWindow(kind: .month, inputTokens: 100_000, outputTokens: 0, cacheReadTokens: 0, eventCount: 1, equivUsd: 5)
        let api = UsageAggregator.recommend(provider: .claude, planId: "claude-pro", planLabel: "Claude Pro", monthlyPriceUsd: 20, coverage: .measured, monthWindow: apiWin)
        #expect(api.action == "api_payg")
        #expect(api.monthlySavingsUsd == 15)

        let cursor = UsageAggregator.recommend(provider: .cursor, planId: "cursor-ultra", planLabel: "Cursor Ultra", monthlyPriceUsd: 200, coverage: .planOnly, monthWindow: UsageWindow(kind: .month, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, eventCount: 0))
        #expect(cursor.action == "unknown")
        #expect(cursor.roiMultiplier == nil)
    }
}
