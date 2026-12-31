#if canImport(FoundationModels) && !os(tvOS) && !os(watchOS)

import FoundationModels
import Foundation
import Observation

/// Follows what Apple's models say of themselves, so the mirror hears of a
/// change nobody asked about: a model that finished downloading, Apple
/// Intelligence turned on in Settings, a quota spent by another feature.
///
/// The models are `Observable`, and "model availability can change while the
/// app is running" (Foundation Models' Xcode skill, *Apple models*), so this
/// observes them rather than reading them on a timer.
///
/// **Read again once it is listening.** Observation listens for the next change
/// only after the closure that reads has returned, so one that lands between
/// the two is heard by nobody, and `Observations`, which reads once a change,
/// never said it. A change it hears before the value is set can be read too
/// early the same way. So this listens for the value set as well as about to
/// be, and what it reports it reads after it began to listen: a change is
/// either in that reading or heard.
nonisolated enum AskModelWatch {
    /// Runs `onChange` for what `read` says first, and again each time what it
    /// says changes, until the task is cancelled. `read` reads the models'
    /// observable properties, off the caller's actor, since the first read of
    /// the on-device model can load a manifest.
    ///
    /// The first counts as a change: whoever began the watch may have read the
    /// models before it was listening. A value set again to what it was
    /// doesn't.
    @concurrent static func run<Reading: Equatable & Sendable>(
        _ read: @escaping @Sendable () -> Reading, onChange: @Sendable () async -> Void
    ) async {
        // One is enough: however many changes come meanwhile, it reads the last.
        let (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        changed.yield()
        var last: Reading?
        for await _ in changes {
            withObservationTracking(options: [.willSet, .didSet]) { _ = read() } onChange: { _ in changed.yield() }
            let reading = read()
            guard reading != last else { continue }
            last = reading
            await onChange()
        }
    }
}

/// What Private Cloud Compute's model says of itself, read together: its
/// availability and the day's quota.
nonisolated struct AskCloudReading: Equatable, Sendable {
    let unavailability: AskUnavailability?
    let isLimitReached: Bool
    let isApproachingLimit: Bool
    let resetDate: Date?
    let hasLimitIncreaseSuggestion: Bool

    init(_ model: PrivateCloudComputeLanguageModel) {
        unavailability = AskCloudProbe.reason(from: model.availability)
        let quota = model.quotaUsage
        isLimitReached = quota.isLimitReached
        isApproachingLimit = if case .belowLimit(let info) = quota.status { info.isApproachingLimit } else { false }
        resetDate = quota.resetDate
        hasLimitIncreaseSuggestion = quota.limitIncreaseSuggestion != nil
    }
}

/// One answer Private Cloud Compute's availability gave, and how long it
/// stands before the next ask reads it again.
nonisolated struct AskCloudProbe: Equatable, Sendable {
    /// When it was read, on the seam's monotonic clock.
    let at: ContinuousClock.Instant
    /// Why the tier can't serve, or nil where it can.
    let reason: AskUnavailability?

    /// Whether the answer stands at `now`: `.deviceNotEligible` for the life
    /// of the process, since it is about the hardware ("The device doesn't
    /// support Apple Intelligence", Apple's page on that case), and every
    /// other, `.available` with them, for `AppleModelSeam.reprobeInterval`.
    func stands(at now: ContinuousClock.Instant) -> Bool {
        reason == .deviceNotEligible || now - at < AppleModelSeam.reprobeInterval
    }

    /// Why the tier can't serve, as its model puts it, or nil where it can.
    static func reason(from availability: PrivateCloudComputeLanguageModel.Availability) -> AskUnavailability? {
        switch availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): .deviceNotEligible
        case .unavailable(.systemNotReady): .systemNotReady
        case .unavailable: .unknown
        }
    }
}

#endif
