#if os(iOS) || os(macOS) || os(visionOS)

import CoreGraphics
import Testing

@testable import AskUI

/// Where the mark stands while the keyboard is up, and when the words over the
/// starters are gone.
@Suite(.hangBackstop) struct AskFirstScreenRoomTests {
    private func room(top: CGFloat, bottom: CGFloat) -> AskFirstScreenRoom? {
        AskFirstScreenRoom(about: CGRect(x: 0, y: top, width: 300, height: bottom - top))
    }

    /// A column that fits over the keyboard, as an upright iPad's does, is left
    /// alone.
    @Test func aColumnThatFitsHasNoRoomToMake() {
        #expect(room(top: 0, bottom: 200) == nil)
        #expect(room(top: 40, bottom: 240) == nil)
    }

    /// The mark's middle is the middle of the room between the bar and "Try
    /// asking", wherever the column has gone.
    @Test(arguments: [(-90.0, 130.0), (-5, 215), (-140, 90)]) func theMarkStandsInTheMiddle(top: Double, bottom: Double) throws {
        let shift = try #require(room(top: top, bottom: bottom)?.markShift(markSize: 56, gap: 16))
        let middle = top + shift + 28
        #expect(middle == (bottom + 16) / 2)
        #expect(top + shift >= 16, "a gap under the bar")
    }

    /// With less room than the mark and a gap on either side, as on a short
    /// phone or at a large text size, it goes with the words.
    @Test func withTooLittleRoomTheMarkGoesToo() {
        #expect(room(top: -200, bottom: 71)?.markShift(markSize: 56, gap: 16) == nil)
        #expect(room(top: -200, bottom: 72)?.markShift(markSize: 56, gap: 16) == 216)
        #expect(room(top: -300, bottom: -10)?.markShift(markSize: 56, gap: 16) == nil)
    }

    /// The words are gone by half-way, and whole at rest, past either end of a
    /// spring too.
    @Test func theWordsAreGoneByHalfWay() {
        #expect(AskMakesWay.opacity(0) == 1)
        #expect(AskMakesWay.opacity(0.25) == 0.5)
        #expect(AskMakesWay.opacity(0.5) == 0)
        #expect(AskMakesWay.opacity(1) == 0)
        #expect(AskMakesWay.opacity(-0.1) == 1)
        #expect(AskMakesWay.opacity(1.1) == 0)
    }
}

#endif
