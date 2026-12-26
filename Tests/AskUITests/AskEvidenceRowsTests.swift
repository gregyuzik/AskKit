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

    /// The title tells the reader which item it is, so a long detail gives way
    /// first. Served before the title, one left "Rumours" a sliver of its R.
    @Test func aLongDetailLeavesTheTitleWhole() throws {
        let title = try #require(ImageRenderer(content: Text(verbatim: "Rumours").font(.footnote)).cgImage)
        let alone = try draw("Rumours", nil)
        let beside = try draw("Rumours", "Fleetwood Mac with the London Symphony Orchestra and Chorus")
        let ink = try #require(ink(in: alone, columns: title.width))
        #expect(ink.contains { $0 > 0 })
        #expect(self.ink(in: beside, columns: title.width) == ink)
    }

    /// At the accessibility sizes the detail goes under the title. Beside it,
    /// a long one left the title a column a word wide.
    @Test func atTheAccessibilitySizesTheDetailTakesALineOfItsOwn() throws {
        let title = "The Rise and Fall of Ziggy Stardust and the Spiders from Mars"
        let detail = "David Bowie and the Spiders from Mars with friends"
        let both = try draw(title, detail, at: .accessibility5)
        let apart = try [title, detail].map { try draw($0, nil, at: .accessibility5).height }
        #expect(both.height <= apart.reduce(0, +))
    }

    /// The opacity of every pixel in the image's first `columns`.
    private func ink(in image: CGImage, columns: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: columns * image.height)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            // `unsafe`: the context draws into `pixels`' own bytes, and only inside this closure.
            guard let context = unsafe CGContext(
                data: bytes.baseAddress, width: columns, height: image.height, bitsPerComponent: 8, bytesPerRow: columns,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? pixels : nil
    }
}

#endif
