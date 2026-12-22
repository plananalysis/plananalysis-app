import Foundation
import Testing
@testable import PlanAnalysisCore

@Suite
struct SubscriptionScanTests {
    @Test
    func readsChatGPTPlanFromCodexAuthJSON() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let futureExp = Int(Date().timeIntervalSince1970) + 3600
        let payload = #"{"email":"a@b.com","exp":\#(futureExp),"https://api.openai.com/auth":{"chatgpt_plan_type":"plus"}}"#
        let b64 = Data(payload.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let auth = #"{"tokens":{"id_token":"aaa.\#(b64).ccc"}}"#
        try auth.write(to: home.appendingPathComponent(".codex/auth.json"), atomically: true, encoding: .utf8)
        let sub = SubscriptionScanner.scanCodex(home: home)
        #expect(sub?.planId == "gpt-plus")
        #expect(sub?.monthlyPriceUsd == 20)
        #expect(sub?.email == "a@b.com")
        #expect(sub?.source == "codex-auth.json")
    }

    @Test
    func ignoresExpiredCodexJWT() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let pastExp = Int(Date().timeIntervalSince1970) - 3600
        let payload = #"{"email":"a@b.com","exp":\#(pastExp),"https://api.openai.com/auth":{"chatgpt_plan_type":"pro"}}"#
        let b64 = Data(payload.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let auth = #"{"tokens":{"id_token":"aaa.\#(b64).ccc"}}"#
        try auth.write(to: home.appendingPathComponent(".codex/auth.json"), atomically: true, encoding: .utf8)
        #expect(SubscriptionScanner.scanCodex(home: home) == nil)
    }

    @Test
    func readsClaudePlanFromStoredCredentials() {
        let obj: [String: Any] = [
            "claudeAiOauth": [
                "accessToken": "",
                "subscriptionType": "max",
                "rateLimitTier": "default_claude_max_20x",
            ]
        ]
        let sub = SubscriptionScanner.subscription(fromClaudeCredentials: obj)
        #expect(sub?.planId == "claude-max20")
        #expect(sub?.monthlyPriceUsd == 200)
        #expect(sub?.source == "claude-credentials")
    }
}
