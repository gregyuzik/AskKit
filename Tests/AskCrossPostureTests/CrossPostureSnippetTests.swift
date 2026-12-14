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

    /// An answer that chose no tiles, such as one cut short or a yes or no of
    /// the app's own, shows the rows its words name.
    @Test(arguments: [nil, .yesNo, .lookup] as [AskQuestionKind?])
    func withNoTilesItDrawsTheRowsTheWordsName(kind: AskQuestionKind?) async {
        let answer = AskAnswer(
            text: "Yes: book 4, and book 2 with it.", matches: books(6), tiles: [], questionKind: kind
        )
        #expect(answer.snippetRows == [book(4), book(2)])
        #expect(await drawn(answer).rows == ["book 4", "book 2"])
    }

    /// A count's answer has no tiles, and the rows its words name aren't its
    /// answer: three covers under "you own 40" read as the three you own.
    @Test(arguments: [AskQuestionKind.count, .totalValue])
    func aNumberDrawsNoRowsWhateverItsWordsName(kind: AskQuestionKind) async {
        let answer = AskAnswer(
            text: "You own 40 books, book 1 and book 2 among them.", matches: books(6), tiles: [], questionKind: kind
        )
        #expect(!answer.mentioned.isEmpty)
        #expect(answer.snippetRows.isEmpty)
        #expect(await drawn(answer).rows.isEmpty)
    }

    /// Unless the app answered the count itself, and chose some.
    @Test func aCountDrawsTheRowsTheAppChose() async {
        let answer = AskAnswer(
            text: "Two are lent out.", matches: books(6), tiles: [book(3), book(5)], questionKind: AskQuestionKind.count
        )
        #expect(await drawn(answer).rows == ["book 3", "book 5"])
    }

    /// A snippet past what the system shows at once has an end nobody sees
    /// until they scroll, so whatever the answer holds, all of it has to fit:
    /// long words over more rows than it draws, at every width a snippet gets
    /// and every text size (which the Mac's type doesn't follow).
    @Test(arguments: [320, 402, 500, 680] as [CGFloat], DynamicTypeSize.allCases)
    func itFitsWhateverTheAnswerHolds(width: CGFloat, size: DynamicTypeSize) async throws {
        let picture = try #require(await drawn(Self.answer(sentences: 12), width: width, size: size).picture)
        #expect(picture.height <= 340)
        #expect(picture.height > 100)
    }

    /// The words are the answer, so it's the rows that make way as the type
    /// grows or the words do, the last one first, and a card with a row on it
    /// has every word on it too.
    @Test(arguments: [
        (type: 17.0, sentences: 2, rows: 3), (26, 2, 2), (30, 2, 1), (40, 2, 0), (17, 3, 2), (17, 4, 1), (17, 5, 0)
    ])
    func rowsMakeWayForTheWords(type: Double, sentences: Int, rows: Int) async throws {
        let answer = Self.answer(sentences: sentences)
        let picture = try #require(await drawn(answer, font: .system(size: type)).picture)
        #expect(Self.rowsIn(picture) == rows)
        if rows > 0 {
            let words = try #require(await Self.heightOfWords(of: answer, font: .system(size: type)))
            // Padding, the words, 12 points, then rows of 44 points, 8 apart.
            #expect(abs(picture.height - (32 + words + 12 + rows * 52 - 8)) <= 2)
        }
    }

    #if os(iOS)
    /// The words are nowhere else, so the largest size steps down until they
    /// all fit, and no further. (The Mac's type has one size.)
    @Test(arguments: [(sentences: 1, size: DynamicTypeSize.accessibility5), (2, .accessibility2)])
    func theTypeStepsDownBeforeAWordIsCut(sentences: Int, size: DynamicTypeSize) async throws {
        let answer = Self.answer(sentences: sentences)
        let picture = try #require(await drawn(answer, size: .accessibility5).picture)
        let words = try #require(await Self.heightOfWords(of: answer, size: size))
        #expect(abs(picture.height - (32 + words)) <= 2)
    }
    #endif

    /// A short answer is a short card, though the system offers it a screen.
    @Test func aShortAnswerTakesNoMoreThanItNeeds() async throws {
        let picture = try #require(await drawn(AskAnswer(text: "Two.", matches: [], tiles: []), offered: 900).picture)
        #expect(picture.height < 80)
    }

    /// A row's title and detail are in the system's own colors for text
    /// whatever style is around them, as a link's blue is: a hierarchical
    /// style would take it (SwiftUI's `foregroundStyle(_:)`). A detail in a
    /// color of its own keeps that.
    ///
    /// In a style set here, and in the link itself where a test can draw one:
    /// off the Mac, whose renderer puts a placeholder where a link goes.
    @Test(arguments: ColorScheme.allCases) func aRowsTextTakesNoColorFromWhatIsAroundIt(scheme: ColorScheme) async throws {
        let detail = Text("The Long Goodbye")
        let plain = try #require(await Self.ink(of: AskSnippetRow("book 1", detail: detail) { Color.clear }, in: scheme))
        #expect(plain.title != plain.detail)
        #expect(plain.tinted == 0)
        let around = await Self.ink(of: AskSnippetRow("book 1", detail: detail) { Color.clear }, inside: .blue, in: scheme)
        #expect(around == plain)
        let status = detail.foregroundStyle(.red)
        #expect(try #require(await Self.ink(of: AskSnippetRow("book 1", detail: status) { Color.clear }, in: scheme)).tinted > 0)
        #if !os(macOS)
        let place = URL(string: "https://example.com/")
        let link = await Self.ink(of: AskSnippetRow("book 1", detail: detail, opens: place) { Color.clear }, in: scheme)
        #expect(link == plain)
        #endif
    }

    /// What a row's text is drawn in: the ink farthest from the background in
    /// its title and in its detail, and how many pixels are a color and no
    /// gray. Not the picture itself, whose letters can stand a fraction of a
    /// point apart in a link.
    private struct Ink: Equatable {
        var title = 0, detail = 0, tinted = 0
    }

    @MainActor private static func ink(
        of row: AskSnippetRow<Color>, inside style: Color? = nil, in scheme: ColorScheme
    ) -> Ink? {
        let drawn = row
            .foregroundStyle(style.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.foreground))
            .frame(width: 320)
            .background(scheme == .dark ? Color.black : Color.white)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: drawn)
        renderer.scale = 2
        guard let picture = renderer.cgImage, let context = CGContext(
            data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var ink = Ink()
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let color = (0..<3).map { Int(pixels[(y * picture.width + x) * 4 + $0]) }
                let strength = scheme == .dark ? color[0] : 255 - color[0]
                if y < picture.height / 2 { ink.title = max(ink.title, strength) } else { ink.detail = max(ink.detail, strength) }
                if color.max()! - color.min()! > 40 { ink.tinted += 1 }
            }
        }
        return ink
    }

    /// An intent whose result is the snippet compiles with a `perform()` on no
    /// actor, and returns it.
    @Test func anIntentReturnsIt() async throws {
        _ = try await ShowBooksIntent().perform()
    }

    /// So many sentences, a paragraph each, over more rows than a snippet
    /// draws.
    private static func answer(sentences: Int) -> AskAnswer<ShelfBook> {
        AskAnswer(
            text: Array(repeating: "**Kind of Blue** is the one you play most, above all late at night.", count: sentences)
                .joined(separator: "\n\n"),
            matches: books(9), tiles: books(9)
        )
    }

    /// How tall an answer's words stand on their own, at the width a snippet
    /// 402 points wide gives them.
    @MainActor private static func heightOfWords(
        of answer: AskAnswer<ShelfBook>, size: DynamicTypeSize = .large, font: Font? = nil
    ) -> Int? {
        let renderer = ImageRenderer(
            content: Text(answer.plainText).frame(width: 370).environment(\.dynamicTypeSize, size).environment(\.font, font)
        )
        renderer.scale = 1
        return renderer.cgImage?.height
    }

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
