#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// How the names an answer's prose links look: the color they are drawn in,
/// and whether they are underlined. A host sets it with
/// `AskScreen.proseLinkLook(_:)`; only a host with an `askItemOpener` has
/// links to draw.
///
/// Every look changes a link's color and underline and nothing else, never
/// its weight or size, so a link that lands while the prose streams moves no
/// glyph (house rule 4).
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskProseLinkLook: Hashable, Sendable {
    /// The platform's, and the default. On iOS and the Mac, where the prose
    /// sits on an opaque ground, the screen's accent, as a link in text is
    /// there, underlined under Button Shapes, Differentiate Without Color and
    /// Increase Contrast. An accent under 4.5:1 on the system's ground, white
    /// or a dark window's gray, is too faint for text, so the links look as
    /// `prose` draws them in that appearance. On visionOS, whose windows are
    /// glass, the system's primary color, always underlined.
    case automatic

    /// The prose's own color, always underlined, on every platform: for a
    /// host whose accent is close to its prose's color, or faint against a
    /// ground of its own. The link's contrast is the prose's, and the underline marks it
    /// without relying on color ("Color", Inclusive color, in the Human
    /// Interface Guidelines). The prose's color is its foreground style, so a
    /// host that sets one above the screen gets its links in it too.
    case prose
}

extension EnvironmentValues {
    /// The look `AskScreen` was handed for its prose's links
    /// (`AskScreen.proseLinkLook(_:)`), which it sets in the environment for
    /// each answer's prose to read (`AskAnswerProse`). The platform's by
    /// default, as it is `AskScreen`'s.
    @Entry var askProseLinkLook: AskProseLinkLook = .automatic
}

#endif
