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

    /// **As tall as the wait row at every text size**, or the turn changes
    /// height as its first words land and the thread moves under them.
    @Test(arguments: [DynamicTypeSize.xSmall, .large, .xxxLarge, .accessibility1, .accessibility5])
    func itIsAsTallAsTheWaitRow(size: DynamicTypeSize) throws {
        struct Row: View {
            @AccessibilityFocusState private var isFocused: Bool
            var body: some View {
                AskThinkingRow(
                    window: AskWaitWindow().advanced(to: "Thinking…").advanced(to: "Reading"), rowsRead: 0, accent: .blue,
                    hasVoiceOver: $isFocused
                ) { Color.blue }
            }
        }
        #expect(try height(AskWaitRowSpace(), at: size) == height(Row(), at: size))
    }
}

#endif
