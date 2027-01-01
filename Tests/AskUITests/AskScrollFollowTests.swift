#if os(iOS) || os(macOS) || os(visionOS)

import Foundation
import SwiftUI
import Testing

@testable import AskUI

/// Never pull the reader down a streaming answer, and never leave them staring
/// at the space where it is being written.
///
/// Easy to get wrong and hard to see wrong by watching a thread, and pure
/// arithmetic, so it is verified here.
@Suite(.hangBackstop) @MainActor struct AskScrollFollowTests {

    /// An iPhone 17 Pro's thread: 670pt between the navigation bar and the
    /// composer. Every distance below is in that screen's terms.
    private static let readable: CGFloat = 670

    /// A phone's toolbar, so the rest position is `-116` as it is on the
    /// device.
    private static let insetTop: CGFloat = 116

    /// A sample of a thread sitting `distance` above its content's foot.
    ///
    /// The content height is arbitrary and the offset is solved for, because
    /// what every flag reads is the distance. Where a test needs the READER to
    /// have moved, it passes two samples with the same content and container
    /// — see `theThreadFollowsGrowthItHasNotCaughtUpWithYet`.
    private static func sample(
        distanceFromContentFoot distance: CGFloat,
        contentHeight: CGFloat = 4000,
        containerHeight: CGFloat = readable
    ) -> AskThreadGeometry {
        AskThreadGeometry(
            contentHeight: contentHeight,
            containerHeight: containerHeight,
            insetTop: insetTop,
            offset: contentHeight - containerHeight - insetTop - distance
        )
    }

