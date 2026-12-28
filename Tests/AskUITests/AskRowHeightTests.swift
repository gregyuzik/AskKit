#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// A turn's words on a row offered less height than they need, read from
/// `Text.LayoutKey`, so what is judged is the lines SwiftUI laid out.
@MainActor
@Suite(.hangBackstop) struct AskRowHeightTests {

    private final class Drawn {
        var texts: [(lines: Int, isCut: Bool)] = []

        /// Reads each text of `layouts`, drawing nothing.
        func read(_ layouts: Text.LayoutKey.Value) -> Color {
            texts = layouts.map { ($0.layout.count, $0.layout.isTruncated) }
            return .clear
        }
    }

    /// A question and an answer that each wrap in the column.
    private func turn(isWriting: Bool) -> AskTurn<UIRow> {
        var turn = AskTurn<UIRow>(
            question: "Which of my records by Miles Davis is the oldest, and where did I buy it in the first place?",
            origin: .typed
        )
        let words = """
            You own three records by Miles Davis, and the oldest is Kind of Blue, which you bought in Lisbon. \
            The others are Sketches of Spain and Bitches Brew, and they just sit in the hall.
            """
        if isWriting {
            turn.write(words, at: 0)
        } else {
            turn.settle(AskAnswer(text: words, matches: [UIRow("Kind of Blue")]), at: 0)
            // As the store leaves a turn whose words have drawn in.
            turn.chunks = []
        }
        return turn
    }

    private func draw(
        _ row: some View, height: CGFloat? = nil, size: DynamicTypeSize
    ) throws -> (height: CGFloat, texts: [(lines: Int, isCut: Bool)]) {
        let drawn = Drawn()
        let host = row
            .frame(width: 400)
            .frame(height: height)
            .overlayPreferenceValue(Text.LayoutKey.self) { drawn.read($0) }
            .dynamicTypeSize(size)
        let renderer = ImageRenderer(content: host)
        renderer.scale = 1
        return (CGFloat(try #require(renderer.cgImage).height), drawn.texts)
    }

    /// **No text is cut, by a point or by a line**, in an answer being written
    /// or a finished one. With the prose alone fixed, the question lost its
    /// second line. The Mac draws every size alike, so the larger one tells on
    /// the iOS run.
    @Test(arguments: [true, false], [DynamicTypeSize.large, .accessibility3])
    func aRowOfferedTooLittleHeightKeepsEveryLine(isWriting: Bool, size: DynamicTypeSize) throws {
        let row = threadRow(turn(isWriting: isWriting), morph: try drawnNamespace())
        let whole = try draw(row, size: size)
        for short in [0, 1, 30] as [CGFloat] {
            let texts = try draw(row, height: short == 0 ? nil : whole.height - short, size: size).texts
            // The question and the prose, so neither is missed.
            #expect(texts.count { $0.lines > 1 } >= 2, "\(short) pt short: \(texts)")
            #expect(!texts.contains { $0.isCut }, "\(short) pt short: \(texts)")
        }
    }
}

#endif
