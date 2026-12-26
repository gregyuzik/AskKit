#if os(iOS)

import SwiftUI

/// The bars around the screen as the reader scrolls and types: when the
/// navigation bar minimizes, and what iPhone Duo's bar strip keeps. iOS only:
/// `.onScrollDown` and `.never` exist nowhere else.
struct AskScreenBars: ViewModifier {
    let follow: AskScrollFollow
    /// Whether Done is in the bar (`AskScreen.showsDoneItem`), handed down
    /// rather than observed for the reason given there.
    let showsDoneItem: Bool
    let itemIsPushed: Bool
    /// Whether the thread is moving on the screen's own scroll
    /// (`AskScreen.threadScrollsItself`).
    let threadScrollsItself: Bool
    /// Whether the bars are in iPhone Duo's strip, for the screen.
    @Binding var barsAreInStrip: Bool

    private var mayMinimize: Bool {
        AskNavigationBarMinimization.minimizes(
            showsDoneItem: showsDoneItem, itemIsPushed: itemIsPushed, threadScrollsItself: threadScrollsItself
        )
    }

    func body(content: Content) -> some View {
        content
            // **The navigation bar minimizes as the reader scrolls down**, SDK 27's
            // `toolbarMinimizationBehavior`, and comes back as they scroll up.
            //
            // **`.never` while the thread moves on the screen's own scroll**
            // (`threadScrollsItself`), so the screen never moves its own chrome
            // while an answer arrives or a chat opens. `.onScrollDown` can't tell
            // whose scroll it read: an earlier chat opened beside a fold minimized
            // the bar every time, and following answers to the foot sometimes did
            // (`AskNavigationBarMinimization`).
            //
            // **`.never` while Done is showing.** A minimized bar hides its items,
            // and Done is one of them: the keyboard would come up under a bar with
            // nothing in it. Pinned, the bar opens as the keyboard arrives, Done is
            // there to put it away, and the bar stays open after it until the
            // reader scrolls down again.
            //
            // **`.never` while a page is pushed over the screen**, AskKit's
            // (`askItemDestination`) or the host's (`askItemIsPushed`), from the
            // push's own update: a page with a large title can hang the app when
            // it's pushed under a minimized bar (`AskNavigationBarMinimization`).
            //
            // **The safe area stays the open bar's**, so the bar minimizes and
            // opens over a thread that stays where it is. By default the safe
            // area follows the bar, and a bar that opens with no scroll behind it,
            // as one does under a pushed page, pushes the thread down by its 54 pt:
            // a reader who opened an item came back 54 pt from where they were
            // (`AskNavigationBarMinimization`).
            //
            // The navigation bar alone. The tab bar is the host's, which minimizes
            // it with `tabBarMinimizeBehavior(.onScrollDown)` on its own `TabView`:
            // this modifier's `.tabBar` placement minimizes nothing, since SDK 27
            // documents `.navigationBar` as the one placement it supports.
            .toolbarMinimizationBehavior(mayMinimize ? .onScrollDown : .never, for: .navigationBar)
            .toolbarMinimizationSafeAreaAdjustment(.disabled, for: .navigationBar)
            .onChange(of: mayMinimize, initial: true) { _, may in follow.barMayMinimize(may) }
            // **While the reader types, the bar strip keeps the screen's items and
            // minimizes the tab bar.** iPhone Duo moves every bar into one strip
            // at the side, and the keyboard shortens it: on the outer display
            // turned there isn't height for the tab bar, Done, New Chat and
            // History together. By default the items overflow first and the tab
            // bar stays, the right order for a screen moved about in, and the
            // wrong one for a reader mid-question, who needs Done to put the
            // keyboard away and has no use for the tabs until they have.
            // Not seen on the device.
            .toolbarVerticalCompressionBehavior(showsDoneItem ? .prefersToolbarItems : .automatic)
            .background { AskBarStripReader(barsAreInStrip: $barsAreInStrip) }
    }
}

/// Whether the bars around the screen are in a strip at the side of the
/// display: `toolbarVerticalEdge` names the side, and is nil where the bars
/// run along the top and bottom.
private struct AskBarStripReader: View {
    @Environment(\.toolbarVerticalEdge) private var edge
    @Binding var barsAreInStrip: Bool

    var body: some View {
        Color.clear
            .onChange(of: edge != nil, initial: true) { _, inStrip in
                barsAreInStrip = inStrip
            }
    }
}

#endif