    /// A phone's thread, its first sample taken at `now`.
    ///
    /// **Every call in this suite says when it happened.** The follow's
    /// windows are half a second to a second long, and a call left on its
    /// default reads the wall clock: such a test passes only while the machine
    /// running it keeps up, and one that mixes the two compares an instant in
    /// 2001 with today.
    private func onAPhone(at now: TimeInterval) -> AskScrollFollow {
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 0), at: now)
        return follow
    }

    @Test func measurementsAreRoundedToWholePoints() {
        // Both arrive from geometry callbacks that move in fractions as text
        // reflows, and every change that is published costs a `body`.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.lastTurnHeightChanged(100.4, at: now)
        #expect(follow.lastTurnHeight == 100)
        follow.lastTurnHeightChanged(100.6, at: now)
        #expect(follow.lastTurnHeight == 101)
    }

    // MARK: - What is followed, and when

    @Test func aShortTurnIsFollowedTooBecauseThereIsNoSecondPhase() {
        // Nothing is held open under a question, so there is no "still
        // filling" state in which growth must be ignored: every turn is
        // followed from the frame it starts, which is what makes a two-line
        // answer and a two-screen one behave the same way.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(100, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 0), at: now)
        #expect(follow.isAtFoot)
        #expect(follow.followsGrowth(at: now))
    }

    @Test func theFootIsFollowedAndOnlyFromTheFoot() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: now)
        #expect(follow.isAtFoot)
        #expect(follow.followsGrowth(at: now))
        #expect(!follow.showsJumpPill)

        // Scrolled up: the thread stops moving and offers to catch up instead.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 400), at: now)
        #expect(!follow.isAtFoot)
        #expect(!follow.followsGrowth(at: now))
        #expect(follow.showsJumpPill)
    }

    @Test func theBoundaryIsEightyPointsFromTheLastTurnsEnd() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        let room = AskScrollFollow.restingTrailingSpace
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + AskScrollFollow.followWithin), at: now)
        #expect(follow.isAtFoot)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + AskScrollFollow.followWithin + 1), at: now)
        #expect(!follow.isAtFoot)
    }

    @Test func theLastGrowthOfATurnIsFollowedToo() {
        // The tiles, the evidence line and the follow-ups all arrive in the
        // frame the turn completes and `isThinking` goes false. A reader at
        // the foot should see them, so the follow isn't held to streaming
        // alone: `followsGrowth(at:)` explains, and `ownGrowthWindow` bounds it
        // instead.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: now)
        follow.streamingChanged(false, at: now)
        #expect(follow.followsGrowth(at: now))
    }

    @Test func theThreadFollowsGrowthItHasNotCaughtUpWithYet() {
        // **The thread growing away from the reader isn't the reader leaving.**
        // A reveal chunk lays out several hundred points in one pass, and the
        // geometry callback runs BEFORE the height change that would follow
        // it, so `isAtFoot`, read off the distance alone, would already be
        // false when the follow asked. The answer would then stream off the
        // bottom of the screen with the pill as the only way to reach it
        // (`AskThreadGeometry.readerScrolledUp(from:)` has the trace).
        //
        // The reader has not moved: same offset, taller content.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 12, contentHeight: 4000), at: now)
        #expect(follow.isAtFoot)
        #expect(follow.followsGrowth(at: now))

        let grown = AskThreadGeometry(
            contentHeight: 4900,
            containerHeight: Self.readable,
            insetTop: Self.insetTop,
            offset: Self.sample(distanceFromContentFoot: 12, contentHeight: 4000).offset
        )
        #expect(grown.distanceFromContentFoot - AskScrollFollow.restingTrailingSpace
                > AskScrollFollow.followWithin)
        follow.geometryChanged(grown, at: now)
        #expect(follow.isAtFoot)
        #expect(follow.followsGrowth(at: now))
        // And no pill for a thread that is about to catch up by itself.
        #expect(!follow.showsJumpPill)
    }

    @Test func aReaderWhoScrollsUpStopsTheFollowEvenMidGrowth() {
        // The other half of the same sample: content unchanged, offset down.
        // That is a drag, a wheel or the momentum of one, and it is the only
        // thing that may take the thread away from its own foot.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 12), at: now)
        #expect(follow.followsGrowth(at: now))

        follow.geometryChanged(Self.sample(distanceFromContentFoot: 600), at: now)
        #expect(!follow.isAtFoot)
        #expect(!follow.followsGrowth(at: now))
        #expect(follow.showsJumpPill)

        // Scrolling back down needs no special case: arriving within the
        // boundary is what says the reader is back.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 12), at: now)
        #expect(follow.isAtFoot)
        #expect(follow.followsGrowth(at: now))
    }

    @Test func aKeyboardCannotTakeTheThreadOffItsFoot() {
        // A keyboard rising shrinks the container and moves the offset with
        // it, which is the shape a naive "the offset went down" test would
        // read as a drag. `readerScrolledUp(from:)` requires the container to
        // have held still.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 12), at: now)
        #expect(follow.followsGrowth(at: now))

        follow.geometryChanged(
            Self.sample(distanceFromContentFoot: 600, containerHeight: Self.readable - 336), at: now
        )
        #expect(follow.isAtFoot)
        #expect(follow.followsGrowth(at: now))
    }

    @Test func aThreadThatFitsIsNeverScrolled() {
        // **A scroll view whose content fits does not refuse a `scrollTo`.**
        // Measured on an iPhone 17 Pro with a two-line first turn: asking for
        // the foot on 294pt of content in a 670pt thread took the offset to -232,
        // a whole navigation bar above its own rest position of -116, and it
        // bounced back the next frame. Nothing was off screen; the thread
        // lifted itself under the bar for no reason and dropped back.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(74, at: now)
        follow.geometryChanged(
            AskThreadGeometry(
                contentHeight: 294, containerHeight: Self.readable,
                insetTop: Self.insetTop, offset: -Self.insetTop
            ),
            at: now
        )
        #expect(!follow.isScrollable)
        #expect(!follow.followsGrowth(at: now))
        #expect(!follow.showsJumpPill)
    }

    @Test func aThreadThatOverflowsIsFollowedAgain() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(74, at: now)
        follow.geometryChanged(
            AskThreadGeometry(
                contentHeight: 294, containerHeight: Self.readable,
                insetTop: Self.insetTop, offset: -Self.insetTop
            ),
            at: now
        )
        #expect(!follow.followsGrowth(at: now))

        // A point past the bottom edge and the thread has somewhere to go.
        follow.geometryChanged(
            AskThreadGeometry(
                contentHeight: Self.readable + 1, containerHeight: Self.readable,
                insetTop: Self.insetTop, offset: -Self.insetTop
            ),
            at: now
        )
        #expect(follow.isScrollable)
        #expect(follow.followsGrowth(at: now))
    }

    // MARK: - Whose growth it is

    @Test func whatTheReaderOpensInASettledTurnDoesNotMoveTheThread() {
        // **What `ownGrowthWindow` is for.** A host's card that opens in place
        // in the settled last turn, taken for the answer arriving, would have
        // the follow scroll the thread to its foot: the chips would stay pinned
        // over the composer and the card would go up under the navigation bar.
        // The rows behind an evidence line open the same way.
        let follow = onAPhone(at: 100)
        follow.streamingChanged(true, at: 100)
        follow.lastTurnHeightChanged(Self.readable + 400, at: 110)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: 110)
        follow.streamingChanged(false, at: 112)

        // Read for a few seconds, then a card opened.
        follow.lastTurnHeightChanged(Self.readable + 700, at: 116)
        #expect(follow.isAtFoot)
        #expect(!follow.followsGrowth(at: 116))
        #expect(!follow.showsJumpPill)
    }

    @Test func theGrowthATurnEndsWithIsStillTheThreads() {
        // The tiles, the evidence line and the chips land in the frame the
        // stream stops, milliseconds after it.
        let follow = onAPhone(at: 100)
        follow.streamingChanged(true, at: 100)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: 100)
        follow.streamingChanged(false, at: 112)
        follow.lastTurnHeightChanged(Self.readable + 400, at: 112.02)
        #expect(follow.followsGrowth(at: 112.02))
        #expect(!follow.followsGrowth(at: 112 + AskScrollFollow.ownGrowthWindow))
    }

    @Test func aStreamIsTheThreadsForAsLongAsItRuns() {
        // The window is for what lands after a stream; a stream needs none,
        // however long the model takes over it.
        let follow = onAPhone(at: 100)
        follow.streamingChanged(true, at: 100)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: 100)
        #expect(follow.followsGrowth(at: 140))
    }

    @Test func aThreadReadBackFromDiskLandsThroughItsFirstMeasurements() {
        // A restored thread, or one opened from the list of chats, arrives
        // through `turnStarted` with nothing streaming, and is measured as it
        // is first laid out.
        let follow = onAPhone(at: 100)
        follow.turnStarted(at: 100)
        follow.lastTurnHeightChanged(Self.readable + 400, at: 100.3)
        #expect(follow.followsGrowth(at: 100.3))
        #expect(!follow.followsGrowth(at: 100 + AskScrollFollow.ownGrowthWindow))
    }

    @Test func thePillLandsTheThreadThroughWhatItBuildsOnTheWay() {
        // The rows a jump to the end builds are measured as they come, and
        // their growth is the thread's.
        let follow = onAPhone(at: 200)
        follow.jumped(at: 200)
        follow.lastTurnHeightChanged(Self.readable + 300, at: 200.2)
        #expect(follow.followsGrowth(at: 200.2))
        #expect(!follow.followsGrowth(at: 200 + AskScrollFollow.ownGrowthWindow))
    }

    @Test func theReadersOwnGrowthArmsNoPill() {
        // A reader who nudged a settled thread up and then opened something in
        // place grew the turn with their own tap. A pill would report what
        // they are already looking at.
        let follow = onAPhone(at: 100)
        let room = AskScrollFollow.restingTrailingSpace
        follow.streamingChanged(true, at: 100)
        follow.lastTurnHeightChanged(Self.readable + 300, at: 110)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room), at: 110)
        follow.streamingChanged(false, at: 112)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 250), at: 115)
        #expect(!follow.isAtFoot)

        follow.lastTurnHeightChanged(Self.readable + 600, at: 120)
        #expect(!follow.hasUnseenGrowth)
        #expect(!follow.showsJumpPill)
    }

    // MARK: - A thread that appears mid-stream

    @Test func aThreadBuiltMidStreamFollowsTheAnswerPastTheOwnGrowthWindow() {
        // **A second window, or a split view's detail rebuilt, while an answer
        // streams.** The screen's follow is new and has heard no stream start:
        // told only that the thread was sent to its end, it followed for
        // `ownGrowthWindow` and then let the answer write itself below the
        // composer, with no pill, until the turn ended.
        let follow = AskScrollFollow()
        #expect(follow.threadAppeared(lastTurn: Self.shown(), streaming: true, at: 100))
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: 100)
        follow.lastTurnHeightChanged(Self.readable + 400, at: 105)
        #expect(follow.followsGrowth(at: 105))

        // The reader scrolls up mid-stream: the way back down is offered at
        // the follow boundary, as on any stream.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace + 250), at: 106)
        #expect(!follow.followsGrowth(at: 106))
        #expect(follow.showsJumpPill)
        follow.lastTurnHeightChanged(Self.readable + 600, at: 107)
        #expect(follow.hasUnseenGrowth)
    }

    @Test func aThreadBuiltWithNothingStreamingKeepsOnlyTheOwnGrowthWindow() {
        // A thread read back from disk or opened from the chats lands through
        // its first measurements, and what grows after that is the reader's.
        let follow = AskScrollFollow()
        #expect(follow.threadAppeared(lastTurn: Self.shown(), streaming: false, at: 100))
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: 100)
        follow.lastTurnHeightChanged(Self.readable + 400, at: 100.3)
        #expect(follow.followsGrowth(at: 100.3))
        #expect(!follow.followsGrowth(at: 100 + AskScrollFollow.ownGrowthWindow))
    }

    @Test func aThreadThatAppearsAfterItsStreamEndedFollowsNoStream() {
        // The appearance says what is streaming now, both ways, so a stream
        // the follow last heard of doesn't outlive the turn it belonged to.
        let follow = onAPhone(at: 100)
        follow.streamingChanged(true, at: 100)
        #expect(follow.threadAppeared(lastTurn: Self.shown(), streaming: false, at: 110))
        #expect(!follow.followsGrowth(at: 110 + AskScrollFollow.ownGrowthWindow))
    }

    // MARK: - The thread coming back into view

    /// A last turn, as a showing of its chat has it.
    private static func shown(_ id: UUID = UUID(), in showing: Int = 1) -> AskShownTurn {
        AskShownTurn(id: id, showing: showing)
    }

    /// A thread with a turn this follow saw arrive, a reader up it at an
    /// earlier answer, far enough for the pill, and the thread gone out of
    /// view: as a reader who scrolled up and tapped a tile leaves it.
    private func aReaderUpTheThread(of turn: AskShownTurn, streaming: Bool = false, at now: TimeInterval) -> AskScrollFollow {
        let follow = AskScrollFollow()
        #expect(follow.threadAppeared(lastTurn: turn, streaming: streaming, at: now))
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace + 1500), at: now + 10)
        #expect(!follow.isAtFoot)
        #expect(follow.showsJumpPill)
        follow.threadDisappeared()
        return follow
    }

    /// A thread with a turn this follow saw arrive, the reader at its foot,
    /// gone out of view with `streaming` saying whether an answer was being
    /// written as it went.
    private func aReaderAtTheFoot(of turn: AskShownTurn, streaming: Bool, at now: TimeInterval) -> AskScrollFollow {
        let follow = AskScrollFollow()
        #expect(follow.threadAppeared(lastTurn: turn, streaming: streaming, at: now))
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: now)
        follow.threadDisappeared()
        return follow
    }

    @Test func theSameThreadComingBackLeavesTheReaderWhereTheyWere() {
        // **Back from a pushed item or another tab, with the same last turn.**
        // The screen's task runs again as the thread reappears, and sent to
        // its end, the reader who had scrolled up to an earlier answer came
        // back to the foot, the follow latched there and the pill gone.
        for streaming in [false, true] {
            let turn = Self.shown()
            let follow = aReaderUpTheThread(of: turn, streaming: streaming, at: 100)
            #expect(!follow.threadAppeared(lastTurn: turn, streaming: streaming, at: 120))
            #expect(!follow.isAtFoot)
            #expect(!follow.followsGrowth(at: 120))
            #expect(follow.showsJumpPill)
        }
    }

    @Test func aNewLastTurnIsSentToItsEnd() {
        // A question asked while the thread was out of view, or as it came
        // back, is an arrival like any other.
        let follow = aReaderUpTheThread(of: Self.shown(), at: 100)
        #expect(follow.threadAppeared(lastTurn: Self.shown(), streaming: true, at: 120))
        #expect(follow.isAtFoot)
        #expect(!follow.isFar)
        #expect(!follow.showsJumpPill)
    }

    @Test func aFollowNewChatReplacedSendsTheSameChatToItsEnd() {
        // New Chat replaces the follow (`AskScreen`), so the same chat
        // opened again from the chats, its last turn the one the old follow
        // saw arrive, is an arrival again.
        let turn = Self.shown()
        _ = aReaderUpTheThread(of: turn, at: 100)
        #expect(AskScrollFollow().threadAppeared(lastTurn: turn, streaming: false, at: 120))
    }

    /// A chat left for another and opened again, out of view the while, has
    /// the last turn this follow saw arrive, and is a chat opened all the
    /// same: another showing of it.
    @Test func aChatOpenedAgainGoesToItsEnd() {
        let turn = Self.shown(in: 1)
        let follow = aReaderUpTheThread(of: turn, at: 100)
        #expect(follow.threadAppeared(lastTurn: Self.shown(turn.id, in: 3), streaming: false, opens: true, at: 120))
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)
        #expect(follow.isOpening)
    }

    @Test func aSettledThreadComingBackIsNoMoveOfItsOwn() {
        // With nothing streaming as the thread went or as it came back, the
        // return isn't the thread's doing: a card the reader at the foot opens
        // just after it grows in place, and nothing it grows reports a pill to
        // a reader up the thread.
        let turn = Self.shown()
        let atTheFoot = aReaderAtTheFoot(of: turn, streaming: false, at: 100)
        #expect(!atTheFoot.threadAppeared(lastTurn: turn, streaming: false, at: 120))
        atTheFoot.lastTurnHeightChanged(Self.readable + 400, at: 120.2)
        #expect(atTheFoot.isAtFoot)
        #expect(!atTheFoot.followsGrowth(at: 120.2))

        let upTheThread = aReaderUpTheThread(of: turn, at: 100)
        #expect(!upTheThread.threadAppeared(lastTurn: turn, streaming: false, at: 120))
        upTheThread.lastTurnHeightChanged(Self.readable + 400, at: 120.2)
        #expect(!upTheThread.hasUnseenGrowth)
    }

    @Test func whatTheReaderOpenedStaysWhereTheyOpenedItAsTheThreadComesBack() {
        // **The latch is not the foot.** A reader who opened a card in the
        // settled last answer, then a tile, holds the latch with the foot
        // below the composer. Sent to its end, the thread took the card up
        // under the bar (`whatTheReaderOpensInASettledTurnDoesNotMoveTheThread`).
        let turn = Self.shown()
        let follow = AskScrollFollow()
        #expect(follow.threadAppeared(lastTurn: turn, streaming: true, at: 100))
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace), at: 100)
        follow.streamingChanged(false, at: 112)
        follow.lastTurnHeightChanged(Self.readable + 700, at: 116)
        #expect(follow.isAtFoot)
        follow.threadDisappeared()
        #expect(!follow.threadAppeared(lastTurn: turn, streaming: false, at: 130))
    }

    @Test func aReaderFollowingAStreamComesBackToItsEnd() {
        // **A reader at the foot who goes to another tab mid-answer** comes
        // back to the end of it, as a new question would, whether it is still
        // being written or ended while they were away, the follow having heard
        // it end or not. The growth the turn ended with may be laid out only
        // as the thread comes back, far past the follow's window, and with the
        // latch holding there is no pill: left where it was, the answer's end
        // sat under the composer with nothing to say so.
        let turn = Self.shown()
        let stillStreaming = aReaderAtTheFoot(of: turn, streaming: true, at: 100)
        #expect(stillStreaming.threadAppeared(lastTurn: turn, streaming: true, at: 130))
        stillStreaming.lastTurnHeightChanged(Self.readable + 400, at: 131)
        #expect(stillStreaming.followsGrowth(at: 131))

        let heardEnding = aReaderAtTheFoot(of: turn, streaming: true, at: 100)
        heardEnding.streamingChanged(false, at: 112)
        #expect(heardEnding.threadAppeared(lastTurn: turn, streaming: false, at: 130))
        heardEnding.lastTurnHeightChanged(Self.readable + 400, at: 130.2)
        #expect(heardEnding.followsGrowth(at: 130.2))
        #expect(!heardEnding.followsGrowth(at: 130 + AskScrollFollow.ownGrowthWindow))

        let unheardEnding = aReaderAtTheFoot(of: turn, streaming: true, at: 100)
        #expect(unheardEnding.threadAppeared(lastTurn: turn, streaming: false, at: 130))
        unheardEnding.lastTurnHeightChanged(Self.readable + 400, at: 130.2)
        #expect(unheardEnding.followsGrowth(at: 130.2))

        // Once: coming back again, with nothing streaming, is a settled
        // thread's return.
        unheardEnding.threadDisappeared()
        #expect(!unheardEnding.threadAppeared(lastTurn: turn, streaming: false, at: 140))
    }

    @Test func aStreamThatStoppedUnheardIsReportedToAReaderUpTheThread() {
        // **A stream the follow didn't hear stop**, for a reader who had
        // scrolled up into the band above the foot, ends as
        // `streamingChanged` would have ended it, had it heard: the growth the
        // turn ended with, laid out as the thread comes back, is reported.
        // Told only that nothing streams now, that reader's pill would take
        // the settled rule, and at 250 pt there would be none, with the turn's
        // end under the composer.
        let turn = Self.shown()
        let room = AskScrollFollow.restingTrailingSpace
        let follow = AskScrollFollow()
        #expect(follow.threadAppeared(lastTurn: turn, streaming: true, at: 100))
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room), at: 100)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 250), at: 110)
        follow.threadDisappeared()
        #expect(!follow.threadAppeared(lastTurn: turn, streaming: false, at: 130))
        follow.lastTurnHeightChanged(Self.readable + 300, at: 130.2)
        #expect(!follow.isAtFoot)
        #expect(!follow.isFar)
        #expect(follow.showsJumpPill)
    }

    // MARK: - The way back down

    @Test func aFinishedThreadOffersTheWayBackButOnlyFromAWayOff() {
        // The pill is not symmetrical with the follow. A settled thread the
        // reader has scrolled a long way up is exactly where a way back down
        // earns its place, since threads grow long, so the pill appears at
        // `farFromFoot`, five times the follow boundary, and never at the 81pt
        // that would put a floating button over the composer of someone who
        // scrolled one line.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        let room = AskScrollFollow.restingTrailingSpace

        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 10), at: now)
        #expect(!follow.showsJumpPill)

        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + AskScrollFollow.followWithin + 1), at: now)
        #expect(!follow.showsJumpPill)

        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + AskScrollFollow.farFromFoot + 1), at: now)
        #expect(follow.showsJumpPill)
    }

    @Test func aStreamUsesTheFollowBoundaryAndNotTheFarOne() {
        // The two distances are not interchangeable: while an answer is
        // growing off the bottom of the screen, anything past the follow
        // boundary means the reader is missing it, and waiting for 400pt
        // would leave four fifths of a screen unreported.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        let room = AskScrollFollow.restingTrailingSpace
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + AskScrollFollow.followWithin + 1), at: now)
        #expect(follow.showsJumpPill)
        #expect(!follow.isFar)
    }

    @Test func theWayBackDownSurvivesTheStreamEnding() {
        // A reader who scrolled up mid-answer and left it there still has the
        // pill when the turn lands. Taking the pill away at the moment the
        // answer finishes is the opposite of what the reader was waiting for.
        //
        // **900pt is past `farFromFoot`, so this holds on the settled rule
        // alone and proves nothing about the sentence above it.** The band
        // between the two boundaries is the case that matters, and
        // `aTurnThatLandedWhileTheReaderWasAwayKeepsTheWayBack` pins it.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace + 900), at: now)
        #expect(follow.showsJumpPill)
        follow.streamingChanged(false, at: now)
        #expect(follow.showsJumpPill)
    }

    @Test func aTurnThatLandedWhileTheReaderWasAwayKeepsTheWayBack() {
        // **The dead zone `hasUnseenGrowth` closes.** Without it, between
        // `followWithin` and `farFromFoot` a settled thread offers neither
        // behaviour: the follow is disengaged, correctly, because the reader
        // scrolled up, and the pill is withheld because 300pt is not 400. So
        // the tiles, the evidence line and the follow-ups all land under the
        // composer and nothing says so.
        //
        // Measured on the demo, iPhone 17 Pro: a reader who drags ~190pt while
        // an answer is arriving settles at `distance=373`, and 373 < 400. That
        // is not an unlucky number: a turn's last growth (tiles, evidence line
        // and chips) is ~300pt, so the band is exactly where one turn's ending
        // puts a reader who touched the thread.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        let room = AskScrollFollow.restingTrailingSpace
        // Away from the foot, but not a way off: inside the band.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 250), at: now)
        // The turn ends: tiles, evidence line and follow-ups in one growth,
        // all of it below the bottom edge.
        follow.lastTurnHeightChanged(Self.readable + 300, at: now)
        follow.streamingChanged(false, at: now)

        #expect(!follow.isAtFoot)
        #expect(!follow.isFar)
        #expect(follow.showsJumpPill)
    }

    @Test func aReaderBrowsingASettledThreadStillEarnsThePill() {
        // The other half, and the reason the band is not simply widened: a
        // reader scrolling back through a long thread that has stopped moving
        // has missed nothing, so a nudge must not summon a floating button
        // over the composer. `farFromFoot` still governs that, unchanged.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        let room = AskScrollFollow.restingTrailingSpace
        follow.lastTurnHeightChanged(Self.readable + 300, at: now)
        // Back at the foot, having seen the whole of the last turn.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room), at: now)
        // Now they go looking — nothing has arrived since.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 250), at: now)

        #expect(!follow.isAtFoot)
        #expect(!follow.showsJumpPill)
    }

    @Test func scrollingBackDownIsAsGoodAsTappingThePill() {
        // The pill is not the only way back, and the flag that keeps it alive
        // has to notice the other one. A reader who drags down to the foot
        // never calls `jumped()`, so clearing the unseen tail there alone
        // would leave the pill armed for the rest of the thread's life — and
        // the next one-line nudge would put it back at 81pt, which is the
        // thing `farFromFoot` exists to prevent.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        let room = AskScrollFollow.restingTrailingSpace
        follow.streamingChanged(true, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 250), at: now)
        follow.lastTurnHeightChanged(Self.readable + 300, at: now)
        follow.streamingChanged(false, at: now)
        #expect(follow.showsJumpPill)

        // Dragged back down, no pill tapped.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room), at: now)
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)

        // And the thread is an ordinary settled one again.
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 250), at: now)
        #expect(!follow.showsJumpPill)
    }

    @Test func aTurnSettlingToFewerLinesIsNotSomethingTheReaderMissed() {
        // `lastTurnHeightChanged` fires on every reflow, and a good half of
        // them are shrinks — measured on the demo, a turn rewrapping from
        // 724pt to 704pt as the final snapshot tidies its prose. A turn that
        // got SHORTER has put nothing out of sight, so it must not arm the
        // pill on a thread the reader is merely browsing.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        let room = AskScrollFollow.restingTrailingSpace
        follow.lastTurnHeightChanged(Self.readable + 300, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room), at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: room + 250), at: now)
        follow.lastTurnHeightChanged(Self.readable + 280, at: now)

        #expect(!follow.showsJumpPill)
    }

    @Test func aTurnStartingDoesNotAssumeTheFootIsInView() {
        // A new question is sent to the thread's foot and the screen does
        // that, but this type hears about the stream before that scroll
        // reports back — so on a long thread the reader is still somewhere
        // else the moment the turn begins. Assuming otherwise is how a thread
        // yanks itself down on the first token.
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace + 600), at: now)
        follow.streamingChanged(true, at: now)
        #expect(!follow.isAtFoot)
        #expect(!follow.followsGrowth(at: now))
        #expect(follow.showsJumpPill)
    }

    @Test func tappingThePillCatchesUpAndTheThreadResumesFollowing() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.lastTurnHeightChanged(Self.readable + 400, at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: AskScrollFollow.restingTrailingSpace + 600), at: now)
        #expect(follow.showsJumpPill)

        follow.jumped(at: now)
        #expect(follow.isAtFoot)
        #expect(!follow.isFar)
        #expect(follow.followsGrowth(at: now))
        #expect(!follow.showsJumpPill)
    }

    // MARK: - The glide to the end

    /// Steps the glide at 60 frames a second, the scroll view reporting each
    /// step as it does on a device, until it arrives or `frames` have gone.
    /// Answers with every offset it passed through.
    private func glide(
        _ follow: AskScrollFollow, through geometry: inout AskThreadGeometry, frames: Int = 120, at now: TimeInterval
    ) -> [CGFloat] {
        var offsets: [CGFloat] = []
        for frame in 0..<frames {
            guard let top = follow.glideStep(after: 1.0 / 60) else { break }
            geometry.offset = top - geometry.insetTop
            follow.geometryChanged(geometry, at: now + Double(frame) / 60)
            offsets.append(geometry.offset)
        }
        return offsets
    }

    @Test func aGlideArrivesWithoutPassingTheEnd() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        var thread = Self.sample(distanceFromContentFoot: 389)
        follow.geometryChanged(thread, at: now)
        follow.glideToEnd()
        #expect(follow.isGliding)

        let offsets = glide(follow, through: &thread, at: now)
        #expect(!follow.isGliding)
        #expect(thread.distanceFromContentFoot == 0)
        #expect(offsets.count < 60, "it is there inside a second")
        #expect(zip(offsets, offsets.dropFirst()).allSatisfy { $0 <= $1 }, "it never comes back up")
    }

    /// **The follow-ups landing on an answer that is still being brought up**,
    /// 116 pt of them 50 ms into the glide for its tiles. SwiftUI's animated
    /// scroll stopped there for half a second and then jumped 389 pt.
    @Test func whatLandsMidGlideOnlyMovesTheEnd() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        var thread = Self.sample(distanceFromContentFoot: 273)
        follow.geometryChanged(thread, at: now)
        follow.glideToEnd()
        let before = glide(follow, through: &thread, frames: 3, at: now)

        thread.contentHeight += 116
        follow.geometryChanged(thread, at: now + 0.05)
        // Asked again for the new growth, it goes on as it was.
        follow.glideToEnd()
        let after = glide(follow, through: &thread, at: now + 0.05)

        #expect(thread.distanceFromContentFoot == 0)
        let steps = zip(before + after, (before + after).dropFirst()).map { $1 - $0 }
        #expect(steps.allSatisfy { $0 >= 0 && $0 < 50 }, "no step back, and none a reader would see as a jump: \(steps)")
    }

    /// The scroll view may take the thread to its end by itself as the content
    /// grows, before the glide's first frame or on the way. The glide goes on
    /// from there: a step from where it had the thread before would take the
    /// reader back up, and read as theirs it would end the glide there.
    ///
    /// The numbers are an answer's cards and then its follow-ups landing on an
    /// iPhone 18 Pro simulator, which rested 222 pt short of its end.
    @Test(arguments: [0, 5])
    func aThreadTheScrollViewTookToItsEndStaysThere(framesBefore: Int) {
        let now: TimeInterval = 100
        let follow = AskScrollFollow()
        follow.streamingChanged(true, at: now)
        var thread = AskThreadGeometry(contentHeight: 784, containerHeight: 619, insetTop: 116, offset: -116)
        follow.geometryChanged(thread, at: now)
        follow.glideToEnd()
        _ = glide(follow, through: &thread, frames: framesBefore, at: now)

        thread.contentHeight = 848
        thread.offset = 113
        follow.geometryChanged(thread, at: now + 0.1)
        follow.streamingChanged(false, at: now + 0.1)
        follow.glideToEnd()
        let offsets = glide(follow, through: &thread, at: now + 0.1)

        #expect(offsets.allSatisfy { $0 == 113 }, "\(offsets)")
        #expect(thread.distanceFromContentFoot == 0)
        #expect(follow.isAtFoot)
        #expect(!follow.isGliding)
    }

    /// The turn's height, which asks for the glide, may be reported before the
    /// scroll view's. A frame between the two finds the thread at the end it
    /// had before the growth, which is no place to stop: nothing asks again
    /// for a growth already asked for.
    ///
    /// The numbers are an answer's follow-ups landing on an iPhone 18 Pro
    /// simulator, which rested their own 64 pt short of its end. In one case the
    /// growth finds no glide under way, and in the others one that has just
    /// set off or just arrived.
    @Test(arguments: [nil, 0, 1])
    func aGlideIsNotOverUntilTheGrowthThatAskedForItIsReported(framesBefore: Int?) {
        let now: TimeInterval = 100
        let follow = AskScrollFollow()
        follow.streamingChanged(true, at: now)
        var thread = AskThreadGeometry(contentHeight: 838, containerHeight: 619, insetTop: 116, offset: 103)
        follow.geometryChanged(thread, at: now)
        if let framesBefore {
            follow.glideToEnd()
            _ = glide(follow, through: &thread, frames: framesBefore, at: now)
        }

        follow.glideToEnd()
        let early = glide(follow, through: &thread, frames: 1, at: now + 0.1)
        thread.contentHeight = 902
        follow.geometryChanged(thread, at: now + 0.15)
        let late = glide(follow, through: &thread, at: now + 0.15)

        #expect(early == [103])
        #expect(late.last == 167, "\(late)")
        #expect(thread.distanceFromContentFoot == 0)
        #expect(!follow.isGliding)
    }

    /// Before the frame that would find a glide's end where it was, the
    /// reader's own step up is still theirs.
    @Test func aStepUpFromAGlidesEndIsTheReaders() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        var thread = Self.sample(distanceFromContentFoot: 0)
        follow.geometryChanged(thread, at: now)
        follow.glideToEnd()
        _ = glide(follow, through: &thread, frames: 1, at: now)
        #expect(follow.isGliding)

        thread.offset -= 120
        follow.geometryChanged(thread, at: now + 0.02)
        #expect(!follow.isGliding)
        #expect(!follow.isAtFoot)
        #expect(follow.glideStep(after: 1.0 / 60) == nil)
    }

    /// A question sent with the keyboard up: the follow-ups go and the wait row
    /// comes before the glide's first frame, and the scroll view has moved the
    /// thread meanwhile. Set off from where it was asked for, the glide's first
    /// step was a leap.
    @Test func aGlideSetsOffFromWhereTheThreadIsAtItsFirstFrame() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        var thread = Self.sample(distanceFromContentFoot: 100)
        follow.geometryChanged(thread, at: now)
        follow.glideToEnd()

        thread.offset -= 87
        thread.contentHeight += 40
        follow.geometryChanged(thread, at: now + 0.1)
        let start = thread.offset
        let first = glide(follow, through: &thread, frames: 1, at: now + 0.1)
        #expect(first.allSatisfy { $0 > start && $0 < start + 20 }, "\(first) from \(start)")
    }

    @Test func aFrameThatComesLateGoesOnFromWhereTheThreadWas() {
        var late = AskThreadGlide()
        var onTime = late
        #expect(
            late.step(from: 0, to: 400, after: 0.5) == onTime.step(from: 0, to: 400, after: AskThreadGlide.longestStep)
        )
    }

    @Test func aGlideThatGoesAtOnceIsThereInTheNextFrame() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 56), at: now)
        follow.glideToEnd(atOnce: true)
        let end = Self.sample(distanceFromContentFoot: 0).visibleTop
        #expect(follow.isGliding)
        #expect(follow.glideStep(after: 1.0 / 60) == end)
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 0), at: now)
        #expect(follow.glideStep(after: 1.0 / 60) == end)
        #expect(!follow.isGliding)
    }

    /// The first frame moves the thread by its own length, and one that comes
    /// late by all the time since the frame before.
    @Test func aFrameIsGivenTheTimeSinceTheOneBefore() {
        let frames = AskFrames()
        #expect(frames.seconds(from: 10, to: 10.25) == 0.25)
        #expect(frames.seconds(from: 10.25, to: 10.5) == 0.25)
        #expect(frames.seconds(from: 11, to: 11.25) == 0.75)

        frames.stop()
        #expect(frames.seconds(from: 20, to: 20.25) == 0.25, "another glide starts from its own first frame")
    }

    @Test func aHandOnTheThreadTakesItFromTheGlide() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        var thread = Self.sample(distanceFromContentFoot: 389)
        follow.geometryChanged(thread, at: now)
        follow.glideToEnd()
        _ = glide(follow, through: &thread, frames: 5, at: now)

        follow.scrollPhaseChanged(.tracking, at: now + 0.1)
        #expect(!follow.isGliding)
        #expect(follow.glideStep(after: 1.0 / 60) == nil)
        // Nor does a growth pull the thread along under the hand.
        follow.glideToEnd()
        #expect(!follow.isGliding)
    }

    /// A scroll up that reports no hold, such as a wheel's: the glide only
    /// goes down, so a step up with the content unchanged is the reader's.
    @Test func aStepBackUpMidGlideIsTheReaders() {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        var thread = Self.sample(distanceFromContentFoot: 389)
        follow.geometryChanged(thread, at: now)
        follow.glideToEnd()
        _ = glide(follow, through: &thread, frames: 5, at: now)

        thread.offset -= 60
        follow.geometryChanged(thread, at: now + 0.1)
        #expect(!follow.isGliding)
        #expect(!follow.isAtFoot)
        #expect(follow.showsJumpPill)
    }

    /// An answer that grew under a finger resting on the thread is caught up
    /// with as it lifts, and a nudge the reader left inside the boundary is
    /// theirs.
    @Test(arguments: [(300, true), (50, false)] as [(CGFloat, Bool)])
    func aHandLettingGoHandsTheThreadBack(distance: CGFloat, glides: Bool) {
        let now: TimeInterval = 100
        let follow = onAPhone(at: now)
        follow.streamingChanged(true, at: now)
        follow.scrollPhaseChanged(.tracking, at: now)
        var grown = Self.sample(distanceFromContentFoot: 0)
        grown.contentHeight += distance
        follow.geometryChanged(grown, at: now + 0.1)
        follow.scrollPhaseChanged(.idle, at: now + 0.2)
        #expect(follow.isGliding == glides)
    }

    @Test func aThreadThatFitsHasNowhereToGlide() {
        let follow = AskScrollFollow()
        follow.glideToEnd()
        #expect(!follow.isGliding, "nor one that has reported nothing")
        follow.geometryChanged(Self.sample(distanceFromContentFoot: 0, contentHeight: 300), at: 100)
        follow.glideToEnd()
        #expect(!follow.isGliding)
    }

    // MARK: - A chat opening

    /// From its first frame, before it has appeared, until it has opened or something
    /// else moves it. An answer's growth is the follow's.
    @Test func anOpeningChatHoldsItsOwnEnd() {
        let now: TimeInterval = 100, turn = Self.shown()
        func opening() -> AskScrollFollow {
            let follow = onAPhone(at: now)
            #expect(follow.holdsItsEnd(opening: turn, streaming: false))
            _ = follow.threadAppeared(lastTurn: turn, streaming: false, opens: true, at: now)
            #expect(follow.isOpening && follow.holdsItsEnd(opening: turn, streaming: false))
            return follow
        }
        let left = opening()
        left.chatOpened()
        #expect(!left.holdsItsEnd(opening: turn, streaming: false))
        let held = opening()
        held.scrollPhaseChanged(.tracking, at: now + 0.1)
        #expect(!held.holdsItsEnd(opening: turn, streaming: false))

        let asked = opening(), question = Self.shown()
        #expect(!asked.holdsItsEnd(opening: question, streaming: true))
        _ = asked.threadAppeared(lastTurn: question, streaming: true, at: now + 0.1)
        #expect(!asked.holdsItsEnd(opening: question, streaming: true) && !asked.holdsItsEnd(opening: question, streaming: false))
        #expect(!asked.holdsItsEnd(opening: nil, streaming: false))
    }

    // MARK: - A resize

    /// The demo's thread on an iPhone 18 Pro simulator, as traced turning it
    /// onto its side and back: `width` across the space between the bars and
    /// `container` down it.
    private static func traced(
        width: CGFloat, container: CGFloat, content: CGFloat,
        offset: CGFloat, inset: CGFloat = insetTop
    ) -> AskThreadGeometry {
        AskThreadGeometry(
            contentHeight: content, containerHeight: container,
            insetTop: inset, offset: offset, containerWidth: width
        )
    }

    /// Upright and at the foot, with the end of the content at the bottom
    /// edge.
    private static let upright = traced(width: 402, container: 670, content: 1657, offset: 871)

    @Test func aPhoneTurnedOnItsSideKeepsTheReaderAtTheFoot() {
        // **A turned phone isn't a drag.** A settled thread, the reader at its
        // foot, the phone turned. The scroll view reported the new width at
        // the old offset, then the offset 117pt lower with nothing else
        // changed: a drag, to two samples. Read as one, it would leave the
        // reader 645pt above the foot once the phone is on its side, behind
        // the pill.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)

        // A width of the rotation's own first, the rows still at estimates for
        // it.
        follow.geometryChanged(Self.traced(width: 340, container: 722, content: 1480, offset: 871), at: now + 0.001)
        follow.geometryChanged(Self.traced(width: 340, container: 722, content: 2205, offset: 871), at: now + 0.008)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.023)
        let beforeTheStep = follow.footRequests
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 754), at: now + 0.028)
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)
        #expect(follow.footRequests > beforeTheStep)

        // The bars' new inset, then the rows measured at the new width, each
        // leaving the foot further down and each asked for again.
        let beforeTheRows = follow.footRequests
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 1765, offset: 792, inset: 78), at: now + 0.034
        )
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 1771, offset: 792, inset: 78), at: now + 0.226
        )
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)
        #expect(follow.footRequests == beforeTheRows + 2)

        // The screen's scroll lands, and there is nothing left to ask for.
        let landed = follow.footRequests
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 1771, offset: 1443, inset: 78), at: now + 0.24
        )
        #expect(follow.isAtFoot)
        #expect(follow.footRequests == landed)
    }

    @Test func theSameStepAfterTheResizeLandsIsTheReaders() {
        // Only the resize's own steps are set aside. Once a sample has left
        // the thread at rest at its foot and `resizeWindow` has passed, the
        // traced step clears the flag as any drag does, and the thread is
        // left where it went.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.01)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 1174), at: now + 0.02)
        let landed = follow.footRequests

        let later = now + 0.01 + Self.lateBy
        #expect(!follow.keepsFootThroughResize(at: later))
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 1057), at: later)
        #expect(!follow.isAtFoot)
        #expect(follow.footRequests == landed)
    }

    @Test func aHandOnTheThreadMidResizeIsTheReaders() {
        // A reader who takes hold of the thread while it is being resized has
        // it from there: the step is theirs, and nothing carries them back to
        // the foot once they let go.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.01)
        let asked = follow.footRequests

        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 754), at: now + 0.02)
        #expect(!follow.isAtFoot)
        follow.scrollPhaseChanged(.idle)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1771, offset: 754), at: now + 0.03)
        #expect(!follow.isAtFoot)
        #expect(follow.footRequests == asked)
    }

    @Test func aReaderUpTheThreadIsLeftWhereTheyWere() {
        // Traced as well: 645pt from the foot upright, and 645pt again with
        // the phone turned back, nothing asked for either way.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 1657, offset: 226), at: now + 1)
        #expect(!follow.isAtFoot)
        #expect(follow.showsJumpPill)

        follow.geometryChanged(Self.traced(width: 340, container: 722, content: 1671, offset: 226), at: now + 10)
        follow.geometryChanged(Self.traced(width: 340, container: 722, content: 2205, offset: 226), at: now + 10.005)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1829, offset: 226), at: now + 10.016)
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 1829, offset: 264, inset: 78), at: now + 10.021
        )
        #expect(!follow.isAtFoot)
        #expect(follow.showsJumpPill)

        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 1657, offset: 226), at: now + 15)
        #expect(!follow.isAtFoot)
        #expect(follow.footRequests == 0)
    }

    @Test func aResizeLeavesWhatTheReaderOpenedWhereTheyOpenedIt() {
        // The latch that keeps a growing thread followed survives the reader's
        // own growth too: a card opened in place in a settled last turn
        // pushes the foot 400pt down and leaves `isAtFoot` set. The resize
        // reads the distance, so it does not carry the reader off the card.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 2057, offset: 871), at: now + 5)
        #expect(follow.isAtFoot)

        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1940, offset: 871), at: now + 10)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1940, offset: 754), at: now + 10.005)
        #expect(follow.footRequests == 0)
    }

    @Test func aKeyboardIsNotAResize() {
        // It takes the height and never the width, so a settled thread it
        // rises over stays where it was, 294pt of it under the keyboard as
        // traced. `aKeyboardCannotTakeTheThreadOffItsFoot` pins the flag's
        // half of that decision; this pins the scroll's.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 376, content: 1657, offset: 871), at: now + 0.01)
        #expect(follow.isAtFoot)
        #expect(follow.footRequests == 0)
    }

    /// Who goes up with the keyboard: a reader at the end as it comes, in the sample
    /// where it has taken the room and nothing has scrolled yet. Not one up the thread,
    /// nor one who opens rows there, which then run on below.
    @Test func theKeyboardTakesUpAReaderWhoWasLeftAtTheEnd() {
        let keyboard: CGFloat = 294, now: TimeInterval = 100
        let follow = AskScrollFollow()
        #expect(follow.wasLeftAtItsEnd)
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 670 - keyboard, content: 1657, offset: 871), at: now + 1)
        #expect(follow.wasLeftAtItsEnd)
        follow.geometryChanged(Self.traced(width: 402, container: 670 - keyboard, content: 1657, offset: 871 + keyboard), at: now + 1.01)
        #expect(follow.wasLeftAtItsEnd)
        follow.geometryChanged(Self.traced(width: 402, container: 670 - keyboard, content: 1900, offset: 871 + keyboard), at: now + 5)
        #expect(!follow.wasLeftAtItsEnd)

        let elsewhere = AskScrollFollow()
        elsewhere.geometryChanged(Self.traced(width: 402, container: 670, content: 1657, offset: 800), at: now)
        elsewhere.geometryChanged(Self.traced(width: 402, container: 670 - keyboard, content: 1657, offset: 800), at: now + 1)
        #expect(!elsewhere.wasLeftAtItsEnd)
    }

    @Test func aKeyboardsHeightAsThePhoneTurnsIsNoStepFromTheFoot() {
        // **Recorded in two push gates' runs of the demo's
        // testAThreadAtItsFootStaysThereOnItsSide on an iPhone 18 Pro
        // simulator**, with no keyboard on screen: as the turn began, the
        // composer rose about 295 pt, a portrait keyboard's height, over a
        // thread that hadn't moved, and stayed up through the rotation.
        // Decided from that sample, the reader was that far from the foot,
        // nothing was asked for, and on its side the newest answer was under
        // the composer.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 376, content: 1657, offset: 871), at: now + 0.001)

        follow.geometryChanged(Self.traced(width: 340, container: 428, content: 1480, offset: 871), at: now + 0.002)
        follow.geometryChanged(Self.traced(width: 340, container: 428, content: 2205, offset: 871), at: now + 0.008)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.023)
        let beforeTheStep = follow.footRequests
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 754), at: now + 0.028)
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)
        #expect(follow.footRequests > beforeTheStep)

        let landed = follow.footRequests
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 1771, offset: 1443, inset: 78), at: now + 0.24
        )
        #expect(follow.footRequests == landed)
        #expect(!follow.keepsFootThroughResize(at: now + 0.24 + Self.lateBy))
    }

    @Test func aReaderAtTheFootUnderAKeyboardIsAtTheFootOnItsSide() {
        // A keyboard that is up takes the same 294 pt and moves nothing
        // (`aKeyboardIsNotAResize`), so the reader at the foot as it rose is
        // still there when the phone turns under it.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 376, content: 1657, offset: 871), at: now + 1)

        follow.geometryChanged(Self.traced(width: 750, container: 60, content: 1540, offset: 871), at: now + 10)
        #expect(follow.isAtFoot)
        #expect(follow.footRequests > 0)
    }

    @Test func aKeyboardLeavingBringsTheFootBackIntoView() {
        // Traced on the demo as a question was sent: the thread 291 pt short
        // of its foot under the keyboard, then the keyboard gone in one
        // sample, the offset unchanged and the content's end 3 pt above the
        // bottom edge. The inset going brings the reader to the foot, so a
        // turn that begins there keeps them at it.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.traced(width: 402, container: 376, content: 805, offset: 22), at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 805, offset: 22), at: now + 0.02)

        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 940, offset: 22), at: now + 0.03)
        #expect(follow.isAtFoot)
        #expect(follow.footRequests > 0)
    }

    @Test func aReaderWhoScrolledUpUnderAKeyboardIsLeftWhereTheyWere() {
        // Only a change of the container's height alone carries the foot
        // over: a reader who scrolls up the thread with the keyboard up has
        // left it, and the turn leaves them where they went.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 402, container: 376, content: 1657, offset: 871), at: now + 1)
        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(Self.traced(width: 402, container: 376, content: 1657, offset: 371), at: now + 2)
        follow.scrollPhaseChanged(.idle)
        #expect(!follow.isAtFoot)

        follow.geometryChanged(Self.traced(width: 750, container: 60, content: 1540, offset: 371), at: now + 10)
        follow.geometryChanged(Self.traced(width: 750, container: 60, content: 1540, offset: 254), at: now + 10.005)
        #expect(!follow.isAtFoot)
        #expect(follow.footRequests == 0)
    }

    @Test func aResizesRequestsLapseWithIt() {
        // `AskScreen` answers `footRequests` from a task that also runs each
        // time the thread appears, with whatever count the last resize left,
        // so it asks this first: no once the thread has come to rest at its
        // foot, and no once a hand is on the thread or the thread's own jump
        // is taking it there.
        let now: TimeInterval = 100
        let past = now + 0.01 + Self.lateBy
        func turned() -> AskScrollFollow {
            let follow = AskScrollFollow()
            follow.geometryChanged(Self.upright, at: now)
            follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.01)
            #expect(follow.footRequests > 0)
            #expect(follow.keepsFootThroughResize(at: now + 0.02))
            return follow
        }

        let landed = turned()
        landed.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 1174), at: now + 0.03)
        #expect(!landed.keepsFootThroughResize(at: now + 0.04))
        #expect(!landed.keepsFootThroughResize(at: past))

        let held = turned()
        held.scrollPhaseChanged(.interacting)
        #expect(!held.keepsFootThroughResize(at: now + 0.02))
        held.scrollPhaseChanged(.idle)
        #expect(!held.keepsFootThroughResize(at: past))

        let jumped = turned()
        jumped.jumped(at: now + 0.02)
        #expect(!jumped.keepsFootThroughResize(at: now + 0.03))
    }

    @Test func aPhoneTurnedUprightAgainKeepsTheReaderAtTheFoot() {
        // **Traced on the demo's thread on an iPhone 18 Pro simulator**, turned
        // upright from its side with the reader at the foot. The thread came
        // to rest at its foot and then, after the screen's scroll for a
        // request it had already answered, 52 pt above it with nothing else
        // changed, before the bars' inset came back. Inside `resizeWindow`
        // that step is still the resize's, and asked for again.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        let third: CGFloat = 1.0 / 3
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 943, offset: 614 + third, inset: 78), at: now
        )

        follow.geometryChanged(
            Self.traced(width: 874, container: 232, content: 943, offset: 614 + third, inset: 78), at: now + 1.6
        )
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 908, offset: 614 + third, inset: 78), at: now + 1.609
        )
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 212 + third, inset: 78), at: now + 1.616
        )
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 264 + third, inset: 78), at: now + 1.619
        )
        let beforeTheStep = follow.footRequests
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 212 + third, inset: 78), at: now + 1.624
        )
        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 1013, offset: 174 + third), at: now + 1.625)
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)
        #expect(follow.footRequests == beforeTheStep + 2)

        let landed = follow.footRequests
        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 1013, offset: 226 + third), at: now + 1.63)
        #expect(follow.footRequests == landed)
        #expect(!follow.keepsFootThroughResize(at: now + 1.63 + Self.lateBy))
    }

    // MARK: - A card answered at the thread's end

    /// A card under its line with the thread at rest at its end, as traced on
    /// an iPhone 18 Pro simulator.
    private static let aCardWaiting = AskThreadGeometry(
        contentHeight: 1370, containerHeight: 621, insetTop: 116, offset: 632.7, containerWidth: 402
    )

    @Test func aCardAnsweredAtTheEndAsksForTheEndOnce() {
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.aCardWaiting, at: 100)
        #expect(follow.endRequests == 0)
        follow.cardAnswered(of: UUID())
        #expect(follow.endRequests == 1)

        // The card in its line's place and the thread at its new end ask for
        // nothing more, and neither does a scroll view that left it past it.
        for offset in [607, 632.7] as [CGFloat] {
            var answered = Self.aCardWaiting
            answered.contentHeight = 1344
            answered.offset = offset
            follow.geometryChanged(answered, at: 110)
            #expect(follow.endRequests == 1)
            #expect(follow.isAtFoot)
            #expect(!follow.showsJumpPill)
        }
    }

    /// The reader has scrolled up, or the thread is past its end already.
    @Test(arguments: [600, 500, 690] as [CGFloat])
    func aCardAnsweredAwayFromTheEndMovesNothing(_ offset: CGFloat) {
        let follow = AskScrollFollow()
        var elsewhere = Self.aCardWaiting
        elsewhere.offset = offset
        follow.geometryChanged(elsewhere, at: 100)
        follow.cardAnswered(of: UUID())
        #expect(follow.endRequests == 0)
    }

    @Test(arguments: [ScrollPhase.tracking, .interacting, .decelerating, .animating])
    func aCardAnsweredInMotionLeavesTheMotionAlone(_ phase: ScrollPhase) {
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.aCardWaiting, at: 100)
        follow.scrollPhaseChanged(phase)
        follow.cardAnswered(of: UUID())
        #expect(follow.endRequests == 0)
    }

    @Test func aCardAnsweredInAThreadThatFitsMovesNothing() {
        let follow = AskScrollFollow()
        // Before the thread has reported any geometry, too.
        follow.cardAnswered(of: UUID())
        var fits = Self.aCardWaiting
        fits.contentHeight = 621
        fits.offset = -116
        follow.geometryChanged(fits, at: 100)
        #expect(abs(fits.distanceFromContentFoot) <= 1, "At its end, and all of it on screen.")
        follow.cardAnswered(of: UUID())
        #expect(follow.endRequests == 0)
    }

    // MARK: - What came of an answered card

    /// The line that says so is asked for in the window whose card was
    /// answered, once for each answer.
    @Test func whatCameOfAnAnsweredCardIsBroughtIntoView() {
        let (follow, elsewhere) = (AskScrollFollow(), AskScrollFollow())
        for window in [follow, elsewhere] { window.geometryChanged(Self.aCardWaiting, at: 100) }
        let card = UUID()
        follow.cardAnswered(of: card)
        #expect(follow.arrivedOutcome == nil, "Nothing has come of it yet.")
        for window in [follow, elsewhere] { window.outcomeArrived(of: card) }
        #expect(follow.arrivedOutcome?.place == AskOutcomePlace(turn: card))
        #expect(elsewhere.arrivedOutcome == nil, "Another window's reader is somewhere of their own.")

        let first = follow.arrivedOutcome
        follow.outcomeArrived(of: card)
        #expect(follow.arrivedOutcome == first)
        follow.cardAnswered(of: card)
        follow.outcomeArrived(of: card)
        #expect(follow.arrivedOutcome != first && follow.arrivedOutcome?.place == first?.place, "An undo, after the yes.")
    }

    /// A hand on the thread since, or a thread that fits.
    @Test func whatCameOfACardMovesNoReaderWhoWentElsewhere() {
        let card = UUID()
        let follow = AskScrollFollow()
        follow.cardAnswered(of: card)
        follow.outcomeArrived(of: card)
        #expect(follow.arrivedOutcome == nil, "All of it is on screen.")

        follow.geometryChanged(Self.aCardWaiting, at: 100)
        follow.cardAnswered(of: card)
        follow.scrollPhaseChanged(.interacting)
        follow.scrollPhaseChanged(.idle)
        follow.outcomeArrived(of: card)
        #expect(follow.arrivedOutcome == nil)
    }

    // MARK: - The tab bar opening under the thread

    /// A thread at rest at its end over a minimized tab bar, and the same
    /// thread once a tap has opened the bar with the slot above it, as traced
    /// on an iPhone 18 Pro simulator.
    private static let overAMinimizedBar = AskThreadGeometry(
        contentHeight: 1013, containerHeight: 675, insetTop: 116, offset: 222, containerWidth: 402
    )

    private static func overAnOpenBar(_ before: AskThreadGeometry) -> AskThreadGeometry {
        var after = before
        after.containerHeight -= 56
        return after
    }

    /// The scroll view's sample with the new inset comes before the bars are
    /// heard to rise, over a thread at its end or where a follow left it,
    /// 10.7 pt short.
    @Test(arguments: [222, 211.3] as [CGFloat])
    func aBarOpeningTakesAThreadAtItsEndToTheNewOne(_ offset: CGFloat) {
        let follow = AskScrollFollow()
        var thread = Self.overAMinimizedBar
        thread.offset = offset
        follow.geometryChanged(thread, at: 100)
        thread = Self.overAnOpenBar(thread)
        follow.geometryChanged(thread, at: 110)
        #expect(follow.restsAtItsEnd(at: 110))
        follow.glideToEnd()
        _ = glide(follow, through: &thread, at: 110)
        #expect(thread.offset == 278)
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)

        // Minimized again, with the thread at that end, and opened again.
        follow.geometryChanged(Self.overAMinimizedBar, at: 120)
        follow.geometryChanged(Self.overAnOpenBar(Self.overAMinimizedBar), at: 130)
        #expect(follow.restsAtItsEnd(at: 130))
    }

    /// A reader who has scrolled up, until the last turn's foot is out of view
    /// or a long way, stays there.
    @Test(arguments: [209, 132.7, -116] as [CGFloat])
    func aBarOpeningMovesNoReaderWhoIsElsewhere(_ offset: CGFloat) {
        let follow = AskScrollFollow()
        var elsewhere = Self.overAMinimizedBar
        elsewhere.offset = offset
        follow.geometryChanged(elsewhere, at: 100)
        follow.geometryChanged(Self.overAnOpenBar(elsewhere), at: 110)
        #expect(!follow.restsAtItsEnd(at: 110))
    }

    @Test(arguments: [ScrollPhase.tracking, .interacting, .decelerating, .animating])
    func aBarOpeningInMotionLeavesTheMotionAlone(_ phase: ScrollPhase) {
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.overAMinimizedBar, at: 100)
        follow.scrollPhaseChanged(phase, at: 110)
        #expect(!follow.restsAtItsEnd(at: 110))
    }

    /// A bar tapped open while the thread follows an answer: the glide under
    /// way lands over the open bar, with nothing asked of it.
    @Test func aBarOpeningMidGlideOnlyMovesTheEnd() {
        let follow = AskScrollFollow()
        var thread = Self.overAMinimizedBar
        follow.streamingChanged(true, at: 100)
        follow.geometryChanged(thread, at: 100)
        thread.contentHeight += 116
        follow.geometryChanged(thread, at: 100.1)
        follow.glideToEnd()
        _ = glide(follow, through: &thread, frames: 5, at: 100.1)
        thread = Self.overAnOpenBar(thread)
        follow.geometryChanged(thread, at: 100.2)
        #expect(!follow.restsAtItsEnd(at: 100.2))
        _ = glide(follow, through: &thread, at: 100.2)
        #expect(thread.distanceFromContentFoot == 0)
    }

    @Test func aBarOpeningMayLeaveAThreadThatFittedWithSomewhereToGo() {
        let follow = AskScrollFollow()
        // No thread on screen yet: the bars rise under the first screen too.
        #expect(!follow.restsAtItsEnd(at: 90))

        var fits = Self.overAMinimizedBar
        fits.contentHeight = 650
        fits.offset = -116
        follow.geometryChanged(fits, at: 100)
        follow.glideToEnd()
        #expect(!follow.isGliding, "All of it is over a minimized bar,")
        fits = Self.overAnOpenBar(fits)
        follow.geometryChanged(fits, at: 110)
        #expect(follow.restsAtItsEnd(at: 110))
        follow.glideToEnd()
        _ = glide(follow, through: &fits, at: 110)
        #expect(fits.visibleTop == 31, "and not over an open one.")
    }

    /// The bars' new inset is a resize's last step, and a chat being laid out
    /// keeps its own end: each is there at once.
    @Test func barsThatRiseInAResizeOrAnOpeningAreTheirs() {
        let turned = AskScrollFollow()
        turned.geometryChanged(Self.upright, at: 100)
        turned.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: 100.023)
        #expect(!turned.restsAtItsEnd(at: 100.24))
        #expect(turned.keepsFootThroughResize(at: 100.24))

        let opened = AskScrollFollow()
        _ = opened.threadAppeared(lastTurn: Self.shown(), streaming: false, opens: true, at: 100)
        opened.geometryChanged(Self.overAMinimizedBar, at: 100.1)
        opened.geometryChanged(Self.overAnOpenBar(Self.overAMinimizedBar), at: 100.2)
        #expect(!opened.restsAtItsEnd(at: 100.2))
    }

    // MARK: - A resize on a loaded device

    /// The traced turn's samples come in the same order on a loaded device,
    /// further apart: a push gate's run of the demo's
    /// testAThreadAtItsFootStaysThereOnItsSide, with a load average of about
    /// 20 on 12 cores, left the newest answer under the composer on its side.
    /// Nothing in these four has answered the resize yet, so each is still
    /// its own, however late it comes.
    private static let lateBy = AskScrollFollow.resizeWindow + 0.1

    @Test func theScrollViewsStepAfterTheNewWidthIsTheResizesHoweverLate() {
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.023)
        let beforeTheStep = follow.footRequests

        let late = now + 0.023 + Self.lateBy
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 754), at: late)
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)
        #expect(follow.footRequests > beforeTheStep)
        #expect(follow.keepsFootThroughResize(at: late))
    }

    @Test func rowsMeasuredAtTheNewWidthAreAskedForHoweverLate() {
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.023)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 754), at: now + 0.028)
        let beforeTheRows = follow.footRequests

        let late = now + 0.028 + Self.lateBy
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 1765, offset: 792, inset: 78), at: late
        )
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 1771, offset: 792, inset: 78), at: late + 1
        )
        #expect(follow.isAtFoot)
        #expect(!follow.showsJumpPill)
        #expect(follow.footRequests == beforeTheRows + 2)
        #expect(follow.keepsFootThroughResize(at: late + 1))
    }

    @Test func aRequestTheScreenAnswersLateIsStillTheResizes() {
        // `AskScreen` answers from a task, which asks again as it runs: on a
        // loaded device that can be long after the sample that asked.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.023)
        #expect(follow.footRequests > 0)
        #expect(follow.keepsFootThroughResize(at: now + 0.023 + Self.lateBy))
    }

    @Test func theTurnsSecondWidthIsTheSameResizeHoweverLate() {
        // The rotation's own width first, the content's end 229pt above the
        // bottom edge, then the rows at their estimates for it, the last
        // turn's end 484pt below it. The first frame has the end in view and
        // isn't at rest there, so it answers nothing; and decided again from
        // the second when the phone's width on its side comes, the resize
        // would let the reader go.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 340, container: 722, content: 1480, offset: 871), at: now + 0.001)

        let late = now + 0.001 + Self.lateBy
        let beforeTheRows = follow.footRequests
        follow.geometryChanged(Self.traced(width: 340, container: 722, content: 2205, offset: 871), at: late)
        #expect(follow.footRequests == beforeTheRows + 1)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: late + 0.007)
        #expect(follow.isAtFoot)
        #expect(follow.footRequests == beforeTheRows + 2)
        #expect(follow.keepsFootThroughResize(at: late + 0.007))
    }

    @Test func whatTheReaderDoesAfterTheResizeLandsAsksForNothing() {
        // Once the thread has come to rest at its foot and `resizeWindow` has
        // passed, the resize is over: a card the reader opens in place in the
        // settled last turn grows where it stands, and a keyboard rises over
        // the thread, on their second samples as on their first.
        let now: TimeInterval = 100
        func landed() -> AskScrollFollow {
            let follow = AskScrollFollow()
            follow.geometryChanged(Self.upright, at: now)
            follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.01)
            follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 1174), at: now + 0.02)
            return follow
        }

        let card = landed()
        let beforeTheCard = card.footRequests
        card.geometryChanged(Self.traced(width: 750, container: 250, content: 1740, offset: 1174), at: now + 60)
        card.geometryChanged(Self.traced(width: 750, container: 250, content: 1940, offset: 1174), at: now + 60.02)
        #expect(card.footRequests == beforeTheCard)
        #expect(!card.keepsFootThroughResize(at: now + 60.02))

        let keyboard = landed()
        let beforeTheKeyboard = keyboard.footRequests
        keyboard.geometryChanged(Self.traced(width: 750, container: 150, content: 1540, offset: 1174), at: now + 60)
        keyboard.geometryChanged(Self.traced(width: 750, container: 60, content: 1540, offset: 1174), at: now + 60.02)
        #expect(keyboard.footRequests == beforeTheKeyboard)
    }

    @Test func aStepBackAfterALateLandingIsTheReaders() {
        // **What the window still decides**, and the cost of an event that
        // can't. The upright turn's samples, with the thread first at rest at
        // its foot past `resizeWindow`: a step back up after that comes after
        // the resize is over. Nothing tells it from a reader's scroll that
        // reports no phase, so it is read as one, inside the follow boundary,
        // and the thread rests 41pt short of its foot. The traced step came
        // from a scroll the screen no longer makes
        // (`aRequestTheThreadHasAnsweredIsNotAnsweredAgain`).
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        let third: CGFloat = 1.0 / 3
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 943, offset: 614 + third, inset: 78), at: now
        )
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 212 + third, inset: 78), at: now + 1
        )
        let late = now + 1 + Self.lateBy
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 264 + third, inset: 78), at: late
        )
        let landed = follow.footRequests
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 212 + third, inset: 78), at: late + 0.005
        )
        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 1013, offset: 174 + third), at: late + 0.006)
        #expect(follow.footRequests == landed)
        #expect(follow.isAtFoot)
    }

    @Test func aRequestTheThreadHasAnsweredIsNotAnsweredAgain() {
        // The upright turn again, as it went once the screen stopped
        // answering such a request: at rest at the foot when the request's
        // task asks, at rest there again in the next sample, and through the
        // bars' new inset, with nothing asked for after the first rest.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        let third: CGFloat = 1.0 / 3
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 943, offset: 614 + third, inset: 78), at: now
        )
        follow.geometryChanged(
            Self.traced(width: 874, container: 232, content: 943, offset: 614 + third, inset: 78), at: now + 1.6
        )
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 888, offset: 614 + third, inset: 78), at: now + 1.608
        )
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 212 + third, inset: 78), at: now + 1.615
        )
        #expect(follow.keepsFootThroughResize(at: now + 1.615))

        let rested = follow.footRequests
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 264 + third, inset: 78), at: now + 1.617
        )
        #expect(!follow.keepsFootThroughResize(at: now + 1.617))
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 1013, offset: 264 + third, inset: 78), at: now + 1.62
        )
        follow.geometryChanged(Self.traced(width: 402, container: 670, content: 1013, offset: 226 + third), at: now + 1.622)
        #expect(follow.footRequests == rested)
        #expect(!follow.keepsFootThroughResize(at: now + 1.622))
        #expect(follow.isAtFoot)
    }

    @Test func aResizeThatNeverLandsKeepsTheFootUntilTheReaderTakesHold() {
        // **The cost of no clock**: a request the screen never lands keeps the
        // resize under way, so what grows the thread next, a minute on, is
        // still taken to the foot. Only a hand on the thread lets it go, and
        // off iOS no hand is read.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.upright, at: now)
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1540, offset: 871), at: now + 0.01)
        #expect(follow.keepsFootThroughResize(at: now + 60))

        let beforeTheCard = follow.footRequests
        follow.geometryChanged(Self.traced(width: 750, container: 250, content: 1940, offset: 871), at: now + 60)
        #expect(follow.footRequests == beforeTheCard + 1)

        follow.scrollPhaseChanged(.interacting)
        follow.scrollPhaseChanged(.idle)
        #expect(!follow.keepsFootThroughResize(at: now + 60.1))
    }

    // MARK: - The navigation bar

    /// A thread of 1,657 pt on an iPhone 18 Pro, at `offset`. The inset and
    /// the space between the bars stay the open bar's, as the screen asks, so
    /// a sample says nothing of the bar but where the thread is. 871 is its
    /// foot.
    private static func atOffset(_ offset: CGFloat) -> AskThreadGeometry {
        traced(width: 402, container: 670, content: 1657, offset: offset)
    }

    @Test func theReadersScrollDownMinimizesTheBarAndUpOpensIt() {
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.atOffset(300))
        follow.scrollPhaseChanged(.interacting)
        #expect(!follow.barLooksMinimized)
        follow.geometryChanged(Self.atOffset(340))
        #expect(follow.barLooksMinimized)
        follow.scrollPhaseChanged(.decelerating)
        follow.geometryChanged(Self.atOffset(420))
        follow.scrollPhaseChanged(.idle)
        #expect(follow.barLooksMinimized, "It stays so once the hand has gone.")

        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(Self.atOffset(380))
        #expect(!follow.barLooksMinimized)
    }

    @Test func aBounceAtTheFootLeavesTheBarMinimized() {
        // Traced on the demo on an iPhone 18 Pro simulator: a swipe down at the
        // foot took the offset 80 pt past it and back, the bar minimized.
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.atOffset(800))
        follow.scrollPhaseChanged(.interacting)
        for offset in [871, 910.0] { follow.geometryChanged(Self.atOffset(offset)) }
        follow.scrollPhaseChanged(.decelerating)
        for offset in [951, 935, 905, 876.5, 871] { follow.geometryChanged(Self.atOffset(offset)) }
        follow.scrollPhaseChanged(.idle)
        #expect(follow.barLooksMinimized)

        // Up from the foot, it is the reader's.
        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(Self.atOffset(860))
        #expect(!follow.barLooksMinimized)
    }

    @Test func theThreadsOwnScrollLeavesTheBarAsItWas() {
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.atOffset(300))
        follow.scrollPhaseChanged(.animating)
        follow.geometryChanged(Self.atOffset(871))
        follow.scrollPhaseChanged(.idle)
        #expect(!follow.barLooksMinimized, "The screen held it open.")

        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(Self.atOffset(500))
        follow.geometryChanged(Self.atOffset(600))
        follow.scrollPhaseChanged(.animating)
        follow.geometryChanged(Self.atOffset(871))
        #expect(follow.barLooksMinimized, "The reader minimized it, and the pill's jump leaves it.")
    }

    @Test func aBarHeldOpenIsOpenWhateverTheReaderScrolls() {
        // As Done shows, a page is pushed or the screen scrolls the thread.
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.atOffset(300))
        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(Self.atOffset(400))
        #expect(follow.barLooksMinimized)

        follow.barMayMinimize(false)
        #expect(!follow.barLooksMinimized)
        follow.geometryChanged(Self.atOffset(450))
        follow.barMayMinimize(true)
        #expect(!follow.barLooksMinimized, "Nor did a scroll down under the hold minimize it.")

        follow.geometryChanged(Self.atOffset(500))
        #expect(follow.barLooksMinimized)
    }

    @Test func theTopOfTheThreadOpensTheBar() {
        // A tap on the status bar, which is no hand on the thread.
        let follow = AskScrollFollow()
        follow.geometryChanged(Self.atOffset(300))
        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(Self.atOffset(400))
        follow.scrollPhaseChanged(.animating)
        follow.geometryChanged(Self.atOffset(-Self.insetTop))
        #expect(!follow.barLooksMinimized)
    }

    @Test func aLateInsetIsNoScroll() {
        // Traced on an iPhone 18 Pro simulator under load: turned on its side,
        // the bars' shorter inset came seconds after the width, the offset
        // moving with it. Here it comes with the reader's hand on the thread.
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(Self.traced(width: 374.5, container: 250, content: 433, offset: 2.5), at: now)
        follow.scrollPhaseChanged(.interacting)
        follow.geometryChanged(
            Self.traced(width: 374.5, container: 250, content: 433, offset: 40.5, inset: 78), at: now + 10
        )
        #expect(!follow.barLooksMinimized)
    }

    @Test func aThreadThatFitsEitherWayAsksForNothing() {
        let follow = AskScrollFollow()
        let now: TimeInterval = 100
        follow.geometryChanged(
            Self.traced(width: 402, container: 670, content: 294, offset: -Self.insetTop), at: now
        )
        follow.geometryChanged(
            Self.traced(width: 750, container: 250, content: 210, offset: -Self.insetTop), at: now + 0.01
        )
        #expect(!follow.isScrollable)
        #expect(follow.footRequests == 0)
    }
}

