#if canImport(FoundationModels) && !os(tvOS) && !os(watchOS)

package import Foundation
public import FoundationModels
import os
import Synchronization

/// The `AskModelSeam` for Apple's two tiers, on Foundation Models: one
/// availability cache, one cooldown, one quota hold, one generation gate and
/// one mirror for the process.
///
/// A host that already routes its own model calls bridges its router to
/// `AskModelSeam` instead, so its other features and Ask keep sharing one
/// cooldown and one generation gate.
///
/// **This is the only place the Private Cloud Compute model is constructed**,
/// and no request leaves it unless the host declared the entitlement
/// (`AskPrivateCloudCompute`) and the running build doesn't prove it absent
/// (`AskProcessEntitlements`). An unentitled request is a fatal trap, while
/// constructing the model and reading its availability are safe, and
/// `availability` reads `.available` without the entitlement, so the
/// declaration and the build's own entitlements are the check, not the
/// availability probe.
///
/// **Nor from a development build** (`AskDevelopmentPark`): a test host, a
/// `swift test` runner, a Debug build, a simulator or a development-signed
/// binary reads the tier as `.notEntitled` and sends it nothing (no session,
/// no prewarm, no locale probe, no context-size read), unless the run opts
/// back in: `ASK_LIVE_PCC=1` in the environment, `-ASK_LIVE_PCC YES` as a
/// launch argument, or the host's `AskDevelopmentPark.setAppOptIn(_:)`. The
/// daily quota is the developer's own.
///
/// **Nor while the host holds inference** (`AskInferenceHold`): the tiers then
/// read as a working on-device model and an unentitled Private Cloud Compute
/// without a probe, and no session is built and no generation runs.
public actor AppleModelSeam: AskModelSeam {
    private let logger: Logger
    /// The subsystem `logger` writes under, which the generation gate logs
    /// this seam's wedged generations under too.
    private let logSubsystem: String

    /// How long an availability answer is served from cache before the next
    /// ask re-probes, "available" included: only a device that isn't eligible
    /// is never asked again. A locale probe or a context-window read that
    /// couldn't say is remembered as no answer for as long.
    nonisolated public static let reprobeInterval: Duration = .seconds(60)
    /// How long Private Cloud Compute sits out after a transport failure that
    /// did not say when to come back, or a generation that said nothing
    /// through the half or more of the turn's deadline it was given, so a
    /// burst of questions on a bad connection does not wait on it every time.
    /// A rate limit that names its reset is held until then instead.
    nonisolated public static let transportCooldown: Duration = .seconds(60)

    /// The mirror this seam publishes to.
    public nonisolated let status: AskModelStatus

    /// Whether the host declared the entitlement.
    private let privateCloudCompute: AskPrivateCloudCompute
    private var cachedModel: PrivateCloudComputeLanguageModel?
    /// Every time below is on `now`, a monotonic clock, so a wall clock set
    /// back can't stretch a hold or keep a probe answer past its interval.
    /// A date the tier gives is turned into an instant once, when it is
    /// noted (`holdEnd(until:wallNow:now:)`).
    private var probe: AskCloudProbe?
    private var cooledUntil: ContinuousClock.Instant?
    /// The day's quota, spent: held until the reset the failure (or the
    /// model's quota usage) named, so no turn is spent learning it again.
    private var quotaHeldUntil: ContinuousClock.Instant?
    private var hasLoggedRefusal = false
    private var hasLoggedPark = false
    private var hasLoggedHold = false
    /// Private Cloud Compute's locale probe, by locale. See
    /// `speaksAppLanguage(_:locale:)`.
    private let localeProbes: AskSharedRead<String, Bool>
    /// Private Cloud Compute's context window. See `privateCloudWindow(of:)`.
    private let windowRead: AskSharedRead<AskTier, Int>
    /// Whether the on-device model writes a locale, by locale: a local read,
    /// so never more than kept, and kept only while it can't go stale
    /// (`onDeviceSpeaks(_:)`).
    private var onDeviceLocaleSupport: [String: Bool] = [:]
    /// The on-device model's availability when `onDeviceLocaleSupport` was
    /// read, or nil before the first read of it.
    private var onDeviceLocaleReadsUnder: SystemLanguageModel.Availability?
    /// The on-device model's availability, read off the seam's actor
    /// (`systemAvailability()`), unless a test scripts it.
    private let onDeviceAvailability: @Sendable () async -> SystemLanguageModel.Availability
    /// Whether the on-device model writes a locale, read off the seam's actor
    /// (`systemSupportsLocale(_:)`), unless a test scripts it.
    private let onDeviceSupportsLocale: @Sendable (Locale) async -> Bool
    /// The on-device model's availability as `AskModelWatch` observes it, or
    /// nil for a test's seam that watches nothing.
    private let watchedOnDevice: (@Sendable () -> SystemLanguageModel.Availability)?
    /// The watch on each tier's model (`watchModels()`), let go with the seam.
    private(set) var onDeviceWatch: Task<Void, Never>?
    private var privateCloudWatch: Task<Void, Never>?
    /// The monotonic clock the seam's holds and probe are timed on, and a
    /// wait on it.
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void
    /// The wait for the next hold to lift (`refreshWhenHoldLifts()`).
    private var holdLifts: Task<Void, Never>?
    /// Whether the host holds inference (`AskInferenceHold.isHeld`), unless a
    /// test says.
    private let inferenceHeld: @Sendable () -> Bool
    /// The refreshes begun, and the newest whose reading the mirror took. A
    /// refresh reads the tiers over several awaits, so two that overlap can
    /// finish in either order, and the older one's reading must not land
    /// over the newer's (`refreshStatus()`). The second is read and written
    /// only on the main actor, beside the mirror.
    private var refreshesBegun: UInt64 = 0
    private let newestRefreshApplied = Mutex<UInt64>(0)
    /// The generation gate on-device generations wait at:
    /// `AskGenerationGate.shared`, the process's one, unless a test gives the
    /// seam one of its own.
    let gate: AskGenerationGate
    /// How long an on-device generation may hold the generation gate before
    /// it is presumed wedged: `AskGenerationGate.holderDeadline`, unless a
    /// test shortens it.
    private let holderDeadline: Duration
    private let monitor = AskNetworkReachability()

    /// How long one of Private Cloud Compute's reads, the locale probe or the
    /// context window, may run before it is abandoned and read as no answer
    /// (`AskSharedRead`): each is a network call, made at the start of a turn,
    /// so a stalled network can't hold the turn that asked.
    nonisolated static let privateCloudReadBound: Duration = .seconds(3)

    /// The seams alive in the process. More than one is the misuse
    /// "One per process" in `AskModelSeam` warns of, which `init` logs once.
    /// An actor's statics take no default isolation.
    nonisolated private static let census = Mutex(AskSeamCensus())

    /// A seam publishing to `status`.
    ///
    /// - Parameters:
    ///   - status: the mirror the screen reads, which the seam refreshes.
    ///   - privateCloudCompute: whether the app holds
    ///     `com.apple.developer.private-cloud-compute`. Required, because a
    ///     request from a process without it is a fatal trap, and a shipped
    ///     build can't read its own entitlements: declare it only when the
    ///     app's entitlements file grants it. `.undeclared` keeps every
    ///     question on the device. `.declared` lets Private Cloud Compute
    ///     serve, except where the running build proves the entitlement
    ///     absent, which is logged once: on the Mac or in a simulator, which
    ///     read it exactly, or on a device whose provisioning profile doesn't
    ///     grant it. It doesn't serve in a development build either
    ///     (`AskDevelopmentPark`).
    ///   - logSubsystem: the subsystem the seam logs under: the domain's
    ///     `AskBrand.logSubsystem`, so its lines sit with the engine's. Its
    ///     on-device generations wait at the process's one generation gate,
    ///     as `AskGenerationGate.run` does, and one of them the gate presumes
    ///     wedged is logged under it too. Nil logs under the app's bundle
    ///     identifier.
    public init(
        status: AskModelStatus,
        privateCloudCompute: AskPrivateCloudCompute,
        logSubsystem: String? = nil
    ) {
        self.init(
            status: status, privateCloudCompute: privateCloudCompute, gate: .shared, logSubsystem: logSubsystem,
            watchedOnDevice: { SystemLanguageModel.default.availability }
        )
    }

    /// A seam waiting at `gate`, whose on-device reads, clock and holder
    /// deadline are given: `AskGenerationGate.shared` and the system's in the
    /// public initializer, a test's here. It watches the on-device model only
    /// where it is given `watchedOnDevice`.
    init(
        status: AskModelStatus,
        privateCloudCompute: AskPrivateCloudCompute,
        gate: AskGenerationGate,
        logSubsystem: String? = nil,
        holderDeadline: Duration = AskGenerationGate.holderDeadline,
        onDeviceAvailability: @escaping @Sendable () async -> SystemLanguageModel.Availability = {
            await AppleModelSeam.systemAvailability()
        },
        onDeviceSupportsLocale: @escaping @Sendable (Locale) async -> Bool = {
            await AppleModelSeam.systemSupportsLocale($0)
        },
        watchedOnDevice: (@Sendable () -> SystemLanguageModel.Availability)? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        inferenceHeld: @escaping @Sendable () -> Bool = { AskInferenceHold.isHeld }
    ) {
        self.status = status
        self.inferenceHeld = inferenceHeld
        self.privateCloudCompute = privateCloudCompute
        self.gate = gate
        self.holderDeadline = holderDeadline
        self.onDeviceAvailability = onDeviceAvailability
        self.onDeviceSupportsLocale = onDeviceSupportsLocale
        self.watchedOnDevice = watchedOnDevice
        self.now = now
        self.sleep = sleep
        let subsystem = AskBrand.subsystem(logSubsystem)
        self.logSubsystem = subsystem
        let logger = Logger(subsystem: subsystem, category: "seam")
        self.logger = logger
        let memory = Self.reprobeInterval
        localeProbes = AskSharedRead(
            label: "locale probe for privateCloud", bound: Self.privateCloudReadBound, failureMemory: memory,
            logger: logger
        )
        windowRead = AskSharedRead(
            label: "context size read for privateCloud", bound: Self.privateCloudReadBound, failureMemory: memory,
            logger: logger
        )
        if Self.census.withLock({ $0.arrive() }) {
            logger.fault("""
                a second AppleModelSeam is alive in this process — one seam per process: two run two \
                cooldowns and two quota holds against one Private Cloud Compute
                """)
        }
    }

    deinit {
        onDeviceWatch?.cancel()
        privateCloudWatch?.cancel()
        holdLifts?.cancel()
        Self.census.withLock { $0.leave() }
    }

    /// A seam with a new mirror, for a caller with none of its own yet.
    /// `init(status:privateCloudCompute:logSubsystem:)` says what to declare.
    @MainActor
    public static func make(
        privateCloudCompute: AskPrivateCloudCompute,
        logSubsystem: String? = nil
    ) -> AppleModelSeam {
        AppleModelSeam(status: AskModelStatus(), privateCloudCompute: privateCloudCompute, logSubsystem: logSubsystem)
    }

    // MARK: - Tier states

    /// The on-device model's state, then Private Cloud Compute's: the device
    /// first, so a turn runs there wherever it can serve, and Private Cloud
    /// Compute takes one only when the device can't, or when the device's
    /// window can't hold it (house rule 1). Apple's "Adding server-side
    /// intelligence with Private Cloud Compute": "Start with the on-device
    /// model … If you determine your feature needs more reasoning capability
    /// or context size, then use PCC." Its quota is a limit per day; the
    /// device's is none.
    ///
    /// Read in that order too, so Private Cloud Compute's holds, read after
    /// its locale probe, the slow read, are the last thing read.
    public func tierStates() async -> [AskTierState] {
        if isHeld() { return Self.heldStates }
        let device = await onDeviceState()
        return [device, await privateCloudState()]
    }

    /// The tiers while the host holds inference, read from nothing: the
    /// on-device model as one that is ready and writes the app's language,
    /// Private Cloud Compute as a build that may not reach it. So the screen
    /// shows what a reader with a working model sees, in any language and on
    /// any simulator, with no availability, language or quota read behind it.
    nonisolated static let heldStates: [AskTierState] = [
        AskTierState(tier: .onDevice, speaksLanguage: true),
        AskTierState(tier: .privateCloud, speaksLanguage: true, unavailability: .notEntitled)
    ]

    /// `AskInferenceHold`, with the hold logged once per seam, so a
    /// developer wondering why Ask builds nothing finds the reason in the log.
    private func isHeld() -> Bool {
        guard inferenceHeld() else { return false }
        if !hasLoggedHold {
            hasLoggedHold = true
            logger.notice("inference held by the host (AskInferenceHold): no probe, no session, no generation")
        }
        return true
    }

    private func privateCloudState() async -> AskTierState {
        guard mayReachPrivateCloud() else {
            return AskTierState(tier: .privateCloud, speaksLanguage: true, unavailability: .notEntitled)
        }
        guard monitor.isConnected else {
            return AskTierState(tier: .privateCloud, speaksLanguage: true, unavailability: .offline)
        }
        let unavailability = probedUnavailability()
        let available = unavailability == nil
        // The locale probe first, the one await: it can take up to
        // `privateCloudReadBound`, and the holds read after it, in one
        // stretch, so a quota or a cooldown noted while it ran is in the
        // state rather than missed, and the turn isn't spent learning it.
        let speaksLanguage = available ? Self.speaksLanguage(probed: await speaksAppLanguage(.privateCloud)) : true
        var quotaReached = isQuotaHeld
        if available, let model = model() {
            quotaReached = quotaReached || model.quotaUsage.isLimitReached
        }
        return AskTierState(
            tier: .privateCloud,
            speaksLanguage: speaksLanguage,
            quotaReached: quotaReached,
            isCooled: isHeld(cooledUntil),
            unavailability: unavailability
        )
    }

    /// Whether anything may go to Private Cloud Compute: the host declared the
    /// entitlement, the build doesn't prove it absent
    /// (`AskProcessEntitlements.privateCloudComputeRefusal(_:reading:)`), and
    /// the process isn't parked. Every read and request of the tier asks this
    /// first.
    ///
    /// The entitlement is weighed before the park, so the reason logged is the
    /// one that would still hold in a shipped build.
    private func mayReachPrivateCloud() -> Bool {
        if let refusal = AskProcessEntitlements.privateCloudComputeRefusal(
            privateCloudCompute, reading: AskProcessEntitlements.privateCloudComputeReading
        ) {
            if !hasLoggedRefusal {
                hasLoggedRefusal = true
                logger.notice("private cloud not entitled: \(refusal, privacy: .public)")
            }
            return false
        }
        return !isParked()
    }

    /// `AskDevelopmentPark`, with its reason logged once per seam, so a
    /// developer wondering why Ask answers on the device finds it in the log.
    private func isParked() -> Bool {
        guard let reason = AskDevelopmentPark.reason else { return false }
        if !hasLoggedPark {
            hasLoggedPark = true
            logger.info("private cloud parked: \(reason, privacy: .public) — \(AskDevelopmentPark.optInKey, privacy: .public)=1 opts in")
        }
        return true
    }

    private var isQuotaHeld: Bool {
        isHeld(quotaHeldUntil)
    }

    /// Whether a hold lifting at `until` is still on.
    private func isHeld(_ until: ContinuousClock.Instant?) -> Bool {
        (until.map { $0 > now() }) ?? false
    }

    /// Whether Private Cloud Compute is cooling down, and whether its spent
    /// quota is held. Test-facing: the tier's state reads both only where the
    /// tier may be reached, which no test process may.
    var holds: (isCooled: Bool, isQuotaHeld: Bool) {
        (isHeld(cooledUntil), isQuotaHeld)
    }

    private func onDeviceState() async -> AskTierState {
        let locale = Self.appLocale
        let availability = await onDeviceAvailability()
        keepLocaleReads(under: availability)
        switch availability {
        case .available:
            return AskTierState(tier: .onDevice, speaksLanguage: await onDeviceSpeaks(locale))
        case .unavailable(let why):
            let reason = Self.reason(from: why)
            // Only a model that says it is not ready is asked about the
            // language: that is the reason iOS gives for a language it cannot
            // write. Asked about the app's language, which the answer would be
            // written in, and about the system's (`Locale.current`) where the
            // two differ, since the system, not the app, said not ready: the
            // model not writing either is the language, not a download.
            var speaks = true
            if reason == .modelNotReady {
                speaks = await onDeviceSpeaks(locale)
                if speaks, locale.identifier != Locale.current.identifier {
                    speaks = await onDeviceSpeaks(.current)
                }
            }
            return Self.unavailableOnDeviceState(reason, speaksAppLanguage: speaks)
        @unknown default:
            return AskTierState(tier: .onDevice, speaksLanguage: true, unavailability: .unknown)
        }
    }

    /// The on-device model's availability, read off the seam's actor: the
    /// first read can load a manifest, and the seam's other callers needn't
    /// wait on it. `@concurrent` rather than a detached task, so the read keeps
    /// its caller's priority and cancellation.
    @concurrent nonisolated private static func systemAvailability() async -> SystemLanguageModel.Availability {
        SystemLanguageModel.default.availability
    }

    nonisolated static func reason(from why: SystemLanguageModel.Availability.UnavailableReason) -> AskUnavailability {
        switch why {
        case .appleIntelligenceNotEnabled: return .appleIntelligenceOff
        case .deviceNotEligible: return .deviceNotEligible
        case .modelNotReady: return .modelNotReady
        @unknown default: return .unknown
        }
    }

    /// The on-device tier when the model says it is unavailable.
    ///
    /// **"Not ready" in a language the model doesn't write means the
    /// language.** On an iOS 27 simulator, the demo launched in Hebrew read
    /// not ready twice, six minutes apart, while English answered on the same
    /// simulator in between. Under a Hebrew locale, the Mac reports the model
    /// `.available` with `supportsLocale` false, which `askUnavailability`
    /// reads as `.languageNotSupported`. Taken at its word, iOS would have the
    /// screen tell a Hebrew reader that Apple Intelligence is still
    /// downloading, a download that never finishes.
    ///
    /// Only `.modelNotReady` is re-read. Apple Intelligence turned off, or a
    /// device that cannot run it, is the first thing to fix in any language.
    nonisolated static func unavailableOnDeviceState(
        _ reason: AskUnavailability, speaksAppLanguage: Bool
    ) -> AskTierState {
        guard reason == .modelNotReady, !speaksAppLanguage else {
            return AskTierState(tier: .onDevice, speaksLanguage: true, unavailability: reason)
        }
        return AskTierState(tier: .onDevice, speaksLanguage: false, unavailability: .languageNotSupported)
    }

    /// Why Private Cloud Compute's model says it can't serve, or nil where it
    /// can: read again once the last answer no longer stands
    /// (`AskCloudProbe.stands(at:)`), and logged when it isn't what it was.
    /// `.notEntitled` where the tier may not be reached, which is never kept: a
    /// development build can opt in while it runs (`AskDevelopmentPark`).
    private func probedUnavailability() -> AskUnavailability? {
        let now = now()
        if let probe, probe.stands(at: now) { return probe.reason }
        guard let model = model() else { return .notEntitled }
        let read = AskCloudProbe(at: now, reason: AskCloudProbe.reason(from: model.availability))
        if probe == nil || probe?.reason != read.reason {
            // "available" for no reason, so a healthy process's one line doesn't
            // read as the `unknown` an unnamed reason logs.
            logger.info("private cloud availability: \(read.reason.map { String(describing: $0) } ?? "available", privacy: .public)")
        }
        probe = read
        return read.reason
    }

    /// The model, constructed once, and only where the host declared the
    /// entitlement, the build doesn't prove it absent and the process isn't
    /// parked for development (`mayReachPrivateCloud()`). Every Private Cloud
    /// Compute read and request goes through here, which is how a process
    /// that fails any of those checks sends it nothing.
    private func model() -> PrivateCloudComputeLanguageModel? {
        guard mayReachPrivateCloud() else { return nil }
        if let cachedModel { return cachedModel }
        let model = PrivateCloudComputeLanguageModel()
        cachedModel = model
        return model
    }

    /// Private Cloud Compute's model says something new of itself: what it
    /// said before no longer stands, and the mirror takes the new reading.
    private func privateCloudChanged() async {
        probe = nil
        await refreshStatus()
    }

    /// Watches the models from the first refresh on, so a download that ends
    /// takes "still downloading" off the screen without a question being
    /// asked: Private Cloud Compute's only where it may be reached
    /// (`model()`), and neither while the host holds inference. A seam whose
    /// mirror was never asked for, as one a host's seam wraps and publishes
    /// for, watches nothing.
    private func watchModels() {
        guard !isHeld() else { return }
        if onDeviceWatch == nil, let watchedOnDevice {
            let changed: @Sendable () async -> Void = { [weak self] in await self?.refreshStatus() }
            onDeviceWatch = Task { await AskModelWatch.run(watchedOnDevice, onChange: changed) }
        }
        if privateCloudWatch == nil, let model = model() {
            let changed: @Sendable () async -> Void = { [weak self] in await self?.privateCloudChanged() }
            privateCloudWatch = Task { await AskModelWatch.run({ AskCloudReading(model) }, onChange: changed) }
        }
    }

    /// Whether the tier can write in the app's language (`appLocale`): nil
    /// when Private Cloud Compute's probe threw, ran past its bound, or did
    /// either within the last `reprobeInterval`, and so could not say.
    ///
    /// **Private Cloud Compute's probe is a network call**, so it goes through
    /// `AskSharedRead`, keyed by locale: one probe at a time however many
    /// callers overlap, an answer kept for the process (it changes with the
    /// OS, not with the minute), and no probe running past
    /// `privateCloudReadBound`. Keyed on the locale because the parameter
    /// exists to make the non-English path testable, and a single key hands
    /// the second locale the first one's answer.
    ///
    /// **A probe that couldn't say is not an answer**: it is never kept, only
    /// remembered as no answer for `reprobeInterval`, as a transient
    /// availability probe is, and each caller reads "could not say" its own
    /// way. The tier's state keeps the tier (`speaksLanguage(probed:)`) — a
    /// network blip must neither take Private Cloud Compute out of
    /// `askServableTiers` nor tell the reader their language is unsupported,
    /// which no Try Again gets past. The answer language degrades to English
    /// (`answerLanguage(for:probed:)`) rather than spend a request that bounces
    /// `unsupportedLanguageOrLocale`, which reaches `.modelUnavailable` and
    /// does not hand down.
    ///
    /// **English is not asked about** (`skipsPrivateCloudLocaleProbe`): the
    /// probe is a network call made just to open Ask, once per process, and
    /// English is the one answer that has never been in doubt.
    private func speaksAppLanguage(_ tier: AskTier, locale: Locale = AppleModelSeam.appLocale) async -> Bool? {
        switch tier {
        case .privateCloud:
            if Self.skipsPrivateCloudLocaleProbe(locale) { return true }
            guard let model = model() else { return false }
            return await localeProbes.value(for: locale.identifier) {
                try await Self.supportsLocale(locale, on: model)
            }
        case .onDevice:
            return await onDeviceSpeaks(locale)
        }
    }

    /// Whether the on-device model writes `locale`: a local read, but off the
    /// seam's actor (`systemSupportsLocale(_:)`), kept while it can't go
    /// stale.
    ///
    /// **A "no" read while the model isn't available is read again.** A
    /// model still downloading its assets can say no to a language it will
    /// write once they are in, and kept, that no would read as
    /// `.languageNotSupported`, which no Try Again gets past, until the app
    /// relaunched. A "yes" is kept, and so is a "no" from a model that is
    /// available (the Mac under a Hebrew locale), until the model's
    /// availability changes (`keepLocaleReads(under:)`).
    private func onDeviceSpeaks(_ locale: Locale) async -> Bool {
        if let kept = onDeviceLocaleSupport[locale.identifier] { return kept }
        let readUnder = onDeviceLocaleReadsUnder
        let supported = await onDeviceSupportsLocale(locale)
        // Unless the availability changed while the read ran: then the read
        // belongs to neither.
        if onDeviceLocaleReadsUnder == readUnder, supported || readUnder == .available {
            onDeviceLocaleSupport[locale.identifier] = supported
        }
        return supported
    }

    /// Drop the locale reads kept when the on-device model's availability is
    /// no longer the one they were read under: a download that finished, or
    /// one that began, can change which languages the model writes.
    private func keepLocaleReads(under availability: SystemLanguageModel.Availability) {
        guard onDeviceLocaleReadsUnder != availability else { return }
        onDeviceLocaleReadsUnder = availability
        onDeviceLocaleSupport = [:]
    }

    /// Private Cloud Compute's locale probe, run off the seam's actor.
    @concurrent nonisolated private static func supportsLocale(
        _ locale: Locale, on model: PrivateCloudComputeLanguageModel
    ) async throws -> Bool {
        try await model.supportsLocale(locale)
    }

    /// The on-device model's locale read, off the seam's actor, where its
    /// availability read is too: the first read of the model's languages can
    /// load a manifest.
    @concurrent nonisolated private static func systemSupportsLocale(_ locale: Locale) async -> Bool {
        SystemLanguageModel.default.supportsLocale(locale)
    }

    /// The language the app runs in, as the locale the tiers are asked about
    /// and the answer is written in: the main bundle's first preferred
    /// localization, the language AskUI's text and the host's are in.
    ///
    /// **Not the system's.** An app that doesn't ship the system's language
    /// runs in another. Asked about the system's, a tier that couldn't write
    /// it would take Ask down, with a line in the app's language saying the
    /// language wasn't supported.
    nonisolated static var appLocale: Locale {
        appLocale(preferredLocalizations: Bundle.main.preferredLocalizations, current: .current)
    }

    /// `appLocale`, from the bundle's preferred localizations and the system's
    /// locale. The system's locale when it is in the app's language and
    /// script, since it is the more exact of the two: it carries the region a
    /// "pt" localization is read in. The system's too when the bundle names
    /// nothing, or only `Base`, which is no language.
    nonisolated static func appLocale(preferredLocalizations: [String], current: Locale) -> Locale {
        guard let tag = preferredLocalizations.first, tag != "Base" else { return current }
        let app = likelyLanguage(tag)
        let system = likelyLanguage(current.language.maximalIdentifier)
        if app.languageCode == system.languageCode, app.script == system.script { return current }
        return Locale(identifier: tag)
    }

    nonisolated static func skipsPrivateCloudLocaleProbe(_ locale: Locale) -> Bool {
        locale.language.languageCode?.identifier == "en"
    }

    /// Whether a tier's state says it writes the app's language, from what its
    /// locale probe said — nil when the probe couldn't say. A probe that threw
    /// or stalled said nothing about the language, so it takes nothing out:
    /// the turn finds out whether the network is there, and an unreachable
    /// tier hands down or can be tried again, where "language not supported"
    /// can do neither.
    nonisolated static func speaksLanguage(probed: Bool?) -> Bool {
        probed ?? true
    }

    /// The English name of the language the app runs in (`appLocale`), when
    /// `tier`'s locale probe confirmed the tier writes it. Nil for English,
    /// which needs no probe, and nil when the probe said no or couldn't say,
    /// so the answer is written in English.
    public func answerLanguage(for tier: AskTier) async -> String? {
        // Asked only to build a session, which a held process never does: no
        // locale probe for it either.
        if isHeld() { return nil }
        return await answerLanguage(for: tier, locale: Self.appLocale)
    }

    /// `answerLanguage(for:)` for a given locale. `AskEvaluations` asks it for
    /// the reader a test question is asked for (`AskSample.locale`).
    package func answerLanguage(for tier: AskTier, locale: Locale) async -> String? {
        // English is asked for by asking for nothing, and needs no probe.
        guard let code = locale.language.languageCode?.identifier, code != "en" else { return nil }
        return Self.answerLanguage(for: locale, probed: await speaksAppLanguage(tier, locale: locale))
    }

    /// The answer language, given what the locale probe said: the language's
    /// name only when the probe confirmed the tier writes it. A probe that said
    /// no, or couldn't say, degrades the answer to English rather than spend a
    /// request that bounces `unsupportedLanguageOrLocale`.
    nonisolated static func answerLanguage(for locale: Locale, probed: Bool?) -> String? {
        probed == true ? languageName(for: locale) : nil
    }

    /// The English name of the locale's language, or nil for English — with
    /// whatever the language's name alone leaves open, and nothing else.
    ///
    /// The script, when it is not the one the language, or the language in
    /// that region, is usually written in: "Chinese" alone can come back
    /// Simplified to a reader of Traditional. The region, when it is not the
    /// one the language and script imply: Portuguese in Portugal, French in
    /// Canada. So French stays "French", Brazilian Portuguese "Portuguese" and
    /// Simplified Chinese "Chinese". Built from the locale's language rather
    /// than its identifier, which can also carry a calendar or a region
    /// override that no answer is written in.
    nonisolated package static func languageName(for locale: Locale) -> String? {
        let language = likelyLanguage(locale.language.maximalIdentifier)
        guard let code = language.languageCode?.identifier, code != "en" else { return nil }
        var tag = code
        if let script = language.script?.identifier, let region = language.region?.identifier {
            if likelyLanguage(code).script?.identifier != script
                || likelyLanguage("\(code)-\(region)").script?.identifier != script {
                tag += "-\(script)"
            }
            if likelyLanguage("\(code)-\(script)").region?.identifier != region {
                tag += "-\(region)"
            }
        }
        let english = Locale(identifier: "en")
        return english.localizedString(forIdentifier: tag) ?? english.localizedString(forLanguageCode: code)
    }

    /// A language tag with the script and region it most likely means filled
    /// in: "zh" is Simplified Chinese in China, "zh-Hant" Traditional Chinese
    /// in Taiwan, "pt" Portuguese in Brazil.
    nonisolated private static func likelyLanguage(_ tag: String) -> Locale.Language {
        Locale.Language(identifier: Locale.Language(identifier: tag).maximalIdentifier)
    }

    // MARK: - Sessions

    /// A session on `tier`, wrapped in `AppleAskSession`, with a planner on the
    /// same model for the grounded retry. Nil when Private Cloud Compute may
    /// not be reached (undeclared, proved absent or parked), the on-device
    /// model isn't available, or the host holds inference. On device, an
    /// answer is capped at 1,024 tokens and a plan at 256
    /// (`AppleAskSession.onDeviceAnswerCap` and
    /// `onDevicePlanCap`, which say what reaching each does); Private Cloud
    /// Compute's sessions have no cap. A request that fails leaves either's
    /// transcript as it was, which the framework does by itself
    /// (`AppleAskSession.makeLanguageModelSession(model:tools:instructions:)`).
    /// On either tier a session with a tool
    /// to call, on a model that calls tools, is built from
    /// `AskToolCallingProfile`, so it holds a request to the tool calling the
    /// engine asks.
    public func makeSession(
        tier: AskTier,
        tools: [any Tool],
        instructions: String
    ) async throws -> AskSessionBox? {
        // The planner factory is bound to the SAME model the session runs on.
        // Building it here rather than inside `AppleAskSession` is what keeps
        // this the only place the Private Cloud Compute model is constructed,
        // and stops a Private Cloud Compute turn's grounded retry from planning
        // on the on-device model, which is a different model answering half the
        // question and a generation the generation gate never saw.
        if isHeld() { return nil }
        switch tier {
        case .privateCloud:
            guard let model = model() else { return nil }
            let window = await privateCloudWindow(of: model)
            // From `AskToolCallingProfile` where there is a tool to call, as
            // on device: one profile, its model the tier's, as Apple's
            // Origami sample builds every mode from one `DynamicProfile` and
            // picks the model per profile (`.model(serverModel)`).
            let (session, toolCalls) = AppleAskSession.makeLanguageModelSession(
                model: model, tools: tools, instructions: instructions
            )
            return AskSessionBox(
                session: AppleAskSession(
                    session: session,
                    toolCalls: toolCalls,
                    contextSize: window,
                    answerCap: nil,
                    planCap: nil,
                    noteFailure: { [weak self] error in await self?.noteFailure(error) },
                    makePlanner: { planInstructions in
                        LanguageModelSession(model: model, instructions: planInstructions)
                    }
                ),
                tier: tier
            )
        case .onDevice:
            return await Self.makeOnDeviceSession(tools: tools, instructions: instructions)
        }
    }

    /// An on-device session, built off the seam's actor, as the model's
    /// availability is read (`systemAvailability()`): this reads the model's availability
    /// again before it builds.
    @concurrent nonisolated private static func makeOnDeviceSession(
        tools: [any Tool], instructions: String
    ) async -> AskSessionBox? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        // From `AskToolCallingProfile` where there is a tool to call, so the
        // engine can ask a request to call one before it answers
        // (`AskGenerationRequest.requiresToolCall`).
        let (session, toolCalls) = AppleAskSession.makeLanguageModelSession(
            model: SystemLanguageModel.default, tools: tools, instructions: instructions
        )
        // Capped, where Private Cloud Compute's session is not: a runaway
        // answer in an 8,192-token window reaches the overflow that throws the
        // turn away (`AskContinuation.onDeviceAnswerCap`).
        return AskSessionBox(
            session: AppleAskSession(
                session: session,
                toolCalls: toolCalls,
                counter: onDeviceCounter(tools: tools, instructions: instructions),
                contextSize: SystemLanguageModel.default.contextSize,
                answerCap: AskContinuation.onDeviceAnswerCap,
                planCap: AskContinuation.onDevicePlanCap
            ) { planInstructions in
                LanguageModelSession(model: SystemLanguageModel.default, instructions: planInstructions)
            },
            tier: .onDevice
        )
    }

    /// How an on-device session built with `tools` and `instructions` counts
    /// its tokens: with the model's own tokenizer, which needs no session
    /// ("Managing the context window", *Understand tokens and the context
    /// window*: "Use `tokenCount(for:)` to understand how many tokens your
    /// prompt, instruction, or tool uses"), off the caller's actor. Its
    /// fixed cost is counted once a process for each set of instructions,
    /// tools, their arguments' schemas included, and reply shape (`onDeviceFixedCosts`), and an exchange each
    /// time, since every one differs.
    nonisolated static func onDeviceCounter(tools: [any Tool], instructions: String) -> AskTokenCounter {
        AskTokenCounter(
            fixedCost: { shape in
                let key = AskFixedCostKey(instructions: instructions, tools: tools, shape: shape)
                return await onDeviceFixedCosts.value(for: key) {
                    try await countFixedCost(tools: tools, instructions: instructions, shape: shape)
                }
            },
            entries: { entries in await countTokens(of: entries) }
        )
    }

    /// The on-device fixed costs counted so far, by the instructions, the
    /// tools and the shape they were counted for: shared while a count runs,
    /// kept for the process once it answers, and read again the next time
    /// where it failed (`AskSharedRead`). Static, as `makeOnDeviceSession`
    /// is: the counts are the model's, not a seam's.
    nonisolated private static let onDeviceFixedCosts = AskSharedRead<AskFixedCostKey, Int>(
        label: "fixed token cost count for onDevice", bound: .seconds(5), failureMemory: .zero
    )

    /// The instructions, the tools and `shape`'s schema, counted by the
    /// on-device model: "every session interaction with the model consumes
    /// input and output tokens from this window. This includes all prompts,
    /// instructions, tool definitions and their input and output, generable
    /// type schemas, and all of the model's responses" ("Managing the context
    /// window").
    @concurrent nonisolated private static func countFixedCost(
        tools: [any Tool], instructions: String, shape: AskReplyShape
    ) async throws -> Int {
        let model = SystemLanguageModel.default
        let schema = switch shape {
        case .full: AskReply.generationSchema
        case .prose: AskProseReply.generationSchema
        }
        var cost = try await model.tokenCount(for: Instructions(instructions))
        cost += try await model.tokenCount(for: schema)
        if !tools.isEmpty { cost += try await model.tokenCount(for: tools) }
        return cost
    }

    /// `entries`' tokens, counted by the on-device model, or nil where the
    /// count throws.
    @concurrent nonisolated private static func countTokens(of entries: [Transcript.Entry]) async -> Int? {
        try? await SystemLanguageModel.default.tokenCount(for: entries)
    }

    /// Private Cloud Compute's context window, read once for the process.
    ///
    /// **Here, and not per turn.** The window is a property of the model, not
    /// of the minute, so one read serves every session the process builds.
    /// Read per turn, it would be an `async throws` read awaited before each
    /// follow-up's first token.
    ///
    /// A network call, so it is shared, bounded and remembered as the locale
    /// probe is (`AskSharedRead`). A read that couldn't say is not an answer
    /// and is never kept: the session is built without a window, and its turn
    /// count is then the only budget, which is what `maxTurns` is for.
    private func privateCloudWindow(of model: PrivateCloudComputeLanguageModel) async -> Int? {
        await windowRead.value(for: .privateCloud) { try await Self.contextSize(of: model) }
    }

    /// Private Cloud Compute's context window, read off the seam's actor.
    @concurrent nonisolated private static func contextSize(
        of model: PrivateCloudComputeLanguageModel
    ) async throws -> Int {
        try await model.contextSize
    }

    // MARK: - Cooldown, generation gate, mirror

    /// Cools Private Cloud Compute for `transportCooldown`, never shortening a
    /// hold already running, and republishes the mirror now and again when the
    /// hold lifts. An on-device failure changes nothing: that tier has no
    /// transport to cool.
    public func noteTransportFailure(on tier: AskTier) async {
        guard tier == .privateCloud else { return }
        let now = now()
        // Never shorter than a hold already running: the engine reports a rate
        // limit here too, after the session has already held the tier until
        // the reset the limit named (`noteFailure(_:)`).
        cooledUntil = Self.extendedHold(cooledUntil, to: now + Self.transportCooldown, now: now)
        let held = (cooledUntil ?? now) - now
        logger.notice("transport failure — cooling private cloud for \(held.components.seconds, privacy: .public)s")
        refreshWhenHoldLifts()
        await refreshStatus()
    }

    /// A Private Cloud Compute failure that says when the tier can be tried
    /// again, reported by the sessions this seam built: the raw error, before
    /// the engine triages it into an `AskError` that has no room for a date.
    ///
    /// A spent quota holds the tier until the day's reset, from the error or
    /// else from the model's quota usage: the turn it failed hands down on its
    /// own, and every turn after it would otherwise try Private Cloud Compute
    /// first and learn it again. A rate limit that named its reset cools the
    /// tier until then rather than for the minute an unannounced fault gets.
    /// Neither ever shortens a hold already running, nor runs past
    /// `longestHold`.
    func noteFailure(_ error: any Error) async {
        guard let retry = AskTriage.retryAfter(from: error) else { return }
        let now = now()
        let wallNow = Date.now
        switch retry {
        case .quotaReached(let resetDate):
            let reset = Self.quotaReset(fromError: resetDate, fromUsage: model()?.quotaUsage.resetDate)
            quotaHeldUntil = Self.extendedHold(
                quotaHeldUntil, to: Self.holdEnd(until: reset, wallNow: wallNow, now: now), now: now
            )
            logger.notice("quota reached — holding private cloud until its reset")
        case .rateLimited(let until):
            cooledUntil = Self.extendedHold(
                cooledUntil, to: Self.holdEnd(until: until, wallNow: wallNow, now: now), now: now
            )
            logger.notice("rate limited — cooling private cloud until the reset it named")
        }
        // The hold is set; the mirror's refresh goes beside the turn whose
        // stream is about to throw, since it can wait on Private Cloud
        // Compute's probes and the hand-down shouldn't. The engine chose the
        // fallback from the turn's first read of the tiers.
        Task { [weak self] in await self?.refreshStatus() }
        refreshWhenHoldLifts()
    }

    /// Republish the mirror when the next hold lifts, so the tier caption
    /// comes back on its own rather than waiting for the next question. One
    /// wait at a time, for the cooldown or the quota's hold, whichever lifts
    /// first: a hold begun or lengthened replaces it.
    private func refreshWhenHoldLifts() {
        holdLifts?.cancel()
        holdLifts = nil
        let now = now()
        guard let next = [cooledUntil, quotaHeldUntil].compactMap(\.self).filter({ $0 > now }).min() else { return }
        let lifted: @Sendable () async -> Void = { [weak self] in await self?.holdLifted() }
        holdLifts = Task { [sleep] in
            // A cancelled wait was replaced, and the one that replaced it
            // refreshes.
            do { try await sleep(next - now) } catch { return }
            await lifted()
        }
    }

    /// The hold waited for has lifted: wait for the other, if it is on, and
    /// publish. The wait lets go of this task first, so a hold begun while it
    /// publishes doesn't cancel the reads.
    private func holdLifted() async {
        holdLifts = nil
        refreshWhenHoldLifts()
        await refreshStatus()
    }

    /// The later of a hold already running and a proposed one. A proposed end
    /// already past holds nothing; a running hold is never shortened.
    nonisolated static func extendedHold(
        _ current: ContinuousClock.Instant?, to proposed: ContinuousClock.Instant?, now: ContinuousClock.Instant
    ) -> ContinuousClock.Instant? {
        guard let proposed, proposed > now else { return current }
        guard let current, current > proposed else { return proposed }
        return current
    }

    /// The longest a hold runs, whatever date the tier gave: a day, the span
    /// of the daily quota a hold exists for. A date further off is a clock or
    /// a server gone wrong, and held to it, Private Cloud Compute would sit
    /// out the life of the process. Past it, a quota still spent is still
    /// excluded by the model's own quota usage.
    nonisolated static let longestHold: Duration = .seconds(24 * 60 * 60)

    /// When a hold to `date` lifts, on the monotonic clock: `date`'s distance
    /// from the wall clock now, counted from `now`, and no further than
    /// `longestHold`. Nil for no date, a date already past, and one that is
    /// no number.
    nonisolated static func holdEnd(
        until date: Date?, wallNow: Date, now: ContinuousClock.Instant
    ) -> ContinuousClock.Instant? {
        guard let date else { return nil }
        let seconds = date.timeIntervalSince(wallNow)
        guard !seconds.isNaN, seconds > 0 else { return nil }
        // Compared as seconds before any `Duration` is made of them: one made
        // of an infinite or vast number traps.
        guard seconds < Double(longestHold.components.seconds) else { return now + longestHold }
        return now + .seconds(seconds)
    }

    /// The wall-clock date a hold lifts at, which the quota banner shows: the
    /// hold's distance on the monotonic clock, from the wall clock now.
    nonisolated static func wallDate(
        of instant: ContinuousClock.Instant, wallNow: Date, now: ContinuousClock.Instant
    ) -> Date {
        let left = instant - now
        return wallNow.addingTimeInterval(
            Double(left.components.seconds) + Double(left.components.attoseconds) * 1e-18
        )
    }

    /// When a spent quota comes back: the failure's own date, else the one the
    /// model's quota usage reports. Nil when neither says, and then the tier is
    /// held no longer than the quota usage keeps reporting the limit.
    nonisolated static func quotaReset(fromError: Date?, fromUsage: Date?) -> Date? {
        fromError ?? fromUsage
    }

    /// An on-device generation waits its turn at the process's one generation
    /// gate, first in, first out; a Private Cloud Compute one runs at once.
    /// One presumed wedged is logged under the seam's subsystem, beside its
    /// other lines.
    ///
    /// While the host holds inference, neither tier's runs: this throws
    /// `AskInferenceHold.HeldError`.
    ///
    /// **`body` runs on no actor**, the seam's included. An engine's snapshot
    /// loop runs inside it, and on the seam's actor every engine's reads of
    /// the tiers, the mirror's refreshes and the failures its sessions note
    /// would queue behind each snapshot's work.
    public func withGeneration<T: Sendable>(
        onDevice: Bool,
        _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await Self.generate(
            onDevice: onDevice, held: isHeld(), gate: gate, deadline: holderDeadline,
            logSubsystem: logSubsystem, body
        )
    }

    /// `withGeneration`'s body, at the generation gate when `onDevice` or
    /// `held` says so, run off the seam's actor.
    @concurrent nonisolated private static func generate<T: Sendable>(
        onDevice: Bool,
        held: Bool,
        gate: AskGenerationGate,
        deadline: Duration,
        logSubsystem: String,
        _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        guard onDevice || held else { return try await body() }
        return try await AskGenerationGate.run(
            gate: gate, deadline: deadline, logSubsystem: logSubsystem, held: held
        ) { try await body() }
    }

    /// Reads every tier's state and Private Cloud Compute's quota, and
    /// publishes them to `status`.
    ///
    /// **The newest reading wins, not the last to finish.** The read awaits
    /// the tiers' probes, so a refresh begun before a cooldown can finish
    /// after one begun since, and its reading would name a tier the cooldown
    /// had just excluded until the next refresh. So each refresh takes a
    /// number before it reads, and the mirror takes a reading only when no
    /// newer refresh's has landed: checked on the main actor, in the same
    /// step as the apply, since the two hops there can land in either order
    /// too.
    public func refreshStatus() async {
        watchModels()
        refreshesBegun &+= 1
        let refresh = refreshesBegun
        let states = await tierStates()
        var snapshot = Self.snapshot(from: states)
        // `model()` is nil in a parked or unentitled process, so a development
        // build, and a host that declared no entitlement, reads no quota either;
        // nor does a held one, which reads no model at all.
        if !isHeld(), let model = model() {
            let quota = AskCloudReading(model)
            let held = isQuotaHeld
            snapshot.quotaReached = quota.isLimitReached || held
            snapshot.quotaApproaching = !held && quota.isApproachingLimit
            let heldUntil = held ? quotaHeldUntil.map { Self.wallDate(of: $0, wallNow: .now, now: now()) } : nil
            snapshot.resetDate = quota.resetDate ?? heldUntil
            snapshot.hasLimitIncreaseSuggestion = quota.hasLimitIncreaseSuggestion
        }
        let published = snapshot
        let status = self.status
        await MainActor.run {
            let isNewest = newestRefreshApplied.withLock { newest in
                guard refresh > newest else { return false }
                newest = refresh
                return true
            }
            if isNewest { status.apply(published) }
        }
    }

    /// The tier states, as the mirror the settings card reads.
    ///
    /// Split out of `refreshStatus`, which needs a live seam, a live
    /// `SystemLanguageModel` and an entitled process, and made `nonisolated
    /// static` so tests can reach it: every value the settings card reads,
    /// except the quota's, is derived here. The quota half stays in
    /// `refreshStatus`, which reads the real model.
    nonisolated static func snapshot(from states: [AskTierState]) -> AskModelStatus.Snapshot {
        // With nothing servable, a held Private Cloud Compute is still next,
        // by the test the engine's turn reads (`askHeldTier(from:)`).
        let next = askServableTiers(from: states).first ?? askHeldTier(from: states)?.tier
        var snapshot = AskModelStatus.Snapshot(
            nextTier: next,
            unavailability: next == nil ? askUnavailability(from: states) : nil
        )
        // The Private Cloud Compute tier's own reason, which `unavailability`
        // throws away: that field speaks only when NOTHING can serve, and a
        // settings card has to say something about the tier while the one below
        // it answers happily. The language case is included because it is the
        // one way a tier reports itself available and still can't write.
        if let cloud = states.first(where: { $0.tier == .privateCloud }) {
            snapshot.privateCloudUnavailability = cloud.unavailability
                ?? (cloud.speaksLanguage ? nil : .languageNotSupported)
        }
        return snapshot
    }

    /// Shows Private Cloud Compute's limit-increase suggestion, when the quota
    /// offers one.
    public func showLimitIncrease() async {
        model()?.quotaUsage.limitIncreaseSuggestion?.show()
    }
}

