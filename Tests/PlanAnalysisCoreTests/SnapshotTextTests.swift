import Foundation
import Testing
@testable import PlanAnalysisCore

@Suite
struct SnapshotTextTests {
    @Test
    func tableShowsUnmeasuredForCursorAndBillionsFormatting() {
        let snap = UsageSnapshot(
            capturedAt: Date(),
            providers: [
                ProviderSnapshot(
                    provider: .cursor,
                    planId: "cursor-ultra",
                    planLabel: "Cursor Ultra",
                    planSource: .scanned,
                    windows: [
                        UsageWindow(kind: .month, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, eventCount: 0, equivUsd: 0),
                    ],
                    lastEventAt: nil,
                    filesScanned: 0,
                    bytesRead: 0,
                    elapsedMs: 1,
                    monthlyPriceUsd: 200,
                    coverage: .planOnly,
                    warnings: ["Cursor token spend is not measured locally (plan detected only)."],
                    recommendation: PlanRecommendation(action: "unknown", currentPlanId: "cursor-ultra", currentPlanLabel: "Cursor Ultra", currentMonthlyPriceUsd: 200, reason: "Unmeasured.")
                )
            ],
            scanMs: 4
        )
        let text = SnapshotText.table(from: snap)
        #expect(text.contains("cursor"))
        #expect(text.contains("Cursor Ultra"))
        #expect(text.contains("unmeasured"))
        #expect(text.contains("plan_only"))
        #expect(text.contains("pricing \(Pricing.version)"))
        #expect(text.contains("scan 4 ms"))
        #expect(SnapshotText.tokens(2_500_000_000) == "2.5B")
    }
}
