#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
public import SwiftUI

/// An answer's prose.
///
/// **The growing text isn't read aloud, but the element is still there.**
/// VoiceOver re-reading a growing paragraph from the top on every snapshot is
/// unusable, so the value stays empty until the answer lands. Hidden outright,
/// though, the element would leave a VoiceOver reader nothing between their
/// own question and the footer from the first word to the last, after the wait
/// row has gone: nothing saying an answer is on its way.
///
/// So while it is incomplete it is an element that says it is writing, marked
/// `.updatesFrequently` so VoiceOver knows not to hold on to it. The terminal
/// announcement still tells the reader the answer is *ready*.
///
/// **It takes VoiceOver's focus from a wait row that had it as it went**, so a
/// reader who was on the wait row isn't left to wherever the system puts the
/// focus when the first word replaces it (`AskWaitRowHandoff`). The focus on it
/// is held by the thread row, which outlives it, so the wait row that comes
/// back when a turn restarts can take the focus the prose had as it went.
struct AskAnswerProse: View {
    private let attributed: AttributedString
    private let chunks: [AskRevealChunk]
    private let isComplete: Bool
    private let accent: Color
    private let spectrum: AskSpectrum?
    private let takesFocus: Bool
    private let onFocusTaken: () -> Void
    private let onStop: () -> Void
    private let onCopy: () -> Void
    private let links: Links?

    /// The rows the prose names, drawn as links: where each is named, in the
    /// characters of the prose, and the row's title, and what opens the one
    /// at an index, through the host's `askItemOpener`.
    struct Links {
        let spans: [(characters: Range<Int>, title: String)]
        let open: (Int) -> Void
    }

    /// VoiceOver's focus on the prose. Held by `AskThreadRow`, which outlives
    /// it, so it can tell whether the prose had the focus as it went
    /// (`AskWaitRowHandoff`).
    @AccessibilityFocusState.Binding private var isFocused: Bool
    /// Under Increase Contrast the caret is the accent's, spectrum or not
    /// (`AskSpectrumLook`), and the links are underlined.
    @Environment(\.colorSchemeContrast) private var contrast
    /// What else the links' look goes by (`AskProseLinks.look`): the ground
    /// their accent is judged on, and the settings that underline them.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityShowButtonShapes) private var showsButtonShapes
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiatesWithoutColor
    /// The host's look for the links (`AskScreen.proseLinkLook(_:)`).
    @Environment(\.askProseLinkLook) private var linkLook
    /// The app's language, which the paragraphs written in it read in the
    /// direction of (`AskWritingDirection`).
    @Environment(\.locale) private var locale

    /// - Parameters:
    ///   - spectrum: The host's spectrum, which the caret is drawn in.
    ///   - hasVoiceOver: Whether VoiceOver's focus is on the prose, held by
    ///     the caller.
    ///   - takesFocus: Whether the prose takes VoiceOver's focus now that it
    ///     is there: the wait row had it as the first word replaced it.
    ///   - onFocusTaken: Called once the prose has taken it.
    ///   - onStop: Stops the turn while the prose is being written:
    ///     VoiceOver's Magic Tap on it.
    ///   - onCopy: Copies the answer's words: VoiceOver's Copy Answer action
    ///     on it.
    ///   - links: The rows the prose names, or nil to draw it with no links,
    ///     as where the host has no opener.
    init(
        attributed: AttributedString,
        chunks: [AskRevealChunk],
        isComplete: Bool,
        accent: Color,
        spectrum: AskSpectrum? = nil,
        hasVoiceOver: AccessibilityFocusState<Bool>.Binding,
        takesFocus: Bool = false,
        onFocusTaken: @escaping () -> Void = {},
        onStop: @escaping () -> Void = {},
        onCopy: @escaping () -> Void = {},
        links: Links? = nil
    ) {
        self.attributed = attributed
        self.chunks = chunks
        self.isComplete = isComplete
        self.accent = accent
        self.spectrum = spectrum
        _isFocused = hasVoiceOver
        self.takesFocus = takesFocus
        self.onFocusTaken = onFocusTaken
        self.onStop = onStop
        self.onCopy = onCopy
        self.links = links
    }

    /// How the links are drawn, under the host's look: in the accent, the
    /// system's primary color on visionOS's glass, or the prose's own color
    /// (`AskProseLinks.look`).
    private var look: (color: Color?, underlined: Bool) {
        AskProseLinks.look(
            linkLook,
            accent: accent,
            isLight: colorScheme == .light,
            showsButtonShapes: showsButtonShapes,
            differentiatesWithoutColor: differentiatesWithoutColor,
            increasesContrast: contrast == .increased
        )
    }

    /// The prose, each paragraph in the direction of its language
    /// (`AskWritingDirection`), and its links drawn as `look` says.
    private var drawn: AttributedString {
        let directed = AskWritingDirection.directed(attributed, in: locale)
        guard let links else { return directed }
        let look = self.look
        return AskProseLinks.drawn(
            directed, links: links.spans.map(\.characters), color: look.color, underlined: look.underlined
        )
    }

