#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Testing

@testable import AskUI

/// What the wait row keeps of the phrase before the one it is showing.
///
/// The row draws two lines and the upper one is history, so the only thing that
/// can be wrong here is *which* phrase is history — and every way of getting it
/// wrong looks fine in a screenshot and wrong only while a turn is running.
@Suite(.timeLimit(.minutes(1))) @MainActor struct AskWaitWindowTests {

    @Test func theFirstPhraseHasNothingAboveIt() {
        let window = AskWaitWindow().advanced(to: "Thinking…")
        #expect(window.current == "Thinking…")
        #expect(window.previous == nil, "a turn that has said one thing has no history to draw")
    }

    @Test func aSecondPhraseMovesTheFirstOneUp() {
        let window = AskWaitWindow()
            .advanced(to: "Thinking…")
            .advanced(to: "Searching your records…")
        #expect(window.current == "Searching your records…")
        #expect(window.previous == "Thinking…")
    }

    @Test func onlyTheOnePhraseBackIsKept() {
        let window = AskWaitWindow()
            .advanced(to: "Thinking…")
            .advanced(to: "Searching your records…")
            .advanced(to: "Reading 12 of 40…")
        #expect(window.current == "Reading 12 of 40…")
        #expect(window.previous == "Searching your records…", "the window is two lines, not a transcript")
    }

    /// `AskActivityPhrase.fallback` sends `.custom`, a scope-less `.searching`
    /// and a scope-less `.reading` all to "Thinking…", so three distinct
    /// activities reach the row as one word. Deduping on the activity instead of
    /// on the words would draw "Thinking… / Thinking…" and tell the reader the
    /// turn had moved on at the moment it had not.
    @Test func thePhraseRepeatingChangesNothing() {
        let once = AskWaitWindow().advanced(to: "Thinking…")
        let twice = once.advanced(to: "Thinking…")
        #expect(twice == once)
        #expect(twice.previous == nil)
    }

    /// The same, one phrase deeper: a turn already showing history must not
    /// shunt its own live line into the line above and stand there repeating
    /// itself.
    @Test func aRepeatDoesNotShuntTheLiveLineUpwards() {
        let window = AskWaitWindow()
            .advanced(to: "Thinking…")
            .advanced(to: "Reading 12 of 40…")
            .advanced(to: "Reading 12 of 40…")
        #expect(window.current == "Reading 12 of 40…")
        #expect(window.previous == "Thinking…")
    }

    /// A turn that goes back to something it was doing before — a second search
    /// after a read, or `.restarted` landing on the same fallback — is a real
    /// move, and the phrase it replaces is the one that belongs above it.
    @Test func returningToAnEarlierPhraseIsStillAMove() {
        let window = AskWaitWindow()
            .advanced(to: "Searching your records…")
            .advanced(to: "Reading 12 of 40…")
            .advanced(to: "Searching your records…")
        #expect(window.current == "Searching your records…")
        #expect(window.previous == "Reading 12 of 40…")
    }

    /// The guard that keeps the rows-read count out of the window. The row
    /// composes "phrase · N read" for the line it draws and advances the window
    /// on the *phrase*; were it ever advanced on the line instead, this is what
    /// the upper line would fill with: the same activity, several times a
    /// second, every time a tool pulled back another row.
    @Test func aCountTickingWithinOneActivityWouldBeTheBugToCatch() {
        let churned = AskWaitWindow()
            .advanced(to: "Reading 12 of 40… · 12 read")
            .advanced(to: "Reading 13 of 40… · 13 read")
        #expect(
            churned.previous == "Reading 12 of 40… · 12 read",
            "fed lines the window fills with one activity — which is why init(trail:domain:) feeds it the phrase"
        )

        let steady = AskWaitWindow()
            .advanced(to: "Reading 12 of 40…")
            .advanced(to: "Reading 12 of 40…")
        #expect(steady.previous == nil)
    }

    /// A turn's trail folds to what the advances above give one at a time, in
    /// the words the row shows: the scope-less read below says "Thinking…" and
    /// changes nothing.
    @Test func aTrailFoldsAsItsPhrasesAdvanceOneAtATime() {
        let searching = AskActivity.searching(scope: "records")
        let window = AskWaitWindow(
            trail: [nil, searching, .reading(shown: 1, total: 2, scope: nil), .reading(shown: 3, total: 40, scope: "records")],
            domain: UIDomain()
        )
        #expect(window == AskWaitWindow()
            .advanced(to: AskActivityPhrase.thinking)
            .advanced(to: AskActivityPhrase.fallback(for: searching))
            .advanced(to: AskActivityPhrase.thinking)
            .advanced(to: AskActivityPhrase.fallback(for: .reading(shown: 3, total: 40, scope: "records"))))
    }
}

