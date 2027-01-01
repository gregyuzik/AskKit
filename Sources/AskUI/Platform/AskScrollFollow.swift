#if os(iOS) || os(macOS) || os(visionOS)

public import SwiftUI

/// **Never pull the reader down a streaming answer, and never leave them
/// staring at the space where it is being written.**
///
/// - A new question lands at the foot of the thread, where the reader just
///   typed it, and the thread follows its own foot as the answer arrives, so
///   the newest line stays above the composer. The question leaves over the
///   top of a long answer, which is the only way one can be read as it comes.
/// - The follow holds only while the reader is already there, within
///   `followWithin` of the last turn's end. Scroll up once and the thread
///   stops moving.
/// - The follow holds only for the thread's own growth. Something the reader
///   opens in place in an answer that has settled, such as a host's card or
///   the rows behind an evidence line, grows the turn where it stands, and
///   the thread stays where the reader left it (`followsGrowth(at:)`).
/// - When the newest text is out of view, a "Jump to Latest" pill says so,
///   and the reader decides. While something streams, that is any distance
///   past the follow boundary; on a settled thread it takes a deliberate
///   scroll away (`showsJumpPill`).
/// - A resize is never the reader's doing (a phone turned on its side, a
///   window dragged, iPhone Duo opened or closed), and a reader at the foot
///   as one begins is at the foot when it ends (`geometryChanged(_:at:)`).
///
/// **Anchored at the foot.** Nothing under the last turn is sized from a
/// measurement, there is one anchor, and every scroll has the same target:
/// the end of what has been written. Why not pin the question to the top:
/// ARCHITECTURE.md, Rejected designs. The anchor depends on two things, each
/// tested: every distance counts the top content inset
/// (`AskThreadGeometry.distanceFromContentFoot`), and the thread's growth
/// alone never clears `isAtFoot`.
///
/// **Every distance here is measured from the end of the last turn, not from
/// the end of the content**, because `restingTrailingSpace` sits between the
/// two. A reader with the newest line in view is at the foot for every
/// purpose this type serves.
@Observable
@MainActor
final class AskScrollFollow {
    /// How close to the last turn's end counts as "already there".
    static let followWithin: CGFloat = 80

    /// How far past it counts as "gone looking", on a thread that has stopped
    /// moving.
    ///
    /// Five times `followWithin`, and deliberately not the same number. The
    /// follow boundary is small because it decides whether the thread may move
    /// under the reader, and 80 pt of slack is the width of "still at the
    /// bottom". This one decides whether to put a button on the screen, so a
    /// reader who nudged the thread a screen corner's worth must not get one:
    /// it takes about a phone screen of scrolling to earn it.
    static let farFromFoot: CGFloat = 400

    /// The spacer under the last turn, so the newest line is never pinned
    /// against the composer bar.
    ///
    /// A constant, and the only thing kept under the last turn. Everything
    /// this type publishes measures from the turn's end rather than the
    /// content's, and this is the whole of the difference between them.
    static let restingTrailingSpace: CGFloat = 12

    /// The gap the thread's stack puts between one turn and the next, and
    /// between the last answer and the chips it earned.
    ///
    /// Lives here because two stacks read it, the thread's in `AskScreen` and
    /// each row's own in `AskThreadRow`, and a number spelled twice drifts.
    static let turnSpacing: CGFloat = 20

    /// How long a growth of the last turn is still the thread's own once
    /// nothing is streaming, counted from the thread's last move of its own: a
    /// turn starting, a stream starting or stopping, a jump to its end
    /// (`followsGrowth(at:)`).
    ///
    /// **A second, for growth that lands in milliseconds.** A turn's last
    /// growth is laid out in the frame `isThinking` goes false, and the chips
    /// in it were traced landing 10 to 50 ms into the follow that frame
    /// started. A thread read back from disk is measured in its first layouts.
    /// Neither was timed on a slow phone, so the window is a whole second
    /// rather than anything tighter.
    ///
    /// **No longer, because inside it the reader's growth is followed too.**
    /// An answer's last piece starts arriving no later than 600 ms after the
    /// answer ends (`AskArrival`), so only a card opened within a few hundred
    /// milliseconds of arriving is still chased to the foot. And nothing that
    /// grows on its own later than this is followed at all: a piece that loads
    /// late has to hold its shape while it loads, as a framed
    /// `AskPictureArrival` does.
    static let ownGrowthWindow: TimeInterval = 1

    /// How long the navigation bar stays held open after the thread's own
    /// scroll (`AskScreen.threadScrollsItself`), which a bar that minimizes as
    /// the reader scrolls can't tell from theirs.
    static let barHoldAfterAScroll: TimeInterval = 0.5

    /// The least time after the thread's width last changed that its steps are
    /// still the resize's own, and a reader who was at the foot is kept there
    /// (`isResizeUnderWay(at:)`). Half a second: a phone
    /// turned on its side was traced reaching its final layout inside a
    /// quarter of one.
    ///
    /// **A floor, not the length of a resize.** One that holds the reader at
    /// the foot goes on past it until a sample leaves the thread at rest there
    /// (`resizeAnswered`), however late its samples come. The window covers the
    /// one step no sample can tell from the reader's: the offset alone moving
    /// up from rest at the foot, with no scroll phase, which off iOS is also
    /// the wheel. Inside the window it is the resize's, and asked for again;
    /// after it, the reader's. Traced once, turned upright on an iPhone 18 Pro
    /// simulator, after the screen's scroll for a request the thread had
    /// already answered: 52 pt above the foot, before the bars' new inset. The
    /// screen no longer makes that scroll (`keepsFootThroughResize(at:)`), and
    /// the window is there for a step like it from anywhere else.
    static let resizeWindow: TimeInterval = 0.5

