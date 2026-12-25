#if os(iOS) || os(macOS) || os(visionOS)

import CoreGraphics
import Testing

@testable import AskUI

/// A host's tab bar slot: where the composer rests, when the face shows, what
/// covers it or empties it, and what the face's circle does.
@Suite(.hangBackstop) struct AskComposerSlotTests {
    @Test func theComposerRestsInTheSlotOnlyWhereTheBarRunsAlongTheBottom() {
        #expect(AskComposerSlotPolicy.rests(isEnabled: true, tabBarRunsAlongBottom: true))
        #expect(!AskComposerSlotPolicy.rests(isEnabled: true, tabBarRunsAlongBottom: false))
        #expect(!AskComposerSlotPolicy.rests(isEnabled: false, tabBarRunsAlongBottom: true))
    }

    /// What the Ask screen reports decides, whatever the width: iPhone Duo's
    /// inner display is regular width with its tab bar along the bottom, and
    /// an iPad at regular width hangs the bar off the top. Compact width
    /// stands in only until the screen has reported.
    @Test func theTabBarsPlacementDecidesAndCompactWidthStandsInUntilItIsReported() {
        #expect(AskComposerSlotPolicy.tabBarRunsAlongBottom(reported: true, isCompactWidth: false))
        #expect(!AskComposerSlotPolicy.tabBarRunsAlongBottom(reported: false, isCompactWidth: true))
        #expect(AskComposerSlotPolicy.tabBarRunsAlongBottom(reported: nil, isCompactWidth: true))
        #expect(!AskComposerSlotPolicy.tabBarRunsAlongBottom(reported: nil, isCompactWidth: false))
    }

    /// The face is in the slot wherever the composer rests, from the tab's
    /// first frame, and only an item pushed over the thread takes it away.
    @Test func theFaceShowsWithTheTabUnlessThePushedItemCoversTheScreen() {
        #expect(AskComposerSlotPolicy.showsFace(rests: true, isCovered: false, composerIsHeldUp: false))
        #expect(!AskComposerSlotPolicy.showsFace(rests: true, isCovered: true, composerIsHeldUp: false))
        #expect(!AskComposerSlotPolicy.showsFace(rests: false, isCovered: false, composerIsHeldUp: false))
        #expect(!AskComposerSlotPolicy.showsFace(rests: false, isCovered: true, composerIsHeldUp: false))
    }

    /// A composer held up where no keyboard came empties the slot, so it
    /// comes up in the face's place rather than over its own face. Only the
    /// face goes: where the host shows its own accessory on the Ask tab, the
    /// slot holds that, as it does under a push.
    @Test func aComposerHeldUpWithNoKeyboardEmptiesTheSlot() {
        #expect(!AskComposerSlotPolicy.showsFace(rests: true, isCovered: false, composerIsHeldUp: true))
        #expect(!AskComposerSlotPolicy.showsFace(rests: true, isCovered: true, composerIsHeldUp: true))
        #expect(!AskComposerSlotPolicy.showsFace(rests: false, isCovered: false, composerIsHeldUp: true))
        let heldUp = AskComposerSlotPolicy.showsFace(rests: true, isCovered: false, composerIsHeldUp: true)
        #expect(AskComposerSlotContent.of(showsFace: heldUp, accessoryIsEnabled: false) == nil)
        #expect(AskComposerSlotContent.of(showsFace: heldUp, accessoryIsEnabled: true) == .accessory)
    }

    /// A slot starts uncovered, so the face is in the Ask tab's first frame
    /// at launch, and the first time the tab is chosen, before any screen has
    /// appeared to say so.
    @Test func theSlotStartsUncovered() {
        let cover = AskComposerSlotCover()
        #expect(!cover.isCovered)
        #expect(AskComposerSlotPolicy.showsFace(rests: true, isCovered: cover.isCovered, composerIsHeldUp: false))
    }

    /// A screen that goes with the slot's cover in hand was pushed over, and
    /// stays covered until it comes back: through a trip to another tab and
    /// back, where the pushed item is still on top and the screen never
    /// appears, and through the window turning compact under the item.
    @Test func aPushCoversTheScreenUntilItComesBack() {
        var cover = AskComposerSlotCover()
        cover.screenDisappeared()
        #expect(cover.isCovered)
        // Away to another tab and back, or from regular width to compact:
        // nothing reaches the screen under the pushed item.
        #expect(!AskComposerSlotPolicy.showsFace(rests: true, isCovered: cover.isCovered, composerIsHeldUp: false))
        cover.screenAppeared()
        #expect(!cover.isCovered)
        #expect(AskComposerSlotPolicy.showsFace(rests: true, isCovered: cover.isCovered, composerIsHeldUp: false))
    }

