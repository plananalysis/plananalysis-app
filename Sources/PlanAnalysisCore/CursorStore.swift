import Foundation

func writeSecureAtomic(_ data: Data, to url: URL) throws {
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: Int16(0o600))], ofItemAtPath: url.path)
}

/// Persistent per-file read cursors. Avoids rescanning multi-GB JSONL trees.
public final class CursorStore: @unchecked Sendable {
    private let url: URL
    private var map: [String: FileCursor]
    private var dirty = false
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: FileCursor].self, from: data) {
            self.map = decoded
        } else {
            self.map = [:]
        }
    }

    public static func applicationSupport() -> CursorStore {
        let root = PlanAnalysisEnvironment.dataDirectory()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return CursorStore(url: root.appendingPathComponent("cursors.json"))
    }

    public func cursor(for path: String) -> FileCursor? {
        lock.lock()
        defer { lock.unlock() }
        return map[path]
    }

    public func setCursor(_ cursor: FileCursor, for path: String) {
        lock.lock()
        if map[path] != cursor {
            map[path] = cursor
            dirty = true
        }
        lock.unlock()
    }

    public func clearAll() {
        lock.lock()
        if !map.isEmpty {
            map.removeAll()
            dirty = true
        }
        lock.unlock()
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
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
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
}