/// The five numbers the thread reads off its scroll view, and the term in them
/// that is easy to miss.
@Suite(.hangBackstop) @MainActor struct AskThreadGeometryTests {

    /// An iPhone 17 Pro's Ask screen, as instrumented on the demo: an 874pt
    /// scroll view with a 116pt navigation bar over it and an 88pt composer
    /// under it, leaving 670 between them.
    private static let container: CGFloat = 670
    private static let insetTop: CGFloat = 116
    private static let insetBottom: CGFloat = 88

    /// Where `contentOffset.y` sits when the content's foot is at the bottom
    /// edge.
    private static func offsetAtFoot(contentHeight: CGFloat) -> CGFloat {
        contentHeight + insetBottom - (container + insetTop + insetBottom)
    }

    @Test func theFootIsZeroAwayFromTheFoot() {
        // **The term that is easy to miss.** Without `insetTop` this reads
        // 116, the height of the navigation bar, which is past
        // `AskScrollFollow.followWithin`, so on every thread long enough to
        // scroll the follow would never engage and the pill would never leave.
        let metrics = AskThreadGeometry(
            contentHeight: 713,
            containerHeight: Self.container,
            insetTop: Self.insetTop,
            offset: Self.offsetAtFoot(contentHeight: 713)
        )
        #expect(metrics.distanceFromContentFoot == 0)
    }

