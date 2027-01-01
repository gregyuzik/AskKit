#if os(iOS)

import SwiftUI

/// Where a scroll view of the screen's comes to rest as the keyboard comes and
/// goes: at its content's end while it is to stay over the composer
/// (`showsEnd`), and otherwise never past either end.
///
/// The first screen shows its end while it makes room for the keyboard, and the
/// thread while the reader was left at its end
/// (`AskScrollFollow.wasLeftAtItsEnd`).
///
/// **Without the second, the keyboard going away leaves the content past the
/// end.** The scroll view takes back the room the keyboard had without undoing
/// the offset it gave: the first screen's column was left 83 pt above its rest
/// on an iPhone 17 Pro. A drag comes to rest in range on its own, but the
/// composer's chevron, Done and a tap on the screen never end a scroll gesture.
///
/// **A target behavior, because the scroll view asks for one when its size
/// changes** (`ScrollTargetBehavior.updateTarget(_:context:)`), as the keyboard
/// changes it, so the offset it gives is part of the keyboard's move
/// (`AskKeyboardReader`). Scrolling a bound `ScrollPosition` to an edge moved
/// the column in a single frame, inside `withAnimation` or not.
///
/// The target's origin is in content coordinates, so 0 is the top and
/// `contentSize − containerSize` the largest offset; content that fits has
/// only 0.
nonisolated struct AskKeyboardScrollTarget: ScrollTargetBehavior {
    let showsEnd: Bool
    /// Whether the scroll view is left to rest where it does by itself: a chat that is
    /// opening, whose content is still the height its rows were estimated at.
    var isOff = false

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard !isOff else { return }
        let end = max(0, context.contentSize.height - context.containerSize.height)
        target.rect.origin.y = showsEnd ? end : min(max(target.rect.origin.y, 0), end)
    }
}

#endif
