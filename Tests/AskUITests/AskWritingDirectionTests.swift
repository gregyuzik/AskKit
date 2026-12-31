#if os(iOS) || os(macOS) || os(visionOS)
import AskCore
import Foundation
import SwiftUI
import Testing

@testable import AskUI

/// vultyr's answers, and the apps they're read in.
nonisolated enum DirectionSamples {
    /// vultyr's status answers at 0:19 of its ar-SA and he App Previews, as
    /// the model wrote them: a bold name, then the app's language, then the
    /// vendor's update quoted in English, longer than the words around it.
    static let arabic = """
        **GitHub** — انقطاع كبير، جارٍ منذ ساعتين. المتأثرة: Actions, Pages. آخر تحديث قبل ٥ دقائق: \
        "Pages is experiencing degraded performance. We are continuing to investigate."
        """
    static let hebrew = """
        **GitHub** – תקלה חמורה, נמשך כבר שעתיים. מושפעים: Actions, Pages. עדכון אחרון לפני 5 דקות: \
        ”Pages is experiencing degraded performance. We are continuing to investigate.“
        """
    /// The same answer written wholly in English, as a model that didn't
    /// answer in the app's language would.
    static let english = """
        **GitHub** — major outage, ongoing for two hours. Affected: Actions, Pages. Last update 5 minutes ago: \
        "Pages is experiencing degraded performance. We are continuing to investigate."
        """

    static let ar = Locale(identifier: "ar")
    static let he = Locale(identifier: "he")
}

/// Which way each paragraph of an answer reads (AskCore's `AskWritingDirection`,
/// tested here with the prose AskUI parses and the views that draw it): right
/// to left where it is written in an app's right-to-left language, even when
/// it opens on a Latin name and quotes English, and as SwiftUI lays it out
/// anywhere else.
@MainActor
@Suite(.hangBackstop) struct AskWritingDirectionTests {

    /// The writing direction each paragraph carries, nil where it is left to
    /// SwiftUI.
    private func directions(_ text: AttributedString) -> [AttributedString.WritingDirection?] {
        var directions: [AttributedString.WritingDirection?] = []
        var atStart = true
        for run in text.runs {
            for character in text[run.range].characters {
                if atStart { directions.append(run.writingDirection) }
                atStart = character.isNewline
            }
        }
        return directions
    }

    // MARK: - The paragraphs it marks

    @Test(arguments: [(DirectionSamples.arabic, DirectionSamples.ar), (DirectionSamples.hebrew, DirectionSamples.he)])
    func anAnswerInTheAppsLanguageReadsRightToLeft(prose: String, locale: Locale) {
        let directed = AskWritingDirection.directed(AskArrivals.parse(prose), in: locale)
        #expect(directions(directed) == [.rightToLeft])
        // The whole paragraph, the name it opens on and the quote it ends on
        // as well: a paragraph has one direction.
        #expect(directed.runs.allSatisfy { $0.writingDirection == .rightToLeft })
    }

    @Test(arguments: [DirectionSamples.ar, DirectionSamples.he])
    func anAnswerWhollyInEnglishIsLeftToSwiftUI(locale: Locale) {
        let parsed = AskArrivals.parse(DirectionSamples.english)
        #expect(AskWritingDirection.directed(parsed, in: locale) == parsed)
    }

    /// An Arabic paragraph, a blank line, and the vendor's update quoted
    /// alone: each paragraph reads its own way.
    @Test func eachParagraphTakesItsOwnDirection() {
        let prose = "**GitHub** — انقطاع كبير منذ ساعتين.\n\n\"Pages is experiencing degraded performance.\""
        let directed = AskWritingDirection.directed(AskArrivals.parse(prose), in: DirectionSamples.ar)
        #expect(directions(directed) == [.rightToLeft, nil, nil])
    }

    /// Only the app's own letters count: a Hebrew name in an Arabic app's
    /// English answer is a name.
    @Test func anotherScriptIsNotTheAppsLanguage() {
        let parsed = AskArrivals.parse("Three alerts from **שירות** this week.")
        #expect(AskWritingDirection.directed(parsed, in: DirectionSamples.ar) == parsed)
    }

    /// The one case the rule reads the other way, pinned so a change to it is
    /// a decision: an English answer in an Arabic app that names a row titled
    /// in Arabic. Only the language the turn was told to answer in could tell
    /// it from the answer above, which names a Latin row in Arabic.
    @Test func anEnglishParagraphNamingAnArabicRowReadsRightToLeft() {
        let parsed = AskArrivals.parse("You saved three items from **متجر أحمد** this week.")
        #expect(directions(AskWritingDirection.directed(parsed, in: DirectionSamples.ar)) == [.rightToLeft])
    }

    @Test(arguments: ["en", "en_GB", "fr", "de", "ru", "ja", "zh-Hans", "th", "tr", "vi"])
    func anAppThatReadsLeftToRightChangesNothing(identifier: String) {
        let locale = Locale(identifier: identifier)
        for prose in [DirectionSamples.arabic, DirectionSamples.hebrew, DirectionSamples.english] {
            let parsed = AskArrivals.parse(prose)
            #expect(AskWritingDirection.directed(parsed, in: locale) == parsed)
        }
    }