    @Test func aThreadAtRestIsAsFarFromItsFootAsItOverflows() {
        // At rest the offset is `-insetTop`, not zero: the content starts
        // below the bar. What is left below the bottom edge is everything the
        // screen cannot hold.
        let content: CGFloat = 1039
        let metrics = AskThreadGeometry(
            contentHeight: content,
            containerHeight: Self.container,
            insetTop: Self.insetTop,
            offset: -Self.insetTop
        )
        #expect(metrics.distanceFromContentFoot == content - Self.container)
    }

    @Test func aDecreasedOffsetWithEverythingElseHeldStillReadsAsTheReader() {
        // What clears `AskScrollFollow.isAtFoot`. Growth changes the content,
        // a keyboard changes the container and a resize its width as well, a
        // bar resolving its height changes the inset, and each of those moves
        // the reader's distance from the foot without the reader having moved
        // at all. It isn't proof of a hand, though: the thread's own glide
        // back up takes the reader's shape, which is what
        // `AskScrollFollow.geometryChanged(_:at:)` answers.
        let resting = AskThreadGeometry(
            contentHeight: 1000, containerHeight: Self.container,
            insetTop: Self.insetTop, offset: 200
        )

        var dragged = resting
        dragged.offset = 120
        #expect(dragged.readerScrolledUp(from: resting))

        var scrolledBackDown = resting
        scrolledBackDown.offset = 260
        #expect(!scrolledBackDown.readerScrolledUp(from: resting))

        var grown = resting
        grown.contentHeight = 1900
        #expect(!grown.readerScrolledUp(from: resting))

        // The shapes that move the offset for the reader. A keyboard rising
        // takes the container and the offset together; a bar resolving its
        // height takes the inset and the offset together. Both look like a
        // drag to anything that reads the offset alone.
        var keyboard = resting
        keyboard.containerHeight = Self.container - 336
        keyboard.offset = 120
        #expect(!keyboard.readerScrolledUp(from: resting))

        var barResolved = resting
        barResolved.insetTop = 0
        barResolved.offset = 84
        #expect(!barResolved.readerScrolledUp(from: resting))

        // A resize, which the width alone is enough to say.
        var turned = resting
        turned.containerWidth = 750
        turned.offset = 120
        #expect(!turned.readerScrolledUp(from: resting))
    }
}

