#if os(macOS)

import AppKit
import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// Where the evidence line stands in a turn that puts up a card, read off a
/// render of its row by what the line opens onto, drawn green right under it.
/// The host's footer is drawn red: over the card, and under an answer's words.
///
/// **Not by what changes between two renders**, with the thumbs and without
/// them: one render in 60 drew the card itself another way. The demo's UI tests
/// check that the line and the thumbs stand together
/// (`AskScreenSmokeTests`).
@MainActor
@Suite("The evidence line beside a card", .hangBackstop) struct AskCardOrderTests {
    private nonisolated static let card = AskProposal(title: "Daily Pick", actionLabel: "Turn On")

    private func turn(_ text: String, proposal: AskProposal?) -> AskTurn<UIRow> {
        var turn = AskTurn<UIRow>(question: "Turn on the daily pick.", origin: .typed)
        turn.settle(AskAnswer(text: text, matches: [UIRow("Rumours")], proposal: proposal), at: 0)
        return turn
    }

    /// Where the footer and what the line opens onto stand down the row.
    private func places(
        in turn: AskTurn<UIRow>, phase: AskProposalPhase? = .awaiting
    ) throws -> (footer: ClosedRange<Int>, opened: ClosedRange<Int>) {
        let picture = try draw(turn, phase: phase)
        return (try band(picture, green: false), try band(picture, green: true))
    }

    /// The footer, then the line and the card, then the evidence line and what
    /// it opens onto: the same once the reader has answered the card.
    @Test(arguments: [AskProposalPhase.awaiting, .done(nil), .declined])
    func aCardThatIsTheWholeAnswerHasItUnderIt(phase: AskProposalPhase) throws {
        let places = try places(in: turn("", proposal: Self.card), phase: phase)
        #expect(places.opened.lowerBound - places.footer.upperBound > 60, "The card is between them.")
    }

    /// An answer with words of its own keeps it under its words, with a card
    /// after them or without one.
    @Test(arguments: [nil, card]) func anAnswerWithWordsHasItUnderItsWords(proposal: AskProposal?) throws {
        let places = try places(in: turn("It isn't on yet.", proposal: proposal))
        #expect(places.opened.upperBound < places.footer.lowerBound)
    }

    private func draw(_ turn: AskTurn<UIRow>, phase: AskProposalPhase?) throws -> NSBitmapImageRep {
        let row = threadRow(
            turn, morph: try drawnNamespace(), offersFeedback: true, proposalPhase: turn.answer?.proposal == nil ? nil : phase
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
