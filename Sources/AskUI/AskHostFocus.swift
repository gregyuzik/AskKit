import AskCore
public import Foundation

/// A host's request for the composer that a screen took
/// (`AskConversationStore.claimComposerFocus(_:)`), and when: what lets the
/// screen hand it to the window the reader has moved to
/// (`AskHostFocusHandOver`).
nonisolated struct AskHostFocusTake: Equatable {
    let request: UUID
    let at: ContinuousClock.Instant
}

/// When a screen hands a host's request for the composer on to another
/// window's screen.
///
/// **Because the window the reader taps comes to the front after the tap's
/// action has run.** A host's request goes to the screen whose window appears
/// active (`AskScreen.windowAppearsActive`), and a tap on a button in the
/// window that isn't runs its action first. ARCHITECTURE.md, "A host's request
/// for the composer", has the timing, measured on two windows of the demo.
/// UIKit's own `activeAppearance` on each window changed when SwiftUI's did,
/// so reading it live rather than through SwiftUI tells nothing sooner. Each
/// scene's key window reads `isKeyWindow` true, so that tells nothing at all.
///
/// So a screen that took a host's request hands it on if its window stops
/// appearing active within `window` of the take with its field still
/// focused: it asks again through the store
/// (`AskConversationStore.repostComposerFocus()`), the screen in the window
/// now in front takes it, and this one lets its focus go once another screen
/// has. With no other window to come to the front, as with one window going
/// to the background, nobody takes the request until this window is back in
/// front and takes it again, and the field never lets its focus go.
///
/// On the Mac, a click makes its window key before its action runs, so this
/// is dormant there, short of a reader who moves to another window within the
/// second.
nonisolated enum AskHostFocusHandOver {
    /// How long after the take a window losing its active appearance still
    /// hands the request on: twice the 470 ms the iPad simulator took, short
    /// enough that a reader who stays put and later moves to another window
    /// keeps the field where they left it.
    static let window: Duration = .seconds(1)

    /// Whether a screen whose window has just stopped appearing active hands
    /// the request it took on: one taken within `window`, while its field
    /// still has the focus that request gave it.
    static func handsOver(_ take: AskHostFocusTake?, now: ContinuousClock.Instant, fieldIsFocused: Bool) -> Bool {
        guard let take, fieldIsFocused else { return false }
        return take.at.duration(to: now) < window
    }
}

#if os(iOS) || os(macOS) || os(visionOS)

/// A host's request for the composer (`AskConversationStore.prefill` without
/// sending, or `focusComposer()`) as one screen takes it, hands it on and lets
/// it go: the field takes focus, so the draft waits with the keyboard up (on
/// the Mac, with key focus), and the thread stays where it is.
///
/// **A screen takes it only in the window the reader is in**
/// (`AskScreen.windowAppearsActive`), and only if no other screen has taken it
/// first (`AskConversationStore.claimComposerFocus(_:)`). The screen in every
/// window on the store hears the request; ARCHITECTURE.md, "A host's request
/// for the composer", says why only one takes it. A request this screen leaves
/// waits, for another window's screen, a screen that appears, or this window
/// coming to the front.
///
/// **It hears events and says what the field's focus becomes**, nil to leave
/// it where it is, because `@FocusState` can live only in a view. Apart from
/// the screen, so two windows' screens on one store are tested without either
/// (`AskHostFocusTests`). Not `@Observable`: nothing is drawn from it.
final class AskHostFocus {
    /// Whether the field is in the hierarchy to take a request: set once the
    /// screen's first task has run, and cleared as the screen goes. Only from
    /// then on does the window coming to the front deliver a request, so that
    /// never focuses a field that isn't there yet, or one a tab switch has
    /// taken away.
    private var isReady = false
    /// The request this screen took last, and when, for its window losing the
    /// active appearance just after to hand it on (`AskHostFocusHandOver`).
    /// Nil once handed on, and as the screen goes.
    private var take: AskHostFocusTake?
    /// Whether this screen has handed a request on and its field still holds
    /// the focus it took for it: the field lets it go once another window's
    /// screen takes the request, and keeps it if this window comes back to the
    /// front and takes it again.
    private var isHandedOver = false

    /// The screen's field is there to take the focus. A request made before
    /// the screen existed is still waiting for it.
    func screenIsReady(
        isInFront: Bool, now: ContinuousClock.Instant = .now, store: AskConversationStore<some AskDomain>
    ) -> Bool? {
        isReady = true
        return deliver(store.composerFocusRequest, isInFront: isInFront, now: now, store: store)
    }

    /// The store's request changed from `taken` to `request`.
    func requestChanged(
        from taken: UUID?, to request: UUID?, isInFront: Bool, fieldIsFocused: Bool,
        now: ContinuousClock.Instant = .now, store: AskConversationStore<some AskDomain>
    ) -> Bool? {
        guard request == nil else { return deliver(request, isInFront: isInFront, now: now, store: store) }
        // A request this screen handed on went to another window's screen
        // (taken by a claim that wasn't this screen's), so the field here lets
        // go of the focus the earlier request gave it: or this window would
        // keep a focused field and a Done with the keyboard in another.
        guard isHandedOver, taken != take?.request else { return nil }
        isHandedOver = false
        return fieldIsFocused && !isInFront ? false : nil
    }

    /// The screen's window came to the front.
    ///
    /// A request no screen took, because no window on the store was in front
    /// as it was made, goes to the window that comes to the front: a launch
    /// with the app not yet in front, the Mac's app in the background, the
    /// host's own window in front with no Ask screen in it, or a request
    /// handed on by the screen whose window this one has just taken the front
    /// from (`windowWentBack(fieldIsFocused:now:store:)`).
    func windowCameToFront(now: ContinuousClock.Instant = .now, store: AskConversationStore<some AskDomain>) -> Bool? {
        guard isReady else { return nil }
        return deliver(store.composerFocusRequest, isInFront: true, now: now, store: store)
    }

    /// The screen's window stopped appearing active. Just after its screen
    /// took a request, the tap that made the request was most likely in
    /// another window, which comes to the front only after the tap's action
    /// has run (`AskHostFocusHandOver`): ask again, for the screen there. The
    /// field keeps its focus until another screen takes the request.
    func windowWentBack(
        fieldIsFocused: Bool, now: ContinuousClock.Instant = .now, store: AskConversationStore<some AskDomain>
    ) {
        guard AskHostFocusHandOver.handsOver(take, now: now, fieldIsFocused: fieldIsFocused) else { return }
        take = nil
        isHandedOver = true
        store.repostComposerFocus()
    }

    /// The screen went, and its field with it.
    func screenDisappeared() {
        isReady = false
        take = nil
        isHandedOver = false
    }

    private func deliver(
        _ request: UUID?, isInFront: Bool, now: ContinuousClock.Instant, store: AskConversationStore<some AskDomain>
    ) -> Bool? {
        guard let request, isInFront, store.claimComposerFocus(request) else { return nil }
        take = AskHostFocusTake(request: request, at: now)
        isHandedOver = false
        return true
    }
}

#endif
