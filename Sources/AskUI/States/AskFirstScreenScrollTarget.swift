#if os(iOS)

import SwiftUI

/// Where the first screen's scroll view comes to rest: at the column's end
/// while it makes room for the keyboard (`showsEnd`), and otherwise never past
/// either end.
///
/// **Without the second, the keyboard going away leaves the column past the
/// end.** The scroll view adds back the inset that centers a column that fits
/// without undoing the offset the keyboard gave it, and the column was left
/// 83 pt above its rest on an iPhone 17 Pro. A drag comes to rest in range on
/// its own, but the composer's chevron, Done and a tap on the screen never end
/// a scroll gesture.
///
/// **A target behavior, because the scroll view asks for one when its size
/// changes** (`ScrollTargetBehavior.updateTarget(_:context:)`), as the keyboard
/// changes it, so the offset it gives is part of the keyboard's move
/// (`AskKeyboardReader`). Scrolling a bound `ScrollPosition` to an edge moved
/// the column in a single frame, inside `withAnimation` or not.
///
/// The target's origin is in content coordinates, so 0 is the top and
/// `contentSize − containerSize` the largest offset; a column that fits has
/// only 0.
nonisolated struct AskFirstScreenScrollTarget: ScrollTargetBehavior {
    let showsEnd: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let end = max(0, context.contentSize.height - context.containerSize.height)
        target.rect.origin.y = showsEnd ? end : min(max(target.rect.origin.y, 0), end)
    }
}

#endif
