#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI

/// The snippet an App Intent shows with an answer: the answer's plain words,
/// then the first few rows it chose to show, each as `row` draws it.
///
///     return .result(
///         value: answer.plainText,
///         dialog: IntentDialog(full: "\(answer.plainText)", supporting: ""),
///         view: AskAnswerSnippet(answer) { book in
///             AskSnippetRow(book.title, detail: Text(book.author), opens: book.link) {
///                 Image(book.cover).resizable().scaledToFill()
///             }
///         }
///     )
///
/// **The words are the snippet's to show.** The Human Interface Guidelines'
/// Snippets page: "Don't rely on showing the dialogue text to convey a
/// snippet's purpose", and "prefer to omit it from a snippet's visual
/// representation". Of a dialog's two texts Siri reads the `full` one where
/// there is no screen, and shows the `supporting` one with the view (WWDC26,
/// session 343), so an empty one leaves the words to this. A dialog of one text
/// is drawn above the view, with the answer there twice.
///
/// **The rows are `AskAnswer.snippetRows`**: the answer's tiles or, where it
/// has none, the rows its words name. A count or a total shows only its words,
/// whatever they name. An intent that returns the items to a shortcut takes
/// them from there too, so both are the same ones.
///
/// **It all shows at once, at every text size.** The words come first, whole:
/// as they or the type grow, rows make way, then an accessibility size steps
/// down, and only then is the last of the words cut.
///
/// The system draws it once, outside the app, so a row's picture has to be
/// there already: one still to be loaded stays empty.
nonisolated public struct AskAnswerSnippet<Row: AskRow, RowContent: View>: View {
    private let words: String
    private let rows: [Row]
    private let content: (Row) -> RowContent
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale

    /// A glance, not the list: the app is the list.
    static var rowLimit: Int { 3 }
    /// What shows at once. The guidelines' Snippets page gives a snippet's view
    /// 400 points at most; Shortcuts on an iPhone 18 Pro shows 340 of them and
    /// scrolls to the rest.
    static var heightLimit: CGFloat { 340 }

    public init(_ answer: AskAnswer<Row>, @ViewBuilder row: @escaping (Row) -> RowContent) {
        words = answer.plainText
        rows = Array(answer.snippetRows.prefix(Self.rowLimit))
        content = row
    }

    @MainActor public var body: some View {
        AskHeightLimit(height: Self.heightLimit) {
            ViewThatFits(in: .vertical) {
                ForEach((0...rows.count).reversed(), id: \.self) { card(showing: $0) }
                ForEach(smallerSizes, id: \.self) { card(showing: 0).dynamicTypeSize($0) }
            }
        }
    }

    @MainActor private func card(showing count: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // In the direction of the language they're written in, as the Ask
            // screen draws them (`AskWritingDirection`).
            Text(AskWritingDirection.directed(words, in: locale)).frame(maxWidth: .infinity, alignment: .leading)
            if count > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows.prefix(count)) { content($0) }
                }
            }
        }
        .padding()
    }

    /// The accessibility sizes under the reader's, the largest first. The
    /// guidelines' Typography page asks for as much text at the largest of them
    /// "as you do at the largest standard font size", and five lines are all
    /// that fits at it.
    private var smallerSizes: [DynamicTypeSize] {
        DynamicTypeSize.allCases.filter { $0 >= .accessibility1 && $0 < typeSize }.reversed()
    }
}

/// Offers its one view no more than `height`, and is as tall as that view comes
/// out. `frame(maxHeight:)` would take all the height the system offers or,
/// with `fixedSize`, what the view needs when nothing limits it, so a snippet
/// that left a row out would keep the row's space.
nonisolated private struct AskHeightLimit: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}

/// One row of an `AskAnswerSnippet`: a picture, a title and a detail, which
/// open a place in the app.
nonisolated public struct AskSnippetRow<Picture: View>: View {
    private let title: String
    private let detail: Text?
    private let destination: URL?
    private let picture: Picture

    /// - Parameters:
    ///   - detail: A line under the title, such as an author, or a status in
    ///     a color of its own.
    ///   - destination: What a tap opens, such as the app's own link to the
    ///     row. With none, the row opens nothing.
    ///   - picture: Drawn in a 44-point square, and hidden from VoiceOver,
    ///     which reads the title and the detail.
    public init(
        _ title: String,
        detail: Text? = nil,
        opens destination: URL? = nil,
        @ViewBuilder picture: () -> Picture
    ) {
        self.title = title
        self.detail = detail
        self.destination = destination
        self.picture = picture()
    }

    @MainActor public var body: some View {
        if let destination {
            Link(destination: destination) { row }
        } else {
            row
        }
    }

    @MainActor private var row: some View {
        HStack(spacing: 10) {
            picture
                .frame(width: 44, height: 44)
                .clipShape(.rect(cornerRadius: 8))
                .accessibilityHidden(true)
            // `Color`s, since a hierarchical style is a level of the style
            // around it (SwiftUI's `foregroundStyle(_:)`), and a link can set
            // that to its tint.
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                detail
                    .font(.caption)
                    .foregroundStyle(AskSnippetDetail())
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A row's detail: `Color.secondary`, but on a light card the stronger gray of
/// AskUI's quieter text (`AskQuietGray`), since `Color.secondary` is 3.44:1 on
/// white, under text's 4.5:1. Increase Contrast takes it to `Color.primary`, as
/// AskUI's. visionOS keeps the system's, which is vibrant on its glass.
nonisolated private struct AskSnippetDetail: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        #if os(visionOS)
        .secondary
        #else
        if environment.colorSchemeContrast == .increased {
            .primary
        } else if environment.colorScheme == .light {
            Color(red: AskQuietGray.red, green: AskQuietGray.green, blue: AskQuietGray.blue, opacity: AskQuietGray.opacity)
        } else {
            .secondary
        }
        #endif
    }
}

#endif
