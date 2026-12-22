import Darwin
import Foundation
import PlanAnalysisCore

@main
enum PlanAnalysisCLI {
    private static let defaultLadderURL = "https://plananalysis-ladder.jcyangzh.workers.dev"

    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        do {
            try await run(Array(CommandLine.arguments.dropFirst()))
        } catch let error as CLIError {
            writeStderr("\(error.message)\n")
            exit(error.code)
        } catch {
            writeStderr("\(error.localizedDescription)\n")
            exit(1)
        }
    }

    static func run(_ args: [String]) async throws {
        let cmd = try Command.parse(args)
        switch cmd {
        case .help:
            writeStdout(Data(Command.helpText.utf8))
        case .version:
            writeStdout(Data("plananalysis \(PlanAnalysisVersion.current) (pricing \(Pricing.version))\n".utf8))
        case .usage(let json, let window, let provider):
            let raw = await scan()
            let snap = filterSnapshot(raw, provider: provider)
            if json {
                let data = try Exporter.jsonData(from: snap)
                writeStdout(data)
                if data.last != 0x0A { writeStdout(Data([0x0A])) }
            } else if window == .month {
                writeStdout(Data(SnapshotText.table(from: snap).utf8))
            } else {
                writeStdout(Data(windowTable(from: snap, window: window).utf8))
            }
        case .doctor(let json):
            let snap = await scan()
            let report = buildDoctorReport(snapshot: snap, roots: ScanRoots.default())
            if json {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .iso8601
                let data = try enc.encode(report)
                writeStdout(data)
                if data.last != 0x0A { writeStdout(Data([0x0A])) }
            } else {
                writeStdout(Data(formatDoctorText(report).utf8))
            }
        case .exportUsage(let format, let out, let includeEmail):
            let snap = await scan()
            let data: Data
            switch format {
            case .json:
                data = try Exporter.jsonData(from: snap, includeEmail: includeEmail)
            case .csv:
                data = Data(Exporter.csvString(from: snap).utf8)
            }
            try writeOutput(data, to: out, ensureTrailingNewline: true)
        case .exportAudit(let format, let out):
            let snap = await scan()
            let data: Data
            switch format {
            case .md:
                data = Data(Exporter.auditMarkdown(from: snap).utf8)
            case .json:
                data = try Exporter.auditJSONData(from: snap)
            case .csv:
                data = Exporter.auditCSVData(from: snap)
            }
            try writeOutput(data, to: out, ensureTrailingNewline: true)
        case .upload(let explicitName, let dryRun, let yes):
            let snap = await scan()
            let previewName = explicitName ?? "<handle-required>"
            let previewEntries = Exporter.ladderEntries(from: snap, displayName: previewName)
            if previewEntries.isEmpty {
                throw CLIError("no scanned subscription with measured spend (> $0) to upload (plan-only providers stay local)", code: 2)
            }

            if dryRun {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .iso8601
                let payload = try enc.encode(DryRunPreview(
                    dryRun: true,
                    appVersion: PlanAnalysisVersion.current,
                    priceTableVersion: Pricing.version,
                    entries: previewEntries
                ))
                writeStdout(payload)
                if payload.last != 0x0A { writeStdout(Data([0x0A])) }
                if explicitName == nil {
                    writeStderr("note: pass --name HANDLE (or PLANANALYSIS_NAME) when uploading without --dry-run\n")
                }
                return
            }

            guard let name = explicitName else {
                throw CLIError("upload requires an explicit handle via --name HANDLE or PLANANALYSIS_NAME (never defaults to your real name)", code: 1)
            }

            writeStdout(Data(SnapshotText.table(from: snap).utf8))
            if !yes {
                throw CLIError("refusing to upload without --yes (use --dry-run to preview payload)", code: 3)
            }

            let rawBase = ProcessInfo.processInfo.environment["PLANANALYSIS_LADDER_URL"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let baseString = (rawBase?.isEmpty == false) ? rawBase! : defaultLadderURL
            guard let baseURL = validatedLadderURL(baseString) else {
                throw CLIError("invalid PLANANALYSIS_LADDER_URL: \(baseString) (must be https:// or localhost/127.0.0.1)", code: 1)
            }

            let entries = Exporter.ladderEntries(from: snap, displayName: name)
            let result = try await LadderClient(baseURL: baseURL).upload(entries)
            writeStdout(Data("uploaded \(result.accepted) sample(s)\n".utf8))
            for url in result.detailURLs {
                writeStdout(Data("\(url.absoluteString)\n".utf8))
            }
        }
    }

    private static func scan() async -> UsageSnapshot {
        writeStderr("scanning subscriptions…\n")
        let subscriptions = await SubscriptionScanner.scan()
        return await Task.detached(priority: .userInitiated) {
            let store = CursorStore.applicationSupport()
            let deltas = DeltaStore.applicationSupport()
            return await RefreshCoordinator(store: store, deltas: deltas, onProgress: { progress in
                writeStderr("scanning \(progress.phase)…\n")
            }).refresh(preloaded: subscriptions)
        }.value
    }

    private static func filterSnapshot(_ snapshot: UsageSnapshot, provider: ProviderID?) -> UsageSnapshot {
        guard let provider else { return snapshot }
        let filtered = snapshot.providers.filter { $0.provider == provider }
        return UsageSnapshot(capturedAt: snapshot.capturedAt, providers: filtered, scanMs: snapshot.scanMs)
    }

    private static func windowTable(from snapshot: UsageSnapshot, window: WindowKind) -> String {
        var rows: [[String]] = [["PROVIDER", "PLAN", "COVERAGE", "\(window.rawValue.uppercased()) EQUIV", "\(window.rawValue.uppercased()) TOK", "CACHE HIT", "VERDICT"]]
        for p in snapshot.providers {
            let w = p.window(window)
            let plan = p.planLabel.isEmpty ? (p.planId.isEmpty ? "—" : p.planId) : p.planLabel
            let isMeasured = p.coverage == .measured || p.coverage == .partial
            let equiv = isMeasured ? SnapshotText.money(w.equivUsd) : "unmeasured"
            let tok = isMeasured ? SnapshotText.tokens(w.totalTokens) : "—"
            let cache = isMeasured ? String(format: "%.0f%%", min(1, max(0, w.cacheHitRate)) * 100) : "—"
            let verdict = p.recommendation?.action ?? "unknown"
            rows.append([p.provider.rawValue, plan, p.coverage.rawValue, equiv, tok, cache, verdict])
        }
        return align(rows) + "pricing v\(Pricing.version) · scan \(snapshot.scanMs) ms\n"
    }

    private static func buildDoctorReport(snapshot: UsageSnapshot, roots: ScanRoots) -> DoctorReport {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let rootChecks = roots.claude.map { RootStatus(provider: "claude", path: $0.path, exists: fm.fileExists(atPath: $0.path)) }
            + roots.codex.map { RootStatus(provider: "codex", path: $0.path, exists: fm.fileExists(atPath: $0.path)) }

        let providers = snapshot.providers.map { p in
            let month = p.window(.month)
            return ProviderDoctorStatus(
                provider: p.provider.rawValue,
                planId: p.planId,
                planSource: p.planSource.rawValue,
                coverage: p.coverage.rawValue,
                filesScanned: p.filesScanned,
                bytesRead: p.bytesRead,
                parseErrorCount: p.parseErrorCount,
                pricedCoverageRatio: month.pricedCoverageRatio,
                unpricedModels: month.unpricedModels,
                warnings: p.warnings,
                canUpload: p.canUpload
            )
        }

        return DoctorReport(
            appVersion: PlanAnalysisVersion.current,
            priceTableVersion: Pricing.version,
            capturedAt: snapshot.capturedAt,
            scanMs: snapshot.scanMs,
            envOverrides: EnvOverrides(
                planAnalysisHome: env["PLANANALYSIS_HOME"],
                planAnalysisDataDir: env["PLANANALYSIS_DATA_DIR"],
                claudeConfigDir: env["CLAUDE_CONFIG_DIR"],
                codexHome: env["CODEX_HOME"]
            ),
            roots: rootChecks,
            providers: providers
        )
    }

    private static func formatDoctorText(_ report: DoctorReport) -> String {
        var lines: [String] = [
            "Plan Analysis Doctor  v\(report.appVersion) (pricing \(report.priceTableVersion))",
            "Scan: \(report.scanMs) ms",
            "",
            "Roots:",
        ]
        for r in report.roots {
            lines.append("  \(r.provider.padding(toLength: 6, withPad: " ", startingAt: 0))  \(r.exists ? "ok     " : "missing")  \(r.path)")
        }
        let overrides = [
            ("PLANANALYSIS_HOME", report.envOverrides.planAnalysisHome),
            ("PLANANALYSIS_DATA_DIR", report.envOverrides.planAnalysisDataDir),
            ("CLAUDE_CONFIG_DIR", report.envOverrides.claudeConfigDir),
            ("CODEX_HOME", report.envOverrides.codexHome),
        ].compactMap { k, v in v.map { "  \(k)=\($0)" } }
        if !overrides.isEmpty {
            lines.append("")
            lines.append("Overrides:")
            lines.append(contentsOf: overrides)
        }
        lines.append("")
        lines.append("Providers:")
        for p in report.providers {
            let pricedPct = String(format: "%.0f%%", min(1, max(0, p.pricedCoverageRatio)) * 100)
            lines.append("  \(p.provider)  coverage=\(p.coverage)  plan=\(p.planId.isEmpty ? "none" : p.planId)  files=\(p.filesScanned)  priced=\(pricedPct)  parseErrors=\(p.parseErrorCount)  uploadable=\(p.canUpload)")
            if !p.unpricedModels.isEmpty {
                lines.append("    unpriced models: \(p.unpricedModels.joined(separator: ", "))")
            }
            for w in p.warnings {
                lines.append("    warning: \(w)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func writeOutput(_ data: Data, to out: URL?, ensureTrailingNewline: Bool) throws {
        if let out {
            let parent = out.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parent.path) {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            try data.write(to: out, options: .atomic)
        } else {
            writeStdout(data)
            if ensureTrailingNewline, !data.isEmpty, data.last != 0x0A {
                writeStdout(Data([0x0A]))
            }
        }
    }

    private static func writeStdout(_ data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(STDOUT_FILENO, base.advanced(by: offset), remaining)
                if n > 0 {
                    offset += n
                    remaining -= n
                } else if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EPIPE { exit(0) }
                    exit(1)
                } else {
                    break
                }
            }
        }
    }

    private static func writeStderr(_ message: String) {
        let data = Data(message.utf8)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(STDERR_FILENO, base.advanced(by: offset), remaining)
                if n > 0 {
                    offset += n
                    remaining -= n
                } else if n < 0, errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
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

struct CLIError: Error {
    var message: String
    var code: Int32
    init(_ message: String, code: Int32 = 1) {
        self.message = message
        self.code = code
    }
}

enum ExportFormat {
    case json
    case csv
}

enum AuditFormat {
    case md
    case json
    case csv
}

enum Command {
    case help
    case version
    case usage(json: Bool, window: WindowKind, provider: ProviderID?)
    case doctor(json: Bool)
    case exportUsage(ExportFormat, URL?, includeEmail: Bool)
    case exportAudit(AuditFormat, URL?)
    case upload(name: String?, dryRun: Bool, yes: Bool)

    static let helpText = """
    plananalysis — local-first AI coding plan ROI & spend audit (v\(PlanAnalysisVersion.current))

    Usage:
      plananalysis [usage] [--json] [--window 5h|7d|30d] [--provider claude|codex|cursor]
      plananalysis doctor [--json]
      plananalysis export json|csv [-o PATH] [--include-email]
      plananalysis export audit [-f|--format md|json|csv] [-o PATH]
      plananalysis upload [--name HANDLE] [--dry-run] [--yes]
      plananalysis version | --version | -V
      plananalysis help | --help | -h

    Aliases:
      plananalysis export audit-md|audit-json|audit-csv [-o PATH]

    Env:
      PLANANALYSIS_HOME       override home root for local scan (useful for fixtures/tests)
      PLANANALYSIS_DATA_DIR   override delta/cursor state directory
      CLAUDE_CONFIG_DIR       override Claude config/transcript directory
      CODEX_HOME              override Codex config/log directory
      PLANANALYSIS_NAME       explicit upload handle (never defaults to real name)
      PLANANALYSIS_LADDER_URL upload endpoint (https://, or localhost/127.0.0.1)

    """

    static func parse(_ args: [String]) throws -> Command {
        if args.isEmpty { return .usage(json: false, window: .month, provider: nil) }
        switch args[0] {
        case "help", "-h", "--help":
            guard args.count == 1 else { throw CLIError("unexpected flag \(args[1])") }
            return .help
        case "version", "-V", "--version":
            guard args.count == 1 else { throw CLIError("unexpected flag \(args[1])") }
            return .version
        case "usage":
            return try parseUsage(Array(args.dropFirst()))
        case "doctor":
            return try parseDoctor(Array(args.dropFirst()))
        case "export":
            return try parseExport(Array(args.dropFirst()))
        case "upload":
            return try parseUpload(Array(args.dropFirst()))
        default:
            if args[0].hasPrefix("-") {
                return try parseUsage(args)
            }
            throw CLIError("unknown command \(args[0]) (run 'plananalysis --help')")
        }
    }

    private static func parseUsage(_ args: [String]) throws -> Command {
        var json = false
        var window: WindowKind = .month
        var provider: ProviderID?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--json":
                json = true
                i += 1
            case "--window", "-w":
                guard i + 1 < args.count else { throw CLIError("\(args[i]) needs 5h, 7d, or 30d") }
                guard let parsed = WindowKind(rawValue: args[i + 1]) else {
                    throw CLIError("invalid window '\(args[i + 1])' (expected 5h, 7d, or 30d)")
                }
                window = parsed
                i += 2
            case "--provider", "-p":
                guard i + 1 < args.count else { throw CLIError("\(args[i]) needs claude, codex, or cursor") }
                guard let parsed = ProviderID(rawValue: args[i + 1].lowercased()) else {
                    throw CLIError("invalid provider '\(args[i + 1])' (expected claude, codex, or cursor)")
                }
                provider = parsed
                i += 2
            default:
                throw CLIError("unknown usage flag \(args[i])")
            }
        }
        return .usage(json: json, window: window, provider: provider)
    }

    private static func parseDoctor(_ args: [String]) throws -> Command {
        var json = false
        for arg in args {
            switch arg {
            case "--json": json = true
            default: throw CLIError("unknown doctor flag \(arg)")
            }
        }
        return .doctor(json: json)
    }

    private static func parseExport(_ args: [String]) throws -> Command {
        guard let sub = args.first else {
            throw CLIError("export needs json, csv, or audit")
        }
        if sub == "audit" || sub == "audit-md" || sub == "audit-json" || sub == "audit-csv" {
            var format: AuditFormat = switch sub {
            case "audit-json": .json
            case "audit-csv": .csv
            default: .md
            }
            var out: URL?
            var i = 1
            while i < args.count {
                switch args[i] {
                case "-o", "--out":
                    guard i + 1 < args.count else { throw CLIError("\(args[i]) needs a path") }
                    out = URL(fileURLWithPath: args[i + 1])
                    i += 2
                case "-f", "--format":
                    guard i + 1 < args.count else { throw CLIError("\(args[i]) needs md, json, or csv") }
                    switch args[i + 1].lowercased() {
                    case "md", "markdown": format = .md
                    case "json": format = .json
                    case "csv": format = .csv
                    default: throw CLIError("audit format must be md, json, or csv")
                    }
                    i += 2
                default:
                    throw CLIError("unknown export audit flag \(args[i])")
                }
            }
            return .exportAudit(format, out)
        }

        let format: ExportFormat
        switch sub {
        case "json": format = .json
        case "csv": format = .csv
        default: throw CLIError("export format must be json, csv, or audit")
        }
        var out: URL?
        var includeEmail = false
        var i = 1
        while i < args.count {
            switch args[i] {
            case "-o", "--out":
                guard i + 1 < args.count else { throw CLIError("\(args[i]) needs a path") }
                out = URL(fileURLWithPath: args[i + 1])
                i += 2
            case "--include-email":
                includeEmail = true
                i += 1
            default:
                throw CLIError("unknown export flag \(args[i])")
            }
        }
        if includeEmail && format == .csv {
            throw CLIError("--include-email only applies to json export")
        }
        return .exportUsage(format, out, includeEmail: includeEmail)
    }

    private static func parseUpload(_ args: [String]) throws -> Command {
        var name = ProcessInfo.processInfo.environment["PLANANALYSIS_NAME"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name?.isEmpty == true { name = nil }
        var dryRun = false
        var yes = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--yes", "-y":
                yes = true
                i += 1
            case "--dry-run":
                dryRun = true
                i += 1
            case "--name":
                guard i + 1 < args.count else { throw CLIError("--name needs a handle") }
                let trimmed = args[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.count <= 64,
                      !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
                else {
                    throw CLIError("invalid upload handle (must be 1–64 chars with no control characters)")
                }
                name = trimmed
                i += 2
            default:
                throw CLIError("unknown upload flag \(args[i])")
            }
        }
        if let n = name {
            guard n.count <= 64, !n.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw CLIError("invalid upload handle (must be 1–64 chars with no control characters)")
            }
        }
        return .upload(name: name, dryRun: dryRun, yes: yes)
    }
}

private struct DryRunPreview: Codable {
    var dryRun: Bool
    var appVersion: String
    var priceTableVersion: String
    var entries: [LadderEntry]
}

private struct DoctorReport: Codable {
    var appVersion: String
    var priceTableVersion: String
    var capturedAt: Date
    var scanMs: Int
    var envOverrides: EnvOverrides
    var roots: [RootStatus]
    var providers: [ProviderDoctorStatus]
}

private struct EnvOverrides: Codable {
    var planAnalysisHome: String?
    var planAnalysisDataDir: String?
    var claudeConfigDir: String?
    var codexHome: String?
}

private struct RootStatus: Codable {
    var provider: String
    var path: String
    var exists: Bool
}

private struct ProviderDoctorStatus: Codable {
    var provider: String
    var planId: String
    var planSource: String
    var coverage: String
    var filesScanned: Int
    var bytesRead: Int
    var parseErrorCount: Int
    var pricedCoverageRatio: Double
    var unpricedModels: [String]
    var warnings: [String]
    var canUpload: Bool
}
