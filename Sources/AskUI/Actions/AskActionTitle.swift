#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// What an action is called, at the head of a page that asks for what it needs
/// (`askActionTitle(_:place:)`).
///
/// **On iPhone and iPad it is the page's first line, and not the bar's.** An
/// inline title has what Back and Continue leave of the bar, about 15 letters
/// (Human Interface Guidelines, *Toolbars*), and a large one is a single line
/// too, however tall the text. The app names its actions and its translators
/// decide how long that is, so neither can be counted on. The bar would take a
/// view that wraps (`ToolbarItemPlacement.largeTitle`), but nothing in it
/// reaches the accessibility tree, and VoiceOver would name no page.
struct AskActionTitle: View {
    /// Where the title is, for the page that has it to keep.
    nonisolated struct Place: Equatable {
        /// How tall it is, all its lines.
        var height: CGFloat = 0
        /// Whether it has scrolled under the bar, which says it then.
        var isInBar = false
    }

    private let title: String
    @Binding private var place: Place

    init(_ title: String, place: Binding<Place>) {
        self.title = title
        _place = place
    }

    var body: some View {
        #if os(iOS)
        // A header, since a row's words are cut where its section's corners
        // are round.
        Section {
        } header: {
            AskDirectedText(title)
                .font(.largeTitle.bold())
                // Larger, a long word is wider than an iPhone and breaks
                // anywhere. The system's own large titles stop growing too.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                // The bar's own, where a header's first level is gray.
                .foregroundStyle(Color.primary)
                .textCase(nil)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(place.isInBar ? 0 : 1)
                .accessibilityHidden(place.isInBar)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { place.height = $0 }
                .listRowInsets(EdgeInsets())
        }
        .listSectionSpacing(.compact)
        #endif
    }
}

extension View {
    /// Titles a page that asks for what an action needs with the action's name:
    /// on its own first line (`AskActionTitle`), and on the one line the bar has
    /// once half of that has scrolled away.
    func askActionTitle(_ title: String, place: Binding<AskActionTitle.Place>) -> some View {
        navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // Close under the bar, as a title is.
            .contentMargins(.top, 0, for: .scrollContent)
            .onScrollGeometryChange(for: Bool.self) { [height = place.wrappedValue.height] page in
                height > 0 && page.contentOffset.y + page.contentInsets.top > height / 2
            } action: { _, isInBar in
                place.wrappedValue.isInBar = isInBar
            }
            .toolbar(removing: place.wrappedValue.isInBar ? nil : .title)
        #endif
    }
}

#endif
