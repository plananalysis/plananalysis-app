import Foundation
import CoreServices

/// Recursive FSEvents watcher. Coalesced `.jsonl`-filtered callback with safe lifetime management.
public final class FileWatcher: @unchecked Sendable {
    private final class CallbackBox: @unchecked Sendable {
        private let lock = NSLock()
        private weak var target: FileWatcher?

        init(target: FileWatcher) {
            self.target = target
        }

        func fire() {
            lock.lock()
            let t = target
            lock.unlock()
            t?.emitChange()
        }

        func detach() {
            lock.lock()
            target = nil
            lock.unlock()
        }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "ai.plananalysis.fsevents", qos: .utility)
    private var stream: FSEventStreamRef?
    private var callbackBox: CallbackBox?
    private var _onChange: (@Sendable () -> Void)?

    public var onChange: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onChange
        }
        set {
            lock.lock()
            _onChange = newValue
            lock.unlock()
        }
    }

    public init() {}

    deinit { stop() }

    private func emitChange() {
        let handler = onChange
        handler?()
    }

    public func watch(directories: [URL]) {
        stop()
        let existing = directories.filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.path)
        guard !existing.isEmpty else { return }

        let box = CallbackBox(target: self)
        let retained = Unmanaged.passRetained(box).toOpaque()
        var context = FSEventStreamContext(
            version: 0,
            info: retained,
            retain: nil,
            release: { info in
                guard let info else { return }
                Unmanaged<CallbackBox>.fromOpaque(info).release()
            },
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
            guard let info, numEvents > 0 else { return }
            let paths = unsafeBitCast(eventPaths, to: NSArray.self)
            var relevant = false
            for case let path as String in paths {
                if path.hasSuffix(".jsonl") {
                    relevant = true
                    break
                }
            }
            guard relevant else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue()
            box.fire()
        }

        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            existing as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        ) else {
            Unmanaged<CallbackBox>.fromOpaque(retained).release()
            return
        }

        lock.lock()
        stream = created
        callbackBox = box
        lock.unlock()

        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
    }

    public func stop() {
        lock.lock()
        let activeStream = stream
        let activeBox = callbackBox
        stream = nil
        callbackBox = nil
        lock.unlock()

        activeBox?.detach()
        guard let activeStream else { return }
        FSEventStreamStop(activeStream)
        FSEventStreamInvalidate(activeStream)
        FSEventStreamRelease(activeStream)
    }
}
