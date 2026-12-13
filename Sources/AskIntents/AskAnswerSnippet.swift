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
/// representation". The system draws a dialog of one text above the view, so
/// the answer would be there twice; of a dialog of two it draws the
/// `supporting` one, and nothing where that is empty.
///
/// **The rows are the answer's tiles and nothing else.** An answer with none,
/// such as a count, shows only its words, though they may name rows
/// (`AskAnswer.mentioned`).
///
/// **It fits at every text size.** As the type grows, rows go first, then the
/// last of the words.
///
/// The system draws it once, outside the app, so a row's picture has to be
/// there already: one still to be loaded stays empty.
nonisolated public struct AskAnswerSnippet<Row: AskRow, RowContent: View>: View {
    private let words: String
    private let rows: [Row]
    private let content: (Row) -> RowContent

    /// A glance, not the list: the app is the list.
    static var rowLimit: Int { 3 }
    /// Enough for an answer and its reason, and it leaves the rows their place.
    static var wordLineLimit: Int { 6 }
    /// What shows at once. The guidelines' Snippets page gives a snippet's view
    /// 400 points at most; Shortcuts on an iPhone 18 Pro shows 340 of them and
    /// scrolls to the rest.
    static var heightLimit: CGFloat { 340 }

    public init(_ answer: AskAnswer<Row>, @ViewBuilder row: @escaping (Row) -> RowContent) {
        words = answer.plainText
        rows = Array(answer.tiles.prefix(Self.rowLimit))
        content = row
    }

    @MainActor public var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach((0...rows.count).reversed(), id: \.self) { count in
                VStack(alignment: .leading, spacing: 12) {
                    Text(words)
                        .lineLimit(Self.wordLineLimit)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if count > 0 {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(rows.prefix(count)) { content($0) }
                        }
                    }
                }
                .padding()
            }
        }
        // As tall as what it draws, however much the system offers.
        .frame(maxHeight: Self.heightLimit)
        .fixedSize(horizontal: false, vertical: true)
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
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

#endif
