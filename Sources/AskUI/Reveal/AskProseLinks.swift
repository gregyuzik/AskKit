#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import SwiftUI

/// A row the prose names, linked where it first names it: the characters of
/// the drawn prose (`AskTurn.parsed`) the link covers, and the row it opens.
nonisolated struct AskProseLink<Row: AskRow>: Equatable, Sendable {
    let characters: Range<Int>
    let row: Row
}

/// The links in an answer's prose: where it names a row the turn read, the
/// first place it names it opens the row, as the row's tile does.
///
/// **AskKit's links, never the model's** (house rule 3). The parse strips
/// every link the model wrote (`AskArrivals.parse`), and these are added
/// after, from the rows the turn read alone. Each one's destination is a
/// token of AskKit's own (`token(_:)`), an index into the turn's links that
/// the prose's own `openURL` action takes back to a row and hands to the
/// host's `askItemOpener`. So nothing the model wrote becomes a destination,
/// and a token that reached any other handler would name nothing there.
///
/// **Found in the drawn text, not the stored source.** The Markdown's marks
/// are gone from it, and so are the marks of the bold taken over beside
/// Chinese and Japanese punctuation (`AskMarkdown.unspacedBold(in:)`), so its
/// offsets are the ones the drawing slices, as the reveal's are
/// (`AskRevealChunk`). Which places name which rows is `mentioned`'s reading
/// (`AskAnswer.mentionSpans(in:among:whileWriting:)`): the longer title wins,
/// a title cut short counts, and a short title counts only as a word.
nonisolated enum AskProseLinks {
    /// The scheme of a link's token.
    static let scheme = "askkit-row"

    /// The destination of the link at `index` among a turn's links.
    static func token(_ index: Int) -> URL {
        // A scheme and digits: always a URL.
        URL(string: "\(scheme):\(index)")!
    }

    /// The index a token names, or nil for any other URL.
    static func index(of url: URL) -> Int? {
        guard url.scheme == scheme else { return nil }
        let rest = url.absoluteString.dropFirst(scheme.count + 1)
        guard !rest.isEmpty, rest.allSatisfy(\.isASCII), let index = Int(rest), index >= 0 else { return nil }
        return index
    }

    /// The links the prose names, given the rows it can name.
    ///
    /// - Parameters:
    ///   - parsed: The prose as drawn (`AskArrivals.parse`).
    ///   - rows: The rows the turn read: `rowsRead` while it is being
    ///     written, its answer's `matches` once it has landed.
    ///   - tiles: The answer's tiles, which choose between two rows of one
    ///     title, or none while the answer is being written.
    ///   - isWriting: Whether more text may still come, so that only a place
    ///     no later text can change is linked.
    /// - Returns: At most one link a row, in the order of the prose, none
    ///   overlapping another. A title two rows share links to the one of them
    ///   the tiles chose, and to neither when the tiles chose both, or none.
    static func links<Row: AskRow>(
        in parsed: AttributedString, rows: [Row], tiles: [Row], isWriting: Bool
    ) -> [AskProseLink<Row>] {
        guard !rows.isEmpty, !parsed.characters.isEmpty else { return [] }
        let spans = AskAnswer<Row>.mentionSpans(in: String(parsed.characters), among: rows, whileWriting: isWriting)
        var links: [AskProseLink<Row>] = []
        var index = spans.startIndex
        while index < spans.endIndex {
            let characters = spans[index].characters
            // The rows named at this one place: one, or every row of one title.
            var sharing: [Row] = []
            while index < spans.endIndex, spans[index].characters == characters {
                sharing.append(spans[index].row)
                index += 1
            }
            let chosen = sharing.count == 1 ? sharing : sharing.filter { row in tiles.contains { $0.id == row.id } }
            guard chosen.count == 1, let row = chosen.first else { continue }
            if let last = links.last, last.characters.overlaps(characters) { continue }
            links.append(AskProseLink(characters: characters, row: row))
        }
        return links
    }

    /// The links a turn keeps once its prose or its rows move: every link it
    /// had over characters `common` left alone, and each of `fresh` that
    /// overlaps none of them and names a row none of them names.
    ///
    /// **Nothing linked is unlinked** (house rule 5). A link stays while the
    /// text under it does, even where a row read later would have claimed
    /// its words had it come first, so a reader's tap target never moves out
    /// from under them. Only a rewrite of the words themselves, which the
    /// reveal draws again as new, takes one away, and the same prose finds
    /// the row's name again a moment later.
    static func merged<Row: AskRow>(
        _ links: [AskProseLink<Row>], unchangedFor common: Int, with fresh: [AskProseLink<Row>]
    ) -> [AskProseLink<Row>] {
        var kept = links.filter { $0.characters.upperBound <= common }
        for link in fresh where !kept.contains(where: {
            $0.characters.overlaps(link.characters) || $0.row.id == link.row.id
        }) {
            kept.append(link)
        }
        return kept.sorted { $0.characters.lowerBound < $1.characters.lowerBound }
    }

    /// Whether the prose sits on glass, where `AskProseLinkLook.automatic`
    /// draws its links in the system's primary color and underlines them:
    /// visionOS, whose windows are glass.
    static var isOnGlass: Bool {
        #if os(visionOS)
        true
        #else
        false
        #endif
    }

    /// What the links are drawn in under `look`, and whether they are
    /// underlined.
    ///
    /// **`.automatic`: the screen's accent where it reads as text**, as a link
    /// in text is on iOS and the Mac, where the prose sits on an opaque
    /// ground. Its color is what marks it, so it is underlined for a reader
    /// who asked for more than color: under Button Shapes, Differentiate
    /// Without Color and Increase Contrast.
    ///
    /// **`.automatic` in an accent under text's 4.5:1: `.prose`'s look.** The
    /// accent is the host's, and one bright enough for a button is often too
    /// faint for words: the system blue is 3.52:1 on white, where dark mode's
    /// is 5.16:1 on the lightest dark screen. Judged on the ground a fill of
    /// the accent is (`AskContrast.screen(isLight:)`), so a host whose own
    /// ground is a color still chooses `.prose` itself.
    ///
    /// **`.automatic` on glass: the system's primary color, always
    /// underlined.** A visionOS window is glass, and Apple's guidance there is
    /// to use color sparingly on it, since color in lightweight text is
    /// harder to see ("Color", visionOS, in the Human Interface Guidelines),
    /// and to keep text the system's white, which contrasts most with the
    /// glass ("Typography", visionOS); the accent's blue in body text read
    /// faintly on the demo's window. With no color of its own, the underline
    /// is what marks the link: "Avoid relying solely on color to … indicate
    /// interactivity" ("Color", Inclusive color). The guidance's other way,
    /// color in bold text, is closed here: bold changes the glyphs' widths,
    /// and a link that lands while the prose streams moves no glyph (house
    /// rule 4). On the Apple Vision Pro simulator, a link drawn in `.primary`
    /// came out the same white as the words beside it, with no hue, where a
    /// custom color could have cost the prose its vibrancy (SwiftUI's
    /// `foregroundStyle(_:)`). `Color.primary` is the system's color for
    /// primary content, not the prose's: under a foreground style a host sets
    /// above the screen, the link keeps the system's white.
    ///
    /// **`.prose`: the prose's own color, always underlined, on every
    /// platform**, for the same reasons, wherever the host's accent is close
    /// to its prose's color or faint against its ground. The prose's color is
    /// its foreground style, which a run of an `AttributedString` can't name
    /// (SwiftUI's attributes take a `Color`, and `Color.primary` is the
    /// system's, as above): so the link has no color of its own, a link in a
    /// `Text` is drawn in its tint, and the prose's tint is its foreground
    /// style's first level (`AskProseLinkInk`).
    ///
    /// - Parameters:
    ///   - look: The host's look (`AskScreen.proseLinkLook(_:)`).
    ///   - accent: The screen's accent.
    ///   - isLight: Whether the prose is drawn in light mode.
    ///   - showsButtonShapes: Whether Button Shapes is on.
    ///   - differentiatesWithoutColor: Whether Differentiate Without Color is.
    ///   - increasesContrast: Whether Increase Contrast is.
    ///   - onGlass: Whether the prose sits on glass (`isOnGlass`).
    /// - Returns: The links' color, or nil for the prose's own, and whether
    ///   they are underlined.
    static func look(
        _ look: AskProseLinkLook,
        accent: Color,
        isLight: Bool,
        showsButtonShapes: Bool,
        differentiatesWithoutColor: Bool,
        increasesContrast: Bool,
        onGlass: Bool = isOnGlass
    ) -> (color: Color?, underlined: Bool) {
        switch look {
        case .automatic where onGlass:
            (.primary, true)
        case .automatic where AskContrast.readsAsText(accent, isLight: isLight):
            (accent, showsButtonShapes || differentiatesWithoutColor || increasesContrast)
        case .automatic, .prose:
            (nil, true)
        }
    }

    /// `parsed` with each of `links` drawn as a link: its token
    /// (`token(_:)`), by its index here, and `color`, or no color of its own
    /// where it is nil (`AskProseLinkInk`), over whatever weight the prose
    /// gave it, underlined where `underlined` (`look`).
    ///
    /// A change of color and underline and nothing else, so a link that
    /// lands while the prose streams moves no glyph (house rule 4):
    /// `AskProseLinkRenderTests` lays the prose out both ways and compares
    /// every line.
    static func drawn(_ parsed: AttributedString, links: [Range<Int>], color: Color?, underlined: Bool) -> AttributedString {
        guard !links.isEmpty else { return parsed }
        var drawn = parsed
        let count = drawn.characters.count
        for (index, characters) in links.enumerated() where characters.upperBound <= count {
            // Taken afresh for each link: a write can move every index taken
            // before it.
            let lower = drawn.characters.index(drawn.startIndex, offsetBy: characters.lowerBound)
            let upper = drawn.characters.index(lower, offsetBy: characters.count)
            drawn[lower..<upper].link = token(index)
            if let color { drawn[lower..<upper].swiftUI.foregroundColor = color }
            if underlined { drawn[lower..<upper].swiftUI.underlineStyle = .single }
        }
        return drawn
    }
}

