import Foundation
import Security
import SQLite3

public enum SubscriptionScanner {
    public static func scan(
        home: URL = PlanAnalysisEnvironment.homeDirectory(),
        includeRemoteUsage: Bool = false
    ) async -> [ProviderID: Subscription] {
        var out: [ProviderID: Subscription] = [:]
        if let s = scanCodex(home: home) { out[.codex] = s }
        if let s = scanCursor(home: home) { out[.cursor] = s }
        if let s = await scanClaude(home: home, includeRemoteUsage: includeRemoteUsage) { out[.claude] = s }
        return out
    }

    static func scanCodex(home: URL) -> Subscription? {
        let codexDir = PlanAnalysisEnvironment.codexHomeDirectory(home: home)
        let url = codexDir.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let tokens = obj["tokens"] as? [String: Any] ?? [:]
        let idToken = tokens["id_token"] as? String
        guard let payload = idToken.flatMap(JWT.payload) else { return nil }
        if JWT.isExpired(payload) { return nil }
        let auth = payload["https://api.openai.com/auth"] as? [String: Any]
        let plan = auth?["chatgpt_plan_type"] as? String
        var sub = PlanMapper.chatgpt(planType: plan)
        sub?.email = payload["email"] as? String
        sub?.source = "codex-auth.json"
        return sub
    }

    static func scanCursor(home: URL) -> Subscription? {
        let db = home
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        guard FileManager.default.fileExists(atPath: db.path) else { return nil }
        let membership = sqliteString(db: db, key: "cursorAuth/stripeMembershipType")
        let email = sqliteString(db: db, key: "cursorAuth/cachedEmail")
        var sub = PlanMapper.cursor(membership: membership)
        sub?.email = email
        sub?.source = "cursor.app"
        return sub
    }

    static func scanClaude(
        home: URL = PlanAnalysisEnvironment.homeDirectory(),
        includeRemoteUsage: Bool = false
    ) async -> Subscription? {
        guard let obj = await claudeCredentialObject(home: home) else { return nil }
        // Remote OAuth usage is strictly opt-in; default scanning stays 100% local.
        if includeRemoteUsage {
            let oauth = obj["claudeAiOauth"] as? [String: Any] ?? [:]
            if let token = (oauth["accessToken"] as? String) ?? (obj["accessToken"] as? String), !token.isEmpty {
                if let live = await fetchOAuthUsage(token: token) {
                    return live
                }
            }
        }
        return subscription(fromClaudeCredentials: obj)
    }

    static func subscription(fromClaudeCredentials obj: [String: Any]) -> Subscription? {
        let oauth = obj["claudeAiOauth"] as? [String: Any] ?? [:]
        let type = string(oauth["subscriptionType"] ?? obj["subscriptionType"] ?? obj["subscription_type"])
        let tier = string(oauth["rateLimitTier"] ?? obj["rateLimitTier"] ?? obj["rate_limit_tier"])
        var sub = PlanMapper.claude(subscriptionType: type, rateLimitTier: tier)
        sub?.source = "claude-credentials"
        return sub
    }

    private static func hasUsefulClaudeFields(_ obj: [String: Any]) -> Bool {
        let oauth = obj["claudeAiOauth"] as? [String: Any] ?? [:]
        if let exp = (oauth["expiresAt"] as? NSNumber)?.doubleValue, exp > 0 {
            let nowMs = Date().timeIntervalSince1970 * 1000
            if exp > 1_000_000_000_000 && exp < nowMs {
                return false
            }
            if exp <= 1_000_000_000_000 && exp < Date().timeIntervalSince1970 {
                return false
            }
        }
        let type = string(oauth["subscriptionType"] ?? obj["subscriptionType"] ?? obj["subscription_type"])
        let tier = string(oauth["rateLimitTier"] ?? obj["rateLimitTier"] ?? obj["rate_limit_tier"])
        let token = string(oauth["accessToken"] ?? obj["accessToken"])
        return !(type ?? "").isEmpty || !(tier ?? "").isEmpty || !(token ?? "").isEmpty
    }

    private static func claudeCredentialObject(home: URL) async -> [String: Any]? {
        let files = PlanAnalysisEnvironment.claudeConfigDirectory(home: home)
            .map { $0.appendingPathComponent(".credentials.json") }
        for url in files {
            if let data = try? Data(contentsOf: url),
               let obj = jsonObject(data),
               hasUsefulClaudeFields(obj) {
                return obj
            }
        }
        // Query Security framework directly without blocking Swift's cooperative thread pool.
        // Do NOT fall back to `/usr/bin/security` automatically (avoids double ACL prompt).
        if let data = await keychainPasswordAsync(service: "Claude Code-credentials", timeout: 1.5),
           let obj = jsonObject(data),
           hasUsefulClaudeFields(obj) {
            return obj
        }
        return nil
    }

    private static func fetchOAuthUsage(token: String) async -> Subscription? {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("plananalysis-app/\(PlanAnalysisVersion.current)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let type = string(obj["subscriptionType"] ?? obj["subscription_type"])
        let tier = string(obj["rate_limit_tier"] ?? obj["rateLimitTier"])
        var sub = PlanMapper.claude(subscriptionType: type, rateLimitTier: tier)
        sub?.source = "claude-oauth"
        return sub
    }

    private static func keychainPasswordAsync(service: String, timeout: TimeInterval) async -> Data? {
        await withCheckedContinuation { continuation in
            let gate = ResumeOnce<Data?>(continuation: continuation)
            DispatchQueue.global(qos: .utility).async {
                let data = genericPassword(service: service)
                gate.resume(returning: data)
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                gate.resume(returning: nil)
            }
        }
    }

    private static func genericPassword(service: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess else { return nil }
        return out as? Data
    }

    private static func sqliteString(db: URL, key: String) -> String? {
        var handle: OpaquePointer?
        // Pass filesystem path directly with SQLITE_OPEN_READONLY so special chars (#, ?, %) cannot break URI parsing.
        guard sqlite3_open_v2(db.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(handle) }
        sqlite3_busy_timeout(handle, 200)
        var stmt: OpaquePointer?
        let sql = "SELECT value FROM ItemTable WHERE key = ?"
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: c)
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s
        default: return nil
        }
    }
}

private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}
