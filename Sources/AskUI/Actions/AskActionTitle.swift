#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

extension View {
    /// Titles a page that asks for what an action needs with the action's name.
    ///
    /// **Whole on iPhone and iPad**, whatever its length and the text size. An
    /// inline title has what Back and Continue leave of the bar, about 15
    /// letters, and a large one is a single line too, however tall the text. The
    /// app names its actions and its translators decide how long that is, so
    /// neither can be counted on. The bar's large title takes a view of its own
    /// (`ToolbarItemPlacement.largeTitle`), which wraps. As the page scrolls
    /// under the bar the title goes inline, as any large one does.
    func askActionTitle(_ title: String) -> some View {
        navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .largeTitle) {
                    AskDirectedText(title)
                        .font(.largeTitle.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        #endif
    }
}

#endif