/// Whether the newest question is on screen, which its tip waits for
/// (`AskScrollFollow.questionInView`): whole between the bars, and the newest
/// turn's own.
@Suite(.hangBackstop) @MainActor struct AskQuestionInViewTests {

    /// An iPhone's thread at rest at its top: 670 pt between a 116 pt bar and
    /// the composer, so the content's top is at the bar's edge.
    private static func atTop(contentHeight: CGFloat = 2000) -> AskThreadGeometry {
        AskThreadGeometry(contentHeight: contentHeight, containerHeight: 670, insetTop: 116, offset: -116)
    }

    @Test func aQuestionShowsOnlyWholeBetweenTheBars() {
        let resting = Self.atTop()
        #expect(resting.shows(top: 8, bottom: 52))
        // Its foot behind the composer, at the bottom of the 670 pt.
        #expect(!resting.shows(top: 640, bottom: 684))
        #expect(resting.shows(top: 620, bottom: 670))

        // Scrolled 300 pt down the thread: the band is 300 to 970.
        var scrolled = resting
        scrolled.offset = 184
        #expect(!scrolled.shows(top: 8, bottom: 52), "under the navigation bar's glass")
        #expect(scrolled.shows(top: 300, bottom: 344))
        // Half a point either way is a frame landing in fractions.
        #expect(scrolled.shows(top: 299.5, bottom: 970.5))
    }

