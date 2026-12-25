#if os(iOS) || os(macOS) || os(visionOS)

public import SwiftUI

extension EnvironmentValues {
    /// Whether the host has pushed a page of its own over the Ask screen, from
    /// the update that pushes it until the one that pops it.
    ///
    /// **Not for an item's page that `askItemDestination` pushes**, which
    /// tells the screen itself.
    ///
    /// Set it on the screen from the state the push itself reads, such as
    /// `detail != nil` for a `navigationDestination(item:)` or `!path.isEmpty`
    /// for a path, so it changes in the push's own update and never after it.
    /// The screen keeps its navigation bar open while it's true
    /// (`AskNavigationBarMinimization`), and the composer's face leaves a tab
    /// bar slot as the page comes in (`askComposerSlot`), not once it has
    /// settled. It's false by default, so a host that
    /// never pushes over the screen keeps a bar that minimizes.
    @Entry public var askItemIsPushed = false
}

/// Whether the screen's navigation bar may minimize as the reader scrolls
/// down, which is `toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)`
/// on iOS. It sits apart from the view so the package's tests, which run on
/// the Mac, can check it.
///
/// **Open while Done shows.** Done is one of the bar's items, and a minimized
/// bar hides its items, so the keyboard would come up under a bar with nothing
/// in it.
///
/// **Open while an item is pushed over the screen.** A page with a large title
/// and enough in it to scroll hangs the app when it's pushed while the bar is
/// minimized. The push lays the page out once before it moves, and that pass
/// never ends: the page's scroll view takes the minimized bar's insets, the
/// new insets move its content offset, the navigation controller lays the bar
/// out again for that offset, and the bar changes the insets again. The scene
/// then misses its 10-second watchdog (0x8BADF00D). On iOS 27.0 and 27.0.1 a
/// host app hit it twice on an iPhone 17 Pro, from a tile under an answer. On
/// an iPhone 18 Pro simulator with iOS 27.3 it hung 8 pushes of 8, with the
/// zoom and without it. There a page too short to scroll opened, 7 of 7, and
/// so did a long one with an inline title, 10 of 10. Marking the pushed page
/// `.never` didn't help. Holding this screen's bar open in the push's own
/// update opened every page. Since the safe area no longer follows the bar
/// (below), the long page has opened with the hold off too, 2 pushes of 2,
/// which is too few to take the hold away on.
///
/// The screen can't see which page a push brings, so it holds the bar open
/// for them all, and hears of each: AskKit's own modifier tells it
/// (`askItemDestination`), and a host that pushes a page itself says so
/// (`askItemIsPushed`).
///
/// **Open while the thread moves on the screen's own scroll**, and for a beat
/// after (`AskScreen.threadScrollsItself`): a question landing at the foot, a
/// chat opened, the follow, the pill's jump, a resize keeping the foot.
/// `.onScrollDown` reads the scroll view's offset, not whose scroll moved it,
/// so the screen's own scroll down minimized the bar too. Measured on the demo
/// on an iPhone 18 Pro simulator, iOS 27.2: an earlier chat opened from the
/// pane beside a fold minimized the bar every time, taking the gear item
/// away, and following three answers to the foot minimized it in one run of
/// three. Only the reader's scroll minimizes it. A bar the reader's scroll
/// down minimized is left so (`AskScrollFollow.barLooksMinimized`): `.never`
/// would open it.
///
/// **The safe area is the open bar's, minimized or not.** By default it
/// follows the bar (SwiftUI's `toolbarMinimizationBehavior(_:for:)`), and a
/// scroll view takes the two changes differently. A bar the reader's scroll
/// minimizes gives its 54 pt back and leaves the content where it is. One that
/// opens with no scroll behind it takes them, and the scroll view moves the
/// content down to clear it. So a trip to an item's page from a thread under a
/// minimized bar ended 54 pt up the thread: traced on an iPhone 18 Pro
/// simulator with iOS 27.3, inset 62 → 116 and offset 871 → 817 as the page
/// was popped, and the same with no hold, the page opening the bar for itself.
/// Apple has `toolbarMinimizationSafeAreaAdjustment(_:for:)` for "when content
/// should remain in place", and the screen sets it `.disabled`: the bar comes
/// and goes over a thread that doesn't move.
///
/// "Minimizes", the SDK's word, because AskKit keeps "fold" for iPhone Duo's
/// hinge (ARCHITECTURE.md, Words kept to one meaning).
nonisolated enum AskNavigationBarMinimization {
    static func minimizes(showsDoneItem: Bool, itemIsPushed: Bool, threadScrollsItself: Bool) -> Bool {
        !showsDoneItem && !itemIsPushed && !threadScrollsItself
    }
}

#endif