    /// Whether the last turn's end is close enough that following it is what
    /// the reader expects.
    ///
    /// **Latched, not sampled.** Being within `followWithin` of the last
    /// turn's end sets it, and only a scroll up clears it. That is meant to be
    /// the reader's scroll, and the thread's own glide is told from it
    /// (`geometryChanged(_:at:)`). A thread that grows away from a reader who hasn't moved is still a thread
    /// the reader is following. Read off the distance alone, the flag would
    /// leave a long answer streaming off the bottom of the screen:
    /// `AskThreadGeometry.readerScrolledUp(from:)` has the trace.
    private(set) var isAtFoot = true
    /// Whether the reader has scrolled a long way from it.
    private(set) var isFar = false

    /// Whether the last turn grew while the reader was somewhere else, and they
    /// haven't been back to the foot since.
    ///
    /// **Without it, the band between the two boundaries is a dead zone.** A
    /// reader who nudges the thread while an answer is arriving has the follow
    /// let go, rightly, since they scrolled up. Then the turn ends: the tiles,
    /// the evidence line and the follow-ups all land in one growth, below the
    /// bottom edge, and `showsJumpPill` flips from the streaming rule to the
    /// settled one in the same frame. At 300 pt from the foot that is neither
    /// a follow nor a pill, so the newest half of the answer sits under the
    /// composer with nothing to say it is there.
    ///
    /// Measured on the demo on an iPhone 17 Pro: a drag of about 190 pt during
    /// an answer leaves the reader at `distance=373`, and `farFromFoot` is 400. The
    /// number isn't bad luck: a turn's last growth is about 300 pt, so the
    /// band is exactly where the end of a turn puts a reader who touched the
    /// thread.
    ///
    /// Kept apart from `isFar` rather than combined with it, because the two
    /// answer different questions: this one is "something arrived that you
    /// haven't seen", and `isFar` is "you have gone looking". A reader browsing
    /// a settled thread has missed nothing, and still has to earn the pill at
    /// 400.
    private(set) var hasUnseenGrowth = false

    /// Whether the thread has anywhere to scroll to.
    ///
    /// **A scroll view whose content fits doesn't refuse a `scrollTo`.**
    /// Measured on an iPhone 17 Pro with a two-line first turn: asking for the
    /// foot on 294 pt of content in a 670 pt thread took `contentOffset.y` to
    /// -232, a whole navigation bar above its own rest position of -116, and
    /// it bounced back the next frame. So the thread lifted itself under the
    /// bar and dropped back for a question that was on screen the whole time.
    ///
    /// A thread that fits is showing everything there is to show, so no
    /// scroll on this screen runs unless this holds. The follow, the scroll
    /// that brings a new question into view, a resize's and an answered card's
    /// each check it, and the pill's scroll comes only from a pill that shows
    /// only while it holds.
    private(set) var isScrollable = false

    /// How many times a resize has asked for the thread's foot. `AskScreen`
    /// scrolls there, instantly, each time this changes while
    /// `keepsFootThroughResize` still holds (`geometryChanged(_:at:)`).
    private(set) var footRequests = 0

    /// How many times the thread has had to be at its end at once: a card
    /// answered with the thread at rest there (`cardAnswered(of:)`).
    /// `AskScreen` scrolls there, instantly, each time this changes.
    private(set) var endRequests = 0

    /// The line that says what came of a card the reader answered here, as it
    /// comes (`outcomeArrived(of:)`). `AskScreen` brings it into view each time
    /// this changes.
    private(set) var arrivedOutcome: ArrivedOutcome?

    struct ArrivedOutcome: Equatable {
        let place: AskOutcomePlace
        /// Which one, so the same card's next is another.
        let number: Int
    }

    /// The card the reader answered last in this window, until its outcome
    /// comes or their hand is on the thread.
    @ObservationIgnored private var answeredCard: UUID?

    /// The outcome line of a card the reader waited on has come. It can be
    /// lines long at the accessibility sizes, under what already filled the
    /// screen, and the answer to a tap is no use behind the composer.
    ///
    /// **Only in the window whose card was tapped, and only while the reader
    /// has left the thread alone since**: one who scrolled away is reading
    /// something else.
    func outcomeArrived(of turn: UUID) {
        guard answeredCard == turn else { return }
        answeredCard = nil
        guard isScrollable else { return }
        arrivedOutcome = ArrivedOutcome(place: AskOutcomePlace(turn: turn), number: (arrivedOutcome?.number ?? 0) + 1)
    }

    /// The reader has answered a card, and the thread is about to get shorter:
    /// the card takes its line's place, 26 pt up (`AskProposalLine`). Called
    /// before the store hears the answer, so the thread is read as it was, and
    /// scrolls in the update that moves the card.
    ///
    /// **The scroll view may keep the thread at its end, and may not.** Apple
    /// says no more than "may keep the bottom edge scrolled to the bottom"
    /// (`ScrollContentOffsetAdjustmentBehavior.automatic`). On an iPhone 18 Pro
    /// simulator with iOS 27.3 it did under an answer that had taken two
    /// seconds. Under one that came half a second behind the keyboard it left
    /// the thread 26 pt past its end until the next scroll, and where the tap
    /// also put the keyboard away, 271 pt past it.
    ///
    /// **Asked for by the tap, not read off content that got shorter.** The
    /// card changes height in one frame, so an instant scroll lands in that
    /// frame and leaves the card where it was. The evidence rows close on an
    /// animation, and scrolled to the end as they began to, the thread jumped
    /// 56 pt ahead of them.
    func cardAnswered(of turn: UUID) {
        answeredCard = turn
        guard isScrollable, scrollPhase == .idle, glide == nil, let lastGeometry,
              abs(lastGeometry.distanceFromContentFoot) <= 1 else { return }
        endRequests += 1
    }