    @Test func theNewestQuestionIsInViewOnceItSaysWhereItIs() {
        let follow = AskScrollFollow()
        let turn = AskShownTurn(id: UUID(), showing: 1)
        follow.geometryChanged(Self.atTop(), at: 100)
        #expect(follow.questionInView == nil, "nothing has said where it is")

        follow.questionPlaced(CGRect(x: 200, y: 8, width: 150, height: 44), of: turn)
        #expect(follow.questionInView == turn)

        // The reader scrolls it up under the bar, and back.
        var scrolled = Self.atTop()
        scrolled.offset = 184
        follow.geometryChanged(scrolled, at: 101)
        #expect(follow.questionInView == nil)
        follow.geometryChanged(Self.atTop(), at: 102)
        #expect(follow.questionInView == turn)
    }

    /// A long answer leaves its question over the top, since the thread
    /// follows its foot and never pins the question (ARCHITECTURE.md,
    /// Rejected designs).
    @Test func aQuestionALongAnswerPushedOffTheTopIsOutOfView() {
        let follow = AskScrollFollow()
        let turn = AskShownTurn(id: UUID(), showing: 1)
        // The question at 1200 pt, its answer running to the content's foot
        // at 3000, and the thread at that foot.
        follow.geometryChanged(
            AskThreadGeometry(contentHeight: 3000, containerHeight: 670, insetTop: 116, offset: 3000 - 670 - 116),
            at: 100
        )
        follow.questionPlaced(CGRect(x: 200, y: 1200, width: 150, height: 44), of: turn)
        #expect(follow.questionInView == nil)
    }

