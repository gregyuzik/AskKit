#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// The room the first words are given, against the wait row they replace.
@Suite(.hangBackstop) @MainActor struct AskWaitRowSpaceTests {
    private func height(_ view: some View, at size: DynamicTypeSize) throws -> CGFloat {
        let renderer = ImageRenderer(content: view.frame(width: 366).dynamicTypeSize(size))
        renderer.scale = 1
        return CGFloat(try #require(renderer.cgImage).height)
    }

    private struct Row: View {
        @AccessibilityFocusState private var isFocused: Bool
        let phrases: [String]

        var body: some View {
            AskThinkingRow(
                window: phrases.reduce(AskWaitWindow()) { $0.advanced(to: $1) }, rowsRead: 0, accent: .blue,
                hasVoiceOver: $isFocused
            ) { Color.blue }
        }
    }

    nonisolated private static let sizes: [DynamicTypeSize] = [.xSmall, .large, .xxxLarge, .accessibility1, .accessibility5]

    /// **As tall as the wait row at every text size**, or the turn changes
    /// height as its first words land and the thread moves under them. The Mac
    /// draws every size alike, so it is the iOS run that tells.
    @Test(arguments: sizes)
    func itIsAsTallAsTheWaitRow(size: DynamicTypeSize) throws {
        let row = try height(Row(phrases: ["Thinking…", "Reading"]), at: size)
        #expect(try height(AskWaitRowSpace(), at: size) == row)
    }

    /// The line over the live one is kept for the phrase it will hold.
    @Test(arguments: sizes)
    func theWaitRowKeepsItsHeightAsItsSecondPhraseComes(size: DynamicTypeSize) throws {
        let one = try height(Row(phrases: ["Thinking…"]), at: size)
        let two = try height(Row(phrases: ["Thinking…", "Reading"]), at: size)
        #expect(one == two)
    }
}

#endif