    /// Whether the thread is at rest at `now` where the reader left it, with
    /// the last turn's end in view: who goes up with the bars as they take
    /// more of the thread's foot (`AskScreen.barsRose()`). A tap on a
    /// minimized tab bar opens it with the slot above it, 56 pt up the thread.
    ///
    /// **The scroll view keeps its offset there.** A plain `ScrollView` in a
    /// tab view with a bottom accessory is left 56 pt short of its end by the
    /// same tap, on an iPhone 18 Pro simulator with iOS 27.3.
    /// `defaultScrollAnchor(.bottom, for: .sizeChanges)` takes it along, and
    /// isn't used: ARCHITECTURE.md, Rejected designs.
    ///
    /// **From where the reader left the thread** (`footDistanceAsLeft`): the
    /// scroll view's sample with the new inset, whose own distance is 56 pt
    /// more, comes before the bars are heard to rise.
    ///
    /// Not while a hand or a glide is moving it: the hand takes the thread from
    /// there, and the glide reads the end again at every step. Nor in a resize
    /// or a chat's opening, which each keep the foot themselves.
    func restsAtItsEnd(at now: TimeInterval = Date.timeIntervalSinceReferenceDate) -> Bool {
        lastGeometry != nil && scrollPhase == .idle && glide == nil
            && !isResizeUnderWay(at: now) && !isOpening
            && wasLeftAtItsEnd
    }

    /// Whether the reader left the thread with the last turn's end in view
    /// (`footDistanceAsLeft`): who goes up with the keyboard as it comes, and
    /// with the composer as it grows over it (`AskKeyboardScrollTarget`).
    ///
    /// **Theirs, not where the keyboard leaves them.** The scroll view keeps
    /// its offset as the keyboard takes the foot, and reports that before it
    /// is asked where to rest. Rows the reader opens there are a step away
    /// from the end, and the keyboard then leaves them in place.
    private(set) var wasLeftAtItsEnd = true

    /// The last turn's measured height: the follow's trigger, and nothing
    /// else.
    ///
    /// **Nothing is sized from it.** A measurement arrives one layout pass
    /// after the layout that produced it, so anything laid out from one is
    /// laid out from a height that no longer holds. Why not size space under
    /// the last turn from it: ARCHITECTURE.md, Rejected designs. This only
    /// asks whether the layout grew.
    ///
    /// `AskScreen` scrolls the foot back into view when this changes, which is
    /// the layout growing rather than a token arriving. A keyboard rising, the
    /// composer growing a line, a bar resolving its height: none of them move
    /// this number, so none of them can move the thread. Opening something in
    /// place in the last turn does move it, and `followsGrowth(at:)` is what
    /// keeps that from moving the thread.
    private(set) var lastTurnHeight: CGFloat = 0

    /// The previous geometry sample, which is what says whether the reader
    /// moved.
    ///
    /// **`@ObservationIgnored`.** Consecutive samples always differ, so an
    /// observed property would publish a mutation on every one, once a frame
    /// for the whole of every scroll, for a value nothing draws from. It is a
    /// comparison and nothing else.
    @ObservationIgnored private var lastGeometry: AskThreadGeometry?

    /// The scroll view's phase as `onScrollPhaseChange` last reported it, which
    /// is how a hand on the thread is told from the thread's own motion.
    @ObservationIgnored private var scrollPhase: ScrollPhase = .idle

    /// Whether the thread is gliding to its end (`AskThreadGlide`), which
    /// `AskThreadGliding` draws its frames for.
    private(set) var isGliding = false

    /// The glide itself. Ignored by observation for `lastGeometry`'s reason: it
    /// changes with every frame.
    @ObservationIgnored private var glide: AskThreadGlide?

    private var isStreaming = false

    /// The thread's last move of its own, which `ownGrowthWindow` is counted
    /// from. Ignored by observation for `lastGeometry`'s reason: nothing draws
    /// from it.
    @ObservationIgnored private var ownGrowthSince: TimeInterval?

    /// The last turn the thread was last seen to arrive with
    /// (`threadAppeared(lastTurn:streaming:at:)`), so its coming back into
    /// view isn't taken for an arrival. Observed, unlike what is beside it:
    /// `holdsItsEnd(opening:streaming:)` is drawn from it, and it changes once a
    /// turn.
    private var arrivedTurn: AskShownTurn?

    /// Whether the chat the thread last appeared with, read back or opened, is still
    /// being laid out, and so is kept at its end and never glides: for
    /// `ownGrowthWindow` (`chatOpened()`), or until something else moves the thread.
    ///
    /// **Its rows start at the lazy stack's estimates.** Traced on an iPhone 18
    /// Pro simulator, a chat of two turns came back 1704 pt tall, then 1164,
    /// then 1216 as its rows were measured, inside 0.1 s. Glided to its end it
    /// was 540 pt past it and slid back for half a second, and scrolled there
    /// once it was left 394 pt short.
    private(set) var isOpening = false

    /// Whether the thread was following a streaming answer, the reader at
    /// its foot, as it last went out of view (`threadDisappeared()`). Ignored
    /// by observation for `lastGeometry`'s reason.
    @ObservationIgnored private var leftFollowingAStream = false

    /// When the thread's width last changed, which `resizeWindow` is counted
    /// from. Ignored by observation for `lastGeometry`'s reason.
    @ObservationIgnored private var resizedAt: TimeInterval?

    /// Whether the resize under way keeps the reader at the foot, which
    /// `resized(to:at:)` decides once as it begins. Let go by a hand on the
    /// thread, by the thread's own jump, and once the resize is answered and
    /// past `resizeWindow` (`geometryChanged(_:at:)`); never by the clock
    /// alone.
    @ObservationIgnored private var resizeKeepsFoot = false