    /// The next question's bubble reports a moment after the newest turn
    /// moves on to it, and until it does, the one before isn't taken for it.
    @Test func inViewNamesTheTurnSoTheNextQuestionIsNotTakenForTheLast() {
        let follow = AskScrollFollow()
        let earlier = AskShownTurn(id: UUID(), showing: 1)
        follow.geometryChanged(Self.atTop(), at: 100)
        follow.questionPlaced(CGRect(x: 200, y: 8, width: 150, height: 44), of: earlier)
        let newest = AskShownTurn(id: UUID(), showing: 1)
        #expect(follow.questionInView != newest)
        follow.questionPlaced(CGRect(x: 200, y: 400, width: 150, height: 44), of: newest)
        #expect(follow.questionInView == newest)
    }

    /// A chat left with its newest question in view and opened again has the
    /// same newest turn, and opens at its end, which a long answer puts below
    /// the question. Until the bubble says where it is now, where it was as
    /// the chat was left isn't taken for it, or the tip would come to a
    /// question that isn't on screen.
    @Test func aChatOpenedAgainWaitsForItsQuestionToSayWhereItIs() {
        let follow = AskScrollFollow()
        let left = AskShownTurn(id: UUID(), showing: 1)
        follow.geometryChanged(Self.atTop(), at: 100)
        follow.questionPlaced(CGRect(x: 200, y: 8, width: 150, height: 44), of: left)
        #expect(follow.questionInView == left)

        let openedAgain = AskShownTurn(id: left.id, showing: 2)
        #expect(follow.questionInView != openedAgain)
        follow.questionPlaced(CGRect(x: 200, y: 8, width: 150, height: 44), of: openedAgain)
        #expect(follow.questionInView == openedAgain)
    }
}

#endif
