#if os(iOS) || os(macOS) || os(visionOS)

import AppIntents
import AskCore
import AskIntents
import CoreGraphics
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

    /// A snippet past what the system shows at once has an end nobody sees
    /// until they scroll, so whatever the answer holds, all of it has to fit:
    /// long words over more rows than it draws, at every width a snippet gets
    /// and every text size (which the Mac's type doesn't follow).
    @Test(arguments: [320, 402, 500, 680] as [CGFloat], DynamicTypeSize.allCases)
    func itFitsWhateverTheAnswerHolds(width: CGFloat, size: DynamicTypeSize) async throws {
        let picture = try #require(await drawn(Self.long, width: width, size: size).picture)
        #expect(picture.height <= 340)
        #expect(picture.height > 100)
    }

    /// The words are the answer, so it's the rows that make way as the type
    /// grows, the last one first.
    @Test(arguments: [(type: 17.0, rows: 3), (26, 2), (34, 1), (60, 0)])
    func rowsMakeWayForTheWords(type: Double, rows: Int) async throws {
        let picture = try #require(await drawn(Self.long, font: .system(size: type)).picture)
        #expect(Self.rowsIn(picture) == rows)
        #expect(picture.height <= 340)
    }

    /// A short answer is a short card, though the system offers it a screen.
    @Test func aShortAnswerTakesNoMoreThanItNeeds() async throws {
        let picture = try #require(await drawn(AskAnswer(text: "Two.", matches: [], tiles: []), offered: 900).picture)
        #expect(picture.height < 80)
    }

    /// An intent whose result is the snippet compiles with a `perform()` on no
    /// actor, and returns it.
    @Test func anIntentReturnsIt() async throws {
        _ = try await ShowBooksIntent().perform()
    }

    /// Long words over more rows than a snippet draws.
    private static let long = AskAnswer(
        text: Array(repeating: "**Kind of Blue** is the one you play most, above all late at night.", count: 12)
            .joined(separator: "\n\n"),
        matches: books(9), tiles: books(9)
    )

    /// What a snippet of `answer` draws: the rows it asks for, each once, and
    /// its picture, a point to a pixel. `offered` is the height it may take,
    /// nil being as much as it likes.
    @MainActor private func drawn(
        _ answer: AskAnswer<ShelfBook>,
        width: CGFloat = 402, offered: CGFloat? = nil, size: DynamicTypeSize = .large, font: Font? = nil
    ) -> (rows: [String], picture: CGImage?) {
        let rows = Mutex<[String]>([])
        func noted(_ book: ShelfBook) -> String {
            rows.withLock { if !$0.contains(book.id) { $0.append(book.id) } }
            return book.id
        }
        let snippet = AskAnswerSnippet(answer) { book in
            AskSnippetRow(noted(book), detail: Text("A detail long enough to be cut off before it wraps onto a second line.")) {
                Color.blue
            }
        }
        let renderer = ImageRenderer(content: snippet.environment(\.dynamicTypeSize, size).environment(\.font, font))
        renderer.proposedSize = ProposedViewSize(width: width, height: offered)
        renderer.scale = 1
        // Rendered first: that is what draws the rows.
        let picture = renderer.cgImage
        return (rows.withLock { $0 }, picture)
    }

    /// The rows in a picture: the blue squares down the middle of where their
    /// pictures go.
    private static func rowsIn(_ picture: CGImage) -> Int {
        guard let context = CGContext(
            data: nil, width: 1, height: picture.height, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return -1 }
        // The column 22 points into a 44-point picture behind 16 of padding.
        context.draw(picture, in: CGRect(x: -38, y: 0, width: picture.width, height: picture.height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return -1 }
        let blue = (0..<picture.height).map { pixels[$0 * 4 + 2] > 150 && pixels[$0 * 4] < 100 && pixels[$0 * 4 + 3] > 200 }
        return zip([false] + blue, blue).count { !$0 && $1 }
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
