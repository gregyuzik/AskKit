#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import Foundation
public import SwiftUI

/// What a settings surface has to say about Private Cloud Compute.
///
/// **Derived from the mirror, never probed here.** A settings card that asked
/// the system for itself would be a second reader of an availability that
/// `AskModelSeam` already owns, and the two would disagree in the one place a
/// reader goes to find out which is right.
///
/// A value rather than a chain of `if`s inside the view, so tests that build
/// no view can pin the mapping: this is the surface that tells a reader why
/// their answers are coming from the smaller model, and getting it wrong is
/// silent.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskPrivateCloudState: Sendable, Equatable {
    /// The tier is up and has turns left.
    case serving
    /// Up, and near the day's limit. Shown, never acted on.
    case approachingLimit
    /// Up, and out of turns until the reset.
    case limitReached
    /// The host declared no entitlement (`AskPrivateCloudCompute`) or this
    /// build doesn't carry it, the demo app's ordinary state, or this is a
    /// development build parked off Private Cloud Compute
    /// (`AskDevelopmentPark`): a test host or `swift test` runner, a Debug
    /// build, a simulator, or a development-signed binary.
    case notEntitled
    /// The hardware cannot run it.
    case deviceNotEligible
    /// It needs a network the device does not have.
    case offline
    /// It is up and cannot write the app's language.
    case languageNotSupported
    /// Anything else, including a reason newer than this build.
    case unavailable

    /// The state, from the three fields the mirror publishes.
    ///
    /// Quota outranks unavailability: a tier at its limit is *up*, and telling
    /// the reader it is unavailable would send them looking for a setting that
    /// wouldn't help.
    ///
    /// - Parameters:
    ///   - quotaReached: Whether the day's quota is spent.
    ///   - quotaApproaching: Whether it is nearly spent.
    ///   - unavailability: Why Private Cloud Compute can't serve, or nil
    ///     while it can.
    /// - Returns: The state the card shows.
    public static func of(
        quotaReached: Bool,
        quotaApproaching: Bool,
        unavailability: AskUnavailability?
    ) -> AskPrivateCloudState {
        if quotaReached { return .limitReached }
        switch unavailability {
        case .notEntitled: return .notEntitled
        case .deviceNotEligible: return .deviceNotEligible
        case .offline: return .offline
        case .languageNotSupported: return .languageNotSupported
        case .appleIntelligenceOff, .modelNotReady, .systemNotReady, .unknown: return .unavailable
        case nil: return quotaApproaching ? .approachingLimit : .serving
        }
    }

    /// The state for `status`, from its quota and the reason Private Cloud
    /// Compute can't serve, or nil until its seam has published to it
    /// (`AskModelStatus.hasHeardFromSeam`). On the main actor, where the
    /// mirror is read.
    ///
    /// **Nil, not `.serving`.** A mirror nobody has published to names no
    /// reason, and no reason is what a serving tier looks like: a settings
    /// screen opened before the Ask screen would say Private Cloud Compute is
    /// available, with a green dot, on a build that has no entitlement or is
    /// parked off the tier. The card shows no state until there is one, and
    /// a host's own settings row reads it here for the same reason.
    ///
    /// - Parameter status: The mirror the engine's seam publishes.
    /// - Returns: The state the card shows, or nil while the mirror knows
    ///   nothing.
    @MainActor
    public static func of(_ status: AskModelStatus) -> AskPrivateCloudState? {
        guard status.hasHeardFromSeam else { return nil }
        return of(
            quotaReached: status.quotaReached,
            quotaApproaching: status.quotaApproaching,
            unavailability: status.privateCloudUnavailability
        )
    }

    /// Whether the tier can take a question right now: `.serving` or
    /// `.approachingLimit`.
    public var isServing: Bool {
        self == .serving || self == .approachingLimit
    }

    /// The sentence the card shows for this state.
    ///
    /// - Parameter resetDate: When the quota comes back. Read by
    ///   `.limitReached` alone, and ignored elsewhere. Its time for a reset
    ///   later today, its day and time for one on a later day, and nothing
    ///   for one already past.
    /// - Returns: The sentence, localized.
    public func message(resetDate: Date? = nil) -> String {
        switch self {
        case .serving:
            return String(localized: "Private Cloud Compute is available.", bundle: #bundle,
                          comment: "Settings line: Apple's Private Cloud Compute can answer questions right now.")
        case .approachingLimit:
            return String(localized: "Private Cloud Compute is near today's limit.", bundle: #bundle,
                          comment: "Settings line: the daily Private Cloud Compute quota is nearly spent. Nothing changes until it is.")
        case .limitReached:
            // The quota banner's line, word for word: AskCore's sentence, the
            // one the thread shows when a turn fails on the quota, and when it
            // resets by the day it falls on. Two copies drift.
            return AskQuotaBanner.line(resetDate: resetDate)
        case .notEntitled:
            return String(localized: "Private Cloud Compute isn't enabled in this build.", bundle: #bundle,
                          comment: "Settings line: this build of the app sends Private Cloud Compute nothing, so answers come from the on-device model. Either the app doesn't hold the Private Cloud Compute entitlement, or it is a development build kept off Private Cloud Compute to save the developer's daily quota.")
        case .deviceNotEligible:
            return String(localized: "Private Cloud Compute isn't available on this device.", bundle: #bundle,
                          comment: "Settings line: the hardware cannot use Private Cloud Compute.")
        case .offline:
            return String(localized: "Private Cloud Compute needs a network connection.", bundle: #bundle,
                          comment: "Settings line: Private Cloud Compute cannot be reached because the device is offline.")
        case .languageNotSupported:
            // AskCore's line, already written for exactly this: the tier is on
            // and simply cannot write this language.
            return AskError.unavailableMessage(.languageNotSupported)
        case .unavailable:
            return String(localized: "Private Cloud Compute isn't available right now.", bundle: #bundle,
                          comment: "Settings line: Private Cloud Compute cannot serve for a reason the app cannot name — not yet ready, or newer than this build.")
        }
    }
}

