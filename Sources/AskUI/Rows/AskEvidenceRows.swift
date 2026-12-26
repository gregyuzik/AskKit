#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI

/// The list behind an answer's evidence line: every row the turn read, in the
/// order it read them.
///
/// ```swift
/// AskScreen(store: store)
///     .evidenceDisclosure { turn in
///         AskEvidenceRows(turn.answer?.matches ?? []) { book in
///             AskEvidenceRow(book, detail: book.author)
///         }
///     }
/// ```
///
/// **Everything read, not only what is shown.** The tiles are the rows the
/// model chose to stand for its answer. A count reads a dozen rows and shows
/// none, and this is where the reader checks which dozen. Draw the answer's
/// own rows (`AskAnswer.matches`), never a fresh fetch, so the list stays what
/// the turn read after the library moves on.
public struct AskEvidenceRows<Row: AskRow, Content: View>: View {
    private let rows: [Row]
    private let content: (Row) -> Content

    /// Creates the list.
    ///
    /// - Parameters:
    ///   - rows: The rows the turn read, in the order it read them.
    ///   - content: What draws one of them: an `AskEvidenceRow`.
    public init(_ rows: [Row], @ViewBuilder content: @escaping (Row) -> Content) {
        self.rows = rows
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { content($0) }
        }
        // One element that holds the rows, as the tiles' bank is
        // (`AskTileGrid`), so the identifier is its own and not every row's.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AskAccessibility.evidenceRows)
    }
}

/// One row of the list behind an evidence line: its title, and one short
/// detail that tells it from another of the same name.
///
/// **A button where the item can be opened, and plain text where it can't.**
/// It opens through `askItemOpener`, and the page is pushed plainly, since a
/// line of text has no picture to grow out of. A row whose item has been
/// deleted since is still listed, because it was still read: pass `opens` as
/// false for it, since a button that does nothing is worse than no button.
///
/// **The words are drawn as they are.** A title is the reader's own words, so
/// it is never read as Markdown or looked up in a catalog, and neither is the
/// detail, which the host has already put in the reader's language.
///
/// VoiceOver reads the row as one element, "Navy Blazer, Outerwear". Give it
/// an `.appEntityIdentifier` and Siri knows which item the reader means by
/// "this" while the row is on screen.
public struct AskEvidenceRow<Row: AskRow>: View {
    private let row: Row
    private let detail: String?
    private let opens: Bool

    @Environment(\.askItemOpener) private var opener
    @Environment(\.accessibilityShowBorders) private var showsBorders
    /// The room over and under the words, which sets a row apart from the next
    /// where they are taller than a touch target. It grows with them.
    @ScaledMetric(relativeTo: .footnote) private var margin: CGFloat = 4

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - row: The row the turn read, drawn by its `displayTitle`.
    ///   - detail: One short detail in the reader's language, such as a year
    ///     or a category. Left out where the title already says it, and where
    ///     there is none.
    ///   - opens: Whether the item is still there to open.
    public init(_ row: Row, detail: String? = nil, opens: Bool = true) {
        self.row = row
        self.detail = AskEvidenceRowDetail.shown(detail, beside: row.displayTitle)
        self.opens = opens
    }

    public var body: some View {
        if opens, let opener, opener.opens(Row.ID.self) {
            Button { opener.open(row.id) } label: {
                words.underline(AskBareButtonShape.underlines(showsBorders: showsBorders))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .askHoverEffect(in: .rect(cornerRadius: 8))
            .accessibilityHint(Text(
                "Opens this item",
                bundle: #bundle,
                comment: "VoiceOver hint on a row of the list under an Ask answer's evidence line. The row names one of the reader's own items the answer read, such as a book or a jacket, and activating it opens that item's page."
            ))
        } else {
            words
        }
    }

    /// The title and the detail on one line where it holds both, and one under
    /// the other where it doesn't, each on as many lines as it takes.
    ///
    /// **Nothing here is cut.** This is the list a reader checks an answer
    /// against, and a row whose item can't be opened has nowhere else to show
    /// the rest of a long title. Cut at one line, titles went as the text grew.
    private var words: some View {
        ViewThatFits(in: .horizontal) {
            if let detail {
                let separator = AskLineParts.separator
                HStack(alignment: .firstTextBaseline, spacing: separator.spacing) {
                    Text(verbatim: row.displayTitle)
                    // Punctuation, not words: read out, the row would be "Navy
                    // Blazer, middle dot, Outerwear".
                    Text(verbatim: separator.mark)
                        .accessibilityHidden(true)
                    Text(verbatim: detail)
                }
                .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.displayTitle)
                if let detail { Text(verbatim: detail) }
            }
        }
        .multilineTextAlignment(.leading)
        .font(.footnote)
        .askDeemphasizedText()
        .padding(.vertical, margin)
        .frame(maxWidth: .infinity, minHeight: AskEvidenceRowDetail.minimumHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What an evidence row says beside its title and how tall it is, apart from
/// the view so the rules can be tested (`AskEvidenceRowsTests`).
nonisolated enum AskEvidenceRowDetail {
    /// `detail`, or nil where it adds nothing: no words, or words `title`
    /// already has, whatever their case and accents. An item saved without a
    /// name is often called by its category, and "Black Outerwear · Outerwear"
    /// tells it from nothing.
    static func shown(_ detail: String?, beside title: String) -> String? {
        guard let detail = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty,
              !has(detail, in: title) else { return nil }
        return detail
    }

    /// Whether `title` has `words` as words of its own and not inside
    /// another's: "Martin Eden" doesn't say it is Art.
    private static func has(_ words: String, in title: String) -> Bool {
        var unread = title.startIndex..<title.endIndex
        while let found = title.range(
            of: words, options: [.caseInsensitive, .diacriticInsensitive], range: unread, locale: .current
        ) {
            if !areOneWord(title[..<found.lowerBound].last, title[found].first),
               !areOneWord(title[found].last, title[found.upperBound...].first) { return true }
            unread = title.index(after: found.lowerBound)..<title.endIndex
        }
        return false
    }

    /// Whether two characters side by side are the middle of a word. Never in
    /// a script that puts no space between words, where nothing says so.
    private static func areOneWord(_ left: Character?, _ right: Character?) -> Bool {
        guard let left, let right else { return false }
        return [left, right].allSatisfy {
            ($0.isLetter || $0.isNumber) && !AskMatching.writesWordsWithoutSpaces($0)
        }
    }

    /// A touch target tall (`AskGrowth.touchTarget`), and on the Mac, which
    /// has no touch, what a pointer needs.
    #if os(macOS)
    static let minimumHeight: CGFloat = 24
    #else
    static let minimumHeight: CGFloat = AskGrowth.touchTarget
    #endif
}

#endif
