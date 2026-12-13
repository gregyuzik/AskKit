#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif

@testable import AskUI

/// The screen moves on one animation, and that animation is the keyboard's.
///
/// UIKit moves the first screen's column and the composer with the keyboard, on
/// the keyboard's own spring. SwiftUI draws the rest of the same move (the top
/// of the column fading, Done arriving, the thread taking the first screen's
/// place as a suggestion's tap puts the keyboard away) on `AskStage.animation`.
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

    #if os(iOS)
    /// The spring UIKit makes for the curve and the duration the keyboard's
    /// notifications carry (`keyboardAnimationCurveUserInfoKey`,
    /// `keyboardAnimationDurationUserInfoKey`). The curve is none of
    /// `UIView.AnimationCurve`'s named ones, so a system that changed it would
    /// say so nowhere but here.
    @Test func theSpringIsTheOneUIKitMovesTheKeyboardOn() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 800))
        let view = UIView(frame: CGRect(x: 0, y: 700, width: 100, height: 50))
        window.addSubview(view)
        let keyboardCurve: UInt = 7
        UIView.animate(withDuration: 0.3833, delay: 0, options: .init(rawValue: keyboardCurve << 16)) {
            view.frame.origin.y = 300
        }
        let animation = try #require(view.layer.animation(forKey: "position") as? CASpringAnimation)
        #expect(animation.mass == 1)
        #expect(abs(animation.stiffness - AskStage.keyboardSpring.stiffness) < 1)
        #expect(abs(animation.damping - AskStage.keyboardSpring.damping) < 0.1)
        view.layer.removeAllAnimations()
    }
    #endif
}

#endif
