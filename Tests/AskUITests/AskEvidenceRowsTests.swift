#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// What a row behind the evidence line says beside its title. What it draws,
/// and what VoiceOver reads, the demo's UI tests check.
@Suite("An evidence row's detail", .hangBackstop) struct AskEvidenceRowsTests {

    @Test("A detail the title already has is left out", arguments: [
        ("Black Outerwear", "Outerwear"),
        ("black outerwear", "Outerwear"),
        ("Café Racer Jacket", "cafe racer"),
        ("Live at Leeds 1970", "1970"),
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
        ("Navy Wool Blazer", "Outerwear"), ("Rumours", "1977"), ("", "1977")
    ])
    func aDetailThatTellsOneRowFromAnother(title: String, detail: String) {
        #expect(AskEvidenceRowDetail.shown(detail, beside: title) == detail)
    }
}

#endif
