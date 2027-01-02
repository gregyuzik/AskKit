#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// The composer's field under a hardware keyboard: what return does.
@Suite(.hangBackstop) struct AskComposerTests {
    /// Plain return sends a question, and shift-return keeps its newline
    /// whatever else is going on.
    @Test func returnSendsAndShiftReturnKeepsItsNewline() {
        #expect(AskComposerReturn.of(shift: false, draft: "What's the oldest?", isThinking: false, isComposing: false) == .send)
        #expect(AskComposerReturn.of(shift: true, draft: "What's the oldest?", isThinking: false, isComposing: false) == .newline)
        #expect(AskComposerReturn.of(shift: true, draft: "", isThinking: false, isComposing: false) == .newline)
        #expect(AskComposerReturn.of(shift: true, draft: "What's the oldest?", isThinking: true, isComposing: false) == .newline)
    }

    /// **Taken, not let through.** Let through, a return the composer can't
    /// send would type a newline: into an empty field that is a draft of one
    /// blank line, which the store reads as a question begun and warms a
    /// session for, and under a turn in flight a line break the reader never
    /// meant to type.
    @Test func returnWithNothingToSendTypesNothing() {
        #expect(AskComposerReturn.of(shift: false, draft: "", isThinking: false, isComposing: false) == .nothing)
        #expect(AskComposerReturn.of(shift: false, draft: " \n ", isThinking: false, isComposing: false) == .nothing)
    }

    @Test func returnWhileATurnIsInFlightTypesNothing() {
        #expect(AskComposerReturn.of(shift: false, draft: "", isThinking: true, isComposing: false) == .nothing)
        #expect(AskComposerReturn.of(shift: false, draft: "What's the oldest?", isThinking: true, isComposing: false) == .nothing)
    }

    /// A waiting photo is something to send with the field empty: from a
    /// hardware Return and from the face in a host's slot alike.
    @Test func aWaitingPhotoSendsWithNoWords() {
        #expect(AskComposerReturn.of(shift: false, draft: "", isThinking: false, isComposing: false, hasPhoto: true) == .send)
        #expect(AskComposerReturn.of(shift: false, draft: "", isThinking: true, isComposing: false, hasPhoto: true) == .nothing)
        #expect(AskComposerFaceAction.of(isThinking: false, draft: "", hasPhoto: true) == .send)
        #expect(AskComposerFaceAction.of(isThinking: true, draft: "", hasPhoto: true) == .stop)
        #if os(iOS) || os(macOS)
        #expect(AskComposerCommand(isThinking: false, draft: "", hasPhoto: true, isEnabled: true, actions: AskComposerActions()).sends)
        #expect(!AskComposerCommand(isThinking: false, draft: "", hasPhoto: true, isEnabled: false, actions: AskComposerActions()).sends)
        #endif
    }

    /// The handler takes the key to send or to type nothing, and lets it
    /// through to the field for Shift's newline.
    @Test func sendingAndNothingTakeTheKeyAndANewlineLetsItThrough() {
        #expect(AskComposerReturn.send.result == .handled)
        #expect(AskComposerReturn.nothing.result == .handled)
        #expect(AskComposerReturn.newline.result == .ignored)
    }
}

/// A hardware Return while an input method is composing in the field: typing
/// Japanese, Chinese or Korean, the Return that confirms the conversion
/// (`AskMarkedText`).
@Suite(.hangBackstop) struct AskComposerCompositionTests {
    /// **Composing beats sending.** Taken to send, the Return never reaches
    /// the input method, and the question goes half composed while the
    /// conversion is left in the field.
    @Test func aReturnWhileComposingConfirmsRatherThanSends() {
        let route = AskComposerReturn.of(shift: false, draft: "日本の", isThinking: false, isComposing: true)
        #expect(route == .composing)
        #expect(route.result == .ignored)
    }

    /// **Composing beats nothing to send**, whatever the draft holds. Taken
    /// as nothing to send, the Return that confirms a conversion would be
    /// swallowed, and the conversion couldn't be confirmed from the keyboard.
    /// On iOS SwiftUI's draft holds the marked text too (measured on the 27.2
    /// simulator), so this is the order pinned for a draft that doesn't.
    @Test func aReturnWhileComposingInAnEmptyFieldIsNotSwallowed() {
        #expect(AskComposerReturn.of(shift: false, draft: "", isThinking: false, isComposing: true) == .composing)
        #expect(AskComposerReturn.of(shift: false, draft: " ", isThinking: false, isComposing: true) == .composing)
    }

    /// **Composing beats a turn in flight**, which takes a Return so it types
    /// nothing, and would take the one that confirms the next question's
    /// first word.
    @Test func aReturnWhileComposingUnderATurnInFlightIsNotSwallowed() {
        #expect(AskComposerReturn.of(shift: false, draft: "", isThinking: true, isComposing: true) == .composing)
        #expect(AskComposerReturn.of(shift: false, draft: "日本の", isThinking: true, isComposing: true) == .composing)
    }