/// One of the seam's Private Cloud Compute reads, each a network call (the
/// locale probe, the context window): shared while it runs, kept once it
/// answers, bounded in time, and, when it couldn't say, remembered briefly as
/// no answer.
///
/// - **Shared.** A caller that finds the read running waits on that run
///   rather than sending another. The seam is an actor and every `await` lets
///   another caller in, so two `tierStates()` overlapping at launch would each
///   send the probe before either had kept its answer.
/// - **Kept.** An answer is kept for the process: it changes with the OS, not
///   with the minute.
/// - **Bounded.** A run past `bound` is abandoned (`AskDeadline`) and reads as
///   no answer, so a stalled network can't hold the turn that asked.
/// - **Remembered, never kept, when it couldn't say.** A run that threw or was
///   abandoned reads as no answer to every caller for `failureMemory`, the way
///   a transient availability probe is served from cache
///   (`AppleModelSeam.reprobeInterval`), and the first caller after that reads
///   again.
///
/// A caller that is cancelled stops waiting at once and reads no answer. The
/// run goes on for whoever else waits on it, and keeps what it learns.
actor AskSharedRead<Key: Hashable & Sendable, Value: Sendable> {
    private let label: String
    private let bound: Duration
    private let failureMemory: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let logger: Logger
    private var answers: [Key: Value] = [:]
    private var failedAt: [Key: ContinuousClock.Instant] = [:]
    private var running: [Key: Task<Value?, Never>] = [:]
    private var waiters: [Key: Int] = [:]

    /// - Parameters:
    ///   - label: what the read is, for the line logged when it couldn't say.
    ///   - bound: how long one run may take before it is abandoned.
    ///   - failureMemory: how long a run that couldn't say is remembered.
    ///   - now: the clock `failureMemory` is counted on.
    ///   - logger: where the line goes.
    init(
        label: String,
        bound: Duration,
        failureMemory: Duration,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        logger: Logger = Logger(subsystem: AskBrand.subsystem(nil), category: "seam")
    ) {
        self.label = label
        self.bound = bound
        self.failureMemory = failureMemory
        self.now = now
        self.logger = logger
    }

    /// The answer for `key`: the one kept, or the one the run already going
    /// brings, or one `read` brings now. Nil when the run couldn't say, or one
    /// couldn't within `failureMemory`, or the caller was cancelled.
    func value(for key: Key, read: @escaping @Sendable () async throws -> Value) async -> Value? {
        if let answer = answers[key] { return answer }
        if let failed = failedAt[key], now() - failed < failureMemory { return nil }
        let run = running[key] ?? start(key, read)
        waiters[key, default: 0] += 1
        defer { waiters[key, default: 1] -= 1 }
        return await Self.wait(for: run, upTo: bound)
    }

    /// How many callers are waiting on `key`'s run. Test-facing: that the
    /// callers share one run is the property worth pinning, and it is
    /// otherwise invisible.
    func waiting(for key: Key) -> Int { waiters[key] ?? 0 }

    private func start(_ key: Key, _ read: @escaping @Sendable () async throws -> Value) -> Task<Value?, Never> {
        let bound = self.bound
        let run = Task {
            let value: Value?
            let failure: String?
            do {
                value = try await AskDeadline.run(bound) { try await read() }
                failure = value == nil ? "ran past \(bound.components.seconds)s" : nil
            } catch {
                // Its tag, never its message (`AskTriage.tag(for:)`).
                (value, failure) = (nil, AskTriage.tag(for: error))
            }
            record(key, value, failure: failure)
            return value
        }
        running[key] = run
        return run
    }

    private func record(_ key: Key, _ value: Value?, failure: String?) {
        running[key] = nil
        if let value {
            answers[key] = value
            failedAt[key] = nil
        } else {
            failedAt[key] = now()
            logger.notice("""
                \(self.label, privacy: .public) couldn't say (\(failure ?? "–", privacy: .public)) — \
                read as no answer for \(self.failureMemory.components.seconds, privacy: .public)s
                """)
        }
    }

    /// Waits on a run without tying the run to the caller: `AskDeadline`
    /// returns at once when the caller is cancelled, and abandons only the
    /// wait. The run is bounded on its own, so the wait's bound, twice the
    /// run's, is only a backstop.
    private static func wait(for run: Task<Value?, Never>, upTo bound: Duration) async -> Value? {
        (try? await AskDeadline.run(bound * 2) { await run.value }) ?? nil
    }
}

