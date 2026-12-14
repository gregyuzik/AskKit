#if os(iOS)

import CoreGraphics
import Testing

@testable import AskUI

/// What the reader behind the screen makes of its two heights and the bars at
/// the foot: which change is a keyboard, and which is a bar taking more.
struct AskKeyboardReaderTests {
    /// A tab bar minimized beside the slot, on an iPhone 18 Pro.
    private static let minimized = AskKeyboardReader.Heights(
        overKeyboard: 675, whole: 675, bars: .init(height: 83, width: 402)
    )
    /// The same bar open under the slot.
    private static let open = AskKeyboardReader.Heights(
        overKeyboard: 619, whole: 619, bars: .init(height: 139, width: 402)
    )

    @Test func aTabBarOpeningRisesAndMinimizingDoesNot() {
        #expect(Self.open.barsRose(from: Self.minimized))
        #expect(!Self.minimized.barsRose(from: Self.open))
        #expect(!Self.open.barsRose(from: Self.open))
        #expect(!Self.open.keyboardIsUp)
    }

    @Test func aKeyboardIsNoBar() {
        var typing = Self.minimized
        typing.overKeyboard = 376
        #expect(typing.keyboardIsUp)
        #expect(!typing.barsRose(from: Self.minimized), "The keyboard coming takes the foot, and the bars don't,")
        #expect(!Self.minimized.barsRose(from: typing), "nor as it goes.")
    }

    /// Under a keyboard the thread's end is covered already, and a bar that
    /// opens there moves nothing the reader can see.
    @Test func aBarThatOpensUnderAKeyboardMovesNothing() {
        var typing = Self.open
        typing.overKeyboard = 376
        #expect(!typing.barsRose(from: Self.minimized))
    }

    @Test func anotherWidthIsAnotherLayout() {
        var turned = Self.open
        turned.bars.width = 750
        #expect(!turned.barsRose(from: Self.minimized))
    }
}

#endif
