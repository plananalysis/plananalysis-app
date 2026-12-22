import Foundation

/// Compact token event store with global dedupKey upsert. Keeps window math accurate across streaming chunks & restarts.
public final class DeltaStore: @unchecked Sendable {
    private let url: URL
    private var map: [ProviderID: [TokenDelta]]
    private var dedupIndex: [ProviderID: [String: Int]]
    private var dirty = false
    public private(set) var didRecoverFromCorruption = false
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
        self.dedupIndex = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            if let data = try? Data(contentsOf: url) {
                let dec = JSONDecoder()
                dec.dateDecodingStrategy = .iso8601
                if let decoded = try? dec.decode([ProviderID: [TokenDelta]].self, from: data) {
                    self.map = decoded
                    self.rebuildIndexLocked()
                    return
                }
            }
            // Quarantine corrupt file so the scanner resets cursors and rebuilds cleanly.
            let backup = url.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
            self.didRecoverFromCorruption = true
        }
        self.map = [:]
    }

    public static func applicationSupport() -> DeltaStore {
        let root = PlanAnalysisEnvironment.dataDirectory()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return DeltaStore(url: root.appendingPathComponent("deltas.json"))
    }

    public func consumeCorruptionRecoveryFlag() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let flag = didRecoverFromCorruption
        didRecoverFromCorruption = false
        return flag
    }

    public func append(_ deltas: [TokenDelta], provider: ProviderID) {
        guard !deltas.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var rows = map[provider] ?? []
        var index = dedupIndex[provider] ?? [:]
        var changed = false

        for d in deltas {
            if let key = d.dedupKey, !key.isEmpty {
                if let existingIdx = index[key], existingIdx < rows.count {
                    let prev = rows[existingIdx]
                    // Keep the most complete streaming chunk (highest output, then total, then latest timestamp).
                    let shouldReplace: Bool
                    if d.billedOutput != prev.billedOutput {
                        shouldReplace = d.billedOutput > prev.billedOutput
                    } else if d.total != prev.total {
                        shouldReplace = d.total > prev.total
                    } else {
                        shouldReplace = d.at > prev.at
                    }
                    if shouldReplace && prev != d {
                        rows[existingIdx] = d
                        changed = true
                    }
                } else {
                    index[key] = rows.count
                    rows.append(d)
                    changed = true
                }
            } else {
                rows.append(d)
                changed = true
            }
        }

        if changed {
            map[provider] = rows
            dedupIndex[provider] = index
            dirty = true
        }
    }

    public func deltas(for provider: ProviderID) -> [TokenDelta] {
        lock.lock()
        defer { lock.unlock() }
        return map[provider] ?? []
    }

    public func prune(olderThan cutoff: Date) {
        lock.lock()
        defer { lock.unlock() }
        var changed = false
        for key in Array(map.keys) {
            guard let rows = map[key] else { continue }
            let kept = rows.filter { $0.at >= cutoff }
            if kept.count != rows.count {
                map[key] = kept
                changed = true
            }
        }
        if changed {
            rebuildIndexLocked()
            dirty = true
        }
    }

    @discardableResult
    public func save() -> Bool {
        lock.lock()
        guard dirty else {
            lock.unlock()
            return true
        }
        let snapshot = map
        lock.unlock()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(snapshot) else { return false }
        do {
            try writeSecureAtomic(data, to: url)
            lock.lock()
            dirty = false
            lock.unlock()
            return true
        } catch {
            return false
        }
    }

    private func rebuildIndexLocked() {
        var nextIndex: [ProviderID: [String: Int]] = [:]
        for (provider, rows) in map {
            var pIndex: [String: Int] = [:]
            for (i, d) in rows.enumerated() {
                if let key = d.dedupKey, !key.isEmpty {
                    pIndex[key] = i
                }
            }
            nextIndex[provider] = pIndex
        }
        dedupIndex = nextIndex
    }
}