    // MARK: - What counts characters

    /// Chunk lengths, link spans, the VoiceOver value and its rotor, and
    /// Copy Answer all count the prose's characters: no mark goes in.
    @Test(arguments: [(DirectionSamples.arabic, DirectionSamples.ar), (DirectionSamples.hebrew, DirectionSamples.he), (DirectionSamples.english, DirectionSamples.ar)])
    func theCharactersStayAsTheyAre(prose: String, locale: Locale) {
        let parsed = AskArrivals.parse(prose)
        let directed = AskWritingDirection.directed(parsed, in: locale)
        #expect(String(directed.characters) == String(parsed.characters))
        #expect(directed.characters.count == parsed.characters.count)
    }

    /// A link drawn over a directed paragraph lands on the same words, and
    /// the paragraph keeps its direction under it.
    @Test func aLinkKeepsItsWords() throws {
        let directed = AskWritingDirection.directed(AskArrivals.parse(DirectionSamples.arabic), in: DirectionSamples.ar)
        let drawn = AskProseLinks.drawn(directed, links: [0..<6], color: .red, underlined: false)
        let linked = try #require(drawn.runs.first { $0.link != nil })
        #expect(String(drawn[linked.range].characters) == "GitHub")
        #expect(drawn.runs.allSatisfy { $0.writingDirection == .rightToLeft })
    }
}

// MARK: - On the layout

/// The direction reaching SwiftUI's layout, read from `Text.LayoutKey`, so
/// the plain `Text` a settled answer draws is read with no renderer of
/// AskKit's in the way, and the reveal's sliced and joined `Text` with one.
@MainActor
@Suite(.hangBackstop) struct AskWritingDirectionLayoutTests {

    private final class Lines {
        var rightToLeft: [Bool] = []

        /// Reads each line of `layouts`, drawing nothing.
        func read(_ layouts: Text.LayoutKey.Value) -> Color {
            rightToLeft = layouts.flatMap { anchored in
                anchored.layout.compactMap(AskWritingDirectionLayoutTests.readsRightToLeft)
            }
            return .clear
        }
    }

    /// Whether each line reads right to left: whether its first character in
    /// reading order is drawn to the right of its last. Each paragraph is one
    /// line here, the column wide enough that none wraps.
    private func lines(
        _ view: some View, locale: Locale, direction: LayoutDirection = .rightToLeft
    ) -> [Bool] {
        let lines = Lines()
        let host = view
            .frame(width: 4000, alignment: .leading)
            .overlayPreferenceValue(Text.LayoutKey.self) { lines.read($0) }
            .environment(\.layoutDirection, direction)
            .environment(\.locale, locale)
        let renderer = ImageRenderer(content: host)
        renderer.scale = 1
        _ = renderer.cgImage
        return lines.rightToLeft
    }

    fileprivate nonisolated static func readsRightToLeft(_ line: Text.Layout.Line) -> Bool? {
        var first: (character: Text.Layout.CharacterIndex, x: CGFloat)?
        var last: (character: Text.Layout.CharacterIndex, x: CGFloat)?
        for run in line {
            for slice in run {
                guard let lower = slice.characterIndices.min(),
                      let upper = slice.characterIndices.max() else { continue }
                let x = slice.typographicBounds.rect.midX
                if first.map({ lower < $0.character }) ?? true { first = (lower, x) }
                if last.map({ upper > $0.character }) ?? true { last = (upper, x) }
            }
        }
        guard let first, let last, first.character != last.character else { return nil }
        return first.x > last.x
    }

    /// The prose as `AskAnswerProse` draws it, in a host that owns the
    /// VoiceOver focus it binds.
    private struct Prose: View {
        let text: String
        @AccessibilityFocusState private var focused: Bool
        var body: some View {
            AskAnswerProse(
                attributed: AskArrivals.parse(text), chunks: [], isComplete: true,
                accent: .blue, hasVoiceOver: $focused
            )
        }
    }

    private nonisolated static let arabicThenEnglish = """
        **GitHub** — انقطاع كبير منذ ساعتين. المتأثرة: Actions, Pages.
        "Pages is experiencing degraded performance."
        """

    @Test(arguments: [
        (DirectionSamples.arabic, DirectionSamples.ar),
        (DirectionSamples.hebrew, DirectionSamples.he)
    ])
    func aSettledAnswerReadsRightToLeft(prose: String, locale: Locale) {
        #expect(lines(Prose(text: prose), locale: locale) == [true])
    }

    @Test(arguments: [DirectionSamples.ar, DirectionSamples.he])
    func aSettledAnswerWhollyInEnglishReadsLeftToRight(locale: Locale) {
        #expect(lines(Prose(text: DirectionSamples.english), locale: locale) == [false])
    }

