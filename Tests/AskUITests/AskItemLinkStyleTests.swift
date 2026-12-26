#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// A host's style that reads the environment itself, with a view that reads it
/// too: what a tile's press effect does.
private struct HostStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, background: isEnabled ? .blue : .orange)
    }

    private struct Look: View {
        let configuration: Configuration
        let background: Color
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            configuration.label
                .padding(12)
                .background(background)
                .border(colorScheme == .dark ? .red : .green, width: 3)
                .opacity(configuration.isPressed ? 0.5 : 1)
        }
    }
}

/// What a host's `style:` makes of an `AskItemLink`.
@Suite("A styled link", .hangBackstop) @MainActor struct AskItemLinkStyleTests {
    private static let label = Text(verbatim: "Rumours").font(.system(size: 20))

    private var link: some View {
        AskItemLink(id: "Rumours", style: HostStyle()) { Self.label }
            .askItemOpener(for: String.self) { _ in }
    }

    /// A button of the host's own in the same style.
    private var button: some View {
        Button {} label: { Self.label.contentShape(.rect) }.buttonStyle(HostStyle())
    }

    private func pixels(_ view: some View) throws -> [UInt8] {
        let image = try #require(ImageRenderer(content: view).cgImage)
        return try #require(image.dataProvider?.data as Data?).map(\.self)
    }

    /// Whether two renders are of one picture. Text drawn twice can differ in
    /// the last bits of a pixel at its edge, so not byte for byte.
    private func isSame(_ one: [UInt8], _ other: [UInt8]) -> Bool {
        one.count == other.count && zip(one, other).allSatisfy { abs(Int($0) - Int($1)) <= 4 }
    }

    /// The style draws the link as it draws a button of the host's own, and
    /// what the style reads of the environment reaches it: whether the link is
    /// disabled, by a property of the style's own, and dark mode, by its view's.
    @Test func theStyleDrawsTheLinkAsItDrawsAButton() throws {
        let enabled = try pixels(link)
        let disabled = try pixels(link.disabled(true))
        let dark = try pixels(link.environment(\.colorScheme, .dark))
        #expect(isSame(enabled, try pixels(button)))
        #expect(isSame(disabled, try pixels(button.disabled(true))))
        #expect(isSame(dark, try pixels(button.environment(\.colorScheme, .dark))))
        #expect(!isSame(enabled, disabled) && !isSame(enabled, dark) && !isSame(disabled, dark))
    }
}

#endif