/// Where `AskPrivateCloudCard` says answers come from, in the line under its
/// status line: what the engine does in the state that line reports.
///
/// **It never says what the status line has just denied.** The engine's rule,
/// the on-device model by default and Private Cloud Compute when a question
/// needs it (house rule 1), is true of a build, a device and a language in
/// which Private Cloud Compute can serve. Under "Private Cloud Compute isn't
/// enabled in this build", the card's line on every development build, it
/// would read as a claim the line above had just taken back. So where the
/// tier never serves here, the line names the on-device model alone; where
/// the device can't answer and Private Cloud Compute takes every question,
/// it names Private Cloud Compute alone; and where nothing can answer, it
/// names none.
///
/// A value, as the state is, so tests that build no view can pin which line
/// goes under which state (`AskAnswerSourceTests`).
nonisolated enum AskAnswerSource: Equatable {
    /// The on-device model, and Private Cloud Compute when a question needs
    /// the larger model: wherever both can serve here, and before the mirror
    /// has heard from its seam, since it is the rule of any build.
    case onDeviceFirst
    /// The on-device model: Private Cloud Compute never serves in this build,
    /// on this device or in this language.
    case onDevice
    /// Private Cloud Compute: the on-device model can't serve here, and
    /// Private Cloud Compute takes every question (`AskModelStatus.nextTier`).
    case privateCloud
    /// No model can answer, and why, in AskCore's words, the first screen's
    /// (`AskError.unavailableMessage(_:)`).
    case noModel(AskUnavailability)

    /// The line under `state`, or nil where it would say the status line's
    /// own sentence again.
    ///
    /// - Parameters:
    ///   - state: What the status line says, or nil while there is none.
    ///   - nextTier: The tier the next question goes to, or nil when none
    ///     can serve (`AskModelStatus.nextTier`).
    ///   - unavailability: Why none can serve, or nil while one can
    ///     (`AskModelStatus.unavailability`).
    static func of(
        state: AskPrivateCloudState?,
        nextTier: AskTier?,
        unavailability: AskUnavailability?
    ) -> AskAnswerSource? {
        guard let state else { return .onDeviceFirst }
        if nextTier == nil, let unavailability {
            // A tier that can't write the language is AskCore's own sentence
            // on the status line already.
            let line = AskAnswerSource.noModel(unavailability)
            return line.text == state.message() ? nil : line
        }
        switch state {
        case .notEntitled, .deviceNotEligible, .languageNotSupported:
            // Private Cloud Compute serves nothing here, whatever is next.
            return .onDevice
        case .serving, .approachingLimit, .limitReached, .offline, .unavailable:
            // The device first wherever it can serve. Where it can't,
            // Private Cloud Compute is next, a spent or cooled one included,
            // since the next question goes to it.
            return nextTier == .privateCloud ? .privateCloud : .onDeviceFirst
        }
    }

    /// The sentence, localized.
    var text: String {
        switch self {
        case .onDeviceFirst:
            String(localized: "Answers come from the on-device model, and from Apple's Private Cloud Compute when a question needs the larger model.", bundle: #bundle,
                   comment: "Settings explanation under the Ask status line: answers come from the Apple Intelligence model running on this device by default, and from Apple's Private Cloud Compute (a larger model on Apple's servers) only when a question needs it, such as one too long for the on-device model. Private Cloud Compute is Apple's product name and stays in English.")
        case .onDevice:
            String(localized: "Answers come from the on-device model.", bundle: #bundle,
                   comment: "Settings explanation under the Ask status line, when this build, this device or the app's language keeps Private Cloud Compute from answering: every answer comes from the Apple Intelligence model running on this device.")
        case .privateCloud:
            String(localized: "Answers come from Apple's Private Cloud Compute.", bundle: #bundle,
                   comment: "Settings explanation under the Ask status line, when the on-device model can't answer here (Apple Intelligence off, still downloading, or not writing the app's language) and Apple's Private Cloud Compute answers every question instead. Private Cloud Compute is Apple's product name and stays in English.")
        case .noModel(let why):
            AskError.unavailableMessage(why)
        }
    }
}

