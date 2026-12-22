import Foundation

public struct AuditModelSummary: Codable, Sendable, Equatable {
    public var model: String
    public var events: Int
    public var totalTokens: Int
    public var equivUsd: Double
    public var priced: Bool
}

public struct AuditProviderSummary: Codable, Sendable, Equatable {
    public var provider: String
    public var planId: String
    public var planLabel: String
    public var monthlyPriceUsd: Double?
    public var coverage: String
    public var monthEquivUsd: Double
    public var weekEquivUsd: Double
    public var monthTotalTokens: Int
    public var cacheHitRate: Double
    public var cacheCreate1hShare: Double
    public var pricedCoverageRatio: Double
    public var roiMultiplier: Double?
    public var verdictAction: String
    public var recommendedPlanLabel: String?
    public var estimatedMonthlySavingsUsd: Double
    public var verdictReason: String
    public var unpricedModels: [String]
    public var warnings: [String]
    public var topModels: [AuditModelSummary]
}

public struct AuditReport: Codable, Sendable, Equatable {
    public var schemaVersion: String
    public var appVersion: String
    public var priceTableVersion: String
    public var generatedAt: Date
    public var redacted: Bool
    public var totalMonthlyPlanUsd: Double
    public var totalMonthEquivUsd: Double
    public var totalEstimatedSavingsUsd: Double
    public var providers: [AuditProviderSummary]
}

