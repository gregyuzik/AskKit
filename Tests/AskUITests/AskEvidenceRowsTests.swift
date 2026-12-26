#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import CoreGraphics
import SwiftUI
import Testing

@testable import AskUI

/// What a row behind the evidence line says beside its title.
@Suite("An evidence row's detail", .hangBackstop) struct AskEvidenceRowsTests {

    @Test("A detail the title already has is left out", arguments: [
        ("Black Outerwear", "Outerwear"),
        ("black outerwear", "Outerwear"),
        ("Café Racer Jacket", "cafe racer"),
        ("Live at Leeds 1970", "1970"),
        // As a word of its own, wherever else its letters are.
        ("Martin's Art", "Art"),
        // Scripts that put no space between words.
        ("黒のアウター", "アウター")
    ])
    func aDetailTheTitleAlreadyHas(title: String, detail: String) {
        #expect(AskEvidenceRowDetail.shown(detail, beside: title) == nil)
    }

    @Test("A detail with no words is none", arguments: [nil, "", "  \n"])
    func aDetailWithNoWords(detail: String?) {
        #expect(AskEvidenceRowDetail.shown(detail, beside: "Rumours") == nil)
    }

    @Test("Anything else is shown as the host gave it", arguments: [
        ("Navy Wool Blazer", "Outerwear"), ("Rumours", "1977"), ("", "1977"),
        // The detail's letters, inside another word.
        ("Martin Eden", "Art"), ("Catalogue 19770", "1977")
    ])
    func aDetailThatTellsOneRowFromAnother(title: String, detail: String) {
        #expect(AskEvidenceRowDetail.shown(detail, beside: title) == detail)
    }
}

/// How a row shares its width between its title and its detail, drawn and
/// measured. That a row opens, the demo's UI tests check.
@Suite("An evidence row's words", .hangBackstop) @MainActor struct AskEvidenceRowWordsTests {

    private struct Item: AskRow {
        let displayTitle: String
        var id: String { displayTitle }
    }

    private func draw(_ title: String, _ detail: String?, at size: DynamicTypeSize = .large) throws -> CGImage {
        let row = AskEvidenceRow(Item(displayTitle: title), detail: detail)
            .frame(width: 240)
            .environment(\.dynamicTypeSize, size)
        return try #require(ImageRenderer(content: row).cgImage)
    }

    /// Where one line holds the title and the detail, that is where they are.
    @Test func aShortDetailSharesTheTitlesLine() throws {
        #expect(try draw("Rumours", "Fleetwood Mac").height == draw("Rumours", nil).height)
    }

    /// Where one line doesn't, the detail goes under the title: beside it, a
    /// long one can leave "Rumours" a sliver of its R.
    @Test(arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5])
    func aLongDetailTakesALineOfItsOwn(size: DynamicTypeSize) throws {
        let detail = "Fleetwood Mac with the London Symphony Orchestra and Chorus"
        let both = try draw("Rumours", detail, at: size).height
        #expect(try both > draw("Rumours", nil, at: size).height)
        #expect(try both > draw(detail, nil, at: size).height)
    }

    /// **A long title is never cut**, at any text size: a row whose item can't
    /// be opened has nowhere else to show the rest of it. Three lines at the
    /// default size: two are no taller than a touch target, which is as short
    /// as any row is on a touchscreen.
    @Test(arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5])
    func aLongTitleWraps(size: DynamicTypeSize) throws {
        let title = "The Rise and Fall of Ziggy Stardust and the Spiders from Mars, Live at the Hammersmith Odeon, London, in July 1973"
        #expect(try draw(title, nil, at: size).height > draw("Rumours", nil, at: size).height)
    }

    /// The mark between them is the catalog's, drawn apart from the words so
    /// VoiceOver doesn't read it, with the room the catalog gives it.
    @Test func theMarkBetweenThemIsTheCatalogs() {
        let separator = AskLineParts.separator
        #expect(separator.mark == "·")
        #expect(separator.spacing > 0)
        #expect(AskLineParts.joined("Navy Blazer", "Outerwear") == "Navy Blazer · Outerwear")
    }
}

#endif
