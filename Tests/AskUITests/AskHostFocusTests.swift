import Foundation
import Testing

@testable import AskUI

/// When a screen that took a host's request for the composer hands it on, as
/// its window loses the front to the window the reader tapped
/// (`AskHostFocusHandOver`).
@Suite(.hangBackstop) struct AskHostFocusTests {
    private let request = UUID()
    private let taken = ContinuousClock.now

    /// The window the reader taps comes to the front after the tap's action
    /// has run, 470 ms after it on the iPad simulator, so a take that recent
    /// is handed on with its field still focused.
    @Test func aRequestTakenJustBeforeTheWindowLostTheFrontIsHandedOn() {
        let take = AskHostFocusTake(request: request, at: taken)
        #expect(AskHostFocusHandOver.handsOver(take, now: taken + .milliseconds(470), fieldIsFocused: true))
        #expect(AskHostFocusHandOver.handsOver(take, now: taken, fieldIsFocused: true))
    }

    /// A reader who stayed put and moves to another window later keeps the
    /// field where they left it.
    @Test func aRequestTakenEarlierStaysWhereItWasTaken() {
        let take = AskHostFocusTake(request: request, at: taken)
        #expect(!AskHostFocusHandOver.handsOver(take, now: taken + AskHostFocusHandOver.window, fieldIsFocused: true))
        #expect(!AskHostFocusHandOver.handsOver(take, now: taken + .seconds(5), fieldIsFocused: true))
    }

    /// Nothing to hand on once the field has let its focus go, or where this
    /// screen took no request, or has handed it on already.
    @Test func aFieldWithoutTheFocusOrAScreenThatTookNothingHandsNothingOn() {
        let take = AskHostFocusTake(request: request, at: taken)
        #expect(!AskHostFocusHandOver.handsOver(take, now: taken + .milliseconds(100), fieldIsFocused: false))
        #expect(!AskHostFocusHandOver.handsOver(nil, now: taken + .milliseconds(100), fieldIsFocused: true))
    }
}

#if os(iOS) || os(macOS) || os(visionOS)

/// What a screen's field does with a host's request for the composer, as the
/// request and the window's place in front change (`AskHostFocus`).
@MainActor @Suite(.hangBackstop) struct AskHostFocusWiringTests {
    private let store = makeStore(asker: ScriptedAsker())
    private let start = ContinuousClock.now

    /// A request made before the screen existed waits for its field, and the
    /// window coming to the front before then takes nothing.
    @Test func aRequestMadeBeforeTheScreenWaitsForItsField() {
        let focus = AskHostFocus()
        store.focusComposer()
        #expect(focus.windowCameToFront(store: store) == nil, "No field to focus yet.")
        #expect(store.composerFocusRequest != nil)

        #expect(focus.screenIsReady(isInFront: true, store: store) == true)
        #expect(store.composerFocusRequest == nil)
    }

    @Test func aRequestIsTakenInTheWindowInFrontAlone() {
        let front = AskHostFocus(), back = AskHostFocus()
        store.focusComposer()
        let request = store.composerFocusRequest
        #expect(back.requestChanged(from: nil, to: request, isInFront: false, fieldIsFocused: false, store: store) == nil)
        #expect(front.requestChanged(from: nil, to: request, isInFront: true, fieldIsFocused: false, store: store) == true)
        #expect(store.composerFocusRequest == nil)
    }