/// The Settings → Ask card: where answers come from, and what to do when Apple
/// has an option to offer.
///
/// **No toggle.** The on-device model serves every turn it can, and Private
/// Cloud Compute the turns that need it. That is house rule 1, and a switch
/// here would be a second, contradictory answer to a question the engine
/// decides on every turn. The card reports, and the navigation bar over the thread
/// says which tier is answering.
///
/// Made from the store, and not generic over its domain: it lives in an app's
/// settings, a long way from the Ask screen, and takes from the store only
/// what it shows and does: the one mirror the seam publishes, the route to a
/// higher limit, and the feedback attachments the store's thumbs kept, read
/// through the store, so the card lists them wherever the store keeps them.
///
/// From the top, it shows:
/// - a dot and a sentence for the state (`AskPrivateCloudState`), once the
///   mirror has heard from its seam (`AskPrivateCloudState.of(_:)`);
/// - "Show options", once the day's quota is spent, where Apple offers a way
///   to ask for more;
/// - a line on where answers come from, in agreement with the state
///   (`AskAnswerSource`);
/// - with diagnostics on, a row that runs the host's evaluation, where the
///   host passed `onRunEval`;
/// - with diagnostics on, a row that shares the feedback attachments the
///   thumbs under answers kept, where there are any.
public struct AskPrivateCloudCard: View {
    private let status: AskModelStatus
    /// The host's word on the developer rows, or nil to follow
    /// `AskDiagnostics.isEnabled` (`showsDiagnostics(_:)`).
    private let diagnosticsChoice: Bool?
    /// What "Show options" does: the store's route to a higher limit.
    private let onShowOptions: @Sendable () async -> Void
    private let onRunEval: (@Sendable () async -> String)?
    /// The store's own list of the feedback attachments, read through the
    /// attachments it was handed, so a store given another folder lists its
    /// own.
    private let listFeedback: @Sendable () async -> [URL]
    /// The store's count of changes to its attachments
    /// (`AskConversationStore.feedbackRevision`), read in the body so the
    /// list is read again when New Chat removes them or a verdict adds one.
    private let feedbackRevision: @MainActor () -> Int

    /// The evaluation the row runs, and its report: in the card's state, so
    /// it ends with the card and outlasts the row's coming and going
    /// (`AskEvalRun`).
    @State private var evalRun = AskEvalRun()
    @State private var feedbackAttachments: [URL] = []

    /// Creates the card for `store`: its mirror, its route to a higher limit
    /// (`showLimitIncrease()`), and the feedback attachments its thumbs kept,
    /// read through the store and again whenever it adds or removes one.
    ///
    /// - Parameters:
    ///   - store: The store whose mirror the card reads.
    ///   - showsDiagnostics: Whether the two developer rows can show, the
    ///     evaluation and the feedback attachments, whose copy is English
    ///     alone. Nil, the default, follows `AskDiagnostics.isEnabled` as the
    ///     card draws, so a TestFlight build's rows come once StoreKit has
    ///     said it is one (`AskDiagnostics.isTestFlight`).
    ///   - onRunEval: Runs the host's evaluation and returns its report, such
    ///     as `AskEval`'s table. The row shows the report monospaced and
    ///     selectable, and offers to share it. Nil for no row.
    public init<Domain: AskDomain>(
        store: AskConversationStore<Domain>,
        showsDiagnostics: Bool? = nil,
        onRunEval: (@Sendable () async -> String)? = nil
    ) {
        status = store.status
        diagnosticsChoice = showsDiagnostics
        onShowOptions = { [store] in await store.showLimitIncrease() }
        self.onRunEval = onRunEval
        listFeedback = { [store] in await store.feedbackAttachmentURLs() }
        feedbackRevision = { [store] in store.feedbackRevision }
    }