    /// Shift-Return is let through whether or not anything is being
    /// composed: to the field for its newline, or to the input method.
    @Test func shiftReturnIsLetThroughWhileComposing() {
        #expect(AskComposerReturn.of(shift: true, draft: "日本の", isThinking: false, isComposing: true).result == .ignored)
        #expect(AskComposerReturn.of(shift: true, draft: "日本の", isThinking: false, isComposing: false) == .newline)
    }

    /// Once the conversion is confirmed, the next Return sends what it
    /// confirmed, as it would have without an input method.
    @Test func theReturnAfterTheConversionSends() {
        #expect(AskComposerReturn.of(shift: false, draft: "日本の首都は", isThinking: false, isComposing: false) == .send)
    }
}

/// A color that follows Increase Contrast, as an asset color with a High
/// Contrast variant does: `standard`, and `increased` where the environment
/// asks for more contrast.
nonisolated private struct AskContrastVariantColor: ShapeStyle, Hashable {
    let standard: Color.Resolved
    let increased: Color.Resolved

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        environment.colorSchemeContrast == .increased ? increased : standard
    }
}

/// How strongly the composer's capsule wears the host's accent.
@Suite(.hangBackstop) struct AskComposerTintTests {
    /// **Worked out on the accent the capsule wears.** An accent with a
    /// High Contrast variant, the system blue in dark mode (#0091FF) and
    /// yellow (#FFD60A) under Increase Contrast: the capsule wears the yellow
    /// there, and at half strength white words on it fall to 3.86:1, so it
    /// gives way to 0.43. Resolved in an environment of its own, given the
    /// appearance and nothing else, the accent was the blue, which keeps half.
    @Test func theCapsulesTintIsWorkedOutOnTheVariantItWears() {
        #if !os(visionOS)
        let accent = Color(AskContrastVariantColor(
            standard: Color.Resolved(red: 0, green: 145 / 255, blue: 1),
            increased: Color.Resolved(red: 1, green: 214 / 255, blue: 10 / 255)
        ))
        var environment = EnvironmentValues()
        environment.colorScheme = .dark
        #expect(AskComposer.tint(for: accent, in: environment) == AskComposer.tint)
        // `colorSchemeContrast` has no public setter: the system sets it.
        environment._colorSchemeContrast = .increased
        #expect(AskComposer.tint(for: accent, in: environment) == 0.43)
        #endif
    }
}

/// What the composer's circle is filled with (`AskSendCircle`).
@Suite(.hangBackstop) struct AskSendCircleTests {
    /// **The accent while it sends or stops, and nothing with the field
    /// empty**, whatever spectrum the host set: the circle has no spectrum to
    /// wear.
    @Test func theSendCircleFillsWithTheAccentOnlyWhileItSendsOrStops() {
        let environment = EnvironmentValues()
        #expect(AskSendFill(accent: .orange, fills: true).resolve(in: environment) == .orange)
        #expect(AskSendFill(accent: .orange, fills: false).resolve(in: environment) == .clear)
    }
}

#if os(iOS) || os(macOS)
/// What the composer hands the menu bar: a value that changes only when Send
/// or Stop turns on or off, so `AskCommands` isn't rebuilt on every keystroke.
@Suite(.hangBackstop) @MainActor struct AskComposerCommandTests {
    /// The composer builds a new value on every pass of its body, with new
    /// closures each time. Handed to the same actions object, it compares
    /// equal, and a call runs the closures handed in last.
    @Test func aNewPassWithTheSameFlagsIsNoChange() {
        let actions = AskComposerActions()
        var sent = ""
        let first = AskComposerCommand(sends: true, stops: false, actions: actions.holding(send: { sent = "first" }, stop: {}))
        let second = AskComposerCommand(sends: true, stops: false, actions: actions.holding(send: { sent = "second" }, stop: {}))
        #expect(first == second)
        first.send()
        #expect(sent == "second")
    }

    /// A flag turning is a change, and so is another composer's object.
    @Test func aFlagOrAnotherComposerIsAChange() {
        let actions = AskComposerActions()
        let sending = AskComposerCommand(sends: true, stops: false, actions: actions)
        #expect(sending != AskComposerCommand(sends: false, stops: false, actions: actions))
        #expect(sending != AskComposerCommand(sends: true, stops: true, actions: actions))
        #expect(sending != AskComposerCommand(sends: true, stops: false, actions: AskComposerActions()))
    }

    /// Send with a question and no turn in flight, Stop with one, as the
    /// circle does.
    @Test func theMenuOffersWhatTheCircleDoes() {
        let actions = AskComposerActions()
        let asking = AskComposerCommand(isThinking: false, draft: "What's the oldest?", isEnabled: true, actions: actions)
        #expect(asking.sends && !asking.stops)
        let blank = AskComposerCommand(isThinking: false, draft: " \n ", isEnabled: true, actions: actions)
        #expect(!blank.sends && !blank.stops)
        let thinking = AskComposerCommand(isThinking: true, draft: "What's the oldest?", isEnabled: true, actions: actions)
        #expect(!thinking.sends && thinking.stops)
    }