    /// How far the content's foot was below the bottom edge where the reader
    /// last left the thread, which a resize decides whether to keep the foot
    /// from (`resized(to:at:)`): each sample's own distance, except that a
    /// sample in which only the space between the bars changed height
    /// (`AskThreadGeometry.onlyTheContainerHeightChanged(from:)`) can bring
    /// it nearer the foot and never take it further away.
    ///
    /// **A bottom inset moves the foot without moving the reader.** A
    /// keyboard rising over a settled thread leaves the offset where it was,
    /// 294 pt of the thread under it (`aKeyboardIsNotAResize`), and so did
    /// the composer raised a portrait keyboard's height, with no keyboard on
    /// screen, as an iPhone 18 Pro simulator began to turn on its side in
    /// two push gates' runs of the demo. Read off that sample, the reader at
    /// the foot was 283 pt from the last turn's end, the resize kept nothing,
    /// and on its side the newest answer was under the composer.
    ///
    /// **Nearer, though, because the inset going hands the space back.**
    /// Traced on the demo, a keyboard leaving took the space between the bars
    /// from 376 to 670 pt in one sample with the offset unchanged, and the
    /// content's foot from 291 pt below the bottom edge to 3 pt above it.
    /// Carried over, the 291 would have had a turn that began then leave the
    /// reader where the scroll view put them. Ignored by observation for
    /// `lastGeometry`'s reason.
    @ObservationIgnored private var footDistanceAsLeft: CGFloat = 0

    /// Whether the last sample left the thread at rest at its foot, or had no
    /// foot to keep: the last turn's end in view and the content's end not
    /// past the bottom edge, or a thread that fits. What answers a resize
    /// that keeps the foot (`isResizeUnderWay(at:)`).
    ///
    /// **At rest, not only in view.** Turned on its side, the thread first
    /// reported the rotation's own width with the content's end 229 pt above
    /// the bottom edge, the rows still at their estimates, and then the last
    /// turn's end 484 pt below it. The first frame has that end in view and
    /// answers nothing.
    @ObservationIgnored private var resizeAnswered = true

    /// Whether the bar may minimize now, as the screen last said
    /// (`barMayMinimize(_:)`). Ignored by observation for `lastGeometry`'s
    /// reason.
    @ObservationIgnored private var barMayMinimize = true

    /// The space the thread's content lays out in, which its question bubbles
    /// report where they are in (`questionPlaced(_:of:)`). The content's own,
    /// and not the scroll view's, so a scroll moves nothing in it: a bubble
    /// reports when the rows above it change, never at every frame of a
    /// scroll.
    nonisolated static var threadContent: NamedCoordinateSpace { .named("ask.thread.content") }

    /// Where the newest question is in the thread's content, as its bubble
    /// last said (`questionPlaced(_:of:)`), with the turn it belongs to.
    /// Ignored by observation for `lastGeometry`'s reason: `questionInView`
    /// is what's drawn from.
    @ObservationIgnored private var newestQuestion: (turn: AskShownTurn, top: CGFloat, bottom: CGFloat)?

    /// The turn whose question is whole between the bars, if the newest
    /// turn's is: what the question's tip waits for (`AskTipsSettle`).
    ///
    /// **A turn, not a flag**, because which bubble is the newest moves on
    /// before the new one has said where it is, and a flag would carry the
    /// last turn's answer over to it. The screen compares it with the newest
    /// turn, so until the new bubble reports it is in view for nobody. As the
    /// chat's showing has it, since a chat opened again has the same newest
    /// turn, whose bubble was last placed as the chat was left.
    ///
    /// **Not pinned to the top.** A question lands at the foot and leaves
    /// over the top of a long answer (ARCHITECTURE.md, Rejected designs), so
    /// after one it is off screen, and its tip waits for the reader to scroll
    /// back to it.
    private(set) var questionInView: AskShownTurn?

    init() {}

    /// Whether to offer the pill.
    ///
    /// **Two distances, because a stream and a settled thread ask different
    /// questions.** While something is streaming, the answer is growing off
    /// the bottom of the screen, and anything past the follow boundary means
    /// the reader is missing it. On a settled thread nothing is moving, so the
    /// pill is a way back down a long read rather than a report, and offering
    /// it at 81 pt would put a floating button over the composer of anyone who
    /// scrolled one line. A thread grows long: without the pill, a reader six
    /// turns back has no way down but a drag.
    ///
    /// **A thread that settled while the reader was away is the third case.**
    /// `hasUnseenGrowth` carries it, and it takes the streaming rule, because
    /// there is something to report rather than only somewhere to go back to.
    /// Without it, the pill would go out in the frame `isThinking` goes false,
    /// the moment the tiles and the follow-ups land under the composer.
    var showsJumpPill: Bool {
        isScrollable && ((isStreaming || hasUnseenGrowth) ? !isAtFoot : isFar)
    }

    /// Whether the thread should keep its own foot in view as the last turn
    /// grows now (`followsGrowth(at:)`).
    var followsGrowth: Bool { followsGrowth(at: Date.timeIntervalSinceReferenceDate) }

    /// Whether the thread should keep its own foot in view as the last turn
    /// grows at `now`: whenever the reader is at the foot and the growth is
    /// the thread's own.
    ///
    /// **Streaming alone is too narrow a condition, and none at all is too
    /// wide.** Held to streaming, the follow would miss the last growth of
    /// every turn: the tiles, the evidence line and the follow-ups arrive in
    /// the frame the turn completes and `isThinking` goes false, and a reader
    /// at the foot should see them. With no condition, it would chase growth
    /// the reader made: a host's card that opens in place in the settled last
    /// turn would be taken for the answer arriving, and the follow would
    /// scroll the thread to its foot, keeping the chips over the composer and
    /// sending the card up under the navigation bar. The rows behind an
    /// evidence line open the same way.
    ///
    /// So a growth is the thread's while a stream runs and for
    /// `ownGrowthWindow` after the thread's last move of its own, and the
    /// reader's after that. The keyboard reaches neither: the trigger is
    /// `lastTurnHeight`, which only the turn's own layout changes.
    func followsGrowth(at now: TimeInterval) -> Bool {
        isAtFoot && isScrollable && ownsGrowth(at: now)
    }

