#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
public import SwiftUI

/// A tile that opens its item: a button round a label the host draws.
///
/// ```swift
/// AskScreen(store: store)
///     .tiles { books in
///         AskTileGrid(books) { book, _ in
///             AskItemLink(id: book.id) { BookCover(book: book) }
///         }
///     }
/// ```
///
/// It opens the item through `askItemOpener`, and where AskKit pushes the page
/// (`SwiftUICore.View.askItemDestination(for:destination:)`) the page grows
/// out of this tile and shrinks back into it. Nothing else is needed for the
/// zoom, in an `AskTileGrid` or outside one.
///
/// **The whole label takes the tap**, gaps and all. Anything else a button
/// takes goes on the link: `.disabled`, a context menu, what VoiceOver says,
/// an `.appEntityIdentifier` for Siri.
///
/// **With nowhere to go it is the label alone**, and no button: with no
/// opener, or with one for another id type, which is logged once for each
/// type.
///
/// Not for a line of text, which has no picture to grow out of: call
/// `askItemOpener` from a button of your own, and the page is pushed plainly.
public struct AskItemLink<ID: Hashable, Label: View>: View {
    private let id: ID
    private let hoverShape: AnyShape?
    private let logSubsystem: String
    /// The host's button style, or nil for a plain button.
    private let style: (any ButtonStyle)?
    private let label: Label

    @Environment(\.askItemOpener) private var opener
    /// This tile's name as a zoom's source.
    ///
    /// **The tile's own, not the item's.** One item has a tile under each
    /// answer that chose it, and a zoom keyed on the item could grow out of
    /// any of them. Each link has a namespace no other view has, so the page
    /// grows out of the one that was tapped.
    @Namespace private var tile

    /// Creates the link.
    ///
    /// - Parameters:
    ///   - id: The item's id, of the type the domain's rows are identified by.
    ///   - label: What the tile draws.
    public init(id: ID, @ViewBuilder label: () -> Label) {
        self.init(id: id, hoverShape: nil, logSubsystem: AskBrand.subsystem(nil), label: label)
    }

    /// Creates the link with a button style of your own, for a tile that
    /// answers a press in its own way.
    ///
    /// Set here, since a `buttonStyle` round the link doesn't reach the button
    /// inside it.
    ///
    /// - Parameters:
    ///   - id: The item's id, of the type the domain's rows are identified by.
    ///   - style: How the button draws the label and its press.
    ///   - label: What the tile draws.
    public init(id: ID, style: some ButtonStyle, @ViewBuilder label: () -> Label) {
        self.init(id: id, hoverShape: nil, logSubsystem: AskBrand.subsystem(nil), style: style, label: label)
    }

    /// AskKit's own tiles: lit in their own shape, and logging under the
    /// store's subsystem.
    init(
        id: ID, hoverShape: AnyShape?, logSubsystem: String, style: (any ButtonStyle)? = nil,
        @ViewBuilder label: () -> Label
    ) {
        self.id = id
        self.hoverShape = hoverShape
        self.logSubsystem = logSubsystem
        self.style = style
        self.label = label()
    }

    public var body: some View {
        if let opener = AskOpenerMismatch.opener(opener, for: ID.self, subsystem: logSubsystem) {
            let button = Button { opener.open(id, from: tile) } label: {
                // On the label and inside the button, as Apple marks one
                // ("Wishlist: Planning travel in a SwiftUI app").
                label
                    .modifier(AskZoomSource(tile: opener.zooms ? tile : nil))
                    .contentShape(.rect)
            }
            if let style {
                button.buttonStyle(AskHostButtonStyle(style: style))
            } else if let hoverShape {
                button.buttonStyle(.plain).askHoverEffect(in: hoverShape)
            } else {
                button.buttonStyle(.plain)
            }
        } else {
            label
        }
    }
}

/// A host's button style as one the link's body can name: the style's own type
/// only a generic call can.
///
/// **Only what the style makes of the button is erased**, inside the button.
/// Erased round the button, it made the whole link an `AnyView`, and a link is
/// a row of a bank's `ForEach`, where SwiftUI reads a row's structure from its
/// type.
///
/// **A primitive style, which builds the button again for the host's style to
/// draw** (`Button.init(_:)`, for this). A `ButtonStyle` that called the
/// host's `makeBody` would leave the host's style out of the view tree, and
/// an `@Environment` property of its own would read only defaults.
private struct AskHostButtonStyle: PrimitiveButtonStyle {
    let style: any ButtonStyle

    func makeBody(configuration: Configuration) -> some View {
        Self.styled(Button(configuration), style)
    }

    private static func styled(_ button: some View, _ style: some ButtonStyle) -> AnyView {
        AnyView(button.buttonStyle(style))
    }
}

/// Marks a tile as what its page grows out of, or leaves it as it is where
/// nothing grows: on the Mac, which has no zoom, and under a host's own
/// opener.
struct AskZoomSource: ViewModifier {
    /// The zoom's id in the tile's namespace, which holds nothing else.
    static let id = "tile"

    let tile: Namespace.ID?

    func body(content: Content) -> some View {
        #if os(macOS)
        content
        #else
        if let tile {
            content.matchedTransitionSource(id: Self.id, in: tile)
        } else {
            content
        }
        #endif
    }
}

#endif