/// What a turn keeps for its wait row to fold its two lines from
/// (`AskTurn.waitTrail`), as the store applies the engine's events.
///
/// A search ending and a read beginning land a few milliseconds apart: three
/// changes of phrase, often in one frame, and SwiftUI runs an `onChange` action
/// at most twice in one. A row that followed its phrase with `onChange` missed
/// the third and stood a phrase behind. These apply the events back to back,
/// as no frame can split them, and read the lines off the turn alone.
@Suite(.timeLimit(.minutes(1))) @MainActor struct AskWaitTrailTests {

    private let searching = AskActivity.searching(scope: "records")
    private let reading = AskActivity.reading(shown: 3, total: 40, scope: "records")

    private func window(_ turn: AskTurn<UIRow>?) -> AskWaitWindow {
        AskWaitWindow(trail: turn?.waitTrail ?? [], domain: UIDomain())
    }

    private func words(_ activity: AskActivity?) -> String {
        AskActivityPhrase.text(for: activity, domain: UIDomain())
    }

    /// The gap between the two calls is a phrase of its own, "Thinking…", and
    /// it is the one the read replaced.
    @Test func threeActivitiesBackToBackLeaveTheRowOnTheLast() async {
        let asker = ScriptedAsker(.init(events: [.activity(searching), .activityEnded, .activity(reading)], hangs: true))
        let store = makeStore(asker: asker)
        store.ask("q")
        await yieldUntil { store.turns.last?.activity == reading }

        #expect(store.turns.last?.waitTrail == [nil, searching, nil, reading])
        #expect(window(store.turns.last) == AskWaitWindow(current: words(reading), previous: AskActivityPhrase.thinking))
        store.stop()
    }

    /// A restart before any words leaves the row where it is, so the phrase it
    /// was showing moves up, as any other change of phrase does.
    @Test func aRestartBeforeAnyWordsKeepsThePhraseBefore() async {
        let asker = ScriptedAsker(.init(events: [.activity(searching), .restarted(.onDevice)], hangs: true))
        let store = makeStore(asker: asker)
        store.ask("q")
        await yieldUntil { store.turns.last?.activity == .restarted(.onDevice) }

        #expect(window(store.turns.last) == AskWaitWindow(current: words(.restarted(.onDevice)), previous: words(searching)))
        store.stop()
    }

    /// A restart that takes the words away brings the row back new: what it
    /// said before those words belongs to the attempt that was thrown away.
    @Test func aRestartAfterWordsStartsTheRowOver() async {
        let asker = ScriptedAsker(.init(
            events: [.activity(searching), .partial("Words from the attempt that failed"), .restarted(.onDevice)],
            hangs: true
        ))
        let store = makeStore(asker: asker)
        store.ask("q")
        await yieldUntil { store.turns.last?.activity == .restarted(.onDevice) }

        #expect(store.turns.last?.waitTrail == [.restarted(.onDevice)])
        #expect(window(store.turns.last).previous == nil)
        store.stop()
    }

    /// The first words take the row away, and its trail with it.
    @Test func theFirstWordsEmptyTheTrail() async {
        let asker = ScriptedAsker(.init(events: [.activity(searching), .partial("You own")], hangs: true))
        let store = makeStore(asker: asker)
        store.ask("q")
        await yieldUntil { store.turns.last?.text == "You own" }

        #expect(store.turns.last?.waitTrail == [])
        store.stop()
    }
}

#endif