    /// Whether the last turn growing at `now` is the thread's doing rather than
    /// the reader's (`followsGrowth(at:)`).
    func ownsGrowth(at now: TimeInterval) -> Bool {
        isStreaming || ownGrowthSince.map { now - $0 < Self.ownGrowthWindow } ?? false
    }

    /// Whether the scroll view is to keep its own end as its content changes size
    /// (`defaultScrollAnchor(_:for:)`), `lastTurn` being the thread's last now: for a
    /// chat read back or opened, from its first frame until it has opened (`isOpening`).
    ///
    /// **And no sample of its geometry comes here meanwhile.** The rows' heights, the
    /// bars' insets and the scroll to each new end are four or five in one frame, where
    /// SwiftUI takes two: it dropped the rest, and logged "OnScrollGeometryChange Modifier
    /// tried to update multiple times per frame". A scroll to the end asked for at each of
    /// them is one more.
    func holdsItsEnd(opening lastTurn: AskShownTurn?, streaming: Bool) -> Bool {
        guard let lastTurn else { return false }
        return lastTurn == arrivedTurn ? isOpening : !streaming
    }

    /// The chat has had `ownGrowthWindow` to open in, and from here on what changes
    /// its size is the reader's doing or an answer's.
    func chatOpened() { isOpening = false }

    /// Whether the thread is inside `resizeWindow` of its width changing
    /// (`resized(to:at:)`).
    private func isWithinResizeWindow(at now: TimeInterval) -> Bool {
        resizedAt.map { now - $0 < Self.resizeWindow } ?? false
    }

    /// Whether a resize is under way at `now`: inside `resizeWindow` of the
    /// thread's width changing, or, for one that keeps the reader at the
    /// foot, until a sample has left the thread at rest there
    /// (`resizeAnswered`). What sets the resize's steps aside, what its
    /// requests are issued and answered on, and what groups its widths into
    /// one decision (`resized(to:at:)`).
    ///
    /// **An event ends it, not the clock**, because a loaded device keeps the
    /// order of a resize's samples and not their pace. The traced turns are
    /// over inside a quarter of a second; held to the window alone, a turn's
    /// later samples, come late, would find it closed, so the scroll view's
    /// step would read as the reader's, and a row measured at the new width,
    /// or the screen's task asking again, would go unanswered. A push gate's
    /// run of the demo's testAThreadAtItsFootStaysThereOnItsSide, at a load
    /// average of about 20 on 12 cores, left the newest answer under the
    /// composer on its side, and was put down to that. The same failure came
    /// back with this in place, at the same spot in two gates' runs, from a
    /// bottom inset that rose as the turn began (`footDistanceAsLeft`), so
    /// which of the two that first run was isn't known.
    private func isResizeUnderWay(at now: TimeInterval) -> Bool {
        isWithinResizeWindow(at: now) || (resizeKeepsFoot && !resizeAnswered)
    }

    /// Whether a resize is under way at `now` with no hand on the thread
    /// (`geometryChanged(_:at:)`).
    private func isResizing(at now: TimeInterval) -> Bool {
        !isReaderScrolling && isResizeUnderWay(at: now)
    }

    /// Whether the navigation bar is minimized, read from the reader's scroll:
    /// their last one went down the thread, and nothing has opened the bar
    /// since.
    ///
    /// Nothing in SDK 27 says whether the bar is minimized, and the screen
    /// asks before it scrolls the thread itself: an open bar is held open
    /// through that scroll, and a minimized one is left alone, since a scroll
    /// down under `.onScrollDown` can't open it and `.never` would
    /// (`AskNavigationBarMinimization`). The thread's inset doesn't say
    /// either: it stays the open bar's, so that the thread stays where it is.
    ///
    /// **By the rule the system goes by.** `.onScrollDown` minimizes the bar
    /// as the reader scrolls down, and "by default, the bar restores when the
    /// user reverses scroll direction" (SwiftUI's
    /// `toolbarMinimizationRestoration(_:for:)`). The reader's is the one
    /// scroll that counts, a hand on the thread or its momentum, since the
    /// screen holds the bar open through its own. At the top the bar is open,
    /// whatever took the thread there: a tap on the status bar is no hand.
    ///
    /// **What it can't tell.** A nudge down too short to minimize the bar
    /// reads as a minimized one, and the screen's next scroll of its own then
    /// minimizes it. Off iOS no hand is read, and there is no bar to hold open
    /// (`AskScreen.scrollThreadItself(_:)`).
    ///
    /// Ignored by observation for `lastGeometry`'s reason: read when the
    /// screen scrolls, never drawn from.
    @ObservationIgnored private(set) var barLooksMinimized = false

    /// Told by the screen whether the bar may minimize now. Where it may not,
    /// it is open, whatever the reader's last scroll did to it.
    func barMayMinimize(_ may: Bool) {
        barMayMinimize = may
        if !may { barLooksMinimized = false }
    }

    /// Whether a resize under way is keeping the reader at the foot now
    /// (`keepsFootThroughResize(at:)`).
    var keepsFootThroughResize: Bool { keepsFootThroughResize(at: Date.timeIntervalSinceReferenceDate) }

    /// Whether a resize under way at `now` is keeping the reader at the foot,
    /// and the last sample left them short of it: what `AskScreen` asks again
    /// before it answers a `footRequests`, however long after the request its
    /// task runs. Its task also runs each time the thread appears, with
    /// whatever count the last resize left, and that is no resize at all
    /// unless one is still waiting to be answered.
    ///
    /// **A request the thread has already answered is not answered again.**
    /// Turned upright on an iPhone 18 Pro simulator, a request's task ran just
    /// after the sample that showed the thread at rest at its foot, and the
    /// sample after the screen's scroll, 6 ms later, had it 52 pt above the
    /// foot, to be asked for again. With the task doing nothing there, the same turn went
    /// from rest at the foot to rest at the foot through the bars' new inset.
    func keepsFootThroughResize(at now: TimeInterval) -> Bool {
        holdsFoot(at: now) && !resizeAnswered
    }

