#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI
import Testing

@testable import AskUI

/// The spectrum look (`AskSpectrum`): its palette, what it falls back to, and
/// the caret it draws.
@Suite(.hangBackstop) struct AskSpectrumTests {

    private static let environment = EnvironmentValues()

    /// WCAG 2's relative luminance, from the linear channels and unclamped,
    /// so a Display P3 color outside sRGB keeps its own.
    private static func luminance(_ color: Color) -> Double {
        let resolved = color.resolve(in: environment)
        return 0.2126 * Double(resolved.linearRed) + 0.7152 * Double(resolved.linearGreen)
            + 0.0722 * Double(resolved.linearBlue)
    }

    /// A stop's contrast on white: the worst a caret drawn in it does on a
    /// white page.
    private static func white(on color: Color) -> Double {
        1.05 / (luminance(color) + 0.05)
    }

    private static let cyan = Color(.displayP3, red: 0.30, green: 0.86, blue: 1.0)
    private static let blue = Color(.displayP3, red: 0.24, green: 0.48, blue: 1.0)
    private static let violet = Color(.displayP3, red: 0.56, green: 0.36, blue: 1.0)
    private static let magenta = Color(.displayP3, red: 0.90, green: 0.32, blue: 0.86)
    private static let coral = Color(.displayP3, red: 1.0, green: 0.50, blue: 0.44)

    // MARK: - Aurora

    /// The demo icon's five, in order.
    @Test func auroraIsTheIconsFiveColors() {
        #expect(AskSpectrum.aurora.colors == [Self.cyan, Self.blue, Self.violet, Self.magenta, Self.coral])
    }

    /// **The caret runs from blue to violet**, the two stops that hold best
    /// on white, and every point between holds at least what blue does:
    /// luminance never rises between two stops.
    @Test func aurorasCaretRunsFromBlueToViolet() {
        #expect(AskSpectrum.aurora.fill == [Self.blue, Self.violet])
    }

    /// A caret on a white page holds a graphic's 3:1 with room, wherever it
    /// is in the run.
    @Test func aurorasCaretHoldsWithMarginOnAWhitePage() {
        for stop in AskSpectrum.aurora.fill {
            #expect(Self.white(on: stop) >= 3.8)
        }
    }

    /// Why not all five: cyan is 1.65:1 on white and coral 2.39:1, and
    /// magenta 3.05:1, short of any margin.
    @Test func aurorasEndsFadeIntoAWhitePage() {
        #expect(Self.white(on: Self.cyan) < 1.7)
        #expect(Self.white(on: Self.coral) < 2.4)
        #expect(Self.white(on: Self.magenta) < 3.1)
    }

    // MARK: - Stops

    /// A spectrum the host builds draws its caret in every stop.
    @Test func aHostsSpectrumDrawsItsCaretInEveryStop() {
        let spectrum = AskSpectrum([.red, .blue, .purple])
        #expect(spectrum.colors == [.red, .blue, .purple])
        #expect(spectrum.fill == [.red, .blue, .purple])
    }

    /// **At least two stops, always.** One color is a spectrum of that color
    /// alone, and none is the app's accent color.
    @Test func aSpectrumHasAtLeastTwoStops() {
        #expect(AskSpectrum([.orange]).colors == [.orange, .orange])
        #expect(AskSpectrum([.orange]).fill == [.orange, .orange])
        #expect(AskSpectrum([]).colors == [.accentColor, .accentColor])
    }

    @Test func spectraAreComparedByTheirColors() {
        #expect(AskSpectrum([.red, .blue]) == AskSpectrum([.red, .blue]))
        #expect(AskSpectrum([.red, .blue]) != AskSpectrum([.blue, .red]))
        #expect(Set([AskSpectrum([.red, .blue]), AskSpectrum([.red, .blue]), .aurora]).count == 2)
        // Aurora's caret is its own, so the five built by hand are another
        // spectrum.
        #expect(AskSpectrum([Self.cyan, Self.blue, Self.violet, Self.magenta, Self.coral]) != .aurora)
    }

    // MARK: - What the caret wears

    /// **No spectrum is today's screen**: the accent, at any contrast.
    @Test func noSpectrumIsTheAccent() {
        #expect(AskSpectrumLook.of(accent: .blue, spectrum: nil, contrast: .standard) == .accent(.blue))
        #expect(AskSpectrumLook.of(accent: .blue, spectrum: nil, contrast: .increased) == .accent(.blue))
    }

    @Test func aSpectrumIsWornWhereTheHostSetsOne() {
        let look = AskSpectrumLook.of(accent: .blue, spectrum: .aurora, contrast: .standard)
        #expect(look == .spectrum(.aurora))
    }

    /// Increase Contrast takes the spectrum away, back to the accent.
    @Test func increaseContrastTakesTheSpectrumBackToTheAccent() {
        let look = AskSpectrumLook.of(accent: .blue, spectrum: .aurora, contrast: .increased)
        #expect(look == .accent(.blue))
    }

    /// The caret: the accent's flat dot with no spectrum, and the spectrum's
    /// fill where there is one.
    @Test func theCaretFollowsTheLook() {
        #expect(AskSpectrumLook.of(accent: .blue, spectrum: nil, contrast: .standard).caret == .color(.blue))
        #expect(AskSpectrumLook.of(accent: .blue, spectrum: .aurora, contrast: .standard).caret == .gradient([Self.blue, Self.violet]))
        #expect(AskSpectrumLook.of(accent: .blue, spectrum: .aurora, contrast: .increased).caret == .color(.blue))
    }
}

#endif
