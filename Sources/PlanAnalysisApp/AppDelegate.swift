import AppKit
import PlanAnalysisCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let defaultLadderURL = "https://plananalysis-ladder.jcyangzh.workers.dev"
    private static let siteURLString = "https://plananalysis.ai"
    private static let teamMailtoString = "mailto:team@plananalysis.ai?subject=Team%20AI%20Coding%20Plan%20Audit"
    private static let handleDefaultsKey = "displayName"
    private static let ladderURLDefaultsKey = "ladderURL"

    private var status: StatusItemController?
    private var watcher: FileWatcher?
    private var coordinator: RefreshCoordinator?
    private var refreshTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let roots = ScanRoots.default()
        let store = CursorStore.applicationSupport()
        let deltas = DeltaStore.applicationSupport()
        let coordinator = RefreshCoordinator(store: store, deltas: deltas, roots: roots)
        self.coordinator = coordinator

        let status = StatusItemController()
        status.onRefresh = { [weak self] in self?.scheduleRefresh() }
        status.onCopySummary = { [weak self] in self?.copySummary() }
        status.onSaveAuditMD = { [weak self] in self?.saveAudit(format: "md") }
        status.onSaveAuditJSON = { [weak self] in self?.saveAudit(format: "json") }
        status.onSaveAuditCSV = { [weak self] in self?.saveAudit(format: "csv") }
        status.onExportJSON = { [weak self] in self?.export(ext: "json") }
        status.onExportCSV = { [weak self] in self?.export(ext: "csv") }
        status.onDoctor = { [weak self] in self?.showDoctor() }
        status.onUpload = { [weak self] in self?.uploadLadder() }
        status.onOpenSite = { [weak self] in self?.openExternal(Self.siteURLString) }
        status.onTeamInquiry = { [weak self] in self?.openExternal(Self.teamMailtoString) }
        status.onQuit = { NSApp.terminate(nil) }
        self.status = status

        let watcher = FileWatcher()
        watcher.onChange = { [weak self] in
            Task { @MainActor in self?.scheduleRefresh() }
        }
        watcher.watch(directories: roots.claude + roots.codex)
        self.watcher = watcher

        scheduleRefresh()
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self, let coordinator else { return }
            let snap = await coordinator.refresh()
            guard !Task.isCancelled else { return }
            self.status?.update(snap)
        }
    }

    private func latestSnapshot() async -> UsageSnapshot? {
        if let latest = await coordinator?.latest { return latest }
        return await coordinator?.refresh()
    }

    private func copySummary() {
        Task {
            guard let snap = await latestSnapshot() else { return }
            let markdown = Exporter.auditMarkdown(from: snap)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(markdown, forType: .string)
        }
    }

    private func saveAudit(format: String) {
        Task {
            guard let snap = await latestSnapshot() else { return }
            activate()
            let panel = NSSavePanel()
            switch format {
            case "json":
                panel.allowedContentTypes = [.json]
                panel.nameFieldStringValue = "plananalysis-team-audit.json"
            case "csv":
                panel.allowedContentTypes = [.commaSeparatedText]
                panel.nameFieldStringValue = "plananalysis-team-audit.csv"
            default:
                panel.allowedContentTypes = [.plainText]
                panel.nameFieldStringValue = "plananalysis-team-audit.md"
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                let data: Data
                switch format {
                case "json":
                    data = try Exporter.auditJSONData(from: snap)
                case "csv":
                    data = Exporter.auditCSVData(from: snap)
                default:
                    data = Data(Exporter.auditMarkdown(from: snap).utf8)
                }
                try data.write(to: url, options: .atomic)
            } catch {
                present("Could not save team audit report: \(error.localizedDescription)")
            }
        }
    }

    private func export(ext: String) {
        Task {
            guard let snap = await latestSnapshot() else { return }
            activate()
            let panel = NSSavePanel()
            panel.allowedContentTypes = ext == "json" ? [.json] : [.commaSeparatedText]
            panel.nameFieldStringValue = "plananalysis-usage.\(ext)"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                let data: Data
                if ext == "json" {
                    data = try Exporter.jsonData(from: snap)
                } else {
                    data = Data(Exporter.csvString(from: snap).utf8)
                }
                try data.write(to: url, options: .atomic)
            } catch {
                present("Could not export file: \(error.localizedDescription)")
            }
        }
    }

    private func showDoctor() {
        Task {
            guard let snap = await latestSnapshot() else { return }
            let roots = ScanRoots.default()
            let report = doctorReport(snapshot: snap, roots: roots)
            activate()
            let alert = NSAlert()
            alert.messageText = "Plan Analysis Doctor & Coverage"
            alert.informativeText = report
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Copy Diagnostics")
            let response = alert.runModal()
            if response == .alertSecondButtonReturn {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(report, forType: .string)
            }
        }
    }

    private func uploadLadder() {
        Task {
            guard let snap = await latestSnapshot() else { return }
            let previewEntries = Exporter.ladderEntries(from: snap, displayName: "handle")
            guard !previewEntries.isEmpty else {
                present("No scanned subscription with measured spend (> $0) is available to upload. Plan-only providers (such as Cursor) stay local.")
                return
            }

            let lines = previewEntries.map { entry in
                let totalTok = entry.inputTokens + entry.outputTokens + entry.cacheReadTokens + entry.cacheCreateTokens
                return "• \(entry.planId): \(SnapshotText.money(entry.equivUsd)) / 30d (\(SnapshotText.tokens(totalTok)) tok)"
            }.joined(separator: "\n")

            let savedHandle = UserDefaults.standard.string(forKey: Self.handleDefaultsKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let handleField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            handleField.placeholderString = "e.g. dev-handle (no real name required)"
            handleField.stringValue = savedHandle
            handleField.setAccessibilityLabel("Public upload handle")

            activate()
            let alert = NSAlert()
            alert.messageText = "Upload anonymized sample to plananalysis.ai?"
            alert.informativeText = """
            Only your chosen handle, scanned plan ID, 30d aggregate token counts (including cache creation), Equiv. $, and pricing version (v\(Pricing.version)) are sent. No emails, prompts, code, or local paths leave your Mac.

            \(lines)

            Enter a public handle:
            """
            alert.accessoryView = handleField
            alert.addButton(withTitle: "Upload")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = handleField
            guard alert.runModal() == .alertFirstButtonReturn else { return }

            let handle = handleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidHandle(handle) else {
                present("Please enter a valid handle (1–64 characters, no control characters).")
                return
            }

            let baseString = UserDefaults.standard.string(forKey: Self.ladderURLDefaultsKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let candidate = (baseString?.isEmpty == false) ? baseString! : Self.defaultLadderURL
            guard let baseURL = Self.validatedLadderURL(candidate) else {
                present("Invalid ladder endpoint URL: \(candidate). Must use https:// (or localhost/127.0.0.1).")
                return
            }

            UserDefaults.standard.set(handle, forKey: Self.handleDefaultsKey)
            let entries = Exporter.ladderEntries(from: snap, displayName: handle)

            do {
                let result = try await LadderClient(baseURL: baseURL).upload(entries)
                if let first = result.detailURLs.first, Self.isSafeOpenURL(first) {
                    NSWorkspace.shared.open(first)
                } else {
                    present("Uploaded \(result.accepted) anonymized sample(s).")
                }
            } catch {
                present("Upload failed: \(error.localizedDescription)")
            }
        }
    }

    private func openExternal(_ urlString: String) {
        guard let url = URL(string: urlString), Self.isSafeOpenURL(url) else {
            present("Could not open link: \(urlString)")
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func doctorReport(snapshot: UsageSnapshot, roots: ScanRoots) -> String {
        let fm = FileManager.default
        var lines: [String] = [
            "App Version: \(PlanAnalysisVersion.current)",
            "Pricing Version: \(Pricing.version)",
            "Scan Time: \(snapshot.scanMs) ms",
            "",
            "Detected Roots:",
        ]
        for path in roots.claude {
            lines.append("  claude: \(path.path) (\(fm.fileExists(atPath: path.path) ? "found" : "missing"))")
        }
        for path in roots.codex {
            lines.append("  codex:  \(path.path) (\(fm.fileExists(atPath: path.path) ? "found" : "missing"))")
        }
        lines.append("")
        lines.append("Providers:")
        for p in snapshot.providers {
            let month = p.window(.month)
            lines.append("  \(p.provider.rawValue) [\(p.coverage.rawValue)] plan=\(p.planId.isEmpty ? "none" : p.planId) files=\(p.filesScanned) parseErrors=\(p.parseErrorCount)")
            if !month.unpricedModels.isEmpty {
                lines.append("    unpriced: \(month.unpricedModels.joined(separator: ", "))")
            }
            for w in p.warnings {
                lines.append("    warning: \(w)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func activate() {
        NSApp.activate(ignoringOtherApps: true)
    }

    private func present(_ message: String) {
        activate()
        let alert = NSAlert()
        alert.messageText = "Plan Analysis"
        alert.informativeText = message
        alert.runModal()
    }

    private static func isValidHandle(_ handle: String) -> Bool {
        guard !handle.isEmpty, handle.count <= 64 else { return false }
        return !handle.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    private static func validatedLadderURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            return nil
        }
        if scheme == "https" { return url }
        if scheme == "http" && (host == "localhost" || host == "127.0.0.1" || host == "::1") {
            return url
        }
        return nil
    }

    private static func isSafeOpenURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "https" || scheme == "mailto" { return true }
        if scheme == "http", let host = url.host?.lowercased() {
            return host == "localhost" || host == "127.0.0.1" || host == "::1"
        }
        return false
    }
}