    /// **A disabled composer offers the menu nothing**, as its circle and its
    /// shortcuts do nothing. `.disabled` reaches the composer's controls and
    /// not a focused scene value, so ⌘Return still sent from the can't-serve
    /// first screen with a draft in the field, and put a failed thread where
    /// that screen had been.
    @Test func aDisabledComposerOffersNothing() {
        let actions = AskComposerActions()
        let asking = AskComposerCommand(isThinking: false, draft: "What's the oldest?", isEnabled: false, actions: actions)
        #expect(!asking.sends)
        let thinking = AskComposerCommand(isThinking: true, draft: "", isEnabled: false, actions: actions)
        #expect(!thinking.stops)
    }

    /// **The screen hands it up from its store**: Send asks the draft, and is
    /// off where the screen's composer is, on a first screen that can't serve
    /// or in a screen that is disabled.
    @Test func theScreensMenuFollowsItsStore() async {
        let store = makeStore(asker: ScriptedAsker(.init(events: [.answer(.of("An answer."))])))
        await store.refresh()
        let actions = AskComposerActions()
        func command(isEnabled: Bool = true) -> AskComposerCommand {
            AskComposerCommand(store: store, askedFrom: "dune", isEnabled: isEnabled, actions: actions)
        }
        #expect(!command().sends)
        store.draft = "What's the oldest?"
        #expect(command().sends)
        #expect(!command(isEnabled: false).sends)

        store.status.apply(.init(nextTier: nil, unavailability: .deviceNotEligible))
        #expect(store.composerIsDisabled)
        #expect(!command().sends)

        store.status.apply(.init(nextTier: .onDevice))
        command().send()
        #expect(store.turns.map(\.question) == ["What's the oldest?"])
        #expect(command().stops && !command().sends)
        #expect(store.turns.map(\.scope) == ["dune"], "asked from what its screen is over")
        command().stop()
        #expect(!store.isThinking)
        await settle(store)
    }
}
#endif

/// The composer's field as VoiceOver, Voice Control and Full Keyboard Access
/// know it (`AskComposerFieldAccessibility`), on the composer and on its face
/// in the slot.
@MainActor
@Suite(.hangBackstop) struct AskComposerFieldAccessibilityTests {
    private let help = "Ask about your things"
    private let question = "What's the oldest thing I have?"

    /// **The host's hint is still the field's**, read whole after its name,
    /// with a draft or without one, though nothing draws it.
    @Test func theHintIsTheHosts() {
        #expect(AskComposerFieldAccessibility(hint: help, draft: "").hintText == Text(verbatim: help))
        #expect(AskComposerFieldAccessibility(hint: help, draft: question).hintText == Text(verbatim: help))
    }

    /// **An empty field answers to its name alone.** Voice Control answers
    /// to the words on screen, and an empty field shows none: answering to
    /// the hint too, it would answer to words the reader can't see.
    @Test func anEmptyFieldAnswersToItsNameAlone() {
        #expect(AskComposerFieldAccessibility(hint: help, draft: "").inputLabels == [AskComposerWords.yourQuestion])
        #expect(AskComposerFieldAccessibility(hint: help, draft: " \n").inputLabels == [AskComposerWords.yourQuestion])
    }

    /// A draft's opening words lead, then the draft whole and the name.
    @Test func aDraftsWordsLeadTheName() {
        #expect(AskComposerFieldAccessibility(hint: help, draft: question).inputLabels == [
            Text(verbatim: "What's the oldest thing"), Text(verbatim: question), AskComposerWords.yourQuestion
        ])
    }
}

#if os(iOS) || os(visionOS)
/// The composer around UIKit's own text field, measured in a hosting
/// controller. Height alone: `ImageRenderer` draws no UIKit view, and nothing
/// inside glass, so what the field draws is the UI smoke suite's to read
/// (`AskScreenSmokeTests`).
@MainActor
@Suite(.hangBackstop) struct AskComposerUIKitFieldTests {
    /// The composer as a host draws it, the photo button before the field.
    private struct Composer: View {
        let draft: String
        @FocusState var isFocused: Bool

        var body: some View {
            AskComposer(
                draft: .constant(draft), isFocused: $isFocused, placeholder: "Ask about your things",
                accent: .blue, isThinking: false, acceptsAttachments: true,
                onSend: {}, onStop: {}, onAttach: {}
            )
        }
    }

    private func height(draft: String) -> CGFloat {
        UIHostingController(rootView: Composer(draft: draft))
            .sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
    }

    /// **An empty composer is as tall as one with a line typed in it**, so
    /// the first letter moves nothing (house rule 4), and a second line
    /// grows it.
    @Test func anEmptyComposerIsOneLineTall() {
        let empty = height(draft: "")
        #expect(height(draft: "W") == empty)
        #expect(height(draft: "What's the oldest?") == empty)
        #expect(height(draft: "One\nTwo") > empty)
    }
}
#endif

#endif
