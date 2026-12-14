#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI
import Testing

@testable import AskUI

/// The screen moves on one animation, and that animation is the keyboard's.
///
/// UIKit moves the first screen's column and the composer with the keyboard, on
/// the keyboard's own spring. SwiftUI draws the rest of the same move (the mark
/// fading where it has too little room, Done arriving, the thread taking the
/// first screen's place as a suggestion's tap puts the keyboard away) on
/// `AskStage.animation`.
/// They stay in step only while the two are one spring.
@MainActor
@Suite(.hangBackstop) struct AskKeyboardSpringTests {

    @Test func theScreensOneAnimationIsTheKeyboardsSpring() {
        #expect(AskStage.animation == .spring(AskStage.keyboardSpring))
    }

    /// It comes to rest without passing its place: the keyboard does, and a
    /// composer that overshot would leave it.
    @Test func theSpringDoesNotOvershoot() {
        let spring = AskStage.keyboardSpring
        #expect(spring.bounce == 0)
        let positions = stride(from: 0.0, through: 0.6, by: 1.0 / 120).map { spring.value(target: 1, time: $0) }
        #expect(positions.allSatisfy { $0 <= 1 })
        #expect(zip(positions, positions.dropFirst()).allSatisfy { $0 <= $1 })
    }

    /// The spring read off the layers the keyboard moves, its own and the
    /// screen's: mass 1, stiffness 555.03, damping 47.12 (2026-12-13).
    ///
    /// Read by hand, with the demo's keyboard coming up, because nothing public
    /// gives it: the curve the keyboard's notifications name makes
    /// `UIView.animate` another spring (mass 3, stiffness 1000, damping 500).
    @Test func theSpringIsTheOneTheKeyboardWasSeenMovingOn() {
        let spring = AskStage.keyboardSpring
        #expect(spring.mass == 1)
        #expect(abs(spring.stiffness - 555.03) < 1)
        #expect(abs(spring.damping - 47.12) < 0.1)
    }
}

#endif
