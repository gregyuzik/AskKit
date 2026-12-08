#if os(iOS) || os(macOS) || os(visionOS)

public import SwiftUI

/// A run of colors the Ask screen wears where a host asks for it: the spectrum
/// look, `AskScreen(store:spectrum:)`.
///
/// **One thing wears it, and nothing else: the caret** at the end of an
/// answer being written, drawn in a gradient of it, top leading to bottom
/// trailing, over a soft glow of itself. The composer's glass and its send
/// circle, the question bubbles, the wait row's shimmer and every tint keep
/// the accent. With no spectrum the caret wears the accent too.
///
/// **The send circle wears the accent, never the spectrum** (Greg,
/// 2026-12-08: "the color of the send button should be themed better - right
/// now it stands out too much"). A gradient of a host's colors on the one
/// control a reader comes back to made it the loudest thing on the screen
/// under every theme, where the accent is the theme (`AskSendCircle`).
///
/// **Accessibility.** Under Increase Contrast the caret goes back to the
/// accent. Under Reduce Motion the caret goes, as it does without a spectrum.
///
/// **Isolation.** A value, built and compared on any actor.
nonisolated public struct AskSpectrum: Sendable, Hashable {
    /// The colors, in order, at least two: the caret is drawn in them, except
    /// for `aurora`'s.
    public let colors: [Color]
    /// What the caret is drawn in: `colors`, except for `aurora`, whose ends
    /// a caret on a white page would fade into.
    let fill: [Color]

    /// Creates a spectrum of `colors`, in order.
    ///
    /// Give it two or more. With one, the spectrum is that color alone; with
    /// none, the app's accent color.
    ///
    /// - Parameter colors: The colors, in the order the gradient runs.
    public init(_ colors: [Color]) {
        let stops = Self.twoOrMore(colors)
        self.init(stops, fill: stops)
    }

    /// A spectrum whose caret is drawn in `fill` rather than in all of
    /// `colors`.
    init(_ colors: [Color], fill: [Color]) {
        self.colors = Self.twoOrMore(colors)
        self.fill = Self.twoOrMore(fill)
    }

    /// At least two stops: a gradient needs two ends.
    private static func twoOrMore(_ colors: [Color]) -> [Color] {
        switch colors.count {
        case 0: [.accentColor, .accentColor]
        case 1: colors + colors
        default: colors
        }
    }

    /// The colors of the demo's icon, in Display P3: its glass plates shade
    /// through all five together, from the stack's bottom left corner to its
    /// top right. Cyan, blue, violet, magenta, coral.
    ///
    /// **The caret runs from blue to violet**, two of the five. On a white
    /// page a caret of the blue holds 3.81:1 and of the violet 3.95:1, over
    /// the 3:1 a graphic needs, and no point between them is lighter than the
    /// blue. The others would fall under it: the cyan holds 1.65:1 on white,
    /// the coral 2.39:1 and the magenta 3.05:1. WCAG 2's ratio, from each
    /// color's luminance in P3's own terms.
    public static let aurora = AskSpectrum(
        [cyan, blue, violet, magenta, coral],
        fill: [blue, violet]
    )

    private static let cyan = Color(.displayP3, red: 0.30, green: 0.86, blue: 1.0)
    private static let blue = Color(.displayP3, red: 0.24, green: 0.48, blue: 1.0)
    private static let violet = Color(.displayP3, red: 0.56, green: 0.36, blue: 1.0)
    private static let magenta = Color(.displayP3, red: 0.90, green: 0.32, blue: 0.86)
    private static let coral = Color(.displayP3, red: 1.0, green: 0.50, blue: 0.44)
}

/// What the caret wears: the host's spectrum, or the accent. Read from the
/// screen's options and the reader's contrast setting.
nonisolated enum AskSpectrumLook: Equatable {
    case accent(Color)
    case spectrum(AskSpectrum)

    /// The spectrum where the host set one, and the accent under Increase
    /// Contrast, where a gradient is what the reader asked to be rid of.
    static func of(accent: Color, spectrum: AskSpectrum?, contrast: ColorSchemeContrast) -> Self {
        guard let spectrum, contrast != .increased else { return .accent(accent) }
        return .spectrum(spectrum)
    }

    /// The streaming caret: a dot of the accent, or of the spectrum's fill.
    var caret: AskCaret {
        switch self {
        case .accent(let accent): .color(accent)
        case .spectrum(let spectrum): .gradient(spectrum.fill)
        }
    }
}

#endif