    /// The face goes as the push begins and not once the page has settled over
    /// it, and nothing between the two brings it back.
    @Test func aPushTakesTheFaceAsItBegins() {
        var cover = AskComposerSlotCover()
        cover.itemPushed()
        #expect(cover.isCovered, "The page is on its way in, the screen still in sight,")
        cover.screenDisappeared()
        #expect(cover.isCovered, "and then it has covered it.")
        // Back tapped: the item is closed before the screen is in sight again.
        cover.itemClosed()
        #expect(cover.isCovered, "Closed under the page, the screen isn't back yet.")
        cover.screenAppeared()
        #expect(!cover.isCovered)
    }

    /// A push swiped back before its page has settled never took the screen out
    /// of sight, so nothing appears to bring the face back: the item closing
    /// does.
    @Test func aPushSwipedBackHalfwayBringsTheFaceBack() {
        var cover = AskComposerSlotCover()
        cover.itemPushed()
        cover.itemClosed()
        #expect(!cover.isCovered)
    }

    /// A swipe back from a settled page puts the screen in sight as it sets
    /// out, and out of it again where the reader gives the swipe up. The item is
    /// open all along.
    @Test func aSwipeBackGivenUpHalfwayLeavesTheFaceAway() {
        var cover = AskComposerSlotCover()
        cover.itemPushed()
        cover.screenDisappeared()
        cover.screenAppeared()
        #expect(!cover.isCovered)
        cover.screenDisappeared()
        #expect(cover.isCovered)
        // Swiped all the way this time, and the item closes as it lands.
        cover.screenAppeared()
        cover.itemClosed()
        #expect(!cover.isCovered)
    }

    /// An item closed in the update that pushes another page, or under one: the
    /// screen is still out of sight.
    @Test func anItemClosedUnderAnotherPageLeavesTheFaceAway() {
        var cover = AskComposerSlotCover()
        cover.itemPushed()
        cover.screenDisappeared()
        cover.itemClosed()
        cover.itemPushed()
        cover.itemClosed()
        #expect(cover.isCovered)
    }

    /// A host that shows its own accessory on other tabs shares the one slot:
    /// the face has it wherever the face shows, the host's accessory wherever
    /// it shows and the face doesn't, and otherwise it's empty.
    @Test func theFaceHasTheSlotOverTheHostsOwnAccessory() {
        #expect(AskComposerSlotContent.of(showsFace: true, accessoryIsEnabled: false) == .face)
        #expect(AskComposerSlotContent.of(showsFace: true, accessoryIsEnabled: true) == .face)
        #expect(AskComposerSlotContent.of(showsFace: false, accessoryIsEnabled: true) == .accessory)
        #expect(AskComposerSlotContent.of(showsFace: false, accessoryIsEnabled: false) == nil)
    }

    /// The composer's own rules for a field without focus: a turn in flight
    /// stops whatever the draft, a draft sends, and a field with nothing to
    /// send — whitespace included — raises the composer instead.
    @Test func theFacesCircleFollowsTheComposersRules() {
        #expect(AskComposerFaceAction.of(isThinking: true, draft: "") == .stop)
        #expect(AskComposerFaceAction.of(isThinking: true, draft: "What's the oldest?") == .stop)
        #expect(AskComposerFaceAction.of(isThinking: false, draft: "What's the oldest?") == .send)
        #expect(AskComposerFaceAction.of(isThinking: false, draft: "") == .focus)
        #expect(AskComposerFaceAction.of(isThinking: false, draft: " \n ") == .focus)
    }

    // MARK: - The slot's space while the face is out of it

    /// The screen's bottom safe area as traced on an iPhone 18 Pro simulator:
    /// with the face in the slot, with the slot empty, and over the keyboard.
    private static let withTheFace = AskSlotSpace.Reading(bottom: 139, width: 402)
    private static let withNoFace = AskSlotSpace.Reading(bottom: 83, width: 402)
    private static let overTheKeyboard = AskSlotSpace.Reading(bottom: 382, width: 402)

    /// The screen's space with the face in the slot, and then an item pushed
    /// and settled over it.
    private static var covered: AskSlotSpace {
        var space = AskSlotSpace()
        space.read(withTheFace, composerRests: true)
        space.itemPushed()
        space.screenCovered()
        return space
    }

    /// The way back lays the screen out before the face is in the slot again:
    /// what is gone is made up until it is, and nothing after.
    @Test func theSpaceIsKeptFromThePushUntilTheFaceIsBack() {
        var space = Self.covered
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56, "Laid out before it appears,")
        space.screenAppeared(with: Self.withNoFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56, "and still missing as it does.")

