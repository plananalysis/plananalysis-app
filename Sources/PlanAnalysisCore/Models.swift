import Foundation

public enum PlanAnalysisVersion {
    public static let current = "0.3.0"
}

public enum PlanAnalysisEnvironment {
    public static func homeDirectory(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = env["PLANANALYSIS_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static func dataDirectory(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = env["PLANANALYSIS_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PlanAnalysis", isDirectory: true)
    }

    public static func claudeConfigDirectory(
        home: URL? = nil,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> [URL] {
        if let override = env["CLAUDE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return [URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)]
        }
        let base = home ?? homeDirectory(env: env)
        return [
            base.appendingPathComponent(".claude", isDirectory: true),
            base.appendingPathComponent(".config/claude", isDirectory: true),
        ]
    }

    public static func codexHomeDirectory(
        home: URL? = nil,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = env["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return (home ?? homeDirectory(env: env)).appendingPathComponent(".codex", isDirectory: true)
    }
}

public enum ProviderID: String, Codable, Sendable, CaseIterable {
    case claude
    case codex
    case cursor
}

public enum WindowKind: String, Codable, Sendable, CaseIterable {
    case hours5 = "5h"
    case week = "7d"
    case month = "30d"
}

public enum PlanSource: String, Codable, Sendable {
    case scanned
    case unknown
}

public enum CoverageStatus: String, Codable, Sendable {
    case measured
    case partial
    case planOnly = "plan_only"
    case unmeasured
}

public struct CodexTotalUsage: Codable, Sendable, Equatable {
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var reasoningOutput: Int

    public init(input: Int, output: Int, cacheRead: Int = 0, reasoningOutput: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.reasoningOutput = reasoningOutput
    }
}

public struct TokenDelta: Codable, Sendable, Equatable {
    public var at: Date
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var cacheCreate: Int
    public var cacheCreate1h: Int
    public var reasoningOutput: Int
    public var model: String?
    public var dedupKey: String?

    public init(
        at: Date,
        input: Int,
        output: Int,
        cacheRead: Int = 0,
        cacheCreate: Int = 0,
        cacheCreate1h: Int = 0,
        reasoningOutput: Int = 0,
        model: String? = nil,
        dedupKey: String? = nil
    ) {
        self.at = at
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheCreate = cacheCreate
        self.cacheCreate1h = cacheCreate1h
        self.reasoningOutput = reasoningOutput
        self.model = model
        self.dedupKey = dedupKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.at = try c.decode(Date.self, forKey: .at)
        self.input = try c.decodeIfPresent(Int.self, forKey: .input) ?? 0
        self.output = try c.decodeIfPresent(Int.self, forKey: .output) ?? 0
        self.cacheRead = try c.decodeIfPresent(Int.self, forKey: .cacheRead) ?? 0
        self.cacheCreate = try c.decodeIfPresent(Int.self, forKey: .cacheCreate) ?? 0
        self.cacheCreate1h = try c.decodeIfPresent(Int.self, forKey: .cacheCreate1h) ?? 0
        self.reasoningOutput = try c.decodeIfPresent(Int.self, forKey: .reasoningOutput) ?? 0
        self.model = try c.decodeIfPresent(String.self, forKey: .model)
        self.dedupKey = try c.decodeIfPresent(String.self, forKey: .dedupKey)
    }

    public var billedInput: Int { max(0, input) }
    public var billedOutput: Int { max(0, output) }
    public var billedCacheRead: Int { max(0, cacheRead) }
    public var billedCacheCreate: Int { max(0, cacheCreate) }
    public var billedCacheCreate1h: Int { min(max(0, cacheCreate1h), billedCacheCreate) }
    public var billedCacheCreate5m: Int { max(0, billedCacheCreate - billedCacheCreate1h) }
    public var billedReasoningOutput: Int { max(0, reasoningOutput) }
    public var total: Int { billedInput + billedOutput + billedCacheRead + billedCacheCreate }
}

public struct ModelUsage: Codable, Sendable, Equatable {
    public var model: String
    public var events: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheCreateTokens: Int
    public var reasoningTokens: Int
    public var equivUsd: Double
    public var priced: Bool

    public init(
        model: String,
        events: Int,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheCreateTokens: Int = 0,
        reasoningTokens: Int = 0,
        equivUsd: Double,
        priced: Bool
    ) {
        self.model = model
        self.events = events
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreateTokens = cacheCreateTokens
        self.reasoningTokens = reasoningTokens
        self.equivUsd = equivUsd
        self.priced = priced
    }

    public var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheCreateTokens
    }
}

public struct PlanRecommendation: Codable, Sendable, Equatable {
    public var action: String
    public var currentPlanId: String
    public var currentPlanLabel: String
    public var currentMonthlyPriceUsd: Double?
    public var recommendedPlanId: String?
    public var recommendedPlanLabel: String?
    public var recommendedMonthlyPriceUsd: Double?
    public var monthlySavingsUsd: Double
    public var roiMultiplier: Double?
    public var reason: String

    public init(
        action: String,
        currentPlanId: String,
        currentPlanLabel: String,
        currentMonthlyPriceUsd: Double?,
        recommendedPlanId: String? = nil,
        recommendedPlanLabel: String? = nil,
        recommendedMonthlyPriceUsd: Double? = nil,
        monthlySavingsUsd: Double = 0,
        roiMultiplier: Double? = nil,
        reason: String
    ) {
        self.action = action
        self.currentPlanId = currentPlanId
        self.currentPlanLabel = currentPlanLabel
        self.currentMonthlyPriceUsd = currentMonthlyPriceUsd
        self.recommendedPlanId = recommendedPlanId
        self.recommendedPlanLabel = recommendedPlanLabel
        self.recommendedMonthlyPriceUsd = recommendedMonthlyPriceUsd
        self.monthlySavingsUsd = monthlySavingsUsd
        self.roiMultiplier = roiMultiplier
        self.reason = reason
    }
}

public struct UsageWindow: Codable, Sendable, Equatable {
    public var kind: WindowKind
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheCreateTokens: Int
    public var reasoningTokens: Int
    public var cacheCreate1hTokens: Int
    public var unpricedTokens: Int
    public var unpricedModels: [String]
    public var modelBreakdown: [ModelUsage]
    public var eventCount: Int
    public var equivUsd: Double

    public init(
        kind: WindowKind,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheCreateTokens: Int = 0,
        reasoningTokens: Int = 0,
        cacheCreate1hTokens: Int = 0,
        unpricedTokens: Int = 0,
        unpricedModels: [String] = [],
        modelBreakdown: [ModelUsage] = [],
        eventCount: Int,
        equivUsd: Double = 0
    ) {
        self.kind = kind
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreateTokens = cacheCreateTokens
        self.reasoningTokens = reasoningTokens
        self.cacheCreate1hTokens = cacheCreate1hTokens
        self.unpricedTokens = unpricedTokens
        self.unpricedModels = unpricedModels
        self.modelBreakdown = modelBreakdown
        self.eventCount = eventCount
        self.equivUsd = equivUsd
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decode(WindowKind.self, forKey: .kind)
        self.inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        self.outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        self.cacheReadTokens = try c.decodeIfPresent(Int.self, forKey: .cacheReadTokens) ?? 0
        self.cacheCreateTokens = try c.decodeIfPresent(Int.self, forKey: .cacheCreateTokens) ?? 0
        self.reasoningTokens = try c.decodeIfPresent(Int.self, forKey: .reasoningTokens) ?? 0
        self.cacheCreate1hTokens = try c.decodeIfPresent(Int.self, forKey: .cacheCreate1hTokens) ?? 0
        self.unpricedTokens = try c.decodeIfPresent(Int.self, forKey: .unpricedTokens) ?? 0
        self.unpricedModels = try c.decodeIfPresent([String].self, forKey: .unpricedModels) ?? []
        self.modelBreakdown = try c.decodeIfPresent([ModelUsage].self, forKey: .modelBreakdown) ?? []
        self.eventCount = try c.decodeIfPresent(Int.self, forKey: .eventCount) ?? 0
        self.equivUsd = try c.decodeIfPresent(Double.self, forKey: .equivUsd) ?? 0
    }

    public var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheCreateTokens
    }

    public var cacheHitRate: Double {
        let promptTotal = inputTokens + cacheReadTokens + cacheCreateTokens
        guard promptTotal > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(promptTotal)
    }

    public var cacheCreate1hShare: Double {
        guard cacheCreateTokens > 0 else { return 0 }
        return Double(cacheCreate1hTokens) / Double(cacheCreateTokens)
    }

    public var pricedCoverageRatio: Double {
        let total = totalTokens
        guard total > 0 else { return 1.0 }
        let priced = max(0, total - unpricedTokens)
        return min(1.0, max(0.0, Double(priced) / Double(total)))
    }
}

public struct Subscription: Codable, Sendable, Equatable {
    public var provider: ProviderID
    public var planId: String
    public var planLabel: String
    public var email: String?
    public var source: String
    public var rawTier: String?
    public var monthlyPriceUsd: Double?
    public var isLegacy: Bool

