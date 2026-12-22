import Foundation

public enum SnapshotText {
    public static func table(from snapshot: UsageSnapshot) -> String {
        var rows: [[String]] = [["PROVIDER", "PLAN", "FEE/MO", "30D EQUIV", "7D TOK", "ROI", "CACHE HIT", "COVERAGE", "VERDICT"]]
        var footnotes: [String] = []
        for p in snapshot.providers {
            let month = p.window(.month)
            let week = p.window(.week)
            let plan = p.planLabel.isEmpty ? (p.planId.isEmpty ? "—" : p.planId) : p.planLabel
            let fee = p.monthlyPriceUsd.map { money($0) } ?? "—"
            let isUnmeasured = p.coverage == .planOnly || p.coverage == .unmeasured
            let equiv = isUnmeasured ? "unmeasured" : money(month.equivUsd)
            let weekTok = isUnmeasured ? "—" : tokens(week.totalTokens)
            let roi = p.recommendation?.roiMultiplier.map { String(format: "%.2fx", $0) } ?? "—"
            let cache = isUnmeasured ? "—" : String(format: "%.0f%%", month.cacheHitRate * 100)
            let verdict: String
            if let rec = p.recommendation {
                if rec.monthlySavingsUsd > 0 {
                    verdict = "\(rec.action) (-\(money(rec.monthlySavingsUsd))/mo)"
                } else {
                    verdict = rec.action
                }
            } else {
                verdict = "—"
            }
            rows.append([
                p.provider.rawValue,
                plan,
                fee,
                equiv,
                weekTok,
                roi,
                cache,
                p.coverage.rawValue,
                verdict,
            ])

            if !month.modelBreakdown.isEmpty {
                let top = month.modelBreakdown.prefix(3).map { m in
                    m.priced ? "\(m.model) \(money(m.equivUsd))" : "\(m.model) (unpriced)"
                }.joined(separator: ", ")
                footnotes.append("  \(p.provider.rawValue) models: \(top)")
            }
            for w in p.warnings {
                footnotes.append("  ⚠ \(p.provider.rawValue): \(w)")
            }
        }
        var out = align(rows)
        if !footnotes.isEmpty {
            out += footnotes.joined(separator: "\n") + "\n"
        }
        out += "pricing \(snapshot.priceTableVersion) · scan \(snapshot.scanMs) ms\n"
        return out
    }

    public static func money(_ usd: Double) -> String {
        let safe = usd.isFinite ? max(0, usd) : 0
        return String(format: "$%.2f", safe)
    }

    public static func tokens(_ n: Int) -> String {
        let safe = max(0, n)
        if safe >= 1_000_000_000 { return String(format: "%.1fB", Double(safe) / 1_000_000_000) }
        if safe >= 1_000_000 { return String(format: "%.1fM", Double(safe) / 1_000_000) }
        if safe >= 1_000 { return String(format: "%.1fk", Double(safe) / 1_000) }
        return "\(safe)"
    }

    private static func align(_ rows: [[String]]) -> String {
        guard let first = rows.first else { return "" }
        var widths = Array(repeating: 0, count: first.count)
        for row in rows {
            for (i, cell) in row.enumerated() {
                widths[i] = max(widths[i], cell.count)
            }
        }
        return rows.map { row in
            row.enumerated().map { i, cell in
                cell.padding(toLength: widths[i], withPad: " ", startingAt: 0)
            }.joined(separator: "  ")
        }.joined(separator: "\n") + "\n"
    }
}
