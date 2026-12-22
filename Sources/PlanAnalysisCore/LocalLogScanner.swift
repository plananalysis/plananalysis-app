import Foundation

public struct ScanRoots: Sendable {
    public var claude: [URL]
    public var codex: [URL]

    public init(claude: [URL], codex: [URL]) {
        self.claude = claude
        self.codex = codex
    }

    public static func `default`(
        home: URL = PlanAnalysisEnvironment.homeDirectory(),
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> ScanRoots {
        let claudeConfigs = PlanAnalysisEnvironment.claudeConfigDirectory(home: home, env: env)
        let codexHome = PlanAnalysisEnvironment.codexHomeDirectory(home: home, env: env)
        return ScanRoots(
            claude: claudeConfigs.map { $0.appendingPathComponent("projects", isDirectory: true) },
            codex: [
                codexHome.appendingPathComponent("sessions", isDirectory: true),
                codexHome.appendingPathComponent("archived_sessions", isDirectory: true),
            ]
        )
    }
}

public struct ScanProgress: Sendable {
    public var phase: String
}

public struct LocalLogScanner: Sendable {
    public var roots: ScanRoots
    public var now: Date
    public var onProgress: (@Sendable (ScanProgress) -> Void)?

    public init(
        roots: ScanRoots = .default(),
        now: Date = Date(),
        onProgress: (@Sendable (ScanProgress) -> Void)? = nil
    ) {
        self.roots = roots
        self.now = now
        self.onProgress = onProgress
    }