    public init(
        provider: ProviderID,
        planId: String,
        planLabel: String,
        email: String?,
        source: String,
        rawTier: String?,
        monthlyPriceUsd: Double? = nil,
        isLegacy: Bool = false
    ) {
        self.provider = provider
        self.planId = planId
        self.planLabel = planLabel
        self.email = email
        self.source = source
        self.rawTier = rawTier
        self.monthlyPriceUsd = monthlyPriceUsd
        self.isLegacy = isLegacy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.provider = try c.decode(ProviderID.self, forKey: .provider)
        self.planId = try c.decode(String.self, forKey: .planId)
        self.planLabel = try c.decode(String.self, forKey: .planLabel)
        self.email = try c.decodeIfPresent(String.self, forKey: .email)
        self.source = try c.decode(String.self, forKey: .source)
        self.rawTier = try c.decodeIfPresent(String.self, forKey: .rawTier)
        self.monthlyPriceUsd = try c.decodeIfPresent(Double.self, forKey: .monthlyPriceUsd)
        self.isLegacy = try c.decodeIfPresent(Bool.self, forKey: .isLegacy) ?? false
    }
}

public struct ProviderSnapshot: Codable, Sendable, Equatable {
    public var provider: ProviderID
    public var planId: String
    public var planLabel: String
    public var planSource: PlanSource
    public var subscriptionEmail: String?
    public var windows: [UsageWindow]
    public var lastEventAt: Date?
    public var filesScanned: Int
    public var bytesRead: Int
    public var elapsedMs: Int
    public var monthlyPriceUsd: Double?
    public var coverage: CoverageStatus
    public var warnings: [String]
    public var parseErrorCount: Int
    public var recommendation: PlanRecommendation?

