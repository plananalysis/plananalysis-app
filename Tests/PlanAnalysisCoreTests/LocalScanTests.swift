import Foundation
import Testing
@testable import PlanAnalysisCore

@Suite
struct LocalScanTests {
    @Test
    func secondScanReadsOnlyNewBytesAndDeduplicatesClaudeChunks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let claude = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        let file = claude.appendingPathComponent("s.jsonl")
        let ts = ISO8601DateFormatter().string(from: Date())
        let line1 = #"{"type":"assistant","timestamp":"\#(ts)","message":{"id":"m1","model":"claude-sonnet-4-6","usage":{"input_tokens":100,"output_tokens":5}}}"# + "\n"
        // Streaming final chunk with same message.id and higher output_tokens.
        let line2 = #"{"type":"assistant","timestamp":"\#(ts)","message":{"id":"m1","model":"claude-sonnet-4-6","usage":{"input_tokens":100,"output_tokens":25}}}"# + "\n"
        try (line1 + line2).write(to: file, atomically: true, encoding: .utf8)

        let store = CursorStore(url: root.appendingPathComponent("cursors.json"))
        let deltas = DeltaStore(url: root.appendingPathComponent("deltas.json"))
        let scanner = LocalLogScanner(roots: ScanRoots(claude: [claude], codex: []), now: Date())
        let sub = Subscription(
            provider: .claude,
            planId: "claude-pro",
            planLabel: "Claude Pro",
            email: nil,
            source: "test",
            rawTier: "pro",
            monthlyPriceUsd: 20
        )

        let first = scanner.scan(provider: .claude, subscription: sub, store: store, deltas: deltas)
        #expect(first.window(.hours5).eventCount == 1)
        #expect(first.window(.hours5).inputTokens == 100)
        #expect(first.window(.hours5).outputTokens == 25)
        #expect(first.bytesRead > 0)
        #expect(first.planSource == .scanned)
        #expect(first.coverage == .measured)
        #expect(first.window(.hours5).equivUsd > 0)

        let second = scanner.scan(provider: .claude, subscription: sub, store: store, deltas: deltas)
        #expect(second.window(.hours5).inputTokens == 100)
        #expect(second.bytesRead == 0)

        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"assistant","timestamp":"\#(ts)","message":{"id":"m2","model":"claude-sonnet-4-6","usage":{"input_tokens":20,"output_tokens":1}}}"#.utf8 + Data([0x0A])))
        try handle.close()

        let third = scanner.scan(provider: .claude, subscription: sub, store: store, deltas: deltas)
        #expect(third.window(.hours5).inputTokens == 120)
        #expect(third.window(.hours5).eventCount == 2)
        #expect(third.bytesRead > 0)
    }

    @Test
    func codexLastModelDoesNotBleedAcrossFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let codex = root.appendingPathComponent("codex")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        let ts = ISO8601DateFormatter().string(from: Date())

        let fileA = codex.appendingPathComponent("a.jsonl")
        let bodyA = [
            #"{"timestamp":"\#(ts)","type":"turn_context","payload":{"model":"gpt-5.4"}}"#,
            #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":100,"output_tokens":10,"cached_input_tokens":0}}}}"#,
        ].joined(separator: "\n") + "\n"
        try bodyA.write(to: fileA, atomically: true, encoding: .utf8)

        let fileB = codex.appendingPathComponent("b.jsonl")
        // File B has NO turn_context; must NOT inherit gpt-5.4 from file A.
        let bodyB = #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":200,"output_tokens":20,"cached_input_tokens":0}}}}"# + "\n"
        try bodyB.write(to: fileB, atomically: true, encoding: .utf8)

        let store = CursorStore(url: root.appendingPathComponent("cursors.json"))
        let deltas = DeltaStore(url: root.appendingPathComponent("deltas.json"))
        let scanner = LocalLogScanner(roots: ScanRoots(claude: [], codex: [codex]), now: Date())
        let snap = scanner.scan(provider: .codex, subscription: nil, store: store, deltas: deltas)
        let models = snap.window(.month).modelBreakdown
        #expect(models.contains(where: { $0.model == "gpt-5.4" && $0.inputTokens == 100 }))
        #expect(models.contains(where: { $0.model == "unknown" && $0.inputTokens == 200 }))
    }

    @Test
    func corruptDeltaStoreQuarantinesAndRescans() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let claude = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        let ts = ISO8601DateFormatter().string(from: Date())
        let file = claude.appendingPathComponent("s.jsonl")
        try (#"{"type":"assistant","timestamp":"\#(ts)","message":{"id":"m1","model":"claude-sonnet-4-6","usage":{"input_tokens":500,"output_tokens":10}}}"# + "\n").write(to: file, atomically: true, encoding: .utf8)

        let deltasURL = root.appendingPathComponent("deltas.json")
        try "{not-valid-json".write(to: deltasURL, atomically: true, encoding: .utf8)
        let store = CursorStore(url: root.appendingPathComponent("cursors.json"))
        // Simulate stale cursor that would have blocked rescan without recovery reset.
        let (inode, size) = try IncrementalJSONL.stat(file)
        store.setCursor(FileCursor(inode: inode, size: size, offset: size, prefixHash: IncrementalJSONL.prefixHash(url: file)), for: file.path)

        let deltas = DeltaStore(url: deltasURL)
        #expect(deltas.didRecoverFromCorruption == true)
        let scanner = LocalLogScanner(roots: ScanRoots(claude: [claude], codex: []), now: Date())
        let snap = scanner.scan(provider: .claude, subscription: nil, store: store, deltas: deltas)
        #expect(snap.window(.month).inputTokens == 500)
        #expect(FileManager.default.fileExists(atPath: deltasURL.appendingPathExtension("corrupt").path))
    }

    @Test
    func environmentOverridesIsolatePaths() {
        let env = [
            "PLANANALYSIS_HOME": "/tmp/pa-home",
            "PLANANALYSIS_DATA_DIR": "/tmp/pa-data",
            "CLAUDE_CONFIG_DIR": "/tmp/custom-claude",
            "CODEX_HOME": "/tmp/custom-codex",
        ]
        #expect(PlanAnalysisEnvironment.homeDirectory(env: env).path == "/tmp/pa-home")
        #expect(PlanAnalysisEnvironment.dataDirectory(env: env).path == "/tmp/pa-data")
        let roots = ScanRoots.default(home: PlanAnalysisEnvironment.homeDirectory(env: env), env: env)
        #expect(roots.claude.first?.path == "/tmp/custom-claude/projects")
        #expect(roots.codex.first?.path == "/tmp/custom-codex/sessions")
    }
}
