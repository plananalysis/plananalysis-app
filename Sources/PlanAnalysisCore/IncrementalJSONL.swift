import Foundation

public enum IncrementalJSONL {
    public struct Result: Sendable {
        public var lines: [String]
        public var cursor: FileCursor
        public var bytesRead: Int
        public var reused: Bool
    }

    public struct Walk: Sendable {
        public var cursor: FileCursor
        public var bytesRead: Int
        public var reused: Bool
    }

    private static let chunkSize = 1_048_576
    private static let prefixLength = 256

    public static func stat(_ url: URL) throws -> (inode: UInt64, size: UInt64) {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        return (inode, size)
    }

    public static func prefixHash(url: URL, length: Int = 256) -> String? {
        guard length > 0 else { return nil }
        let readLen = min(length, prefixLength)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: readLen), !data.isEmpty else { return nil }
        // Deterministic 64-bit FNV-1a hash tagged with byte count ("<len>:<hex>") so small-file appends keep matching.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(format: "%d:%016llx", data.count, hash)
    }

    private static func prefixLength(from taggedHash: String?) -> Int? {
        guard let taggedHash, let colon = taggedHash.firstIndex(of: ":") else { return nil }
        let lenStr = taggedHash[..<colon]
        guard let len = Int(lenStr), len > 0 else { return nil }
        return min(len, prefixLength)
    }

    public static func readNewLines(url: URL, cursor: FileCursor?) throws -> Result {
        var lines: [String] = []
        let walk = try forEachNewLine(url: url, cursor: cursor) { line in
            lines.append(line)
        }
        return Result(lines: lines, cursor: walk.cursor, bytesRead: walk.bytesRead, reused: walk.reused)
    }

    public static func forEachNewLine(
        url: URL,
        cursor: FileCursor?,
        onLine: (String) throws -> Void
    ) throws -> Walk {
        try forEachNewLineData(url: url, cursor: cursor) { data in
            try onLine(String(decoding: data, as: UTF8.self))
        }
    }

    public static func forEachNewLineData(
        url: URL,
        cursor: FileCursor?,
        onReset: (() -> Void)? = nil,
        onLine: (Data) throws -> Void
    ) throws -> Walk {
        let (inode, size) = try stat(url)
        let currentHash = size > 0 ? prefixHash(url: url) : nil

        var start: UInt64 = 0
        var reused = false
        if let cursor, cursor.inode == inode, cursor.size <= size, cursor.offset <= size {
            let hashMatches: Bool
            if let oldHash = cursor.prefixHash {
                if let compareLen = prefixLength(from: oldHash) {
                    let checkHash = prefixHash(url: url, length: compareLen)
                    hashMatches = (checkHash == oldHash)
                } else if let newHash = currentHash {
                    hashMatches = (oldHash == newHash)
                } else {
                    hashMatches = true
                }
            } else {
                hashMatches = true
            }
            if hashMatches {
                start = cursor.offset
                reused = cursor.offset > 0
            }
        }
        if !reused, cursor != nil {
            onReset?()
        }

        if start == size {
            return Walk(
                cursor: FileCursor(
                    inode: inode,
                    size: size,
                    offset: start,
                    prefixHash: currentHash,
                    lastModel: reused ? cursor?.lastModel : nil,
                    lastTotalTokens: reused ? cursor?.lastTotalTokens : nil
                ),
                bytesRead: 0,
                reused: true
            )
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: start)

        var buffer = Data()
        var offset = start
        while true {
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            buffer.append(chunk)
            try emitCompleteLines(from: &buffer, offset: &offset, onLine: onLine)
        }

        return Walk(
            cursor: FileCursor(
                inode: inode,
                size: size,
                offset: offset,
                prefixHash: currentHash,
                lastModel: reused ? cursor?.lastModel : nil,
                lastTotalTokens: reused ? cursor?.lastTotalTokens : nil
            ),
            bytesRead: Int(offset - start),
            reused: reused
        )
    }

    private static func emitCompleteLines(
        from buffer: inout Data,
        offset: inout UInt64,
        onLine: (Data) throws -> Void
    ) throws {
        while let nl = buffer.firstIndex(of: 0x0A) {
            var line = buffer.prefix(upTo: nl)
            let consumed = nl + 1
            buffer.removeSubrange(..<consumed)
            offset += UInt64(consumed)
            if line.last == 0x0D {
                line = line.dropLast()
            }
            if !line.isEmpty {
                try onLine(Data(line))
            }
        }
    }
}