    public init(
        provider: ProviderID,
        planId: String,
        planLabel: String = "",
        planSource: PlanSource = .unknown,
        subscriptionEmail: String? = nil,
        windows: [UsageWindow],
        lastEventAt: Date?,
        filesScanned: Int,
        bytesRead: Int,
        elapsedMs: Int,
        monthlyPriceUsd: Double? = nil,
        coverage: CoverageStatus = .unmeasured,
        warnings: [String] = [],
        parseErrorCount: Int = 0,
        recommendation: PlanRecommendation? = nil
    ) {
        self.provider = provider
        self.planId = planId
        self.planLabel = planLabel
        self.planSource = planSource
        self.subscriptionEmail = subscriptionEmail
        self.windows = windows
        self.lastEventAt = lastEventAt
        self.filesScanned = filesScanned
        self.bytesRead = bytesRead
        self.elapsedMs = elapsedMs
        self.monthlyPriceUsd = monthlyPriceUsd
        self.coverage = coverage
        self.warnings = warnings
        self.parseErrorCount = parseErrorCount
        self.recommendation = recommendation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.provider = try c.decode(ProviderID.self, forKey: .provider)
        self.planId = try c.decode(String.self, forKey: .planId)
        self.planLabel = try c.decodeIfPresent(String.self, forKey: .planLabel) ?? ""
        self.planSource = try c.decodeIfPresent(PlanSource.self, forKey: .planSource) ?? .unknown
        self.subscriptionEmail = try c.decodeIfPresent(String.self, forKey: .subscriptionEmail)
        self.windows = try c.decodeIfPresent([UsageWindow].self, forKey: .windows) ?? []
        self.lastEventAt = try c.decodeIfPresent(Date.self, forKey: .lastEventAt)
        self.filesScanned = try c.decodeIfPresent(Int.self, forKey: .filesScanned) ?? 0
        self.bytesRead = try c.decodeIfPresent(Int.self, forKey: .bytesRead) ?? 0
        self.elapsedMs = try c.decodeIfPresent(Int.self, forKey: .elapsedMs) ?? 0
        self.monthlyPriceUsd = try c.decodeIfPresent(Double.self, forKey: .monthlyPriceUsd)
        self.coverage = try c.decodeIfPresent(CoverageStatus.self, forKey: .coverage) ?? .unmeasured
        self.warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        self.parseErrorCount = try c.decodeIfPresent(Int.self, forKey: .parseErrorCount) ?? 0
        self.recommendation = try c.decodeIfPresent(PlanRecommendation.self, forKey: .recommendation)
    }

    public var monthWindow: UsageWindow? {
        windows.first(where: { $0.kind == .month })
    }

