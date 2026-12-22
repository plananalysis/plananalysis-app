import AppKit
import PlanAnalysisCore

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item: NSStatusItem
    private let meter: MeterView
    private let menu: NSMenu
    private var isMenuOpen = false
    private var pendingSnapshot: UsageSnapshot?
    private var currentSnapshot: UsageSnapshot?

    var onRefresh: (() -> Void)?
    var onCopySummary: (() -> Void)?
    var onSaveAuditMD: (() -> Void)?
    var onSaveAuditJSON: (() -> Void)?
    var onSaveAuditCSV: (() -> Void)?
    var onExportJSON: (() -> Void)?
    var onExportCSV: (() -> Void)?
    var onDoctor: (() -> Void)?
    var onUpload: (() -> Void)?
    var onOpenSite: (() -> Void)?
    var onTeamInquiry: (() -> Void)?
    var onQuit: (() -> Void)?

    override init() {
        item = NSStatusBar.system.statusItem(withLength: 44)
        meter = MeterView(frame: NSRect(x: 2, y: 2, width: 40, height: 18))
        menu = NSMenu()
        super.init()

        menu.autoenablesItems = false
        menu.delegate = self

        if let button = item.button {
            button.imagePosition = .noImage
            button.title = ""
            button.setAccessibilityLabel("Plan Analysis")
            button.setAccessibilityValue("Scanning subscriptions")
            meter.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(meter)
            NSLayoutConstraint.activate([
                meter.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                meter.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                meter.widthAnchor.constraint(equalToConstant: 40),
                meter.heightAnchor.constraint(equalToConstant: 18),
            ])
        }

        item.menu = menu
        rebuildMenu(snapshot: nil)
    }

    func update(_ snapshot: UsageSnapshot) {
        currentSnapshot = snapshot
        meter.bars = snapshot.providers.prefix(3).map { provider in
            let month = provider.window(.month)
            let name = displayName(for: provider)
            let isMeasured = provider.coverage == .measured || provider.coverage == .partial
            guard isMeasured else {
                return MeterView.Bar(ratio: 0, measured: false, label: name)
            }
            let ratio: Double
            if let price = provider.monthlyPriceUsd, price > 0 {
                // Break-even (1.0x ROI) fills 50%; >= 2.0x ROI fills 100%.
                ratio = min(1, max(0.04, month.equivUsd / (price * 2.0)))
            } else {
                let value = max(0, month.equivUsd)
                ratio = value > 0 ? min(1, log10(1 + value) / 3.0) : 0
            }
            return MeterView.Bar(ratio: ratio, measured: true, label: name)
        }

        item.button?.setAccessibilityValue(buttonSummary(for: snapshot))

        if isMenuOpen {
            pendingSnapshot = snapshot
        } else {
            rebuildMenu(snapshot: snapshot)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        if let pending = pendingSnapshot {
            pendingSnapshot = nil
            rebuildMenu(snapshot: pending)
        }
    }

    private func rebuildMenu(snapshot: UsageSnapshot?) {
        menu.removeAllItems()

        let header = infoItem("Plan Analysis  v\(PlanAnalysisVersion.current)  ·  AI Coding ROI")
        menu.addItem(header)

        if let snapshot {
            if let summary = portfolioSummary(from: snapshot) {
                menu.addItem(infoItem(summary))
            }
            menu.addItem(.separator())

            if snapshot.providers.isEmpty {
                menu.addItem(infoItem("No coding-plan subscriptions detected."))
            }

            for p in snapshot.providers {
                let month = p.window(.month)
                let week = p.window(.week)
                let five = p.window(.hours5)
                let label = displayName(for: p)
                let badge = coverageBadge(p.coverage)
                let isMeasured = p.coverage == .measured || p.coverage == .partial

                if isMeasured {
                    let pricePart = p.monthlyPriceUsd.map { " vs \(SnapshotText.money($0))/mo" } ?? ""
                    menu.addItem(infoItem("\(label)  \(SnapshotText.money(month.equivUsd)) / 30d\(pricePart)  · \(badge)"))
                } else {
                    menu.addItem(infoItem("\(label)  —  spend not tracked  · \(badge)"))
                }

                if let rec = p.recommendation {
                    menu.addItem(infoItem("  \(verdictLine(rec))"))
                }

                if isMeasured || month.totalTokens > 0 {
                    var metrics = "  7d \(SnapshotText.money(week.equivUsd)) · 30d \(SnapshotText.tokens(month.totalTokens)) tok · Cache \(percent(month.cacheHitRate)) · 5h \(SnapshotText.tokens(five.totalTokens))"
                    if month.cacheCreate1hTokens > 0 {
                        metrics += " · 1h cache \(percent(month.cacheCreate1hShare))"
                    }
                    menu.addItem(infoItem(metrics))
                }

                for model in month.modelBreakdown.prefix(3) {
                    let modelTokens = model.inputTokens + model.outputTokens + model.cacheReadTokens + model.cacheCreateTokens
                    let costLabel = model.priced ? SnapshotText.money(model.equivUsd) : "unpriced"
                    menu.addItem(infoItem("    • \(model.model): \(costLabel) (\(SnapshotText.tokens(modelTokens)) tok)"))
                }

                if !month.unpricedModels.isEmpty {
                    let sample = month.unpricedModels.prefix(3).joined(separator: ", ")
                    let suffix = month.unpricedModels.count > 3 ? "…" : ""
                    menu.addItem(infoItem("  ⚠ \(month.unpricedModels.count) unpriced model(s): \(sample)\(suffix)"))
                }

                if p.parseErrorCount > 0 {
                    menu.addItem(infoItem("  ⚠ \(p.parseErrorCount) malformed log line(s) skipped"))
                }

                for warning in p.warnings.prefix(2) {
                    menu.addItem(infoItem("  ⚠ \(warning)"))
                }
            }

            menu.addItem(.separator())
            menu.addItem(infoItem("Pricing v\(Pricing.version) · Scan \(snapshot.scanMs) ms · \(relativeTimestamp(snapshot.capturedAt))"))
        } else {
            menu.addItem(infoItem("Scanning local subscriptions & logs…"))
        }

        menu.addItem(.separator())
        menu.addItem(actionItem("Refresh Now", #selector(refresh), key: "r"))

        menu.addItem(.separator())
        menu.addItem(actionItem("Copy ROI Summary", #selector(copySummary), key: "c"))

        let auditItem = NSMenuItem(title: "Save Team Audit Report…", action: nil, keyEquivalent: "")
        let auditMenu = NSMenu()
        auditMenu.autoenablesItems = false
        auditMenu.addItem(actionItem("Markdown (.md) — Zero-PII…", #selector(saveAuditMD)))
        auditMenu.addItem(actionItem("JSON (.json) — Zero-PII…", #selector(saveAuditJSON)))
        auditMenu.addItem(actionItem("CSV (.csv) — Zero-PII…", #selector(saveAuditCSV)))
        auditItem.submenu = auditMenu
        menu.addItem(auditItem)

        menu.addItem(actionItem("Export Usage JSON…", #selector(exportJSON)))
        menu.addItem(actionItem("Export Usage CSV…", #selector(exportCSV)))

        menu.addItem(.separator())
        menu.addItem(actionItem("Doctor & Coverage…", #selector(doctor)))

        let hasUploadable = snapshot?.providers.contains(where: \.canUpload) ?? false
        if hasUploadable {
            menu.addItem(actionItem("Upload Anonymized Sample…", #selector(upload)))
        } else {
            let disabled = infoItem("Upload Anonymized Sample (no measured plan)")
            disabled.toolTip = "Only scanned subscriptions with measured spend (> $0) can be uploaded."
            menu.addItem(disabled)
        }

        menu.addItem(.separator())
        menu.addItem(actionItem("Open plananalysis.ai", #selector(openSite)))
        menu.addItem(actionItem("Team Audit Inquiry (team@plananalysis.ai)", #selector(teamInquiry)))

        menu.addItem(.separator())
        menu.addItem(actionItem("Quit Plan Analysis", #selector(quit), key: "q"))
    }

    private func infoItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.setAccessibilityLabel(title)
        return item
    }

    private func actionItem(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        item.target = self
        item.setAccessibilityLabel(title)
        return item
    }

    @objc private func refresh() { onRefresh?() }
    @objc private func copySummary() { onCopySummary?() }
    @objc private func saveAuditMD() { onSaveAuditMD?() }
    @objc private func saveAuditJSON() { onSaveAuditJSON?() }
    @objc private func saveAuditCSV() { onSaveAuditCSV?() }
    @objc private func exportJSON() { onExportJSON?() }
    @objc private func exportCSV() { onExportCSV?() }
    @objc private func doctor() { onDoctor?() }
    @objc private func upload() { onUpload?() }
    @objc private func openSite() { onOpenSite?() }
    @objc private func teamInquiry() { onTeamInquiry?() }
    @objc private func quit() { onQuit?() }

    private func displayName(for p: ProviderSnapshot) -> String {
        if !p.planLabel.isEmpty { return p.planLabel }
        if !p.planId.isEmpty { return p.planId }
        return p.provider.rawValue.capitalized
    }

    private func coverageBadge(_ coverage: CoverageStatus) -> String {
        switch coverage {
        case .measured: return "measured"
        case .partial: return "partial"
        case .planOnly: return "plan-only · unmeasured"
        case .unmeasured: return "unmeasured"
        }
    }

    private func verdictLine(_ rec: PlanRecommendation) -> String {
        let actionLabel: String
        switch rec.action {
        case "keep": actionLabel = "KEEP"
        case "downgrade": actionLabel = "DOWNGRADE"
        case "upgrade": actionLabel = "UPGRADE"
        case "api_payg": actionLabel = "API PAYG"
        default: actionLabel = "UNKNOWN"
        }
        var parts = [actionLabel]
        if let roi = rec.roiMultiplier, roi.isFinite, roi > 0 {
            parts.append(String(format: "%.1fx ROI", roi))
        }
        let savings = rec.monthlySavingsUsd
        if savings.isFinite, savings >= 0.50 {
            parts.append("Save \(SnapshotText.money(savings))/mo")
        }
        if !rec.reason.isEmpty {
            parts.append(rec.reason)
        }
        return parts.joined(separator: " · ")
    }

    private func portfolioSummary(from snapshot: UsageSnapshot) -> String? {
        let measured = snapshot.providers.filter { $0.coverage == .measured || $0.coverage == .partial }
        guard !measured.isEmpty else { return nil }
        let totalEquiv = measured.reduce(0.0) { $0 + $1.window(.month).equivUsd }
        let priced = measured.compactMap(\.monthlyPriceUsd).filter { $0 > 0 }
        let savings = measured.map { $0.recommendation?.monthlySavingsUsd ?? 0 }.filter { $0.isFinite && $0 > 0 }.reduce(0.0, +)
        var summary = "30d Equiv \(SnapshotText.money(totalEquiv))"
        if !priced.isEmpty {
            let totalFees = priced.reduce(0.0, +)
            let roi = totalEquiv / totalFees
            summary += " vs \(SnapshotText.money(totalFees))/mo (\(String(format: "%.1fx ROI", roi)))"
        }
        if savings >= 0.50 {
            summary += " · Save up to \(SnapshotText.money(savings))/mo"
        }
        return summary
    }

    private func buttonSummary(for snapshot: UsageSnapshot) -> String {
        if let portfolio = portfolioSummary(from: snapshot) {
            return portfolio
        }
        let names = snapshot.providers.map { "\(displayName(for: $0)) (\(coverageBadge($0.coverage)))" }
        return names.isEmpty ? "No subscriptions detected" : names.joined(separator: ", ")
    }

    private func percent(_ ratio: Double) -> String {
        guard ratio.isFinite else { return "0%" }
        return String(format: "%.0f%%", min(1, max(0, ratio)) * 100)
    }

    private func relativeTimestamp(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 5 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }
}
