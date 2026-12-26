#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import AskUI

/// What AskUI's quieter text and its menus' symbols draw under the text colors
/// a host sets at its root, read off a render: SwiftUI works `.secondary` out
/// from those, so a style that reads well under no colors can fall under 4.5:1
/// under a host's.
///
/// visionOS draws these on its windows' glass, where the levels are vibrant
/// and a flat render says nothing of them.
@Suite(.hangBackstop) @MainActor struct AskQuietTextTests {
    /// A host's text colors: three levels of green, each far from the others.
    private let first = Color(red: 0.2, green: 1, blue: 0.2)
    private let second = Color(red: 0.1, green: 0.7, blue: 0.1)
    private let third = Color(red: 0.1, green: 0.5, blue: 0.1)

    private let raised = AskContrast.RGB(red: 44 / 255, green: 44 / 255, blue: 46 / 255)
    private let grouped = AskContrast.RGB(red: 242 / 255, green: 242 / 255, blue: 247 / 255)

    // MARK: The menus

    /// **A menu's symbol is one color, whatever a host sets.** Three levels
    /// make a palette of a slashed hand, and UIKit's menu draws a palette in
    /// light mode's colors in dark too.
    @Test func aMenusSymbolIsOneColorUnderAHostsLevels() {
        let hand = Image(systemName: "hand.raised.slash").font(.system(size: 40))
        func colors(_ symbol: some View) -> Set<Bool> {
            let drawn = pixels(of: symbol.foregroundStyle(.red, .blue, .blue), on: .black, isLight: false)
            return Set(drawn.filter { max($0.red, $0.blue) > 0.6 }.map { $0.red > $0.blue })
        }
        #expect(colors(hand) == [true, false], "a palette, which is the fault")
        #expect(colors(hand.askMenuSymbols()) == [true])
    }

