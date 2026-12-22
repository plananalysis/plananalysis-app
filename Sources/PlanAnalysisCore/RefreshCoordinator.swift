import Foundation

public actor RefreshCoordinator {
    private let store: CursorStore
    private let deltas: DeltaStore
    private let scanner: LocalLogScanner
    private let includeRemoteUsage: Bool
    private var subscriptions: [ProviderID: Subscription] = [:]
    private var subscriptionsAt: Date?
    private var subscriptionTTL: TimeInterval = 900
    public private(set) var latest: UsageSnapshot?

    public init(
        store: CursorStore,
        deltas: DeltaStore,
        roots: ScanRoots = .default(),
        includeRemoteUsage: Bool = false,
        onProgress: (@Sendable (ScanProgress) -> Void)? = nil
    ) {
        self.store = store
        self.deltas = deltas
        self.includeRemoteUsage = includeRemoteUsage
        self.scanner = LocalLogScanner(roots: roots, onProgress: onProgress)
    }

    public func refresh(preloaded: [ProviderID: Subscription]? = nil) async -> UsageSnapshot {
        if let preloaded {
            subscriptions = preloaded
            subscriptionsAt = Date()
            subscriptionTTL = 900
        } else if subscriptionsAt == nil || Date().timeIntervalSince(subscriptionsAt!) > subscriptionTTL {
            scanner.onProgress?(ScanProgress(phase: "subscriptions"))
            let fetched = await SubscriptionScanner.scan(includeRemoteUsage: includeRemoteUsage)
            if fetched.isEmpty && !subscriptions.isEmpty {
                // Preserve prior valid subscriptions on transient failure and retry sooner.
                subscriptionTTL = 60
            } else {
                var merged = subscriptions
                for (k, v) in fetched { merged[k] = v }
                subscriptions = merged
                subscriptionTTL = fetched.isEmpty ? 60 : 900
            }
            subscriptionsAt = Date()
        }

        let storeRef = store
        let deltasRef = deltas
        let subsSnapshot = subscriptions
        var next = scanner
        next.now = Date()
        let scannerSnapshot = next

        // Execute synchronous file I/O off the actor executor.
        let snap = await Task.detached(priority: .utility) {
            scannerSnapshot.scanAll(store: storeRef, deltas: deltasRef, subscriptions: subsSnapshot)
        }.value

        latest = snap
        return snap
    }
}