    /// Whether a resize under way at `now` is keeping the reader at the foot:
    /// what every `footRequests` is issued on (`geometryChanged(_:at:)`).
    private func holdsFoot(at now: TimeInterval) -> Bool {
        resizeKeepsFoot && isResizing(at: now)
    }

    /// Notes a change in the thread's width: a rotation, a window resize, or
    /// iPhone Duo moving the screen between its displays. Called before the
    /// sample is compared with the last one, which it reads.
    ///
    /// **Whether to keep the foot is decided once, as the resize begins**, from
    /// the sample before it, and each width change while it is under way only
    /// extends it (`isResizeUnderWay(at:)`). A phone turned on its side reports
    /// a width of its own on the way (402 → 340 → 750 on an iPhone 18 Pro, 16
    /// ms apart), with the rows still at their estimates for it, and a
    /// decision read off that frame would drop a reader who was at the foot or
    /// catch one who wasn't.
    ///
    /// **From the distance, not `isAtFoot`**, which is latched. A reader who
    /// opened something in place in a settled last turn has the flag and not
    /// the foot, and a resize must not carry them away from what they opened.
    /// The distance as the reader left it (`footDistanceAsLeft`), so a bottom
    /// inset that rose under a thread at its foot, as the turn began or before
    /// it, doesn't count as the reader having gone.
    private func resized(to geometry: AskThreadGeometry, at now: TimeInterval) {
        guard let lastGeometry, geometry.containerWidth != lastGeometry.containerWidth else { return }
        if !isResizeUnderWay(at: now) {
            resizeKeepsFoot = footDistanceAsLeft - Self.restingTrailingSpace <= Self.followWithin
        }
        resizedAt = now
    }

    /// Called from `onScrollGeometryChange` with everything the scroll view
    /// reports, which is also the whole of what this type knows about scroll
    /// geometry. The arithmetic is `AskThreadGeometry`'s, so that it can be
    /// tested.
    ///
    /// Two samples decide the flags, not one. The distance says whether the
    /// reader is at the last turn's end; only a change between samples says
    /// whether they left it.
    func geometryChanged(_ geometry: AskThreadGeometry, at now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        // From the end of the last turn, which is what every reading of these
        // two flags means. See the type's own note.
        let distance = geometry.distanceFromContentFoot - Self.restingTrailingSpace
        // **Not a step of a glide back up**, which a thread that got shorter
        // under its end takes. On the way down a glide never steps up, so a
        // step up then is the reader's, by a wheel, VoiceOver or a status bar
        // that reported no hold, and the glide is let go. So is one from its
        // end, before the frame it is over with.
        //
        // **Nor a step the scroll view takes as the thread is resized.** An
        // iPhone 18 Pro simulator turned on its side reported the new width at
        // the old offset, then the offset 117 pt lower with nothing else
        // changed, then the bars' new inset. That middle sample is a drag to
        // `readerScrolledUp(from:)`, and a reader at the foot of a settled
        // thread came out of the turn 645 pt above it, behind the pill. A hand
        // on the thread is still the reader's, resize or not.
        //
        // **A resize answered and past its window lets the reader go first**,
        // before this sample can be read as one of its steps or ask for the
        // foot. Read after the request below, a card the reader opens in place
        // a minute later would have its first sample answer nothing and its
        // second ask for the foot.
        if resizeKeepsFoot, resizeAnswered, !isWithinResizeWindow(at: now) { resizeKeepsFoot = false }
        resized(to: geometry, at: now)
        footDistanceAsLeft = lastGeometry.map(geometry.onlyTheContainerHeightChanged(from:)) == true
            ? min(footDistanceAsLeft, geometry.distanceFromContentFoot)
            : geometry.distanceFromContentFoot
        let leftAtItsEnd = footDistanceAsLeft <= Self.restingTrailingSpace
        if leftAtItsEnd != wasLeftAtItsEnd { wasLeftAtItsEnd = leftAtItsEnd }
        barMoved(geometry)
        let scrolledUp = (glide.map { $0.velocity > 0 || $0.isAtEnd } ?? true)
            && !isResizing(at: now)
            && (lastGeometry.map(geometry.readerScrolledUp(from:)) ?? false)
        if scrolledUp { endGlide() }
        lastGeometry = geometry
        // **Within the boundary sets it; only a reader's scroll up clears
        // it.** The middle case, past the boundary with the reader still where
        // they were, is the thread having grown away from them, and it must
        // leave the flag alone so `followsGrowth` can catch up on the height
        // change that arrives right after. The geometry callback runs first,
        // so clearing here would be clearing before the follow has had a
        // chance to run.
        let atFoot = distance <= Self.followWithin ? true : (scrolledUp ? false : isAtFoot)
        // Whether there is anywhere to go. `containerHeight` is the space
        // between the bars, so content taller than it is content that
        // scrolls, and this is the whole test.
        let scrollable = geometry.contentHeight > geometry.containerHeight
        if scrollable != isScrollable { isScrollable = scrollable }
        // **Only on a change.** Swift 6.4's `@Observable` already compares an
        // `Equatable` value before it publishes: probed with
        // `withObservationTracking`, an equal `Bool` or `Double` written back
        // notifies nothing, and a changed one notifies. The guards say which
        // writes are expected to change anything.
        if atFoot != isAtFoot { isAtFoot = atFoot }
        // **Cleared here and not only in `jumped()`**, because tapping the
        // pill is one of two ways back and the other one never calls it: a
        // reader who drags down to the foot arrives through this branch. Left
        // to `jumped()` alone, the flag would survive the rest of the thread's
        // life, and the next one-line nudge would put the pill back at 81 pt,
        // which is what `farFromFoot` is there to prevent.
        if atFoot, hasUnseenGrowth { hasUnseenGrowth = false }
        // A second Bool rather than a computed one, because the distance
        // itself isn't kept: it differs on every sample, so storing it would
        // publish at display rate whatever the macro compares.
        //
        // `!atFoot` as well as the distance, because the pill is a report to
        // the reader, and the same growth that must not stop the follow must
        // not put a button on the screen either: a thread still following its
        // own foot is never far from it, however far the last chunk landed.
        let far = !atFoot && distance > Self.farFromFoot
        if far != isFar { isFar = far }
        // **A reader at the foot as a resize begins is at the foot when it
        // ends.** The scroll view keeps an offset, not a foot, and the rows are
        // measured at their new width after the width has changed: turned on
        // its side, the content went 1540 → 1765 → 1771 pt. So every sample of
        // the resize that leaves the last turn's end below the bottom edge asks
        // again, and the last one asked lands.
        //
        // Not through `jumped(at:)`, which would make the rewrapped turn's
        // growth the thread's own and send the animated follow after the same
        // foot: two motions for one resize.
        if holdsFoot(at: now), atFoot, scrollable, distance > 0 {
            footRequests += 1
        }
        // Set last: the foot's request above, and the step set aside before
        // it, read whether the sample before this one answered the resize.
        resizeAnswered = !scrollable || (distance <= 0 && geometry.distanceFromContentFoot >= -1)
        newestQuestionMoved()
    }

