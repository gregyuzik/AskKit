#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import SwiftUI
import Testing

@testable import AskUI

/// The links in an answer's prose (`AskProseLinks`): where the prose names a
/// row the turn read, found in the text as it is drawn, after the Markdown's
/// marks and the taken-over bold's are gone, and kept once linked.
@Suite(.hangBackstop) struct AskProseLinksTests {

    /// Each link as the words it covers in the drawn prose and the title of
    /// the row it opens.
    private func linked(
        _ markdown: String, _ rows: [UIRow], tiles: [UIRow] = [], writing: Bool = false
    ) -> [[String]] {
        let parsed = AskArrivals.parse(markdown)
        return words(AskProseLinks.links(in: parsed, rows: rows, tiles: tiles, isWriting: writing), in: parsed)
    }

    private func words(_ links: [AskProseLink<UIRow>], in parsed: AttributedString) -> [[String]] {
        let characters = Array(parsed.characters)
        return links.map { [String(characters[$0.characters]), $0.row.displayTitle] }
    }

    /// Whether every character a link covers is bold.
    private func isBold(_ link: AskProseLink<UIRow>, in parsed: AttributedString) -> Bool {
        let lower = parsed.characters.index(parsed.startIndex, offsetBy: link.characters.lowerBound)
        let upper = parsed.characters.index(lower, offsetBy: link.characters.count)
        return parsed[lower..<upper].runs.allSatisfy { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
    }

    // MARK: - Where the prose names a row

    @Test func aNameInChineseOrJapaneseBoldIsLinkedInsideItsBrackets() {
        // CommonMark refuses both pairs, so the parse takes them over and
        // drops their marks: every offset after the first pair is two
        // characters short of the source's.
        let chinese = "推荐**《三体》**和**《球状闪电》**。"
        let parsed = AskArrivals.parse(chinese)
        let links = AskProseLinks.links(
            in: parsed, rows: [UIRow("三体"), UIRow("球状闪电")], tiles: [], isWriting: false
        )
        #expect(words(links, in: parsed) == [["三体", "三体"], ["球状闪电", "球状闪电"]])
        #expect(links.allSatisfy { isBold($0, in: parsed) })

        #expect(linked("おすすめは**「雪国」**です。", [UIRow("雪国")]) == [["雪国", "雪国"]])
    }

    @Test func aNameInThaiOrKoreanIsLinkedWithoutTheWordWrittenOntoIt() {
        #expect(linked("ลองอ่าน **สี่แผ่นดิน** คืนนี้", [UIRow("สี่แผ่นดิน")]) == [["สี่แผ่นดิน", "สี่แผ่นดิน"]])
        let thai = "บ้านเล็กในป่าใหญ่"
        #expect(linked("ลองอ่าน\(thai)คืนนี้", [UIRow(thai)]) == [[thai, thai]])
        // A particle written onto the title stays out of the link.
        #expect(linked("**토지**를 읽어 보세요.", [UIRow("토지")]) == [["토지", "토지"]])
    }

    @Test func theLongerOfTwoNestedTitlesIsTheLink() {
        let rows = [UIRow("Jeans"), UIRow("Charcoal Black Jeans")]
        #expect(linked("Wear the **Charcoal Black Jeans** with it.", rows)
                == [["Charcoal Black Jeans", "Charcoal Black Jeans"]])
        // The shorter one is linked where it is named on its own.
        #expect(linked("Wear the **Charcoal Black Jeans**, or any jeans.", rows)
                == [["Charcoal Black Jeans", "Charcoal Black Jeans"], ["jeans", "Jeans"]])
    }

    @Test func eachRowIsLinkedWhereItIsFirstNamed() {
        #expect(linked("Abbey Road, and again Abbey Road.", [UIRow("Abbey Road")]) == [["Abbey Road", "Abbey Road"]])
        #expect(linked("Abbey Road, and again Abbey Road.", [UIRow("Abbey Road")]).count == 1)
    }

    @Test func aTitleCutShortIsLinkedThroughItsEllipsis() {
        let title = "Dune: The Machine Crusade and the Butlerian Jihad"
        #expect(linked("Read **Dune: The Machine Crusade…** next.", [UIRow(title)])
                == [["Dune: The Machine Crusade…", title]])
    }

    @Test func aBoldTitleIsLinkedOverItsBold() {
        let parsed = AskArrivals.parse("Wear the **Classic Denim Puffer** today.")
        let links = AskProseLinks.links(in: parsed, rows: [UIRow("Classic Denim Puffer")], tiles: [], isWriting: false)
        #expect(words(links, in: parsed) == [["Classic Denim Puffer", "Classic Denim Puffer"]])
        #expect(links.allSatisfy { isBold($0, in: parsed) })
    }

    @Test func aLineBreakEndsAName() {
        // `mentioned` reads a title split by a line break as no mention, and
        // the links read it the same way.
        #expect(linked("Wear the Classic Denim\nPuffer today.", [UIRow("Classic Denim Puffer")]).isEmpty)
        // A name after a break is linked where it is drawn.
        #expect(linked("Two picks:\n**Classic Denim Puffer**\nand Rumours.", [UIRow("Classic Denim Puffer"), UIRow("Rumours")])
                == [["Classic Denim Puffer", "Classic Denim Puffer"], ["Rumours", "Rumours"]])
    }

    @Test func aTitleTwoRowsShareLinksToTheTileOrToNeither() {
        let first = UIRow(id: "a", displayTitle: "Rumours")
        let second = UIRow(id: "b", displayTitle: "Rumours")
        let rows = [first, second]
        let parsed = AskArrivals.parse("Play Rumours tonight.")
        func linkedRow(tiles: [UIRow]) -> [String] {
            AskProseLinks.links(in: parsed, rows: rows, tiles: tiles, isWriting: false).map(\.row.id)
        }
        #expect(linkedRow(tiles: []).isEmpty)
        #expect(linkedRow(tiles: [second]) == ["b"])
        #expect(linkedRow(tiles: [first, second]).isEmpty)
    }

    @Test func twoNamesThatOverlapLinkTheFirst() {
        #expect(linked("A Black Jeans Jacket.", [UIRow("Black Jeans"), UIRow("Jeans Jacket")])
                == [["Black Jeans", "Black Jeans"]])
    }

    @Test func aLinkTheModelWroteIsStrippedAndOpensNothing() {
        // The model's own destination, even spelled as AskKit's token, never
        // survives the parse: the only links are the rows' own.
        let parsed = AskArrivals.parse("[tap here](askkit-row:0) or [Abbey Road](https://example.com).")
        #expect(parsed.runs.allSatisfy { $0.link == nil })
        #expect(words(AskProseLinks.links(in: parsed, rows: [UIRow("Abbey Road")], tiles: [], isWriting: false), in: parsed)
                == [["Abbey Road", "Abbey Road"]])
        #expect(AskProseLinks.links(in: parsed, rows: [UIRow("Rumours")], tiles: [], isWriting: false).isEmpty)
    }

    @Test func aTokenNamesAnIndexAndNothingElseDoes() throws {
        #expect(AskProseLinks.index(of: AskProseLinks.token(0)) == 0)
        #expect(AskProseLinks.index(of: AskProseLinks.token(12)) == 12)
        for other in ["https://example.com/askkit-row:1", "askkit-row:", "askkit-row:-1", "askkit-row:1x", "askkit-rows:1"] {
            #expect(AskProseLinks.index(of: try #require(URL(string: other))) == nil, "\(other)")
        }
    }

    @Test func drawingALinkChangesItsAttributesAndNoCharacter() {
        let parsed = AskArrivals.parse("Try **Abbey Road** tonight.")
        let drawn = AskProseLinks.drawn(parsed, links: [4..<14], color: .red, underlined: true)
        #expect(Array(drawn.characters) == Array(parsed.characters))
        let linkedRuns = drawn.runs.filter { $0.link != nil }
        #expect(linkedRuns.count == 1)
        #expect(linkedRuns.first?.link == AskProseLinks.token(0))
        #expect(String(drawn[linkedRuns[0].range].characters) == "Abbey Road")
        #expect(drawn[linkedRuns[0].range].swiftUI.underlineStyle == .single)
        #expect(drawn[linkedRuns[0].range].inlinePresentationIntent == .stronglyEmphasized)
        // Past the prose, as a link of an older snapshot could be: skipped.
        #expect(AskProseLinks.drawn(parsed, links: [20..<40], color: .red, underlined: false).runs.allSatisfy { $0.link == nil })
        // With no color, the link has none of its own: the prose's tint
        // draws it (`AskProseLinkInk`). The token and the underline as above.
        let uncolored = AskProseLinks.drawn(parsed, links: [4..<14], color: nil, underlined: true)
        #expect(Array(uncolored.characters) == Array(parsed.characters))
        let uncoloredRuns = uncolored.runs.filter { $0.link != nil }
        #expect(uncoloredRuns.map(\.link) == [AskProseLinks.token(0)])
        #expect(uncolored[uncoloredRuns[0].range].swiftUI.foregroundColor == nil)
        #expect(uncolored[uncoloredRuns[0].range].swiftUI.underlineStyle == .single)
    }

    /// The links' look with none of the reader's settings on, but for those
    /// named.
    private func look(
        _ look: AskProseLinkLook,
        accent: Color,
        isLight: Bool = true,
        showsButtonShapes: Bool = false,
        differentiatesWithoutColor: Bool = false,
        increasesContrast: Bool = false,
        onGlass: Bool = false
    ) -> (color: Color?, underlined: Bool) {
        AskProseLinks.look(
            look, accent: accent, isLight: isLight,
            showsButtonShapes: showsButtonShapes, differentiatesWithoutColor: differentiatesWithoutColor,
            increasesContrast: increasesContrast, onGlass: onGlass
        )
    }

    /// #1A237E, 13.24:1 on white.
    private static let navy = Color(red: 26 / 255, green: 35 / 255, blue: 126 / 255)
    /// #0088FF and #0091FF, the system blue in light mode and in dark: 3.52:1
    /// on white, and 5.16:1 on the lightest dark screen.
    private static let blue = Color(red: 0, green: 136 / 255, blue: 1)
    private static let darkBlue = Color(red: 0, green: 145 / 255, blue: 1)
    /// #5E5CE6, 3.29:1 on the lightest dark screen and 4.15:1 on black.
    private static let indigo = Color(red: 94 / 255, green: 92 / 255, blue: 230 / 255)

    /// An accent that reads as text draws the link, on color alone until the
    /// reader asks for more than color.
    @Test func theAutomaticLinkIsTheAccentWhereTheAccentReadsAsText() {
        for (accent, isLight) in [(Self.navy, true), (Self.darkBlue, false)] {
            let plain = look(.automatic, accent: accent, isLight: isLight)
            #expect(plain.color == accent)
            #expect(!plain.underlined)
            for underlined in [
                look(.automatic, accent: accent, isLight: isLight, showsButtonShapes: true),
                look(.automatic, accent: accent, isLight: isLight, differentiatesWithoutColor: true),
                look(.automatic, accent: accent, isLight: isLight, increasesContrast: true)
            ] {
                #expect(underlined.color == accent)
                #expect(underlined.underlined)
            }
        }
    }

    /// **A link is text, held to 4.5:1**, so an accent too faint for that
    /// draws none: the link takes the prose's own color, and the underline
    /// marks it.
    @Test func anAccentTooFaintForTextGivesWayToTheProsesColor() {
        for (accent, isLight) in [(Self.blue, true), (Self.navy, false), (Self.indigo, false)] {
            let faint = look(.automatic, accent: accent, isLight: isLight)
            #expect(faint.color == nil)
            #expect(faint.underlined)
        }
        // Judged as it is worn: an accent that reads at full strength and not
        // at a third of it.
        #expect(look(.automatic, accent: Self.navy.opacity(0.3)).color == nil)
    }

    /// On glass the accent goes, whatever it is, and the underline marks the
    /// link whatever the reader's settings.
    @Test func theAutomaticLinkOnGlassIsUnderlinedInThePrimary() {
        for accent in [Self.navy, Self.blue] {
            for isLight in [true, false] {
                let glass = look(.automatic, accent: accent, isLight: isLight, onGlass: true)
                #expect(glass.color == .primary)
                #expect(glass.underlined)
            }
        }
        // The platform's look is the default, the screen's and the
        // environment's alike.
        #expect(EnvironmentValues().askProseLinkLook == .automatic)
        #if os(visionOS)
        #expect(AskProseLinks.isOnGlass)
        #else
        #expect(!AskProseLinks.isOnGlass)
        #endif
    }

    /// `.prose`, the host's choice: no color of the link's own, so the
    /// prose's tint draws it in the prose's (`AskProseLinkInk`), and always
    /// underlined, whatever the accent, with Button Shapes or without, on
    /// glass or off.
    @Test func aProseLinkHasNoColorOfItsOwnAndIsAlwaysUnderlined() {
        for showsButtonShapes in [false, true] {
            for onGlass in [false, true] {
                let prose = look(.prose, accent: Self.navy, showsButtonShapes: showsButtonShapes, onGlass: onGlass)
                #expect(prose.color == nil, "showsButtonShapes: \(showsButtonShapes), onGlass: \(onGlass)")
                #expect(prose.underlined, "showsButtonShapes: \(showsButtonShapes), onGlass: \(onGlass)")
            }
        }
    }

    // MARK: - A turn's links as it streams

    private func streaming(_ rows: [UIRow]) -> AskTurn<UIRow> {
        var turn = AskTurn<UIRow>(question: "What should I wear?", origin: .typed)
        turn.rowsRead = rows
        return turn
    }

    private func turnWords(_ turn: AskTurn<UIRow>) -> [[String]] {
        words(turn.links, in: turn.parsed)
    }

    @Test func aStreamedNameIsLinkedOnceItAndItsRowAreBothIn() {
        var turn = AskTurn<UIRow>(question: "What should I wear?", origin: .typed)
        turn.write("Wear the **Classic Denim Puffer** today", at: 0)
        // The name is whole, but no row of it has been read.
        #expect(turn.links.isEmpty)
        turn.rowsRead = [UIRow("Classic Denim Puffer")]
        #expect(turnWords(turn) == [["Classic Denim Puffer", "Classic Denim Puffer"]])
    }

    @Test func aNameStillStreamingIsNotLinkedUntilItIsWhole() {
        var turn = streaming([UIRow("Charcoal Black"), UIRow("Charcoal Black Jeans")])
        turn.write("Wear the **Charcoal Black", at: 0)
        #expect(turn.links.isEmpty)
        turn.write("Wear the **Charcoal Black Jea", at: 0.05)
        #expect(turn.links.isEmpty)
        turn.write("Wear the **Charcoal Black Jeans** with", at: 0.1)
        #expect(turnWords(turn) == [["Charcoal Black Jeans", "Charcoal Black Jeans"]])
    }

    @Test func nothingLinkedIsUnlinked() {
        // "Jeans" is linked while it is the only row read. A longer title
        // read after it would have claimed those words, but the link stays.
        var turn = streaming([UIRow("Jeans")])
        turn.write("Wear the Charcoal Black Jeans today, with", at: 0)
        #expect(turnWords(turn) == [["Jeans", "Jeans"]])
        turn.rowsRead = [UIRow("Jeans"), UIRow("Charcoal Black Jeans")]
        #expect(turnWords(turn) == [["Jeans", "Jeans"]])
        turn.write("Wear the Charcoal Black Jeans today, with the Classic Denim Puffer.", at: 0.1)
        #expect(turnWords(turn) == [["Jeans", "Jeans"]])
        // And once the answer lands on the same rows.
        turn.settle(
            AskAnswer(text: turn.text, matches: turn.rowsRead, tiles: [UIRow("Charcoal Black Jeans")]),
            at: 0.2
        )
        #expect(turnWords(turn) == [["Jeans", "Jeans"]])
    }

    @Test func everyRowLinkedWhileStreamingIsStillLinkedAfterATidiedAnswer() {
        let rows = [UIRow("Classic Denim Puffer"), UIRow("Rumours")]
        var turn = streaming(rows)
        turn.write("## Picks\n- **Classic Denim Puffer** to wear\n- Rumours", at: 0)
        let streamed = Set(turn.links.map(\.row.id))
        #expect(streamed == ["Classic Denim Puffer"])
        // The tidy pass flattens the heading and the bullets, moving every
        // offset, and the last name is whole now.
        turn.settle(
            AskAnswer(text: "Picks: **Classic Denim Puffer** to wear, Rumours to play.", matches: rows, tiles: rows),
            at: 0.5
        )
        #expect(turnWords(turn) == [["Classic Denim Puffer", "Classic Denim Puffer"], ["Rumours", "Rumours"]])
    }

    @Test func aTitleTwoRowsShareWaitsForTheTilesAsItStreams() {
        let first = UIRow(id: "a", displayTitle: "Rumours")
        let second = UIRow(id: "b", displayTitle: "Rumours")
        var turn = streaming([first, second])
        turn.write("Play Rumours tonight", at: 0)
        #expect(turn.links.isEmpty)
        turn.settle(AskAnswer(text: "Play Rumours tonight.", matches: [first, second], tiles: [second]), at: 0.2)
        #expect(turn.links.map(\.row.id) == ["b"])
    }

    @Test func aRestartTakesTheLinksWithItsProse() {
        var turn = streaming([UIRow("Rumours")])
        turn.write("Play Rumours tonight", at: 0)
        #expect(!turn.links.isEmpty)
        turn.write("", at: 0.1)
        turn.rowsRead = []
        #expect(turn.links.isEmpty)
    }

    @Test func aFollowUpThatReadNothingLinksOnceItLands() {
        // A follow-up's rows are the thread's, which reach the turn only with
        // its answer.
        var turn = AskTurn<UIRow>(question: "Which is older?", origin: .followUp)
        turn.write("Kind of Blue is older than Rumours.", at: 0)
        #expect(turn.links.isEmpty)
        turn.settle(AskAnswer(text: turn.text, matches: UIRow.three), at: 0.1)
        #expect(turnWords(turn) == [["Kind of Blue", "Kind of Blue"], ["Rumours", "Rumours"]])
    }

    @Test func aRestoredTurnLinksAgainFromItsSavedRows() {
        let answer = AskAnswer(
            text: "推荐**《三体》**，还有 Rumours。",
            matches: [UIRow("三体"), UIRow("Rumours"), UIRow("Abbey Road")],
            tiles: [UIRow("三体")]
        )
        let turn = AskTurn(entry: AskThreadEntry<UIRow>(question: "读什么？", text: answer.text, answer: answer))
        #expect(turnWords(turn) == [["三体", "三体"], ["Rumours", "Rumours"]])
        // A turn saved with no answer has no rows to link.
        let failed = AskTurn(entry: AskThreadEntry<UIRow>(question: "?", text: "Rumours", answer: nil))
        #expect(failed.links.isEmpty)
    }

    /// What a snapshot's links cost, against the rows a turn reads (Private
    /// Cloud Compute's 40) and the most a thread holds
    /// (`AskCollector.maxThreadRows`, 200), for an answer of about 1,500
    /// characters. Logged, not asserted: a timing is a measurement here.
    @Test func whatASnapshotsLinksCost() {
        let sentence = "You could wear the **Item 7** with the Item 21, and Item 33 goes over either of them. "
        let prose = String(repeating: sentence, count: 18)
        let parsed = AskArrivals.parse(prose)
        for count in [40, 200] {
            let rows = (0..<count).map { UIRow("Item \($0)") }
            let clock = ContinuousClock()
            let runs = 20
            let elapsed = clock.measure {
                for _ in 0..<runs {
                    _ = AskProseLinks.links(in: parsed, rows: rows, tiles: [], isWriting: true)
                }
            }
            print("[links] \(parsed.characters.count) characters, \(count) rows: \(elapsed / runs) a snapshot")
        }
    }
}

