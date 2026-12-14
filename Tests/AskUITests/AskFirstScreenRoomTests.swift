#if os(iOS) || os(macOS) || os(visionOS)

import CoreGraphics
import Testing

@testable import AskUI

/// Where the mark stands while the keyboard is up, and when the words over the
/// starters are gone.
@Suite(.hangBackstop) struct AskFirstScreenRoomTests {
    /// An iPhone 18 Pro's column, the half that only informs 206 pt tall and the
    /// column's end 446 pt under that half's top, with `shown` points of it
    /// showing.
    private func room(shown: CGFloat) -> AskFirstScreenRoom {
        AskFirstScreenRoom(about: 206, toEnd: 446, shown: shown)
    }

    /// The half is cut only where its own top is: not at rest, not over the
    /// keyboard of an upright iPad, and not where only the margin over it goes.
    @Test func aHalfThatShowsIsNotCut() {
        #expect(!room(shown: 700).cutsAbout)
        #expect(!room(shown: 446).cutsAbout)
        #expect(room(shown: 445).cutsAbout)
    }

    /// With the column's end at the foot of what shows, the half's top is as far
    /// over the top as the rest is too tall.
    @Test func theHalfIsWhereTheColumnsEndPutsIt() {
        #expect(room(shown: 356).top == -90)
        #expect(room(shown: 356).bottom == 116)
    }

    /// The mark's middle is the middle of the room between the bar and "Try
    /// asking", however much of the column shows, and whether or not the room is
    /// enough for it.
    @Test(arguments: [500.0, 441, 356, 312, 230]) func theMarkStandsInTheMiddle(shown: Double) {
        let room = room(shown: shown)
        let middle = room.top + room.markOffset(markSize: 56, gap: 16) + 28
        #expect(middle == (room.bottom + 16) / 2)
    }

    /// A column that goes up takes the mark half as far, and with no step on the
    /// way: what keeps the mark smooth while a photo takes its room.
    @Test func theMarkGoesUpHalfAsFarAsTheColumn() {
        let places = stride(from: 440.0, through: 240, by: -10).map { shown in
            room(shown: shown).top + room(shown: shown).markOffset(markSize: 56, gap: 16)
        }
        #expect(zip(places, places.dropFirst()).allSatisfy { $0 - $1 == 5 })
    }

    /// With less room than the mark and a gap on either side, as on a short
    /// phone, at a large text size or with a photo waiting, it goes with the
    /// words.
    @Test func withTooLittleRoomTheMarkGoesToo() {
        // The half ends at 72, 71 and -10.
        #expect(room(shown: 312).holdsMark(markSize: 56, gap: 16))
        #expect(!room(shown: 311).holdsMark(markSize: 56, gap: 16))
        #expect(!room(shown: 230).holdsMark(markSize: 56, gap: 16))
    }

    /// The words are at a third or less where the mark reaches them, 28 of its
    /// 127 pt along on an iPhone 18 Pro, gone by half-way, and whole at rest,
    /// past either end of a spring too.
    @Test func theWordsAreFaintWhereTheMarkReachesThem() {
        #expect(AskCarriedFade.opacity(0) == 1)
        #expect(AskCarriedFade.opacity(28.0 / 127) <= 1.0 / 3)
        #expect(AskCarriedFade.opacity(0.5) < 0.02)
        #expect(AskCarriedFade.opacity(1) == 0)
        #expect(AskCarriedFade.opacity(-0.1) == 1)
        #expect(AskCarriedFade.opacity(1.1) == 0)
    }
}

#endif
