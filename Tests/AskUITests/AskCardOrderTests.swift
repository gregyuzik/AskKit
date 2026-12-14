#if os(macOS)

import AppKit
import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// Where the evidence line and the thumbs stand in a turn that puts up a card,
/// read off a render of its row: the host's footer is drawn red, over the
/// card, and what the evidence line opens onto green, right under the line.
@MainActor
@Suite("The evidence line beside a card", .hangBackstop) struct AskCardOrderTests {
    private nonisolated static let card = AskProposal(title: "Daily Pick", actionLabel: "Turn On")

    private func turn(_ text: String, proposal: AskProposal?) -> AskTurn<UIRow> {
        var turn = AskTurn<UIRow>(question: "Turn on the daily pick.", origin: .typed)
        turn.settle(AskAnswer(text: text, matches: [UIRow("Rumours")], proposal: proposal), at: 0)
        return turn
    }

    /// Where each stands down the row: the footer, the thumbs, which are all
    /// that a picture without them lacks, and what the line opens onto.
    private func places(
        in turn: AskTurn<UIRow>, phase: AskProposalPhase? = .awaiting
    ) throws -> (footer: ClosedRange<Int>, thumbs: ClosedRange<Int>, opened: ClosedRange<Int>) {
        let rated = try draw(turn, rated: true, phase: phase)
        let unrated = try draw(turn, rated: false, phase: phase)
        try #require(rated.pixelsHigh == unrated.pixelsHigh, "The thumbs stand in the line's own height.")
        let thumbs = (0..<rated.pixelsHigh).filter { y in
            (0..<rated.pixelsWide).contains { rated.colorAt(x: $0, y: y) != unrated.colorAt(x: $0, y: y) }
        }
        return (
            try band(rated, green: false),
            try #require(thumbs.first)...(try #require(thumbs.last)),
            try band(rated, green: true)
        )
    }

    /// The footer, then the line and the card, then the thumbs and what the
    /// answer read: the same once the reader has answered the card.
    @Test(arguments: [AskProposalPhase.awaiting, .done(nil), .declined])
    func aCardThatIsTheWholeAnswerHasThemUnderIt(phase: AskProposalPhase) throws {
        let places = try places(in: turn("", proposal: Self.card), phase: phase)
        #expect(places.thumbs.lowerBound - places.footer.upperBound > 60, "The card is between them.")
        #expect(places.thumbs.upperBound < places.opened.lowerBound)
    }

    /// An answer with words of its own keeps them under its words, with a card
    /// after them or without one.
    @Test(arguments: [nil, card]) func anAnswerWithWordsHasThemUnderItsWords(proposal: AskProposal?) throws {
        let places = try places(in: turn("It isn't on yet.", proposal: proposal))
        #expect(places.thumbs.upperBound < places.opened.lowerBound)
        #expect(places.opened.upperBound < places.footer.lowerBound)
    }

    private func draw(_ turn: AskTurn<UIRow>, rated: Bool, phase: AskProposalPhase?) throws -> NSBitmapImageRep {
        let row = threadRow(
            turn, morph: try drawnNamespace(), offersFeedback: rated, proposalPhase: turn.answer?.proposal == nil ? nil : phase
        ) {
            Color(red: 0, green: 1, blue: 0).frame(height: 10)
        } footer: {
            Color(red: 1, green: 0, blue: 0).frame(height: 10)
        }
        let renderer = ImageRenderer(content: row.frame(width: 360).background(.white).environment(\.colorScheme, .light))
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    /// The rows of pixels a band of red or green covers, from the top.
    private func band(_ picture: NSBitmapImageRep, green: Bool) throws -> ClosedRange<Int> {
        let rows = (0..<picture.pixelsHigh).filter { y in
            guard let ink = picture.colorAt(x: 2, y: y)?.usingColorSpace(.sRGB) else { return false }
            let (this, other) = green ? (ink.greenComponent, ink.redComponent) : (ink.redComponent, ink.greenComponent)
            return this > 0.9 && other < 0.3 && ink.blueComponent < 0.3
        }
        return try #require(rows.first)...(try #require(rows.last))
    }
}

#endif
