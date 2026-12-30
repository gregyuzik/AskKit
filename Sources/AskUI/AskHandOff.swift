#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore

/// The host's object that opens something of its own for a proposal that hands
/// off (`AskProposalKind.handOff`), and can say what came of it: what
/// `askDraftOpener` carries, wrapped in an `AskDraftOpenAction`.
///
/// **One router for both kinds of opening.** A sheet over the chat, such as an
/// editor, the camera, a file picker or a paywall, holds on to `report` and
/// says how it ended, and the card says that. A page, such as a list or
/// statistics, needs none of it: the card says it was opened.
///
///     @Observable
///     final class Routes: AskHandOffRouter {
///         var adding: Adding?
///         var page: Page?
///
///         func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
///             guard let book = proposal.payload(as: NewBook.self) else {
///                 page = .statistics
///                 return .opened
///             }
///             adding = Adding(book: book, report: report)
///             return .willReport
///         }
///     }
///
/// A router with nothing to report conforms to `AskDraftRouter`, whose
/// `open(_:)` returns nothing.
///
/// A class on the main actor, for the reasons `AskItemRouter` gives: compared
/// by identity, so the same router written again is no change, and isolated
/// where the tap lands and the host's navigation state lives. An app with
/// several windows gives each its own, so what a card opens comes up over the
/// chat it was tapped in.
@MainActor
public protocol AskHandOffRouter: AnyObject, Sendable {
    /// Opens what the proposal names, seeded from its payload where it carries
    /// one, and returns without waiting for the reader.
    ///
    /// - Parameters:
    ///   - proposal: The proposal the reader confirmed, whose `payload(as:)`
    ///     holds the domain's own seed.
    ///   - report: What says how it ended. Keep it with what opened, so it
    ///     goes when that does, and return `.willReport`.
    /// - Returns: Whether `report` will say what came of it.
    func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening
}

/// Whether what a hand-off opened will say what came of it.
///
/// **Closed**: it will or it won't.
nonisolated public enum AskHandOffOpening: Sendable, Equatable {
    /// Nothing comes back, as from a page of statistics. The card says that it
    /// was opened (`AskProposalOutcome.handedOff`).
    case opened
    /// The report will say what came of it. Until it does, the card says that
    /// it was opened, and offers to open it again.
    case willReport
}

/// How what a hand-off opened says what came of it: `finished(_:)`,
/// `failed(_:)` or `cancelled()`.
///
/// **Keep it with what opened, and nowhere else.** `sheet(item:)`'s item is the
/// place: SwiftUI lets the item go as the sheet closes, however it closes, and
/// a report let go without a word is one the reader closed unfinished. So a
/// swipe down needs no code. It is also how AskKit knows the sheet has gone,
/// which is when VoiceOver's focus goes to the card's line. Kept in a second
/// place, such as a property never cleared, it says neither.
///
///     .sheet(item: $routes.adding) { adding in
///         BookEditor(adding.book) { saved in
///             adding.report.finished(AskPerformed("Added \(saved.title).", undo: saved))
///         }
///     }
///
/// **It can say more after its first word, and never less.** A save that failed
/// can be tried again in the sheet, and finish. What finished stays finished,
/// and closing the sheet after a failure leaves the failure's line. So a sheet
/// can call `cancelled()` whenever it closes.
///
/// It reaches the card wherever its chat is by then: on screen, opened again,
/// or filed with the earlier chats after New Chat. An app that quits first
/// leaves a card that can't tell what came of it, and offers to open it again.
///
/// On the main actor, as a sheet is: work that ends elsewhere says so with
/// `await`.
@MainActor
public final class AskHandOffReport {
    /// What it says: how what opened ended, or that it has gone.
    enum Word {
        case finished(AskPerformed)
        case failed(String?)
        case cancelled
        /// The last holder let the report go.
        case gone
    }

    /// What it has said so far, or nil for nothing yet: `.confirmed`,
    /// `.failed` or `.cancelled`. For a test of the host's router.
    public var outcome: AskProposalOutcome? {
        switch said {
        case .finished(let performed): .confirmed(performed.line)
        case .failed(let line): .failed(line)
        case .cancelled: .cancelled
        case .gone, nil: nil
        }
    }
    private var said: Word?
    private var hears: ((Word) -> Void)?

    /// A report nobody hears, for a test or a preview of what the host opens.
    /// AskKit makes the ones it hands to a router.
    public init() {}

    isolated deinit {
        hears?(.gone)
    }

    /// The reader finished, and what they did is done. The card shows
    /// `performed`'s line, and Undo where it has an undo value, which
    /// `AskDomain.undo(_:of:)` is handed as it is for a change the app made
    /// itself.
    public func finished(_ performed: AskPerformed) {
        guard !isFinished else { return }
        say(.finished(performed))
    }

    /// It couldn't be done. The card shows `line`, or a generic one for nil,
    /// and offers to open it again while its turn is the newest.
    public func failed(_ line: String? = nil) {
        guard !isFinished else { return }
        say(.failed(line))
    }

    /// The reader closed it without finishing, so nothing changed: the card
    /// says it wasn't done, and offers to open it again while its turn is the
    /// newest. A report let go without a word says this too.
    public func cancelled() {
        guard said == nil else { return }
        say(.cancelled)
    }

    private var isFinished: Bool {
        if case .finished = said { true } else { false }
    }

    private func say(_ word: Word) {
        said = word
        hears?(word)
    }

    /// Tell `hears` from here on, and at once of what was said before it: a
    /// router can find that there is nothing to open, and say so as it is
    /// asked.
    func heard(by hears: @escaping (Word) -> Void) {
        self.hears = hears
        if let said { hears(said) }
    }
}

#endif