    /// With no window in front, the request waits for the first to come there.
    @Test func aRequestNoWindowTookGoesToTheOneThatComesToTheFront() {
        let focus = AskHostFocus()
        #expect(focus.screenIsReady(isInFront: false, store: store) == nil)
        store.focusComposer()
        #expect(focus.requestChanged(
            from: nil, to: store.composerFocusRequest, isInFront: false, fieldIsFocused: false, store: store
        ) == nil)
        #expect(focus.windowCameToFront(store: store) == true)
    }

    /// The reader tapped in the window at the back: the one in front takes the
    /// request, loses the front, hands the request on, and lets its field go
    /// once the other has it.
    @Test func theRequestFollowsTheReaderToTheWindowTheyTapped() throws {
        let first = AskHostFocus(), second = AskHostFocus()
        _ = first.screenIsReady(isInFront: true, store: store)
        _ = second.screenIsReady(isInFront: false, store: store)
        store.focusComposer()
        let request = store.composerFocusRequest
        #expect(first.requestChanged(
            from: nil, to: request, isInFront: true, fieldIsFocused: false, now: start, store: store
        ) == true)
        #expect(first.requestChanged(
            from: request, to: nil, isInFront: true, fieldIsFocused: true, now: start, store: store
        ) == nil, "Its own claim emptied the request, and takes no focus back.")

        first.windowWentBack(fieldIsFocused: true, now: start + .milliseconds(470), store: store)
        let handedOn = try #require(store.composerFocusRequest)
        #expect(first.requestChanged(
            from: nil, to: handedOn, isInFront: false, fieldIsFocused: true, store: store
        ) == nil, "The field keeps its focus until another screen has the request.")

        #expect(second.windowCameToFront(store: store) == true)
        #expect(first.requestChanged(
            from: handedOn, to: nil, isInFront: false, fieldIsFocused: true, store: store
        ) == false)
        #expect(first.requestChanged(
            from: handedOn, to: nil, isInFront: false, fieldIsFocused: true, store: store
        ) == nil, "Let go once.")
    }

    /// One window going to the background and coming back: nobody else takes
    /// the request, and the field that kept its focus takes it again.
    @Test func aRequestNobodyElseTookComesBackToTheSameWindow() {
        let focus = AskHostFocus()
        _ = focus.screenIsReady(isInFront: true, store: store)
        store.focusComposer()
        let request = store.composerFocusRequest
        _ = focus.requestChanged(from: nil, to: request, isInFront: true, fieldIsFocused: false, now: start, store: store)
        focus.windowWentBack(fieldIsFocused: true, now: start + .milliseconds(100), store: store)
        let handedOn = store.composerFocusRequest

        #expect(focus.windowCameToFront(store: store) == true)
        #expect(focus.requestChanged(
            from: handedOn, to: nil, isInFront: true, fieldIsFocused: true, store: store
        ) == nil, "The claim was this screen's.")
    }

    /// A field handed on that is back in front, or has let its focus go
    /// already, is left as it is.
    @Test(arguments: [(true, true), (false, false)])
    func aFieldBackInFrontOrWithoutTheFocusIsLeftAlone(isInFront: Bool, fieldIsFocused: Bool) throws {
        let focus = AskHostFocus()
        store.focusComposer()
        _ = focus.screenIsReady(isInFront: true, now: start, store: store)
        focus.windowWentBack(fieldIsFocused: true, now: start, store: store)
        let handedOn = try #require(store.composerFocusRequest)
        #expect(store.claimComposerFocus(handedOn), "Another window's screen takes it.")
        #expect(focus.requestChanged(
            from: handedOn, to: nil, isInFront: isInFront, fieldIsFocused: fieldIsFocused, store: store
        ) == nil)
    }

    /// A window left later, or one whose field has no focus to hand on, asks
    /// nothing again.
    @Test(arguments: [(Duration.seconds(5), true), (.milliseconds(100), false)])
    func aWindowLeftLaterHandsNothingOn(after: Duration, fieldIsFocused: Bool) {
        let focus = AskHostFocus()
        store.focusComposer()
        _ = focus.screenIsReady(isInFront: true, now: start, store: store)
        focus.windowWentBack(fieldIsFocused: fieldIsFocused, now: start + after, store: store)
        #expect(store.composerFocusRequest == nil)
    }

    /// A screen a tab switch took away has no field: it hands nothing on, and
    /// its window coming to the front leaves the request for a screen that has.
    @Test func aScreenThatHasGoneNeitherHandsOnNorTakes() {
        let focus = AskHostFocus()
        store.focusComposer()
        _ = focus.screenIsReady(isInFront: true, now: start, store: store)
        focus.screenDisappeared()
        focus.windowWentBack(fieldIsFocused: true, now: start, store: store)
        #expect(store.composerFocusRequest == nil)

        store.focusComposer()
        #expect(focus.windowCameToFront(store: store) == nil)
        #expect(store.composerFocusRequest != nil)
        #expect(focus.screenIsReady(isInFront: true, store: store) == true, "and takes it once it is back.")
    }
}

#endif
