#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI
#if os(iOS)
import UIKit
#endif

/// How the screen puts the composer's keyboard away (the composer's chevron,
/// the bar's Done, a tap on the screen and a turn starting), and how the first
/// screen makes room for it, in `change(_:to:duration:curve:in:)`.
///
/// **On iOS, through UIKit on the next turn of the main queue, not by writing
/// the focus binding.** Written in place, the binding can put the keyboard
/// away from inside the wrong update. In one host, with a 24 fps
/// `TimelineView` behind the screen, SwiftUI handled the chevron's write
/// inside the render that timeline's display link drives: the field resigned
/// mid-render, the hide animation opened around it, and the layout that
/// answers the keyboard (the composer dropping to the bottom edge, the first
/// screen's column re-centering) landed on the next display-link frame,
/// outside the animation. Recorded on a simulator and read frame by frame,
/// the column made its whole 123 pt trip in one frame on the chevron, on Done
/// and on the tap, while the keyboard was still sliding away. With the
/// timeline frozen, the same write was handled outside a render and the way
/// down tracked the keyboard. The demo doesn't show it, even over a 24 fps
/// `TimelineView` background, so the timeline alone isn't the whole trigger;
/// resigning on the next turn avoids it either way.
///
/// Resigning from the next main-queue turn hands the keyboard an idle
/// SwiftUI, and that is how the keyboard arrives: UIKit queues its show onto a
/// main-queue turn and lays the hosting view out inside the show's animation
/// block. Logged in that host with this resign, every layout pass on the way
/// down ran inside the hide's animation block too. Recorded, the chevron,
/// Done and the tap took 283, 273 and 273 ms with no step over 20 pt, against
/// 282 to 287 ms on the way up.
///
/// Two alternatives also recorded smooth, and aren't taken where there is a
/// window to resign in. Writing the
/// binding on the next turn depends on SwiftUI flushing that write from a
/// run-loop observer rather than a render, which is SwiftUI's scheduling to
/// decide. Resigning through UIKit in place animated from an update after the
/// hide's animation block rather than inside it.
///
/// **In the screen's own window** (`AskScreenWindow`), by `endEditing(true)`
/// on it, which resigns the first responder in that window and no other. The
/// action sent to no target that this replaces went to the first responder of
/// the app's key window, and with two windows up, on an iPad or iPhone Duo's
/// inner display, that needn't be this screen's: a turn starting here could
/// take the keyboard from a field the reader was typing in elsewhere, and
/// Done tapped in the window at the back, which comes to the front only after
/// the tap's action has run (`AskHostFocusHandOver`), could resign the field
/// in front. Read from UIKit's documented behavior, not seen on a device. The
/// composer's chevron is handed the window too (`askScreenWindow`).
///
/// **Only while the composer still has the keyboard, checked as it resigns.**
/// Every caller means the composer's keyboard, and the screen calls only while
/// the composer has focus (`AskScreen.putKeyboardAway()`), but
/// `endEditing(true)` resigns whatever field is first responder on the later
/// turn. A tap that moves focus from the composer to a host's field in the
/// thread, such as one in an answer's footer, reaches the screen's tap first:
/// logged on the iOS 27.2 simulator, the put-away was asked with the composer
/// focused, the composer ended editing and the host's field began within
/// 50 ms, and the resign, 80 to 120 ms after the tap, found the host's field
/// first responder and took its keyboard. So the resign goes ahead only while
/// the binding still says the composer has focus and the first responder the
/// call found still is one. Both, because neither is enough alone: the
/// binding lags the responder, still reading true as the host's field began
/// editing, though false by the resign; and a field that took focus before
/// the screen's tap ran would be the responder the call found. With no first
/// responder at the call, the binding decides alone.
///
/// **Where there is no window, the binding is written on that same turn**:
/// a composer a host draws outside `AskScreen`, and a screen whose probe
/// hasn't joined a window yet, where no keyboard can have come up. That is
/// the first of the two alternatives above, and it resigns this field and no
/// other. Nothing here reaches
/// for `UIApplication.shared`, which an app extension can't use.
///
/// The recordings above were of the action sent to no target, from
/// `DispatchQueue.main.async`. A main-actor `Task` is queued on the same main
/// queue, and `endEditing(true)` resigns the same field; neither has been
/// recorded.
///
/// Focus follows the responder: SwiftUI clears the binding once the field has
/// resigned. On iOS alone: visionOS keeps the binding write, since nothing
/// here was measured on it, and the Mac has no software keyboard to put away.
enum AskKeyboard {
    #if os(iOS)
    static func putAway(_ isFocused: FocusState<Bool>.Binding, in screenWindow: AskScreenWindow?) {
        let responder = screenWindow?.window.flatMap(AskMarkedText.firstResponder(in:))
        Task {
            guard isFocused.wrappedValue else { return }
            if let window = screenWindow?.window {
                if let responder, !responder.isFirstResponder { return }
                window.endEditing(true)
            } else {
                isFocused.wrappedValue = false
            }
        }
    }
    #else
    static func putAway(_ isFocused: FocusState<Bool>.Binding) {
        isFocused.wrappedValue = false
    }
    #endif

    #if os(iOS)
    /// Changes `flag` as the keyboard moves, and lays the window out there and
    /// then. Called from the keyboard's own show and hide messages, which UIKit
    /// posts from inside the keyboard's animation, so what the change does to
    /// the views UIKit holds (the first screen's scroll view, the composer's
    /// bar) is part of that animation: one start, one curve, and one hand-over
    /// if the reader turns the keyboard round half-way.
    ///
    /// **Laid out here**, because a change of state only marks the hosting view
    /// for layout, and the pass that would answer it comes after the message has
    /// returned, outside the animation.
    ///
    /// **In the screen's own window**, which `AskScreen` hands in as its
    /// `AskWindowHeightReader` probe found it (`AskScreenWindow`). With two
    /// scenes up, such as two windows on an iPad or iPhone Duo's inner display,
    /// the key window can be another scene's. With no window yet, no keyboard of
    /// this screen's can have come up, since its field isn't in one to be
    /// focused.
    static func change(_ flag: Binding<Bool>, to value: Bool, in window: UIWindow?) {
        flag.wrappedValue = value
        window?.layoutIfNeeded()
    }
    #endif
}

#endif
