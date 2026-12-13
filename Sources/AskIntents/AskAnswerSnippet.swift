#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI

/// The snippet under an Ask intent's answer: its plain words, then the first
/// few rows it chose to show, each as `row` draws it.
///
///     return .result(
///         value: answer.plainText,
///         dialog: "\(answer.plainText)",
///         view: AskAnswerSnippet(answer) { book in
///             AskSnippetRow(book.title, detail: Text(book.author), opens: book.link) {
///                 Image(book.cover).resizable().scaledToFill()
///             }
///         }
///     )
nonisolated public struct AskAnswerSnippet<Row: AskRow, RowContent: View>: View {
    private let words: String
    private let rows: [Row]
    private let content: (Row) -> RowContent

    /// A glance, not the list: the app is the list.
    static var rowLimit: Int { 3 }
    static var wordLineLimit: Int { 6 }

    public init(_ answer: AskAnswer<Row>, @ViewBuilder row: @escaping (Row) -> RowContent) {
        words = answer.plainText
        rows = Array(answer.tiles.prefix(Self.rowLimit))
        content = row
    }

    @MainActor public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(words)
                .lineLimit(Self.wordLineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(rows) { content($0) }
        }
        .padding()
    }
}

/// One row of an `AskAnswerSnippet`: a picture, a title and a detail, which
/// open a place in the app.
nonisolated public struct AskSnippetRow<Picture: View>: View {
    private let title: String
    private let detail: Text?
    private let destination: URL?
    private let picture: Picture

    public init(
        _ title: String, detail: Text? = nil, opens destination: URL? = nil, @ViewBuilder picture: () -> Picture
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