    /// The links' places in the words VoiceOver reads once the answer is
    /// complete (the element's value), for its links rotor.
    private var linkRanges: [Range<String.Index>] {
        guard let links, isComplete else { return [] }
        let words = String(attributed.characters)
        let count = words.count
        return links.spans.compactMap { span in
            guard span.characters.upperBound <= count else { return nil }
            let lower = words.index(words.startIndex, offsetBy: span.characters.lowerBound)
            return lower..<words.index(lower, offsetBy: span.characters.count)
        }
    }

    var body: some View {
        AskStreamingText(
            drawn,
            chunks: chunks,
            showsCaret: !isComplete,
            caret: AskSpectrumLook.of(accent: accent, spectrum: spectrum, contrast: contrast).caret
        )
        // A link with no color of its own takes the prose's through its tint,
        // set here, inside the host's foreground style (`AskProseLinkInk`).
        .modifier(AskProseLinkInk(color: look.color))
        .font(.body)
        .lineSpacing(3)
        // **A link opens its row, and nothing else opens.** Each link's
        // destination is AskKit's token (`AskProseLinks`), taken back here
        // to the row the turn linked there; anything else is discarded,
        // though the parse leaves the prose no other link to tap. On the
        // prose alone, so a link in a host's tile, footer or disclosure goes
        // where the host meant. A tap opens a link with the text selectable,
        // and a long press on one selects its words, with the system's menu
        // and no preview of the token: the demo's
        // `testARowTheProseNamesOpensAsItsTileDoes`, on an iPhone simulator.
        // While a link's words are the selection, a tap on them goes to the
        // selection; a tap on plain prose clears it.
        .environment(\.openURL, OpenURLAction { url in
            guard let links, let index = AskProseLinks.index(of: url), links.spans.indices.contains(index) else {
                return .discarded
            }
            links.open(index)
            return .handled
        })
        // **Selectable, with the system's own menu.** On iOS a long press on
        // the prose selects a word and raises the system's Copy, Look Up and
        // Translate, for that word or a range the reader drags out: the
        // demo's `testAnAnswersProseSelectsWithTheSystemsMenu`, on an iPhone
        // simulator. macOS and visionOS haven't been driven. The prose has
        // no menu of AskKit's: Copy Answer, which copies the whole answer in
        // one tap, is on the question's (`AskQuestionBubble`), and VoiceOver
        // has it here too (below).
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            isComplete
                ? Text("Answer", bundle: #bundle, comment: "VoiceOver label for the answer text in the Ask thread.")
                : Text("Writing answer", bundle: #bundle, comment: "VoiceOver label for an Ask answer that is still arriving.")
        )
        .accessibilityValue(isComplete ? String(attributed.characters) : "")
        .accessibilityAddTraits(isComplete ? [] : .updatesFrequently)
        .accessibilityTextContentType(.narrative)
        .accessibilityIdentifier(AskAccessibility.answer)
        .accessibilityFocused($isFocused)
        // **The question's Copy Answer here too.** A VoiceOver or Switch
        // Control reader who has just heard the answer would otherwise go
        // back up to the question bubble for it (`AskQuestionBubble`).
        .accessibilityActions {
            Button(action: onCopy) { AskQuestionBubble.copyAnswerTitle }
            // **Each link, once the answer is complete,** as an action that
            // opens its row and an entry in VoiceOver's links rotor over the
            // words VoiceOver reads (the value): the element reads as one,
            // so the links inside the text are reached through it. Not while
            // it is written, when its value is empty and it is marked as
            // updating: the actions arrive with the words, as the value does.
            // XCUITest finds each link inside the prose's text on an iPhone
            // simulator; neither these actions nor the rotor have been heard
            // under VoiceOver, which no simulator runs. With no links, the
            // rotor lists none, as the prose has none to list.
            if let links, isComplete {
                // By where each is in the prose, which no two share.
                ForEach(links.spans.enumerated(), id: \.element.characters) { index, span in
                    Button {
                        links.open(index)
                    } label: {
                        Self.openTitle(span.title)
                    }
                }
            }
        }
        .accessibilityRotor(.links, textRanges: linkRanges)
        // **Magic Tap stops the answer being written**, as it does on the wait
        // row (`AskThinkingRow`). Kept on a finished answer, where it does
        // nothing: added and taken away as the answer finished, the action
        // would change the element under VoiceOver's focus at that moment.
        // The Mac has no Magic Tap.
        #if !os(macOS)
        .accessibilityAction(.magicTap) {
            guard !isComplete else { return }
            onStop()
        }
        #endif
        // In a task, once the prose is in the accessibility tree: asked for in
        // the update that inserted it, the focus goes nowhere
        // (`AskThinkingRow`). Not watched under VoiceOver: no simulator runs
        // it.
        .task(id: takesFocus) {
            guard takesFocus else { return }
            isFocused = true
            onFocusTaken()
        }
    }

    /// The action that opens a row the prose names, by the row's title.
    static func openTitle(_ title: String) -> Text {
        Text(
            "Open “\(title)”", bundle: #bundle,
            comment: "VoiceOver action on an Ask answer, opening one of the reader's own items the answer names. The placeholder is the item's title."
        )
    }
}

#endif