public enum Exporter {
    public static func jsonData(from snapshot: UsageSnapshot, includeEmail: Bool = false) throws -> Data {
        var sanitized = snapshot
        if !includeEmail {
            sanitized.providers = sanitized.providers.map { p in
                var copy = p
                copy.subscriptionEmail = nil
                return copy
            }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(sanitized)
    }

    public static func csvString(from snapshot: UsageSnapshot) -> String {
        let header = [
            "provider", "plan_id", "plan_label", "plan_source", "coverage",
            "window", "input_tokens", "output_tokens", "cache_read_tokens",
            "cache_create_tokens", "reasoning_tokens", "equiv_usd",
            "monthly_price_usd", "roi_multiplier", "unpriced_tokens",
            "events", "price_table_version", "schema_version", "captured_at",
        ].joined(separator: ",")
        var rows = [header]
        let stamp = ISO8601DateFormatter().string(from: snapshot.capturedAt)
        for p in snapshot.providers {
            let priceStr = p.monthlyPriceUsd.map { String(format: "%.2f", $0) } ?? ""
            for w in p.windows {
                let roiStr: String
                if w.kind == .month, let price = p.monthlyPriceUsd, price > 0,
                   (p.coverage == .measured || p.coverage == .partial) {
                    roiStr = String(format: "%.2f", w.equivUsd / price)
                } else {
                    roiStr = ""
                }
                rows.append(
                    [
                        csv(p.provider.rawValue),
                        csv(p.planId),
                        csv(p.planLabel),
                        csv(p.planSource.rawValue),
                        csv(p.coverage.rawValue),
                        csv(w.kind.rawValue),
                        String(w.inputTokens),
                        String(w.outputTokens),
                        String(w.cacheReadTokens),
                        String(w.cacheCreateTokens),
                        String(w.reasoningTokens),
                        String(format: "%.4f", w.equivUsd),
                        csv(priceStr),
                        csv(roiStr),
                        String(w.unpricedTokens),
                        String(w.eventCount),
                        csv(snapshot.priceTableVersion),
                        csv(snapshot.schemaVersion),
                        csv(stamp),
                    ].joined(separator: ",")
                )
            }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    public static func auditReport(from snapshot: UsageSnapshot) -> AuditReport {
        var totalPlan = 0.0
        var totalEquiv = 0.0
        var totalSavings = 0.0
        let providers = snapshot.providers.map { p -> AuditProviderSummary in
            let month = p.window(.month)
            let week = p.window(.week)
            let rec = p.recommendation
            if let price = p.monthlyPriceUsd, p.coverage == .measured || p.coverage == .partial {
                totalPlan += price
                totalEquiv += month.equivUsd
            }
            if let rec {
                totalSavings += max(0, rec.monthlySavingsUsd)
            }
            let topModels = month.modelBreakdown.prefix(5).map {
                AuditModelSummary(
                    model: $0.model,
                    events: $0.events,
                    totalTokens: $0.totalTokens,
                    equivUsd: $0.equivUsd,
                    priced: $0.priced
                )
            }
            return AuditProviderSummary(
                provider: p.provider.rawValue,
                planId: p.planId,
                planLabel: p.planLabel,
                monthlyPriceUsd: p.monthlyPriceUsd,
                coverage: p.coverage.rawValue,
                monthEquivUsd: month.equivUsd,
                weekEquivUsd: week.equivUsd,
                monthTotalTokens: month.totalTokens,
                cacheHitRate: month.cacheHitRate,
                cacheCreate1hShare: month.cacheCreate1hShare,
                pricedCoverageRatio: month.pricedCoverageRatio,
                roiMultiplier: rec?.roiMultiplier,
                verdictAction: rec?.action ?? "unknown",
                recommendedPlanLabel: rec?.recommendedPlanLabel,
                estimatedMonthlySavingsUsd: max(0, rec?.monthlySavingsUsd ?? 0),
                verdictReason: rec?.reason ?? "",
                unpricedModels: month.unpricedModels,
                warnings: p.warnings,
                topModels: topModels
            )
        }
        return AuditReport(
            schemaVersion: "2.0",
            appVersion: snapshot.appVersion,
            priceTableVersion: snapshot.priceTableVersion,
            generatedAt: snapshot.capturedAt,
            redacted: true,
            totalMonthlyPlanUsd: totalPlan,
            totalMonthEquivUsd: totalEquiv,
            totalEstimatedSavingsUsd: totalSavings,
            providers: providers
        )
    }

    public static func auditJSONData(from snapshot: UsageSnapshot) throws -> Data {
        let report = auditReport(from: snapshot)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(report)
    }

    public static func auditCSVData(from snapshot: UsageSnapshot) -> Data {
        let report = auditReport(from: snapshot)
        let header = [
            "provider", "plan_id", "plan_label", "monthly_price_usd", "coverage",
            "month_equiv_usd", "week_equiv_usd", "month_total_tokens",
            "cache_hit_rate", "priced_coverage_ratio", "roi_multiplier",
            "verdict_action", "recommended_plan", "estimated_monthly_savings_usd",
            "price_table_version",
        ].joined(separator: ",")
        var rows = [header]
        for p in report.providers {
            let isUnmeasured = p.coverage == CoverageStatus.planOnly.rawValue || p.coverage == CoverageStatus.unmeasured.rawValue
            rows.append(
                [
                    csv(p.provider),
                    csv(p.planId),
                    csv(p.planLabel),
                    csv(p.monthlyPriceUsd.map { String(format: "%.2f", $0) } ?? ""),
                    csv(p.coverage),
                    isUnmeasured ? "" : String(format: "%.2f", p.monthEquivUsd),
                    isUnmeasured ? "" : String(format: "%.2f", p.weekEquivUsd),
                    isUnmeasured ? "" : String(p.monthTotalTokens),
                    isUnmeasured ? "" : String(format: "%.4f", p.cacheHitRate),
                    isUnmeasured ? "" : String(format: "%.4f", p.pricedCoverageRatio),
                    csv(p.roiMultiplier.map { String(format: "%.2f", $0) } ?? ""),
                    csv(p.verdictAction),
                    csv(p.recommendedPlanLabel ?? ""),
                    String(format: "%.2f", p.estimatedMonthlySavingsUsd),
                    csv(report.priceTableVersion),
                ].joined(separator: ",")
            )
        }
        return Data((rows.joined(separator: "\n") + "\n").utf8)
    }

    public static func auditMarkdown(from snapshot: UsageSnapshot) -> String {
        let report = auditReport(from: snapshot)
        let stamp = ISO8601DateFormatter().string(from: report.generatedAt)
        var lines: [String] = [
            "# PlanAnalysis Redacted ROI Audit",
            "",
            "- Generated: \(stamp)",
            "- App / Schema: v\(report.appVersion) (schema \(report.schemaVersion))",
            "- Pricing table: \(report.priceTableVersion)",
            "- Redaction: **Zero PII** (no prompts, emails, paths, or usernames)",
            "",
            "| Provider | Plan | Fee/mo | 30d Equiv | 7d Equiv | ROI | Cache Hit | Coverage | Verdict | Est. Savings/mo |",
            "|---|---|---:|---:|---:|---:|---:|---:|---|---:|",
        ]
        for p in report.providers {
            let fee = p.monthlyPriceUsd.map { SnapshotText.money($0) } ?? "—"
            let isUnmeasured = p.coverage == CoverageStatus.planOnly.rawValue || p.coverage == CoverageStatus.unmeasured.rawValue
            let eq30 = isUnmeasured ? "unmeasured" : SnapshotText.money(p.monthEquivUsd)
            let eq7 = isUnmeasured ? "unmeasured" : SnapshotText.money(p.weekEquivUsd)
            let roi = p.roiMultiplier.map { String(format: "%.2fx", $0) } ?? "—"
            let cache = isUnmeasured ? "—" : String(format: "%.0f%%", p.cacheHitRate * 100)
            let savings = p.estimatedMonthlySavingsUsd > 0 ? SnapshotText.money(p.estimatedMonthlySavingsUsd) : "—"
            let plan = p.planLabel.isEmpty ? "—" : p.planLabel
            lines.append("| \(p.provider) | \(plan) | \(fee) | \(eq30) | \(eq7) | \(roi) | \(cache) | \(p.coverage) | \(p.verdictAction) | \(savings) |")
        }
        lines.append("")
        if report.totalEstimatedSavingsUsd > 0 {
            lines.append("**Estimated monthly savings identified: \(SnapshotText.money(report.totalEstimatedSavingsUsd))/mo**")
            lines.append("")
        }
        for p in report.providers {
            if !p.verdictReason.isEmpty {
                lines.append("- **\(p.provider)**: \(p.verdictReason)")
            }
            if !p.topModels.isEmpty {
                let modelSummary = p.topModels.prefix(3).map { m in
                    m.priced ? "\(m.model) (\(SnapshotText.money(m.equivUsd)))" : "\(m.model) (unpriced)"
                }.joined(separator: ", ")
                lines.append("  - Top models: \(modelSummary)")
            }
            for w in p.warnings where w != "Cursor token spend is not measured locally (plan detected only)." {
                lines.append("  - Warning: \(w)")
            }
        }
        lines.append("")
        lines.append("_Generated locally with PlanAnalysis (https://plananalysis.ai — team@plananalysis.ai)._")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func ladderEntries(from snapshot: UsageSnapshot, displayName: String) -> [LadderEntry] {
        snapshot.providers.compactMap { p in
            guard p.canUpload else { return nil }
            let w = p.window(.month)
            return LadderEntry(
                planId: p.planId,
                provider: p.provider.rawValue,
                displayName: displayName,
                window: w.kind.rawValue,
                inputTokens: w.inputTokens,
                outputTokens: w.outputTokens,
                cacheReadTokens: w.cacheReadTokens,
                cacheCreateTokens: w.cacheCreateTokens,
                equivUsd: w.equivUsd,
                capturedAt: snapshot.capturedAt,
                priceTableVersion: snapshot.priceTableVersion,
                appVersion: snapshot.appVersion
            )
        }
    }

    /// RFC 4180 quoting with spreadsheet formula-injection neutralization.
    static func csv(_ raw: String) -> String {
        var s = raw
        if let first = s.first, ["=", "+", "-", "@", "\t", "\r"].contains(first) {
            s = "'" + s
        }
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return s
    }
}