    /// The newest turn's question bubble is at `frame` in the thread's
    /// content (`threadContent`): as it is laid out, and as the rows above it
    /// change. `AskThreadList` passes on only the newest turn's.
    func questionPlaced(_ frame: CGRect, of turn: AskShownTurn) {
        newestQuestion = (turn, frame.minY, frame.maxY)
        newestQuestionMoved()
    }

    /// Reads `questionInView` again from the newest question and the last
    /// sample, publishing only a change: a scroll that keeps the bubble in
    /// view, or out of it, tells nothing.
    private func newestQuestionMoved() {
        let inView = newestQuestion.flatMap { question in
            lastGeometry?.shows(top: question.top, bottom: question.bottom) == true ? question.turn : nil
        }
        if inView != questionInView { questionInView = inView }
    }

    /// Reads the bar from a sample (`barLooksMinimized`), before the sample
    /// becomes `lastGeometry`.
    ///
    /// **Not from a bounce.** Thrown past its foot, the thread comes back up
    /// by itself under `.decelerating`, the phase of the reader's momentum, and
    /// the bar stays minimized: traced on an iPhone 18 Pro simulator, a swipe
    /// down at the foot came back up 80 pt.
    private func barMoved(_ geometry: AskThreadGeometry) {
        guard geometry.visibleTop > 0 else { return barLooksMinimized = false }
        guard barMayMinimize, isReaderScrolling, let lastGeometry,
              geometry.visibleTop != lastGeometry.visibleTop,
              lastGeometry.distanceFromContentFoot >= 0 else { return }
        barLooksMinimized = geometry.visibleTop > lastGeometry.visibleTop
    }

    /// Called from `onScrollPhaseChange`.
    func scrollPhaseChanged(_ phase: ScrollPhase, at now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        let wasTheReaders = isReaderScrolling
        scrollPhase = phase
        if Self.isHold(phase) {
            // A hand on the thread takes it from there, mid-glide or
            // mid-resize.
            endGlide()
            resizeKeepsFoot = false
            isOpening = false
            answeredCard = nil
        } else if wasTheReaders, !isReaderScrolling, followsGrowth(at: now), let lastGeometry,
                  lastGeometry.distanceFromContentFoot - Self.restingTrailingSpace > Self.followWithin {
            // The thread grew out from under a hand that never scrolled up.
            glideToEnd()
        }
    }

    /// Sets off for the thread's end, or goes on there: a glide under way reads
    /// the end again at every step, and isn't over before it has read the
    /// growth that asked again (`AskThreadGlide.askedAgain()`).
    ///
    /// Not while the reader is scrolling, who would be pulled along. With
    /// `atOnce` it is there in one step (`AskThreadGlide.goesAtOnce`).
    func glideToEnd(atOnce: Bool = false) {
        glide?.askedAgain()
        guard glide == nil, isScrollable, !isReaderScrolling, lastGeometry != nil else { return }
        glide = AskThreadGlide(atOnce: atOnce)
        isGliding = true
    }

    /// Where the glide puts the top of the thread's visible content `seconds`
    /// after its last step, or nil once there is no glide to step.
    func glideStep(after seconds: TimeInterval) -> CGFloat? {
        guard var glide, isScrollable, let lastGeometry else {
            endGlide()
            return nil
        }
        let end = lastGeometry.offset + lastGeometry.distanceFromContentFoot
        let next = glide.step(from: lastGeometry.offset, to: end, after: seconds)
        self.glide = glide
        if glide.hasArrived { endGlide() }
        return next + lastGeometry.insetTop
    }

    /// Leaves the thread where it is.
    func endGlide() {
        glide = nil
        if isGliding { isGliding = false }
    }

    /// A finger or a trackpad on the thread. `.decelerating` is the momentum
    /// one leaves behind: still the reader's, but not a new hold.
    private static func isHold(_ phase: ScrollPhase) -> Bool {
        phase == .tracking || phase == .interacting
    }

    private var isReaderScrolling: Bool {
        Self.isHold(scrollPhase) || scrollPhase == .decelerating
    }

