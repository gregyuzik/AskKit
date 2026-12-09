#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// The composer's circle as it is drawn, on the composer and on its face in a
/// host's slot alike: filled with the host's accent while a tap on it sends
/// or stops, and a bare glyph on the glass while there is nothing to send.
///
/// **Prominent only with something to send**, as Messages' send button is.
/// With the field empty and no photo waiting, a tap only puts the reader in
/// the field, or puts the keyboard away, so the glyph is drawn as the
/// accessory button's is, on the capsule's tint. A draft, a waiting photo or a
/// turn in flight fills it: the send, or the stop, is then the composer's one
/// primary action, and on Liquid Glass tint marks the primary action only.
///
/// **The accent, never a host's spectrum** (Greg, 2026-12-08: "the color of
/// the send button should be themed better - right now it stands out too
/// much"). The accent is the host's theme, and follows it; a spectrum is the
/// caret's alone (`AskSpectrum`).
///
/// **A fill, not glass.** Tinted glass, `.glassProminent`, is the system's
/// mark for a primary action, but the capsule is already glass, and glass
/// can't sample glass. So the circle is the accent flat (`AskSendFill`).
///
/// **One button whatever it shows.** The fill, the glyph's style and the ring
/// change by value, never by a branch in the view, so the glyph's replace
/// runs and the button stays one element, under VoiceOver's focus and for
/// the smoke suite.
struct AskSendCircle: ViewModifier {
    /// The host's accent, which the circle is filled with.
    let accent: Color
    /// The glass's tint where the glyph stands bare, opacity included: the
    /// capsule's on the composer, the face's wash in the slot.
    let ground: Color
    /// Whether the circle is filled: while a tap on it sends or stops.
    let fills: Bool
    /// The circle's diameter.
    let diameter: CGFloat

    /// Whether the reader has Button Shapes on, which rings the bare glyph
    /// (`AskBareButtonShape`).
    @Environment(\.accessibilityShowBorders) private var showsBorders

    func body(content: Content) -> some View {
        content
            .font(.body.weight(.bold))
            .frame(width: diameter, height: diameter)
            // Bare, a glyph alone, so under Button Shapes a ring, as the
            // accessory button beside it wears. Filled, the fill is its shape.
            .askButtonShapeRing(.circle, showsBorders: showsBorders && !fills)
            // On the fill, white, or black on an accent too light to hold
            // white at 3:1 (`AskOnAccent`). Bare, 3:1 on the glass's tint, as
            // the accessory button is (`AskGlassForeground`). Set outside the
            // ring, which is drawn in it too.
            .foregroundStyle(
                fills
                    ? AnyShapeStyle(AskOnAccent(accent: accent))
                    : AnyShapeStyle(AskGlassForeground(tint: ground, minimum: AskGlassForeground.glyph))
            )
            .background(AskSendFill(accent: accent, fills: fills), in: .circle)
            .contentTransition(.symbolEffect(.replace))
    }
}

extension View {
    /// Draws this glyph as the composer's circle (`AskSendCircle`).
    func askSendCircle(accent: Color, ground: Color, fills: Bool, diameter: CGFloat) -> some View {
        modifier(AskSendCircle(accent: accent, ground: ground, fills: fills, diameter: diameter))
    }
}

/// The send circle's fill: the accent while it sends or stops, and nothing
/// while it doesn't (`AskSendCircle`).
///
/// **The accent flat, not its `gradient`**, since the glyph on it is judged
/// against the accent (`AskOnAccent`). `Color.gradient` lightens the top:
/// rendered, the system blue's top was the accent with about a fifth of white
/// in it, where white holds about 2.8:1 against the accent's 3.52:1. Judged
/// against that top, the system blue's glyph would turn black, unlike the
/// system's own prominent buttons; filled flat, the circle is what the glyph
/// is judged against.
nonisolated struct AskSendFill: ShapeStyle {
    let accent: Color
    let fills: Bool

    func resolve(in environment: EnvironmentValues) -> Color {
        fills ? accent : .clear
    }
}

#endif