/// What an on-device session's fixed cost is counted for
/// (`AppleModelSeam.onDeviceCounter(tools:instructions:)`): its
/// instructions, each tool as the model is told of it, and the reply's shape.
nonisolated struct AskFixedCostKey: Hashable, Sendable {
    /// A tool's name, its description and its arguments' schema, which two
    /// tools of one name can differ by alone: a setting's choices are only
    /// there (`AskSettingTool`).
    private struct ToolKey: Hashable {
        let name: String
        let description: String
        let parameters: String
    }

    private let instructions: String
    private let tools: [ToolKey]
    private let shape: AskReplyShape

    init(instructions: String, tools: [any Tool], shape: AskReplyShape) {
        self.instructions = instructions
        self.shape = shape
        // Sorted, so one schema is always one key.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        self.tools = tools.map { tool in
            let schema = (try? encoder.encode(tool.parameters)).flatMap { String(bytes: $0, encoding: .utf8) }
            return ToolKey(
                name: tool.name, description: tool.description,
                parameters: schema ?? tool.parameters.debugDescription
            )
        }
    }
}

/// Who counts the `AppleModelSeam`s alive in the process, so the second one is
/// reported, once.
nonisolated struct AskSeamCensus: Sendable {
    private(set) var alive = 0
    private var hasReported = false

    /// A seam was built. True only for the first time a second one is alive.
    mutating func arrive() -> Bool {
        alive += 1
        guard alive > 1, !hasReported else { return false }
        hasReported = true
        return true
    }

    /// A seam was let go.
    mutating func leave() {
        alive = max(0, alive - 1)
    }
}

#endif