    /// The last turn's measured height.
    ///
    /// Rounded to whole points: this arrives from `onGeometryChange` on a view
    /// whose height moves in fractions as text reflows, and every published
    /// change costs a `body`.
    func lastTurnHeightChanged(_ height: CGFloat, at now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        let rounded = height.rounded()
        guard rounded != lastTurnHeight else { return }
        // **Growth only.** Half the changes that arrive here are shrinks (a
        // turn rewrapping to fewer lines as the final snapshot tidies its
        // prose, measured at 724 to 704 pt on the demo), and a turn that got
        // shorter has put nothing out of the reader's sight.
        //
        // **And only the thread's.** A reader who scrolled up and then opened
        // something in place grew the turn with their own tap, and a pill
        // would report what they are already looking at.
        if rounded > lastTurnHeight, !isAtFoot, ownsGrowth(at: now) { hasUnseenGrowth = true }
        lastTurnHeight = rounded
    }

    func streamingChanged(_ streaming: Bool, at now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        isStreaming = streaming
        // Both ways: a turn's last growth lands as its stream stops, and that
        // growth is most of what `ownGrowthWindow` is for.
        ownGrowthSince = now
        // Deliberately doesn't assume the reader is at the foot. A new
        // question is sent to the thread's foot, and the screen does that, but
        // this type is told about streaming before that scroll reports back:
        // geometry decides, not this.
    }

    /// A new turn has been appended.
    ///
    /// Zero is the honest value for a turn nothing has measured yet, and it
    /// keeps `lastTurnHeight` from carrying the previous turn's height into
    /// the new one, where the first real measurement would read as a shrink
    /// rather than the growth it is, and the follow's trigger would fire a
    /// turn late. `jumped(at:)` beside it is the assumption that a reader who
    /// just asked something wants to see it answered.
    ///
    /// A thread read back from disk, or opened from the list of chats, arrives
    /// here too, with nothing streaming, and lands at its foot through its
    /// first measurements, which `jumped(at:)` makes the thread's own.
    func turnStarted(at now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        lastTurnHeight = 0
        jumped(at: now)
    }

    /// The thread has appeared with `lastTurn` as its last turn, with
    /// `streaming` saying whether an answer is being written as it does
    /// (`AskScreen`'s `thread`). Whether the screen sends the thread to its
    /// own end: true for a last turn this follow hasn't seen arrive, and for
    /// a reader it was following down a streaming answer as the thread went
    /// out of view (`threadDisappeared()`). The follow then takes the trip
    /// as `jumped(at:)`.
    ///
    /// **A last turn it has seen arrive is the same thread coming back into
    /// view**, from under a pushed item or from another tab, which runs the
    /// screen's task again, and the reader is wherever they left it. Sent to
    /// its end there, a reader who had scrolled up to an earlier answer, and
    /// opened one of its tiles, came back to the foot with the answer they
    /// were reading gone, and one who had opened a card in the settled last
    /// answer came back with it up under the bar: the latch holds there too,
    /// so it isn't what decides. Such a return only brings the streaming flag
    /// up to date, a stream that started or stopped unheard being the
    /// thread's own move, as `streamingChanged(_:at:)` would have made it,
    /// and leaves the latch, the pill and the reader's place as they were.
    ///
    /// **A reader it was following down a stream goes to the end as before.**
    /// What arrived while they were away, the rest of the answer or the
    /// growth it ended with, may be laid out only as the thread comes back,
    /// past `ownGrowthWindow`, and with the latch holding no pill reports it:
    /// left where they were, the end sat under the composer. Read as the
    /// thread left rather than as it comes back, since the samples the return
    /// lays out may arrive before this does, with the foot already moved.
    ///
    /// A follow that has seen no turn arrive is a new screen's, or one New
    /// Chat replaced. And a chat opened again from the chats is another
    /// showing of its last turn (`AskShownTurn`), whatever this follow last
    /// saw, so it goes to its end as any chat opened does.
    ///
    /// **Told what is streaming, because the screen may be built mid-stream.**
    /// One store can stand behind a screen in each of several windows, and a
    /// split view's detail rebuilds its screen, so a screen can appear with an
    /// answer already streaming. Its follow is new, and `streamingChanged(_:at:)`
    /// hears only a stream starting or stopping: told only that the thread was
    /// sent to its end, the follow kept the answer's growth for
    /// `ownGrowthWindow` and then let it write itself below the composer, and
    /// `showsJumpPill` took the settled rule, so the reader got no pill either,
    /// until the turn ended. Both ways, so a stream this follow last heard of
    /// never outlives its turn.
    ///
    /// `opens` says the last turn came with its answer, a chat read back or
    /// opened rather than a question just asked (`isOpening`).
    func threadAppeared(
        lastTurn: AskShownTurn, streaming: Bool, opens: Bool = false,
        at now: TimeInterval = Date.timeIntervalSinceReferenceDate
    ) -> Bool {
        if lastTurn == arrivedTurn, !leftFollowingAStream {
            if streaming != isStreaming { streamingChanged(streaming, at: now) }
            return false
        }
        arrivedTurn = lastTurn
        leftFollowingAStream = false
        isStreaming = streaming
        jumped(at: now)
        if opens {
            isOpening = true
            // Of the chat that was there before.
            lastGeometry = nil
        }
        return true
    }

    /// The thread has gone out of view: under a pushed item, behind another
    /// tab, or with its window. Whether it was following a streaming answer
    /// as it went is what `threadAppeared(lastTurn:streaming:at:)` reads as
    /// it comes back.
    func threadDisappeared() {
        leftFollowingAStream = isStreaming && isAtFoot
    }

    /// The reader tapped the pill, or the thread was sent to its own end.
    ///
    /// Either way the thread is on its way to its foot, measuring the rows it
    /// builds on the way there, so their growth is its own for
    /// `ownGrowthWindow`. A resize keeping the foot lets go: the glide is
    /// taking the thread there, and the resize's instant scrolls would cut it
    /// short.
    func jumped(at now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        resizeKeepsFoot = false
        isOpening = false
        isAtFoot = true
        isFar = false
        hasUnseenGrowth = false
        ownGrowthSince = now
    }
}

/// Where a turn's card says what came of it, as a place the thread can scroll
/// to.
nonisolated struct AskOutcomePlace: Hashable {
    let turn: UUID
}

#endif
