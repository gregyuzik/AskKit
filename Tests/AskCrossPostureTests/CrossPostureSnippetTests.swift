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

    /// **The words read in the direction of the language they're written in**,
    /// as they do on the Ask screen: in an Arabic or Hebrew app, right to left
    /// when they open on a Latin name, and left to right when they are wholly
    /// English. Each is the picture of the same words with the direction set
    /// by hand, and not of the ones left to SwiftUI, which goes by the name.
    @Test(arguments: [
        (words: "GitHub — انقطاع كبير منذ ساعتين. المتأثرة: Actions, Pages.", language: "ar", readsRightToLeft: true),
        ("GitHub – תקלה חמורה, נמשך כבר שעתיים. מושפעים: Actions, Pages.", "he", true),
        ("GitHub: a major outage for two hours. Affected: Actions, Pages.", "ar", false)
    ])
    @MainActor func itsWordsReadInTheirLanguagesDirection(
        words: String, language: String, readsRightToLeft: Bool
    ) throws {
        func pixels(_ view: some View) throws -> Data {
            let renderer = ImageRenderer(
                content: view
                    .frame(width: 402)
                    .environment(\.locale, Locale(identifier: language))
                    .environment(\.layoutDirection, .rightToLeft)
            )
            renderer.scale = 1
            return try #require(renderer.cgImage?.dataProvider?.data as Data?)
        }
        var directed = AttributedString(words)
        directed.writingDirection = .rightToLeft
        let snippet = try pixels(AskAnswerSnippet(AskAnswer<ShelfBook>(text: words, matches: [], tiles: [])) { Text($0.id) })
        func card(_ text: Text) throws -> Data {
            try pixels(text.frame(maxWidth: .infinity, alignment: .leading).padding())
        }
        #expect(try snippet == card(Text(readsRightToLeft ? directed : AttributedString(words))))
        #expect(try snippet != card(Text(readsRightToLeft ? AttributedString(words) : directed)))
    }

    #if !os(visionOS)
    /// A row's detail reads at 4.5:1 on a light card, where the system's
    /// secondary is 3.44:1 on iOS and 3.95:1 on the Mac, and on a dark one. It
    /// stays a step below the title. (On visionOS a card is glass.)
    @Test(arguments: [ColorScheme.light, .dark])
    func aRowsDetailReadsOnItsCard(scheme: ColorScheme) async throws {
        let picture = try #require(await Self.drawnRow(scheme))
        let title = Self.contrast(in: picture, rows: 0..<0.5), detail = Self.contrast(in: picture, rows: 0.55..<1)
        #expect(detail >= 4.5)
        #expect(title > detail)
    }

    @MainActor private static func drawnRow(_ scheme: ColorScheme) -> CGImage? {
        let renderer = ImageRenderer(
            content: AskSnippetRow("Kind of Blue", detail: Text("Miles Davis, 1959")) { Color.clear }
                .frame(width: 300)
                .background(scheme == .light ? Color.white : .black)
                .environment(\.colorScheme, scheme)
        )
        renderer.scale = 3
        return renderer.cgImage
    }

    /// WCAG 2's ratio of the strongest ink to the corner's ground, within
    /// `rows`, a share of the picture's height from the top.
    private static func contrast(in picture: CGImage, rows: Range<Double>) -> Double {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        func luminance(_ pixel: Int) -> Double {
            let linear = (0..<3).map { channel in
                let value = Double(pixels[pixel * 4 + channel]) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let ground = luminance(0)
        let lines = Int(Double(picture.height) * rows.lowerBound)..<Int(Double(picture.height) * rows.upperBound)
        return (lines.lowerBound * picture.width..<lines.upperBound * picture.width).map { pixel in
            let ink = luminance(pixel)
            return (max(ink, ground) + 0.05) / (min(ink, ground) + 0.05)
        }.max() ?? 0
    }
    #endif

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
