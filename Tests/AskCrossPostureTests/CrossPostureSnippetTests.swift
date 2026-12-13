#if os(iOS) || os(macOS) || os(visionOS)

import AppIntents
import AskCore
import AskIntents
import Foundation
import SwiftUI
import Synchronization
import Testing

/// The snippet under an Ask intent's answer, as a host that doesn't share the
/// package's posture builds one, in a `perform()` that is on no actor.
@Suite(.timeLimit(.minutes(1))) struct CrossPostureSnippetTests {

    @Test func itDrawsTheRowsTheAnswerChoseInOrder() async {
        let answer = AskAnswer(text: "Two of them.", matches: books(6), tiles: [book(4), book(2)])
        #expect(await drawn(answer).rows == ["book 4", "book 2"])
    }

    /// A count's answer has no tiles, and the rows its words name aren't its
    /// answer: three covers under "you own 40" read as the three you own.
    @Test func aCountDrawsNoRowsWhateverItsWordsName() async {
        let answer = AskAnswer(
            text: "You own 40 books, book 1 and book 2 among them.", matches: books(6), tiles: [],
            questionKind: AskQuestionKind.count
        )
        #expect(!answer.mentioned.isEmpty)
        #expect(await drawn(answer).rows.isEmpty)
    }

    /// The system cuts a snippet off at 400 points ("Snippets", Human Interface
    /// Guidelines), so whatever the answer holds, all of it has to fit: long
    /// words over more rows than it draws, at every width a snippet gets and
    /// every text size.
    @Test(arguments: [320.0, 402, 500, 680], DynamicTypeSize.allCases)
    func itFitsWhateverTheAnswerHolds(width: Double, size: DynamicTypeSize) async throws {
        let long = Array(repeating: "**Kind of Blue** is the one you play most, above all late at night.", count: 12)
        let answer = AskAnswer(text: long.joined(separator: "\n\n"), matches: books(9), tiles: books(9))
        let height = try #require(await drawn(answer, width: width, size: size).height)
        #expect(height <= 400)
        #expect(height > 100)
    }

    /// An intent whose result is the snippet compiles with a `perform()` on no
    /// actor, and returns it.
    @Test func anIntentReturnsIt() async throws {
        _ = try await ShowBooksIntent().perform()
    }

    /// What a snippet of `answer` draws: its rows, each once, and its height.
    @MainActor private func drawn(
        _ answer: AskAnswer<ShelfBook>, width: Double = 402, size: DynamicTypeSize = .large
    ) -> (rows: [String], height: Int?) {
        let rows = Mutex<[String]>([])
        let snippet = AskAnswerSnippet(answer) { book in
            _ = rows.withLock { if !$0.contains(book.id) { $0.append(book.id) } }
            AskSnippetRow(book.id, detail: Text("A detail long enough to be cut off before it wraps onto a second line.")) {
                Color.blue
            }
        }
        let renderer = ImageRenderer(content: snippet.frame(width: width).environment(\.dynamicTypeSize, size))
        renderer.scale = 1
        // Rendered first: that is what draws the rows.
        let height = renderer.cgImage?.height
        return (rows.withLock { $0 }, height)
    }
}

private struct ShelfBook: AskRow {
    let id: String
    var displayTitle: String { id }
}

private func book(_ number: Int) -> ShelfBook { ShelfBook(id: "book \(number)") }
private func books(_ count: Int) -> [ShelfBook] { (1...count).map(book) }

private struct ShowBooksIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Books"

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: AskAnswerSnippet(AskAnswer(text: "Two.", matches: books(2), tiles: books(2))) { book in
            AskSnippetRow(book.id, opens: URL(string: "https://example.com/")) { Image(systemName: "book.closed") }
        })
    }
}

#endif