#endif

#if os(macOS)
import AppKit

/// A link drawn through the reveal: in its color while the ink still sweeps
/// in and once it has, and with no glyph moved by it (house rule 4).
@MainActor
@Suite(.hangBackstop) struct AskProseLinkRenderTests {

    private let prose = "Try The Long Goodbye tonight."
    private let title = 4..<20

    /// How many pixels of one frame lean red: the link's color, faded or not,
    /// and nothing the black words or the white paper draw. Or, with `prose`
    /// red, the words', and a link's only where it takes theirs.
    ///
    /// - Parameter linkColor: The links' color as `AskProseLinks.look` gives
    ///   it, whose nil the prose's tint draws in its own (`AskProseLinkInk`),
    ///   set inside the foreground style as the prose sets it.
    private func reddish(_ text: Text, now: TimeInterval, prose: Color = .black, linkColor: Color? = .red) -> Int? {
        let host = text
            .modifier(AskProseLinkInk(color: linkColor))
            .font(.body)
            .foregroundStyle(prose)
            .textRenderer(AskRevealRenderer(now: now, blurs: true, staggers: true, caret: nil))
            .frame(width: 400, height: 40, alignment: .leading)
            .background(.white)
        let renderer = ImageRenderer(content: host)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        var count = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent - max(color.greenComponent, color.blueComponent) > 0.15 { count += 1 }
            }
        }
        return count
    }

    @Test func aLinksColorSurvivesTheSweep() throws {
        let arrival: TimeInterval = 1000
        let parsed = AskArrivals.parse(prose)
        let linked = AskProseLinks.drawn(parsed, links: [title], color: .red, underlined: false)
        let chunks = [AskRevealChunk(length: parsed.characters.count, arrival: arrival)]

        let unlinked = try #require(reddish(AskReveal.text(parsed, chunks: []), now: arrival + 5))
        #expect(unlinked == 0, "black words on white draw no red")
        // Mid-sweep: the link's glyphs are part drawn, and red as they come.
        let sweeping = try #require(reddish(AskReveal.text(linked, chunks: chunks), now: arrival + 0.15))
        #expect(sweeping > 0, "the sweep draws a link's glyphs in its color")
        // Settled, stamped or at rest.
        let settled = try #require(reddish(AskReveal.text(linked, chunks: chunks), now: arrival + 5))
        let atRest = try #require(reddish(AskReveal.text(linked, chunks: []), now: arrival + 5))
        #expect(settled > sweeping)
        #expect(settled == atRest, "a settled link draws as the plain text draws it")
    }

    /// `.prose`: a link drawn in the prose's own color, which is the host's
    /// foreground style, not the system's primary color, while the ink sweeps
    /// in and once it has. Without its underline it draws exactly as the
    /// plain prose does; with it, more, and in the prose's color too.
    @Test func aProseLinkTakesTheProsesOwnColorThroughTheSweep() throws {
        let arrival: TimeInterval = 1000
        let parsed = AskArrivals.parse(prose)
        let look = AskProseLinks.look(
            .prose, accent: .blue, isLight: true,
            showsButtonShapes: false, differentiatesWithoutColor: false, increasesContrast: false, onGlass: false
        )
        #expect(look.color == nil)
        let bare = AskProseLinks.drawn(parsed, links: [title], color: look.color, underlined: false)
        let underlined = AskProseLinks.drawn(parsed, links: [title], color: look.color, underlined: look.underlined)
        let chunks = [AskRevealChunk(length: parsed.characters.count, arrival: arrival)]
        func red(_ attributed: AttributedString, chunks: [AskRevealChunk], at now: TimeInterval) throws -> Int {
            try #require(reddish(AskReveal.text(attributed, chunks: chunks), now: now, prose: .red, linkColor: look.color))
        }

        let plain = try #require(reddish(AskReveal.text(parsed, chunks: []), now: arrival + 5, prose: .red, linkColor: nil))
        #expect(plain > 0, "red words draw red")
        // The control: `Color.primary` is the system's color, not the
        // prose's, so a link in it draws less of the red.
        let system = AskProseLinks.drawn(parsed, links: [title], color: .primary, underlined: false)
        let inSystem = try #require(reddish(AskReveal.text(system, chunks: []), now: arrival + 5, prose: .red, linkColor: .primary))
        #expect(inSystem < plain, "Color.primary draws the system's color")

        #expect(try red(bare, chunks: [], at: arrival + 5) == plain, "an underline-free link draws as the plain prose")
        #expect(try red(bare, chunks: chunks, at: arrival + 5) == plain, "settled, it draws as at rest")
        #expect(try red(bare, chunks: chunks, at: arrival + 0.15) > 0, "the sweep draws it in the prose's color")
        let underlinedAtRest = try red(underlined, chunks: [], at: arrival + 5)
        #expect(underlinedAtRest > plain, "the underline is drawn in the prose's color")
        #expect(try red(underlined, chunks: chunks, at: arrival + 5) == underlinedAtRest)
    }

    /// Where each glyph of a frame was laid out.
    private final class Glyphs: @unchecked Sendable {
        var rects: [CGRect] = []
    }

    private struct Recording: TextRenderer {
        let glyphs: Glyphs

        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            for line in layout {
                for run in line {
                    for slice in run { glyphs.rects.append(slice.typographicBounds.rect) }
                }
            }
        }
    }

    private func layout(_ attributed: AttributedString, width: CGFloat, linkColor: Color? = .red) -> [CGRect] {
        layout(Text(attributed), width: width, linkColor: linkColor)
    }

    /// - Parameter linkColor: The links' color, whose nil sets the prose's
    ///   tint as the prose does (`AskProseLinkInk`).
    private func layout(_ text: Text, width: CGFloat, linkColor: Color? = .red) -> [CGRect] {
        let glyphs = Glyphs()
        let host = text
            .modifier(AskProseLinkInk(color: linkColor))
            .font(.body)
            .lineSpacing(3)
            .textRenderer(Recording(glyphs: glyphs))
            .frame(width: width, alignment: .leading)
        let renderer = ImageRenderer(content: host)
        renderer.scale = 2
        _ = renderer.nsImage
        // In the order of the frame, whatever order the runs were split in.
        return glyphs.rects.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    @Test(arguments: [
        ("You could wear the Charcoal Black Jeans with the Classic Denim Puffer, and the navy blazer goes over either.", "Classic Denim Puffer"),
        ("ลองอ่านบ้านเล็กในป่าใหญ่คืนนี้ แล้วค่อยอ่านสี่แผ่นดินต่อ", "บ้านเล็กในป่าใหญ่"),
        ("اقرأ مئة عام من العزلة الليلة، ثم الحب في زمن الكوليرا.", "مئة عام من العزلة"),
        ("推荐《三体》和《球状闪电》，都在你的书架上。", "三体")
    ])
    func aLinkMovesNoGlyph(prose: String, name: String) throws {
        let parsed = AskArrivals.parse(prose)
        let text = String(parsed.characters)
        let range = try #require(text.range(of: name))
        let lower = text.distance(from: text.startIndex, to: range.lowerBound)
        let span = lower..<(lower + name.count)
        let plain = layout(parsed, width: 220)
        #expect(!plain.isEmpty)
        // A color of the link's own, underlined or not, and the prose's own
        // through its tint, always underlined (`AskProseLinks.look`'s `.prose`).
        let looks: [(color: Color?, underlined: Bool)] = [(.red, false), (.red, true), (nil, true)]
        for look in looks {
            let drawn = AskProseLinks.drawn(parsed, links: [span], color: look.color, underlined: look.underlined)
            #expect(layout(drawn, width: 220, linkColor: look.color) == plain, "\(look)")
            // And as it streams: stamped in two chunks that part inside the
            // link, as a link landing mid-sweep is.
            let chunks = [
                AskRevealChunk(length: span.lowerBound + 2, arrival: 1000),
                AskRevealChunk(length: parsed.characters.count - span.lowerBound - 2, arrival: 1000.1)
            ]
            #expect(
                layout(AskReveal.text(drawn, chunks: chunks), width: 220, linkColor: look.color) == plain,
                "streaming, \(look)"
            )
        }
    }
}
#endif