    @Test func eachParagraphReadsItsOwnWay() {
        #expect(lines(Prose(text: Self.arabicThenEnglish), locale: DirectionSamples.ar) == [true, false])
    }

    /// An app in a left-to-right language lays the Arabic answer out as
    /// SwiftUI always has, from its first letter.
    @Test func anAppThatReadsLeftToRightDrawsAsBefore() {
        let drawn = lines(
            Prose(text: DirectionSamples.arabic), locale: Locale(identifier: "en"), direction: .leftToRight
        )
        #expect(drawn == [false])
    }

    /// A follow-up the model wrote, which opens on a Latin name as often as
    /// an answer does, and the basis under the tiles, which names rows.
    @Test func aFollowUpAndABasisInTheAppsLanguageReadRightToLeft() {
        let followUp = AskChipRow(
            starters: [AskStarter(text: "GitHub — ما حالة Actions الآن؟")], kind: .followUp, onTap: { _ in }
        )
        #expect(lines(followUp, locale: DirectionSamples.ar) == [true])
        #expect(lines(AskBasisLine("GitHub وAzure من بين ٤٠ خدمة."), locale: DirectionSamples.ar) == [true])
        #expect(lines(AskBasisLine("GitHub and Azure, of 40 services."), locale: DirectionSamples.ar) == [false])
    }

    /// **The reader's question reads as the chip it was tapped on did**, and as
    /// the answer under it does: a follow-up opens on a Latin name as often as
    /// an answer. A question asked in English reads left to right in the same
    /// app.
    @Test func aQuestionInTheAppsLanguageReadsRightToLeft() {
        func bubble(_ question: String) -> AskQuestionBubble {
            AskQuestionBubble(question: question, accent: .blue, onCopy: {}, onEdit: {}, onAskAgain: {})
        }
        #expect(lines(bubble("GitHub — ما حالة Actions الآن؟"), locale: DirectionSamples.ar) == [true])
        #expect(lines(bubble("GitHub – מה המצב של Actions עכשיו?"), locale: DirectionSamples.he) == [true])
        #expect(lines(bubble("GitHub: is Actions down?"), locale: DirectionSamples.ar) == [false])
    }

    /// And so does the chat it titles, in the list of chats. The date is the
    /// row's second line.
    @Test func aChatsTitleInTheAppsLanguageReadsRightToLeft() {
        func row(_ title: String) -> AskChatRowLabel {
            AskChatRowLabel(summary: AskThreadSummary(
                id: UUID(), title: title, startedAt: nil, updatedAt: .now, turnCount: 1
            ))
        }
        #expect(lines(row("GitHub — ما حالة Actions الآن؟"), locale: DirectionSamples.ar).first == true)
        #expect(lines(row("GitHub: is Actions down?"), locale: DirectionSamples.ar).first == false)
    }

    /// And the card of what was asked for, under the bubble that says the same:
    /// its title, its detail and what came of it.
    @Test(arguments: [("Koi Scarf · موسم", true), ("Koi Scarf · Season", false)])
    func aCardsWordsReadAsTheBubbleOverItDoes(words: String, readsRightToLeft: Bool) {
        func card(detail: String?, _ phase: AskProposalPhase) -> AskConfirmationCard {
            AskConfirmationCard(
                proposal: AskProposal(title: words, detail: detail, actionLabel: "موسم"), phase: phase, accent: .blue,
                awaitsOutcome: false, outcomePlace: AskOutcomePlace(turn: UUID()),
                onConfirm: { _ in }, onOpen: { _, _, _ in }, onDecline: {}, onOutcomeFocused: {}, onOutcomeHeard: { _ in }
            )
        }
        #expect(lines(AskQuestionBubble(question: words, accent: .blue, onCopy: {}, onEdit: {}, onAskAgain: {}), locale: DirectionSamples.ar) == [readsRightToLeft])
        #expect(lines(card(detail: words, .awaiting), locale: DirectionSamples.ar).prefix(2) == [readsRightToLeft, readsRightToLeft])
        #expect(lines(card(detail: nil, .done(words)), locale: DirectionSamples.ar).prefix(2) == [readsRightToLeft, readsRightToLeft])
    }

    /// Mid-stream, through the reveal's slices: one chunk ending inside the
    /// first paragraph and one running across the line break, each a `Text`
    /// of its own, joined.
    @Test func theRevealKeepsEachParagraphsDirection() {
        let directed = AskWritingDirection.directed(AskArrivals.parse(Self.arabicThenEnglish), in: DirectionSamples.ar)
        let count = directed.characters.count
        let chunks = [
            AskRevealChunk(length: 20, arrival: 0),
            AskRevealChunk(length: count - 30, arrival: 0),
            AskRevealChunk(length: 10, arrival: 0)
        ]
        let streaming = AskStreamingText(directed, chunks: chunks, showsCaret: true)
        #expect(lines(streaming, locale: DirectionSamples.ar) == [true, false])
    }
}
#endif