        #expect(space.missing(from: Self.withTheFace, composerRests: true) == 0)
        space.read(Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0, "Back, and no longer kept.")
    }

    /// A host's own accessory in the slot under the page, or a tab bar that was
    /// minimized, leaves nothing missing on the way back, and nothing kept.
    @Test func aScreenBackWithItsSpaceKeepsNothing() {
        var space = Self.covered
        space.screenAppeared(with: Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0)
    }

    /// The composer up over an empty slot, for a reader typing with no
    /// keyboard on screen, and the slot's space read before it.
    private static var heldUp: AskSlotSpace {
        var space = AskSlotSpace()
        space.read(withTheFace, composerRests: true)
        space.composerHeldUp()
        space.read(withNoFace, composerRests: false)
        return space
    }

    /// The composer goes down before the face is in the slot again: what is
    /// gone is made up until it is, and nothing after.
    @Test func theSpaceIsKeptFromTheComposerGoingDownUntilTheFaceIsBack() {
        var space = Self.heldUp
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56, "Laid out with the slot still empty,")
        space.read(Self.withNoFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56, "which isn't the space it had.")

        #expect(space.missing(from: Self.withTheFace, composerRests: true) == 0)
        space.read(Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0, "Back, and no longer kept.")
    }

    /// Up, the composer stands in the face's place with its own height, and
    /// nothing is made up under it.
    @Test func aComposerHeldUpHasNothingMadeUpUnderIt() {
        #expect(Self.heldUp.missing(from: Self.withNoFace, composerRests: false) == 0)
    }

    /// An item opened with the composer held up: its page takes the composer
    /// down, and the way back finds the slot empty as ever.
    @Test func anItemOpenedUnderAComposerHeldUpKeepsTheSpace() {
        var space = Self.heldUp
        space.screenCovered()
        space.screenAppeared(with: Self.withNoFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56)
        space.read(Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0)
    }

    /// A slot that empties for anything else with the screen in sight hands its
    /// space back, and a screen that never had the slot's space has none to
    /// keep.
    @Test func noSpaceIsKeptWithoutAPushOrAComposerHeldUp() {
        var space = AskSlotSpace()
        space.composerHeldUp()
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0, "Nothing was read to keep.")
        space.screenCovered()
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0, "Nor under an item.")
        space.screenAppeared(with: Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0)
    }

    /// The face leaves as the push begins, with the thread still in sight, so
    /// its space is made up from then on: a thread at its end doesn't drop
    /// under the page coming in.
    @Test func theSpaceIsKeptWhileThePageComesIn() {
        var space = AskSlotSpace()
        space.read(Self.withTheFace, composerRests: true)
        space.itemPushed()
        #expect(space.missing(from: Self.withTheFace, composerRests: true) == 0, "The face is still there,")
        // The slot hands its space back a step at a time, on the face's
        // animation, and the thread is laid out at each.
        for bottom in [CGFloat(121), 102, 83] {
            let reading = AskSlotSpace.Reading(bottom: bottom, width: 402)
            space.read(reading, composerRests: true)
            #expect(space.missing(from: reading, composerRests: true) == 139 - bottom, "and then it goes.")
        }
        space.screenCovered()
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56)
    }

    /// A push swiped back before its page has settled, whose screen never
    /// appears since it never went: the space is kept until the face is back.
    @Test func aPushSwipedBackHalfwayKeepsTheSpaceUntilTheFaceIsBack() {
        var space = AskSlotSpace()
        space.read(Self.withTheFace, composerRests: true)
        space.itemPushed()
        space.itemClosed(with: Self.withNoFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56, "The face is on its way back,")
        space.read(Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0, "and is.")
    }

    /// An item closed once its page has covered the screen changes nothing: the
    /// screen says when it is back.
    @Test func anItemClosedUnderItsPageKeepsTheSpace() {
        var space = Self.covered
        space.itemClosed(with: Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56)
    }

    /// The keyboard's height is never the slot's, so an item opened with the
    /// keyboard up keeps no more than the slot had.
    @Test func theKeyboardsSpaceIsNotKept() {
        var space = AskSlotSpace()
        space.read(Self.withTheFace, composerRests: true)
        space.read(Self.overTheKeyboard, composerRests: false)
        space.screenCovered()
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56)
    }

    /// The tab left and come back to with the item still pushed: the slot goes
    /// down with the tab and comes back with it, and the screen under the page
    /// is told of both with the reading it had.
    @Test func aTabSwitchUnderAPushedItemKeepsIt() {
        var space = Self.covered
        space.read(Self.withTheFace, composerRests: false)
        #expect(space.missing(from: Self.withNoFace, composerRests: false) == 0)
        space.read(Self.withTheFace, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 56)
    }

    /// A phone turned, or an iPhone Duo opened, under the page: the bars are
    /// others, and the thread is laid out anew.
    @Test func anotherWidthKeepsNothing() {
        var space = Self.covered
        let turned = AskSlotSpace.Reading(bottom: 21, width: 874)
        #expect(space.missing(from: turned, composerRests: true) == 0)
        space.screenAppeared(with: turned, composerRests: true)
        #expect(space.missing(from: Self.withNoFace, composerRests: true) == 0)
    }
}

#endif