    /// The state the card shows, or nil while the mirror knows nothing.
    private var state: AskPrivateCloudState? { .of(status) }

    /// Whether the developer rows show: the host's word where it gave one,
    /// and otherwise `AskDiagnostics.isEnabled`.
    ///
    /// **Read as the card draws, never once at its making.** Whether this is
    /// a TestFlight build is StoreKit's answer, which lands after launch, so a
    /// default read at `init` would keep the rows off for the card's life;
    /// read in the body, the flag's change draws the card again.
    static func showsDiagnostics(_ choice: Bool?) -> Bool {
        choice ?? AskDiagnostics.isEnabled
    }

    /// What the feedback attachments are read again for: the store's count of
    /// changes to them, and whether the row can show at all.
    private struct FeedbackRead: Hashable {
        let revision: Int
        let shows: Bool
    }

    public var body: some View {
        let showsDiagnostics = Self.showsDiagnostics(diagnosticsChoice)
        // A grid, so the status line and the line under it start their text
        // at one edge: the dot and the glyph share a column as wide as the
        // wider of them, at every text size. Every other row spans it. The
        // text takes the width the card has to spare: without that, the grid
        // shared it out between the two columns, and on the Apple Vision Pro
        // simulator the glyphs' column grew to about 240 pt.
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 12) {
            // No line at all until the mirror knows something, rather than a
            // claim it can't back (`AskPrivateCloudState.of(_:)`).
            if let state {
                statusLine(state)
            }
            if status.quotaReached, status.hasLimitIncreaseSuggestion {
                Button {
                    Task { await onShowOptions() }
                } label: {
                    Text("Show options", bundle: #bundle, comment: "Button that opens Apple's route to request a higher Private Cloud Compute limit.")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                // The label is the tint, and the system blue on the style's
                // gray is under 4.5:1 in both appearances; `.primary` is what
                // the confirmation card's "Not now" wears on the same gray,
                // for the same reason, and the fill still marks it a button.
                .tint(.primary)
                .accessibilityIdentifier(AskAccessibility.privateCloudShowOptions)
            }
            if let source = AskAnswerSource.of(
                state: state, nextTier: status.nextTier, unavailability: status.unavailability
            ) {
                sourceLine(source)
            }
            if showsDiagnostics, let onRunEval {
                evalRow(onRunEval)
            }
            if showsDiagnostics, !feedbackAttachments.isEmpty {
                feedbackRow
            }
        }
        .accessibilityElement(children: .contain)
        // Read once the card is up, off the main actor, in the attachments'
        // own actor, and again whenever the store adds or removes one or the
        // rows turn on. Only where the row can show, so a card with
        // diagnostics off never looks.
        .task(id: FeedbackRead(revision: feedbackRevision(), shows: showsDiagnostics)) {
            guard showsDiagnostics else { return }
            feedbackAttachments = await listFeedback()
        }
    }

    /// The attachments `logFeedbackAttachment` produced, for a Feedback
    /// Assistant report. Developer copy, shown only with diagnostics on, as
    /// the evaluation row is, and verbatim for the same reason.
    @ViewBuilder
    private var feedbackRow: some View {
        Divider()
        ShareLink(items: feedbackAttachments) {
            Text(verbatim: "Share feedback attachments (\(feedbackAttachments.count))")
        }
        .accessibilityIdentifier(AskAccessibility.privateCloudShareFeedback)
    }

    /// The state's dot and sentence.
    ///
    /// **The dot is a symbol in the sentence's font, not a fixed circle.** An
    /// 8 pt `Circle` has no baseline, so its foot sat on the sentence's
    /// baseline, below the line's middle, and it stayed 8 pt at every text
    /// size: at accessibility-extra-large on Apple Vision Pro it was a speck
    /// under a line of large type. A symbol stands on the baseline at the
    /// height of the text it sits in, and grows with it.
    private func statusLine(_ state: AskPrivateCloudState) -> some View {
        GridRow {
            Image(systemName: "circlebadge.fill")
                .font(.subheadline)
                .foregroundStyle(Self.dotColor(for: state))
                // The color is decoration: the sentence beside it already says
                // everything the dot encodes, and a spoken "green circle" adds
                // nothing but a word.
                .accessibilityHidden(true)
                .gridColumnAlignment(.center)
            Text(state.message(resetDate: status.resetDate))
                .font(.subheadline)
                .askDeemphasizedText()
                // The grid's spare width goes here (`body`).
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func dotColor(for state: AskPrivateCloudState) -> Color {
        switch state {
        case .serving: .green
        case .approachingLimit: .yellow
        case .limitReached: .orange
        case .notEntitled, .deviceNotEligible, .offline, .languageNotSupported, .unavailable: .gray
        }
    }

    /// The one sentence that says where answers come from
    /// (`AskAnswerSource`), beside the glyph of the system they come from.
    ///
    /// Each cell takes the de-emphasis of its own: a modifier on the row would
    /// make it a view the grid spans across both columns.
    private func sourceLine(_ source: AskAnswerSource) -> some View {
        GridRow {
            Image(systemName: "apple.intelligence")
                .font(.caption)
                .askDeemphasizedText()
                .accessibilityHidden(true)
                .gridColumnAlignment(.center)
            Text(source.text)
                .font(.caption)
                .askDeemphasizedText()
                // The grid's spare width goes here (`body`).
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - The evaluation row

    /// Runs the host's evaluation, such as `AskEval`'s scenarios through the
    /// real engine on whatever tier is serving, and hands the report out.
    ///
    /// Deliberately not a sheet: the report is a few hundred characters of
    /// Markdown, and a `ShareLink` that appears once there is something to
    /// share is one control instead of a presentation.
    ///
    /// **The evaluation ends with the card, and only with it.** It runs in a
    /// task the card's state holds (`AskEvalRun`), which the state's going
    /// cancels, so leaving Settings stops a run that would otherwise go on
    /// generating, spending Private Cloud Compute's quota where that serves,
    /// for a report nothing would show. The row's coming and going leaves it
    /// running: tied to the row's appearance, as a `.task(id:)` ties it, a row
    /// scrolled away and back, or under a page pushed and popped, would start
    /// it over while it was still asked for, and spend the quota again.
    @ViewBuilder
    private func evalRow(_ run: @escaping @Sendable () async -> String) -> some View {
        let isRunningEval = evalRun.isRunning
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            Button {
                evalRun.start(run)
            } label: {
                HStack(spacing: 8) {
                    // Verbatim throughout this row: it is developer copy,
                    // shown only with diagnostics on, and "Ask eval" is a term
                    // of art. Translating it would be false precision in
                    // twenty-four locales.
                    Text(verbatim: "Run Ask eval on this device")
                    if isRunningEval { ProgressView().controlSize(.small) }
                }
            }
            .disabled(isRunningEval)
            .accessibilityIdentifier(AskAccessibility.privateCloudRunEval)
            if let evalReport = evalRun.report {
                ShareLink(item: evalReport) {
                    Text(verbatim: "Share results")
                }
                .accessibilityIdentifier(AskAccessibility.privateCloudShareResults)
                Text(verbatim: evalReport)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
        }
    }
}

/// The evaluation `AskPrivateCloudCard`'s row runs, and the report it last
/// gave: one run at a time, and over when the card goes.
///
/// **An object in the card's state, so the run's life is the card's.** The
/// task is the object's, and the object's going, with the state that holds
/// it, cancels it. The task holds the object weakly, so a run under way never
/// keeps the card's state alive past the card.
@MainActor
@Observable
final class AskEvalRun {
    /// The report of the last run that finished, or nil before one has.
    private(set) var report: String?
    /// Whether a run is under way.
    private(set) var isRunning = false
    /// The run under way, or nil.
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    /// Runs `body`, unless a run is already under way, which goes on as it
    /// was: one evaluation spends the quota once.
    ///
    /// - Parameter body: Runs the host's evaluation and returns its report.
    func start(_ body: @escaping @Sendable () async -> String) {
        guard task == nil else { return }
        isRunning = true
        task = Task { [weak self] in
            let report = await body()
            // Gone with the card, the run reports to nothing.
            guard let self else { return }
            self.report = report
            isRunning = false
            task = nil
        }
    }

    deinit {
        task?.cancel()
    }
}

#endif
