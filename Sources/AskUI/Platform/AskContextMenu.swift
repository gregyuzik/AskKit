#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

extension View {
    /// `contextMenu(menuItems:)` for every menu in AskUI, its items' symbols in
    /// one color (`askMenuSymbols()`).
    func askContextMenu(@ViewBuilder _ items: () -> some View) -> some View {
        let items = items()
        return contextMenu { items.askMenuSymbols() }
    }

    /// The symbols of a menu's items, in one color that follows light and dark.
    ///
    /// **A host with more than one level of text color at its root loses them
    /// otherwise.** `foregroundStyle(_:_:)` and its form with a third level make
    /// a palette of a symbol that asks for no rendering mode (SwiftUI's
    /// `foregroundStyle(_:_:)`), and UIKit's menu takes a palette's colors as
    /// light mode's: seen on an iPhone simulator, a host with `Color.primary`
    /// first had black icons on a dark menu. Monochrome, the symbol is a
    /// template again, which the menu tints as it does its words.
    ///
    /// Inside the menu, on its items: a menu's content doesn't take what is
    /// set round `contextMenu` everywhere (`AskQuestionBubble`).
    func askMenuSymbols() -> some View {
        symbolRenderingMode(.monochrome)
    }
}

#endif