    public func scan(
        provider: ProviderID,
        subscription: Subscription?,
        store: CursorStore,
        deltas: DeltaStore
    ) -> ProviderSnapshot {
        let start = DispatchTime.now()
        var warnings: [String] = []
        var parseErrorCount = 0

        if deltas.consumeCorruptionRecoveryFlag() {
            store.clearAll()
            warnings.append("Recovered from corrupt delta store; rescanned logs.")
        }

        var fresh: [TokenDelta] = []
        var files = 0
        var bytes = 0
        let cutoff = now.addingTimeInterval(-30 * 24 * 3600)
        let listed = directories(for: provider).flatMap { jsonlFiles(in: $0, newerThan: cutoff) }
        onProgress?(ScanProgress(phase: "\(provider.rawValue) \(listed.count) file(s)"))

        for file in listed {
            files += 1
            let path = file.path
            let existingCursor = store.cursor(for: path)
            var fileModel: String? = existingCursor?.lastModel
            var fileTotal: CodexTotalUsage? = existingCursor?.lastTotalTokens
            do {
                var walk = try IncrementalJSONL.forEachNewLineData(
                    url: file,
                    cursor: existingCursor,
                    onReset: {
                        fileModel = nil
                        fileTotal = nil
                    }
                ) { data in
                    guard TokenExtractor.maybeRelevant(data, provider: provider) else { return }
                    let line = String(decoding: data, as: UTF8.self)
                    switch provider {
                    case .claude:
                        let res = TokenExtractor.claudeResult(fromJSONLine: line)
                        if res.parseFailed {
                            parseErrorCount += 1
                            return
                        }
                        fresh.append(contentsOf: res.deltas)
                    case .codex:
                        if let model = TokenExtractor.codexModel(fromJSONLine: line) {
                            fileModel = model
                            return
                        }
                        let res = TokenExtractor.codexResult(fromJSONLine: line, previousTotal: fileTotal)
                        if res.parseFailed {
                            parseErrorCount += 1
                            return
                        }
                        fileTotal = res.newTotal ?? fileTotal
                        let rows = res.deltas.map {
                            TokenDelta(
                                at: $0.at,
                                input: $0.input,
                                output: $0.output,
                                cacheRead: $0.cacheRead,
                                cacheCreate: $0.cacheCreate,
                                cacheCreate1h: $0.cacheCreate1h,
                                reasoningOutput: $0.reasoningOutput,
                                model: fileModel,
                                dedupKey: $0.dedupKey
                            )
                        }
                        fresh.append(contentsOf: rows)
                    case .cursor:
                        return
                    }
                }
                if !walk.reused {
                    // File was reset/truncated — avoid stale metadata if we restarted from 0 without seeing a new model yet.
                    if walk.bytesRead == 0 {
                        fileModel = nil
                        fileTotal = nil
                    }
                }
                walk.cursor.lastModel = fileModel
                walk.cursor.lastTotalTokens = fileTotal
                store.setCursor(walk.cursor, for: path)
                bytes += walk.bytesRead
            } catch {
                parseErrorCount += 1
                continue
            }
        }

        if provider != .cursor {
            deltas.append(fresh, provider: provider)
            deltas.prune(olderThan: cutoff)
            // Save deltas BEFORE advancing cursors so a crash never drops events past a persisted cursor.
            if deltas.save() {
                store.save()
            } else {
                warnings.append("Failed to persist delta store; cursors not advanced.")
            }
        }

        let all = provider == .cursor ? [] : deltas.deltas(for: provider)
        let windows = UsageAggregator.windows(from: all, now: now)
        let month = windows.first(where: { $0.kind == .month })
            ?? UsageWindow(kind: .month, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, eventCount: 0)

        let coverage: CoverageStatus
        switch provider {
        case .cursor:
            coverage = subscription != nil ? .planOnly : .unmeasured
            warnings.append("Cursor token spend is not measured locally (plan detected only).")
        case .claude, .codex:
            if month.totalTokens == 0 {
                coverage = subscription != nil ? .planOnly : .unmeasured
            } else if month.unpricedTokens > 0 || parseErrorCount > 0 {
                coverage = .partial
            } else {
                coverage = .measured
            }
        }

        if month.unpricedTokens > 0 && month.totalTokens > 0 {
            let pct = Int(((Double(month.unpricedTokens) / Double(month.totalTokens)) * 100).rounded())
            let models = month.unpricedModels.prefix(3).joined(separator: ", ")
            let suffix = month.unpricedModels.count > 3 ? " (+\(month.unpricedModels.count - 3) more)" : ""
            warnings.append("Unpriced models (\(pct)% of 30d tokens): \(models)\(suffix).")
        }
        if parseErrorCount > 0 {
            warnings.append("\(parseErrorCount) line(s) or file(s) failed to parse.")
        }

        let monthlyPrice = subscription?.monthlyPriceUsd ?? subscription.flatMap { PlanCatalog.monthlyPriceUsd(for: $0.planId) }
        let recommendation = UsageAggregator.recommend(
            provider: provider,
            planId: subscription?.planId ?? "",
            planLabel: subscription?.planLabel ?? "",
            monthlyPriceUsd: monthlyPrice,
            coverage: coverage,
            monthWindow: month
        )

        let elapsed = Int(DispatchTime.now().uptimeNanoseconds.subtractingReportingOverflow(start.uptimeNanoseconds).partialValue / 1_000_000)
        return ProviderSnapshot(
            provider: provider,
            planId: subscription?.planId ?? "",
            planLabel: subscription?.planLabel ?? "",
            planSource: subscription == nil ? .unknown : .scanned,
            subscriptionEmail: subscription?.email,
            windows: windows,
            lastEventAt: all.filter { $0.at <= now }.map(\.at).max(),
            filesScanned: files,
            bytesRead: bytes,
            elapsedMs: elapsed,
            monthlyPriceUsd: monthlyPrice,
            coverage: coverage,
            warnings: warnings,
            parseErrorCount: parseErrorCount,
            recommendation: recommendation
        )
    }

    public func scanAll(
        store: CursorStore,
        deltas: DeltaStore,
        subscriptions: [ProviderID: Subscription]
    ) -> UsageSnapshot {
        let start = DispatchTime.now()
        let providers = ProviderID.allCases.map { id in
            scan(provider: id, subscription: subscriptions[id], store: store, deltas: deltas)
        }
        let elapsed = Int(DispatchTime.now().uptimeNanoseconds.subtractingReportingOverflow(start.uptimeNanoseconds).partialValue / 1_000_000)
        return UsageSnapshot(capturedAt: now, providers: providers, scanMs: elapsed)
    }

    private func directories(for provider: ProviderID) -> [URL] {
        switch provider {
        case .claude: return roots.claude
        case .codex: return roots.codex
        case .cursor: return []
        }
    }

    private func jsonlFiles(in directory: URL, newerThan cutoff: Date) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var out: [URL] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            // Gate strictly on mtime so long-running sessions started >30d ago are never dropped.
            if let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               mtime < cutoff {
                continue
            }
            out.append(url)
        }
        return out
    }
}
