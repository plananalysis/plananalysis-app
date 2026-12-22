import Foundation
import Testing
@testable import PlanAnalysisCore

@Suite
struct ExporterTests {
    @Test
    func csvHasHeaderRowsAndFormulaSafety() {
        let snap = UsageSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            providers: [
                ProviderSnapshot(
                    provider: .claude,
                    planId: "claude-pro",
                    planLabel: "=HYPERLINK(\"bad\")\nNext",
                    planSource: .scanned,
                    windows: [
                        UsageWindow(
                            kind: .hours5,
                            inputTokens: 10,
                            outputTokens: 2,
                            cacheReadTokens: 1,
                            cacheCreateTokens: 3,
                            reasoningTokens: 0,
                            eventCount: 1,
                            equivUsd: 0.12
                        )
                    ],
                    lastEventAt: nil,
                    filesScanned: 1,
                    bytesRead: 8,
                    elapsedMs: 1,
                    monthlyPriceUsd: 20,
                    coverage: .measured
                )
            ],
            scanMs: 2
        )
        let csv = Exporter.csvString(from: snap)
        #expect(csv.contains("cache_create_tokens"))
        #expect(csv.contains("price_table_version"))
        #expect(csv.contains("\"'=HYPERLINK(\"\"bad\"\")\nNext\""))
    }

    @Test
    func jsonStripsEmailByDefaultAndIncludesSchemaVersion() throws {
        let snap = UsageSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            providers: [
                ProviderSnapshot(
                    provider: .claude,
                    planId: "claude-pro",
                    planLabel: "Claude Pro",
                    planSource: .scanned,
                    subscriptionEmail: "secret@example.com",
                    windows: [],
                    lastEventAt: nil,
                    filesScanned: 1,
                    bytesRead: 1,
                    elapsedMs: 1,
                    monthlyPriceUsd: 20,
                    coverage: .measured
                )
            ],
            scanMs: 1
        )
        let redacted = String(decoding: try Exporter.jsonData(from: snap), as: UTF8.self)
        #expect(!redacted.contains("secret@example.com"))
        #expect(redacted.contains("\"schemaVersion\" : \"2.0\""))
        #expect(redacted.contains("\"priceTableVersion\" : \"\(Pricing.version)\""))

        let included = String(decoding: try Exporter.jsonData(from: snap, includeEmail: true), as: UTF8.self)
        #expect(included.contains("secret@example.com"))
    }

    @Test
    func auditExportsContainZeroPII() throws {
        let snap = UsageSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            providers: [
                ProviderSnapshot(
                    provider: .claude,
                    planId: "claude-max20",
                    planLabel: "Claude Ultra",
                    planSource: .scanned,
                    subscriptionEmail: "private@company.com",
                    windows: [
                        UsageWindow(
                            kind: .month,
                            inputTokens: 1_000_000,
                            outputTokens: 100_000,
                            cacheReadTokens: 9_000_000,
                            cacheCreateTokens: 100_000,
                            modelBreakdown: [ModelUsage(model: "claude-sonnet-4-6", events: 10, inputTokens: 1_000_000, outputTokens: 100_000, cacheReadTokens: 9_000_000, cacheCreateTokens: 100_000, equivUsd: 70, priced: true)],
                            eventCount: 10,
                            equivUsd: 70
                        )
                    ],
                    lastEventAt: nil,
                    filesScanned: 2,
                    bytesRead: 100,
                    elapsedMs: 5,
                    monthlyPriceUsd: 200,
                    coverage: .measured,
                    recommendation: PlanRecommendation(
                        action: "downgrade",
                        currentPlanId: "claude-max20",
                        currentPlanLabel: "Claude Ultra",
                        currentMonthlyPriceUsd: 200,
                        recommendedPlanId: "claude-max5",
                        recommendedPlanLabel: "Claude Max",
                        recommendedMonthlyPriceUsd: 100,
                        monthlySavingsUsd: 100,
                        roiMultiplier: 0.35,
                        reason: "$70.00 API equiv vs $200/mo (0.35x); Claude Max saves $100/mo."
                    )
                )
            ],
            scanMs: 5
        )
        let json = String(decoding: try Exporter.auditJSONData(from: snap), as: UTF8.self)
        let csv = String(decoding: Exporter.auditCSVData(from: snap), as: UTF8.self)
        let md = Exporter.auditMarkdown(from: snap)
        #expect(!json.contains("private@company.com"))
        #expect(!csv.contains("private@company.com"))
        #expect(!md.contains("private@company.com"))
        #expect(json.contains("\"redacted\" : true"))
        #expect(md.contains("$100.00/mo"))
        #expect(csv.contains("downgrade"))
    }

    @Test
    func ladderOnlyUploadsMeasuredScannedSubscriptions() {
        let unknown = ProviderSnapshot(
            provider: .claude,
            planId: "",
            planSource: .unknown,
            windows: [UsageWindow(kind: .month, inputTokens: 9, outputTokens: 1, cacheReadTokens: 0, eventCount: 1, equivUsd: 1)],
            lastEventAt: nil,
            filesScanned: 1,
            bytesRead: 1,
            elapsedMs: 1,
            coverage: .measured
        )
        let cursorPlanOnly = ProviderSnapshot(
            provider: .cursor,
            planId: "cursor-ultra",
            planLabel: "Cursor Ultra",
            planSource: .scanned,
            windows: [UsageWindow(kind: .month, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, eventCount: 0, equivUsd: 0)],
            lastEventAt: nil,
            filesScanned: 0,
            bytesRead: 0,
            elapsedMs: 1,
            coverage: .planOnly
        )
        let scanned = ProviderSnapshot(
            provider: .codex,
            planId: "gpt-pro-20x",
            planLabel: "ChatGPT Pro 200",
            planSource: .scanned,
            windows: [UsageWindow(kind: .month, inputTokens: 9, outputTokens: 1, cacheReadTokens: 0, cacheCreateTokens: 2, eventCount: 1, equivUsd: 2.5)],
            lastEventAt: nil,
            filesScanned: 1,
            bytesRead: 1,
            elapsedMs: 1,
            coverage: .measured
        )
        let snap = UsageSnapshot(capturedAt: Date(), providers: [unknown, cursorPlanOnly, scanned], scanMs: 1)
        let entries = Exporter.ladderEntries(from: snap, displayName: "anon")
        #expect(entries.count == 1)
        #expect(entries[0].planId == "gpt-pro-20x")
        #expect(entries[0].equivUsd == 2.5)
        #expect(entries[0].cacheCreateTokens == 2)
        #expect(entries[0].priceTableVersion == Pricing.version)
        #expect(entries[0].window == "30d")
    }
}