    /// **Every menu in AskUI is an `askContextMenu`**, which gives its items
    /// those symbols. What a UIKit menu draws isn't in a render, so the source
    /// is what is read.
    @Test func everyMenuAsksForThem() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/AskUI").standardized
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var menus = 0, bare: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            menus += code.matches(of: /\.askContextMenu\b/).count
            guard file.lastPathComponent != "AskContextMenu.swift" else { continue }
            if code.contains(/\bcontextMenu\s*[({]|\bMenu\s*[({]/) { bare.append(file.lastPathComponent) }
        }
        #expect(bare.isEmpty, "use askContextMenu")
        #expect(menus == 4)
    }

    #if !os(visionOS)
    // MARK: Text

    /// **An earlier chat's date reads in the chats sheet in dark.** A list
    /// draws a button's label in the tint, so `.secondary` there was half of
    /// the tint: 2.07:1 for the system blue on the sheet's row. The title is
    /// the label's color, as in the pane beside the fold, so it stays the
    /// stronger of the two.
    @Test(arguments: [Color.blue, .indigo, .yellow, .red], [true, false])
    func anEarlierChatsDateReadsWhateverTheTint(tint: Color, isLight: Bool) {
        // Of the automatic style, as in the sheet's list, which a render draws in the tint too.
        let row = AskEarlierChatButton(summary: summary) {}
            .tint(tint)
            .frame(width: 240)
        let ground = isLight ? .white : raised
        let title = contrast(of: row, on: ground, isLight: isLight, in: 0..<0.5)
        let date = contrast(of: row, on: ground, isLight: isLight, in: 0.55..<1)
        #expect(date >= AskGlassForeground.text)
        #expect(title > date)
    }

    /// And keeps the levels of a host that sets its own.
    @Test func anEarlierChatsDateIsTheHostsSecondLevel() {
        let row = AskEarlierChatButton(summary: summary) {}
            .frame(width: 240)
            .foregroundStyle(first, second, third)
        #expect(contrast(of: row, on: raised, isLight: false, in: 0..<0.5) > 9)
        let date = contrast(of: row, on: raised, isLight: false, in: 0.55..<1)
        #expect(abs(date - ratio(of: second, on: raised)) < 0.2)
    }

    /// **Text on glass takes the host's second level, not half of its first.**
    /// Styled on the `Text` itself, `.secondary` is half of the first level
    /// whatever second one the host set: 3.6:1 for this green on dark glass.
    @Test func textOnGlassTakesTheHostsSecondLevel() {
        let words = Text(verbatim: "\u{2588}\u{2588}").font(.largeTitle).askGlassText()
        let host = words.foregroundStyle(first, second, third)
        #expect(abs(contrast(of: host, on: raised, isLight: false) - ratio(of: second, on: raised)) < 0.1)
        // With no colors of the host's, the system's secondary, as it was.
        #expect(abs(contrast(of: words, on: raised, isLight: false) - 5.3) < 0.1)
    }

    /// **On a colored ground the quieter text is the color the host gives.**
    /// AskKit's gray is made for white and falls under 4.5:1 on this pink, and
    /// a view can't tell that it is on one. Increase Contrast isn't in a
    /// render: the environment's is read-only.
    @Test(arguments: [true, false])
    func onAHostsGroundTheHostsColorIsDrawn(isLight: Bool) {
        let ground = isLight
            ? AskContrast.RGB(red: 242 / 255, green: 166 / 255, blue: 166 / 255)
            : AskContrast.RGB(red: 120 / 255, green: 60 / 255, blue: 90 / 255)
        let host = isLight ? Color(red: 0.2, green: 0.2, blue: 0.23) : Color(red: 0.95, green: 0.95, blue: 0.97)
        let words = Text(verbatim: "\u{2588}\u{2588}").font(.largeTitle).askDeemphasizedText()
        #expect(contrast(of: words, on: ground, isLight: isLight) < AskGlassForeground.text, "which is the fault")
        let given = contrast(of: words.environment(\.askQuietTextColor, host), on: ground, isLight: isLight)
        #expect(abs(given - ratio(of: host, on: ground)) < 0.1)
        #expect(given >= AskGlassForeground.text)
    }

    /// **The open chat's date reads on its wash of the accent.** The gray that
    /// is 5.31:1 on white and 4.98:1 on a grouped ground falls to 4.46:1 on
    /// the system blue's wash over the second, and to 4.13:1 on navy's.
    @Test(arguments: [(0, 136, 255), (94, 92, 230), (26, 35, 126), (255, 56, 60), (0, 0, 0), (255, 214, 10)])
    func theOpenChatsDateReadsOnItsWash(red: Int, green: Int, blue: Int) {
        let accent = AskContrast.RGB(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
        let strength = AskContrast.deemphasizedStrength(over: AskContrast.Tint(accent, opacity: AskChatsPane.washStrength))
        let gray = AskContrast.deemphasizedLight
        for ground in [AskContrast.RGB.white, grouped] {
            let washed = AskContrast.over(accent, opacity: AskChatsPane.washStrength, ground)
            let date = AskContrast.ratio(AskContrast.over(gray.color, opacity: strength, washed), washed)
            #expect(date >= AskGlassForeground.text)
            #expect(date < AskContrast.ratio(.black, washed) / 2, "still a step below the title")
        }
        #expect(strength >= gray.opacity)
        #expect(AskContrast.deemphasizedStrength(over: nil) == gray.opacity)
    }

    /// **The thumbs are drawn in it too.** In `.secondary` they took no color
    /// from a host, and fell under a glyph's 3:1 on a colored ground.
    @Test func theThumbsTakeTheHostsColor() {
        let ground = AskContrast.RGB(red: 242 / 255, green: 166 / 255, blue: 166 / 255)
        let host = Color(red: 0.2, green: 0.2, blue: 0.23)
        let thumbs = AskFeedbackButtons(selection: nil) { _ in }.environment(\.askQuietTextColor, host)
        #expect(abs(contrast(of: thumbs, on: ground, isLight: true) - ratio(of: host, on: ground)) < 0.2)
    }

    /// The line under "No earlier chats", which the system draws in
    /// `.secondary`: 3.30:1 on a sheet's light ground.
    @Test(arguments: [true, false])
    func theLineUnderNoEarlierChatsReads(isLight: Bool) {
        let ground = isLight ? grouped : AskContrast.screen(isLight: false)
        let view = AskNoChatsView().frame(width: 360, height: 240)
        #expect(contrast(of: view, on: ground, isLight: isLight, in: 0.62..<0.8) >= AskGlassForeground.text)
    }
    #endif

    // MARK: Reading a render

    private var summary: AskThreadSummary {
        AskThreadSummary(
            id: UUID(), title: "What books do I own?", startedAt: nil, updatedAt: .now.addingTimeInterval(-7200), turnCount: 1
        )
    }

    private func ratio(of color: Color, on ground: AskContrast.RGB) -> Double {
        AskContrast.ratio(AskContrast.RGB(color.resolve(in: EnvironmentValues())), ground)
    }

    /// The contrast of the strongest ink in `view` against `ground`, within
    /// `rows`, a share of its height from the top: a letter's edges are
    /// blended, and its strokes are the color it is drawn in.
    private func contrast(
        of view: some View, on ground: AskContrast.RGB, isLight: Bool, in rows: Range<Double> = 0..<1
    ) -> Double {
        pixels(of: view, on: ground, isLight: isLight, in: rows).map { AskContrast.ratio($0, ground) }.max() ?? 0
    }

    private func pixels(
        of view: some View, on ground: AskContrast.RGB, isLight: Bool, in rows: Range<Double> = 0..<1
    ) -> [AskContrast.RGB] {
        let back = Color(red: ground.red, green: ground.green, blue: ground.blue)
        let renderer = ImageRenderer(content: view.background(back).environment(\.colorScheme, isLight ? .light : .dark))
        renderer.scale = 3
        guard let image = renderer.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { raw in
            // `unsafe`: the context draws into `bytes`, sized for it, and only inside this closure.
            let context = unsafe CGContext(
                data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let lines = Int(Double(image.height) * rows.lowerBound)..<Int(Double(image.height) * rows.upperBound)
        return stride(from: lines.lowerBound * image.width * 4, to: lines.upperBound * image.width * 4, by: 4).map {
            AskContrast.RGB(red: Double(bytes[$0]) / 255, green: Double(bytes[$0 + 1]) / 255, blue: Double(bytes[$0 + 2]) / 255)
        }
    }
}

#endif