/// The prose's tint where its links have no color of their own
/// (`AskProseLinks.look`'s nil, under `AskProseLinkLook.prose` or in an accent
/// too faint for text): the first
/// level of the prose's foreground style, so a link, which a `Text` draws in
/// its tint, is drawn in the prose's own color, and so is its underline.
///
/// **Directly on the prose's text, inside any foreground style.** A
/// hierarchical style given to `tint(_:)` maps to the foreground style where
/// the tint is set, not where the text is: set outside a red
/// `foregroundStyle(_:)`, on the Mac, it drew the system's black. The
/// hierarchical `.primary`, not `.foreground`, since a hierarchical style
/// keeps the vibrancy a custom one gives up (SwiftUI's `foregroundStyle(_:)`).
/// `AskProseLinkRenderTests` draws it under a red foreground style.
///
/// **Branched on the color alone, never on whether there are links yet**,
/// which change while the prose streams: the branch is the text's identity,
/// and it moves only as the host's look does, or as light turns to dark under
/// an accent that reads as text in one of them alone. The other looks leave the
/// tint alone rather than passing nil, which resets it to the app's accent
/// in place of the tint a host set above the screen.
struct AskProseLinkInk: ViewModifier {
    /// The links' color (`AskProseLinks.look`), nil for the prose's own.
    let color: Color?

    func body(content: Content) -> some View {
        if color == nil {
            content.tint(HierarchicalShapeStyle.primary)
        } else {
            content
        }
    }
}

#endif