    public func window(_ kind: WindowKind) -> UsageWindow {
        windows.first(where: { $0.kind == kind })
            ?? UsageWindow(kind: kind, inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, eventCount: 0)
    }

    public var canUpload: Bool {
        guard planSource == .scanned, !planId.isEmpty else { return false }
        guard coverage == .measured || coverage == .partial else { return false }
        let month = window(.month)
        return month.totalTokens > 0 && month.equivUsd > 0
    }
}

public struct UsageSnapshot: Codable, Sendable, Equatable {
    public var schemaVersion: String
    public var appVersion: String
    public var priceTableVersion: String
    public var capturedAt: Date
    public var providers: [ProviderSnapshot]
    public var scanMs: Int

    public init(
        capturedAt: Date,
        providers: [ProviderSnapshot],
        scanMs: Int,
        schemaVersion: String = "2.0",
        appVersion: String = PlanAnalysisVersion.current,
        priceTableVersion: String = Pricing.version
    ) {
        self.schemaVersion = schemaVersion
        self.appVersion = appVersion
        self.priceTableVersion = priceTableVersion
        self.capturedAt = capturedAt
        self.providers = providers
        self.scanMs = scanMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(String.self, forKey: .schemaVersion) ?? "1.0"
        self.appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion) ?? PlanAnalysisVersion.current
        self.priceTableVersion = try c.decodeIfPresent(String.self, forKey: .priceTableVersion) ?? Pricing.version
        self.capturedAt = try c.decode(Date.self, forKey: .capturedAt)
        self.providers = try c.decodeIfPresent([ProviderSnapshot].self, forKey: .providers) ?? []
        self.scanMs = try c.decodeIfPresent(Int.self, forKey: .scanMs) ?? 0
    }
}

public struct LadderEntry: Codable, Sendable, Equatable {
    public var planId: String
    public var provider: String
    public var displayName: String
    public var window: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheCreateTokens: Int
    public var equivUsd: Double
    public var capturedAt: Date
    public var priceTableVersion: String
    public var appVersion: String

    public init(
        planId: String,
        provider: String,
        displayName: String,
        window: String,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheCreateTokens: Int = 0,
        equivUsd: Double,
        capturedAt: Date,
        priceTableVersion: String = Pricing.version,
        appVersion: String = PlanAnalysisVersion.current
    ) {
        self.planId = planId
        self.provider = provider
        self.displayName = displayName
        self.window = window
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreateTokens = cacheCreateTokens
        self.equivUsd = equivUsd
        self.capturedAt = capturedAt
        self.priceTableVersion = priceTableVersion
        self.appVersion = appVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.planId = try c.decode(String.self, forKey: .planId)
        self.provider = try c.decode(String.self, forKey: .provider)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.window = try c.decode(String.self, forKey: .window)
        self.inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        self.outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        self.cacheReadTokens = try c.decodeIfPresent(Int.self, forKey: .cacheReadTokens) ?? 0
        self.cacheCreateTokens = try c.decodeIfPresent(Int.self, forKey: .cacheCreateTokens) ?? 0
        self.equivUsd = try c.decodeIfPresent(Double.self, forKey: .equivUsd) ?? 0
        self.capturedAt = try c.decode(Date.self, forKey: .capturedAt)
        self.priceTableVersion = try c.decodeIfPresent(String.self, forKey: .priceTableVersion) ?? Pricing.version
        self.appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion) ?? PlanAnalysisVersion.current
    }
}

public struct FileCursor: Codable, Sendable, Equatable {
    public var inode: UInt64
    public var size: UInt64
    public var offset: UInt64
    public var prefixHash: String?
    public var lastModel: String?
    public var lastTotalTokens: CodexTotalUsage?

    public init(
        inode: UInt64,
        size: UInt64,
        offset: UInt64,
        prefixHash: String? = nil,
        lastModel: String? = nil,
        lastTotalTokens: CodexTotalUsage? = nil
    ) {
        self.inode = inode
        self.size = size
        self.offset = offset
        self.prefixHash = prefixHash
        self.lastModel = lastModel
        self.lastTotalTokens = lastTotalTokens
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.inode = try c.decode(UInt64.self, forKey: .inode)
        self.size = try c.decode(UInt64.self, forKey: .size)
        self.offset = try c.decode(UInt64.self, forKey: .offset)
        self.prefixHash = try c.decodeIfPresent(String.self, forKey: .prefixHash)
        self.lastModel = try c.decodeIfPresent(String.self, forKey: .lastModel)
        self.lastTotalTokens = try c.decodeIfPresent(CodexTotalUsage.self, forKey: .lastTotalTokens)
    }
}
