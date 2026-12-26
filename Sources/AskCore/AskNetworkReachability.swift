#if canImport(FoundationModels) && !os(tvOS) && !os(watchOS)

import Network
import Synchronization

/// Whether the device has a network at all.
///
/// Inside the seam rather than a seam requirement: an app's own reachability
/// monitor is one more thing every adopter would have to supply, and
/// `.networkFailure` cooling the tier is the backstop when this is wrong.
nonisolated final class AskNetworkReachability: Sendable {
    private let monitor = NWPathMonitor()
    /// A `Mutex`, so the class is checked `Sendable` rather than `@unchecked`.
    private let connected = Mutex(true)

    init() {
        // `[weak self]` rather than a captured `connected`: a `Mutex` is
        // non-copyable, so it can only be borrowed, and a closure can't borrow
        // a stored property for its lifetime.
        monitor.pathUpdateHandler = { [weak self] path in
            self?.connected.withLock { $0 = path.status == .satisfied }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    deinit { monitor.cancel() }

    /// Defaults to true before the first path update: a false negative here
    /// would send a perfectly good question to the smaller model.
    var isConnected: Bool {
        connected.withLock { $0 }
    }
}

#endif
