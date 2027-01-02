#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// The nothing-to-ask first screen's button: its label, in the host's words,
/// and what a tap on it does, such as opening the host's sheet for adding a
/// first item.
///
/// **One value, so the two can't disagree.** A label with no action, or an
/// action with no label, would be a button that does nothing or says
/// nothing, so the screen draws the button exactly when it has one of these
/// (`AskScreen`'s `nothingToAskAction`). The label is the host's own copy,
/// resolved against its own bundle, as `AskBrand`'s strings are.
nonisolated public struct AskNothingToAskAction: Sendable {
    /// The button's label, such as "Add Your First Item": a sentence of the
    /// host's, which wraps rather than leaving its capsule at an
    /// accessibility size.
    public let label: String
    /// What a tap on the button does.
    public let handler: @MainActor () -> Void

    /// A button labelled `label` that runs `handler` when tapped.
    public init(_ label: String, handler: @escaping @MainActor () -> Void) {
        self.label = label
        self.handler = handler
    }
}

/// What the screen shows before anything has been asked.
///
/// Three of them (ready, nothing to ask about, and can't serve), and which one
/// shows is `AskStage.Phase`'s decision, not this view's: a reader who can't
/// be served needs to know that before being told they own nothing.
struct AskFirstScreen<Mark: View>: View {
    private let phase: AskStage.Phase
    private let brand: AskBrand
    /// What the ready screen says under its headline: the host's own line, or
    /// the brand's sentence.
    let sentence: String
    private let starters: [AskStarter]
    /// Whether the domain answers its starters without a model
    /// (`AskDomain.answersWithoutModel`), so the screen that can't serve
    /// keeps them under its reason.
    private let answersWithoutModel: Bool
    /// Whether the screen is making room for its keyboard: what to ask stands
    /// over the composer, and what only informs goes where there is no room
    /// left for the whole of it (`aboutLeaves`).
    private let isMakingRoom: Bool
    /// The height of the window this sits in, or zero before it has been
    /// measured. `AskScreen` reads it (`AskWindowHeightReader`), and
    /// `isSideBySide` says what it decides.
    private let windowHeight: CGFloat
    private let onStarter: (AskStarter) -> Void
    private let nothingToAskAction: AskNothingToAskAction?
    private let onDecline: ((AskStarter) -> Void)?
    /// Opens the list of what the chat can do, or nil in an app with none.
    private let onActions: (() -> Void)?
    private let mark: (Bool) -> Mark

    /// The gap between the mark, the copy, the chips and the disclosure.
    ///
    /// **The same with the keyboard up.** The column is one piece, and the
    /// scroll view it sits in carries it: that move is UIKit's, on the
    /// keyboard's own animation. A gap that closed as the keyboard came would be
    /// SwiftUI's layout inside the scroll view, on a clock of its own. The mark
    /// alone moves inside the column, and UIKit moves that too
    /// (`AskCarried`).
    private static var spacing: CGFloat { 16 }

    @ScaledMetric(relativeTo: .largeTitle) private var markSize: CGFloat = 56
    /// `AskFirstScreenArrangement.shortWindowHeight`, grown with the text,
    /// since the stacked column grows with it.
    @ScaledMetric(relativeTo: .body) private var shortWindowHeight = AskFirstScreenArrangement.shortWindowHeight
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverIsRunning
    /// The room over the starters, were the column at its end, as the screen
    /// puts it for the keyboard. Nil until it has been measured.
    @State private var room: AskFirstScreenRoom?
    /// Where the column goes around a fold across the screen, from
    /// `AskScreen` (`AskFoldSplit`), and `acrossFold` says what this screen
    /// makes of it. Stacked only: side by side, the halves are already either
    /// side of the middle.
    @Environment(\.askFoldSplit) private var foldSplit
    /// The tips' gates as `AskScreen` has settled them: the starter tip shows
    /// only while its own is open (`tryAsking`).
    @Environment(\.askTipGates) private var tipGates
    /// Whether the composer rests in a host's slot over a tab bar along the
    /// bottom, from `AskScreen` (`trimsOverSlot` says what it decides).
    @Environment(\.askFirstScreenIsOverSlot) private var isOverSlot
    /// The space over and under the column, from `AskScreen`.
    @Environment(\.askFirstScreenMargin) private var margin
    /// Which half this view draws where the screen takes both panes beside
    /// iPhone Duo's fold, from `AskScreen` (`AskFirstScreenPart`). Both
    /// everywhere else.
    @Environment(\.askFirstScreenPart) private var part
    /// Where `AskScreen` wants VoiceOver's focus (`AskVoiceOverTarget`): the
    /// headline after New Chat, which this screen takes as it appears.
    @Environment(\.askVoiceOverTarget) private var voiceOverTarget
    /// VoiceOver's focus on the headline, or on the reason that stands in its
    /// place where Ask can't serve.
    @AccessibilityFocusState private var headlineIsFocused: Bool
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    /// Whether what Ask is and what to ask sit side by side rather than one
    /// above the other: where there is width to spare and too little height,
    /// in compact height or in a regular-width window too short for the stack.
    ///
    /// **Stacked, the screen never fits a phone on its side.** It wants about
    /// 525 pt, and an iPhone 18 Pro in landscape has 402 in all. Recorded in a
    /// host app there, stacked: the composer sat over the disclosure, "Try
    /// asking" was behind it, the first starter was behind the tab bar, and
    /// the second was off the screen. A scroll reached them, but the starters
    /// are what the screen is for. iPhone Duo's outer display is the same case
    /// turned, at about 466 pt tall. Side by side on the demo at 874 × 402, the
    /// copy's column is centered at x≈257 and the starters' at x≈617, the bank
    /// running y 124–272 and the disclosure ending at 311, all between the bar
    /// and the composer's top at 330.
    ///
    /// **Compact height, not the orientation or the idiom.** The idiom is
    /// `.phone` on both of the Duo's displays, and the inner one ignores the
    /// orientation, so neither says anything there. The size class is
    /// compact on every iPhone in landscape and on the Duo's outer display
    /// turned. Its inner display is regular both ways and keeps the stack.
    ///
    /// **A short iPad window is regular height, though.** Windowed on an iPad
    /// Pro 13-inch (M5), the demo at 704 × 486, the shortest window iPadOS
    /// allows, still reported regular height. The size class kept the stack
    /// there, and the third starter sat under the composer's glass, as it did
    /// in a host app at the same size. So at regular width the window's height
    /// decides as well, and `AskFirstScreenArrangement.shortWindowHeight` has
    /// the measurements.
    /// Side by side at 704 × 486, both halves clear the bar and the composer.
    ///
    /// **Stacked again at the accessibility sizes**, where half the width
    /// holds a few words a line. The column scrolls there anyway.
    ///
    /// Only where there are starters to put beside the copy. The nothing-to-ask
    /// screen is a mark, a sentence and a button, which fits stacked.
    ///
    /// One layout swapped for another (`halves`), never one view for another,
    /// so turning the phone keeps every chip's identity and the glass group's
    /// morph with it.
    private var isSideBySide: Bool {
        #if os(iOS)
        // A half on its own has nothing to sit beside: the other is in the
        // pane across the fold.
        guard part == .whole else { return false }
        guard AskFirstScreenArrangement.isSideBySide(
            isCompactHeight: verticalSizeClass == .compact,
            isRegularWidth: horizontalSizeClass == .regular,
            windowHeight: windowHeight,
            shortBelow: shortWindowHeight,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        ) else { return false }
        return offersStarters
        #else
        false
        #endif
    }

    /// Whether the screen offers starters: the ready screen with any, and the
    /// one that can't serve while its domain answers them without a model
    /// (`AskDomain.answersWithoutModel`). The nothing-to-ask screen is a
    /// mark, a sentence and at most a button.
    private var offersStarters: Bool {
        switch phase {
        case .ready:
            !starters.isEmpty
        case .cannotServe:
            answersWithoutModel && !starters.isEmpty
        case .nothingToAskAbout, .thread:
            false
        }
    }

    /// The widest the copy gets stacked: a centered paragraph wider than this
    /// reads as a wall.
    private static var stackedWidth: CGFloat { 460 }

    /// The widest the column gets: as wide as the thread's column side by
    /// side, and on visionOS wherever it offers starters, and otherwise
    /// `stackedWidth`. In the wide column the copy stays at `stackedWidth`
    /// (`halves`), and the starters and the disclosure take the rest.
    ///
    /// **Side by side, because half of 460 would leave each side too narrow
    /// for a starter.**
    ///
    /// **On visionOS, so the starters fill rows rather than a column.** Its
    /// chips are at least 60 pt tall (`AskGrowth.touchTarget`) and its type is
    /// larger, so in 460 pt each starter took a row of its own: in a host's
    /// 900 × 700 window, on the Apple Vision Pro simulator, five starters ran
    /// the column past the window's foot. At the reading width, which the
    /// composer under them is as wide as, they took three rows in English and
    /// two in German, and the column and its disclosure fit above the
    /// composer in both. Side by side, as iOS lays out a short window, was the
    /// other way, and fits worse there: each half is 320 pt, so the starters
    /// still take a row each, and a bank of eight, `AskLayout.starterBank` on
    /// visionOS, would want about 550 pt for its chips alone.
    private var columnWidth: CGFloat {
        if isSideBySide { return AskLayout.readingWidth }
        #if os(visionOS)
        if offersStarters { return AskLayout.readingWidth }
        #endif
        return Self.stackedWidth
    }

    /// Whether the half that only informs goes, all but its mark: the screen is
    /// making room for the keyboard, and the half is cut off at the top.
    ///
    /// **It fades as the column slides, and keeps its place in the layout**, so
    /// nothing under it moves by its going. Where the whole column fits over the
    /// keyboard, as on an iPad, the half stays.
    ///
    /// **The mark stays, over the starters**, since it is the host's and the
    /// reader is still on its screen as they type. It stands in the middle of
    /// the room the words leave, and goes with them where that is too little
    /// for it (`AskFirstScreenRoom`).
    ///
    /// Stacked only: side by side, or in a pane of its own beside iPhone Duo's
    /// fold, nothing to ask stands under it. Nor while VoiceOver is running,
    /// for which it is still the top of the screen: New Chat puts VoiceOver's
    /// focus on the headline with the keyboard on its way up. So it never has
    /// to be hidden from VoiceOver, which a modifier here that came and went
    /// would do at a cost: `.accessibilityHidden(false)` brings back the mark
    /// the half hides (`AskAccessibilityHidden.swift`).
    private var aboutLeaves: Bool {
        isMakingRoom && room?.cutsAbout == true && !voiceOverIsRunning && !isSideBySide && part == .whole
    }

    /// How far down the column the mark goes to stand over the starters as the
    /// words leave (`aboutLeaves`).
    private var markOffset: CGFloat {
        room?.markOffset(markSize: markSize, gap: Self.spacing) ?? 0
    }

    /// Whether the mark goes with the words, for want of room.
    private var markLeaves: Bool {
        guard aboutLeaves, let room else { return false }
        return !room.holdsMark(markSize: markSize, gap: Self.spacing)
    }

    /// Whether `phase`'s screen has words of its own to take VoiceOver's focus:
    /// the ready screen's headline, or the reason Ask can't serve. The
    /// nothing-to-ask screen may have no copy (`AskBrand.nothingToAskCopy`).
    static func opensOnWords(_ phase: AskStage.Phase) -> Bool {
        switch phase {
        case .ready, .cannotServe: true
        case .nothingToAskAbout, .thread: false
        }
    }

    /// Whether this view answers the screen's request for VoiceOver's focus on
    /// the headline: the whole column, or the half beside iPhone Duo's fold
    /// that holds the headline, or the reason in its place. The other half leaves it to that one.
    private var takesHeadlineRequest: Bool {
        voiceOverTarget?.wrappedValue == .headline && part != .ask
    }

    /// Whether the side-by-side column lets its sentence go and offers two
    /// starters: on a phone on its side over a host's slot, where the tab bar
    /// and the composer's face leave it too little height for the whole of
    /// either half (`AskFirstScreenArrangement.trimsOverSlot`).
    private var trimsOverSlot: Bool {
        #if os(iOS)
        AskFirstScreenArrangement.trimsOverSlot(
            isSideBySide: isSideBySide,
            isCompactHeight: verticalSizeClass == .compact,
            isOverSlot: isOverSlot
        )
        #else
        false
        #endif
    }

    /// How many starters the bank shows: the screen's bank, or two where the
    /// column is trimmed over a host's slot.
    private var starterBank: Int {
        trimsOverSlot ? AskFirstScreenArrangement.slotStarterBank : AskLayout.starterBank
    }

    /// Whether this screen has two halves to part around iPhone Duo's fold
    /// (`AskFirstScreenArrangement.hasTwoHalves`).
    private var hasTwoHalves: Bool {
        AskFirstScreenArrangement.hasTwoHalves(
            phase: phase,
            answersWithoutModel: answersWithoutModel,
            hasStarters: !starters.isEmpty, offersActions: onActions != nil
        )
    }

    /// The fold across the screen that this column is arranged around, or
    /// nil: side by side, one half on its own in a pane, a screen with no
    /// halves lying flat, and everywhere there is no fold
    /// (`AskFirstScreenArrangement.foldSplit(_:hasTwoHalves:)`).
    private var acrossFold: AskFoldSplit? {
        guard !isSideBySide, part == .whole else { return nil }
        return AskFirstScreenArrangement.foldSplit(foldSplit, hasTwoHalves: hasTwoHalves)
    }

    /// The bend a screen with no two halves keeps clear of, in a tabletop:
    /// what only informs stands in the upper half, and a button in the lower
    /// (`AskFoldSplit` has why). Nil for a screen whose halves part at the
    /// fold instead, and wherever `acrossFold` is.
    private var bend: AskFoldSplit? {
        hasTwoHalves ? nil : acrossFold
    }

    /// What the nothing-to-ask button is filled with, and what its label's
    /// color is judged on: the accent the host handed `AskScreen`, which sets
    /// it in the environment (`askFirstScreenAccent`).
    ///
    /// **One color for both, set on the button.** `.glassProminent` fills
    /// with the environment's tint, which a host can set around the screen,
    /// and nothing public reads a tint back: `TintShapeStyle` resolves to no
    /// color, and nothing documents whether `Color.accentColor` follows a
    /// `.tint`. A label judged on one color over a fill of another could keep
    /// white over a host's green, 2.22:1 on #34C759. Tinted with the color it
    /// is judged on, the fill and the label agree whatever surrounds them, as
    /// the confirmation card's do (`.tint(accent)` beside
    /// `AskOnAccentLabel(accent: accent)`).
    ///
    /// visionOS sets no tint: there the button is a platter with no fill of
    /// the accent (`askGlassButton`), and its label keeps the style's own
    /// color.
    @Environment(\.askFirstScreenAccent) private var actionAccent

    /// Creates the first screen.
    ///
    /// - Parameters:
    ///   - phase: Which screen shows (`AskStage.Phase`). `.thread` draws
    ///     nothing.
    ///   - brand: The host's words: the headline, the sentence, the scope and
    ///     caveat, the disclosure, and the nothing-to-ask copy.
    ///   - sentence: What the ready screen says under its headline, in place
    ///     of the brand's (`AskScreen.firstScreenSentence(_:)`). Nil, the
    ///     default, for the brand's.
    ///   - starters: The questions to offer, of which the first
    ///     `AskLayout.starterBank` show.
    ///   - answersWithoutModel: Whether the screen that can't serve keeps the
    ///     starters under its reason, for a domain that answers them with no
    ///     model (`AskDomain.answersWithoutModel`). False by default.
    ///   - isMakingRoom: Whether the screen makes room for the keyboard: where
    ///     the scroll view this sits in has no room for the whole of what only
    ///     informs, its words fade and the mark moves to the middle of the room
    ///     they leave over the starters.
    ///   - windowHeight: The height of the window this sits in, or zero
    ///     before it is measured, which `isSideBySide` reads.
    ///   - onStarter: What a tap on a starter does, handed the starter.
    ///   - nothingToAskAction: The nothing-to-ask screen's button, its label
    ///     and what it does (`AskNothingToAskAction`). Nil, the default, for
    ///     no button.
    ///   - onDecline: "Don't Suggest This" on a starter, handed the starter.
    ///     Nil for no such action.
    ///   - onActions: What the chip that lists what the chat can do does. Nil,
    ///     the default, for no such chip.
    ///   - mark: The host's mark, handed whether it is lit: lit on the ready
    ///     screen and unlit on the other two (`AskScreen.mark(_:)`). The
    ///     screen hides it from VoiceOver, since it decorates.
    init(
        phase: AskStage.Phase,
        brand: AskBrand,
        sentence: String? = nil,
        starters: [AskStarter],
        answersWithoutModel: Bool = false,
        isMakingRoom: Bool = false,
        windowHeight: CGFloat = 0,
        onStarter: @escaping (AskStarter) -> Void,
        nothingToAskAction: AskNothingToAskAction? = nil,
        onDecline: ((AskStarter) -> Void)? = nil,
        onActions: (() -> Void)? = nil,
        @ViewBuilder mark: @escaping (Bool) -> Mark
    ) {
        self.phase = phase
        self.brand = brand
        self.sentence = sentence ?? brand.firstScreenSentence
        self.starters = starters
        self.answersWithoutModel = answersWithoutModel
        self.isMakingRoom = isMakingRoom
        self.windowHeight = windowHeight
        self.onStarter = onStarter
        self.nothingToAskAction = nothingToAskAction
        self.onDecline = onDecline
        self.onActions = onActions
        self.mark = mark
    }

    var body: some View {
        VStack(spacing: Self.spacing) {
            switch phase {
            case .ready:
                ready
            case .nothingToAskAbout:
                nothing
            case .cannotServe(let why):
                cannotServe(why)
            case .thread:
                EmptyView()
            }
        }
        .frame(maxWidth: columnWidth)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.vertical, margin)
        .coordinateSpace(AskFirstScreenRoom.column)
        .accessibilityElement(children: .contain)
        // **After New Chat, VoiceOver's focus goes to the headline**, the
        // screen's title, rather than wherever the system puts it as the
        // thread it was on goes. Where Ask can't serve, to the reason: the
        // field under it is disabled there, unless the app answers without a
        // model, and heard first it was a dimmed field with no word of why.
        // Where this screen has neither, to the composer's field. The field has
        // keyboard focus too (New Chat focuses it), so the reader hears the
        // headline with the keyboard up.
        .task(id: takesHeadlineRequest) {
            guard takesHeadlineRequest, let voiceOverTarget else { return }
            if Self.opensOnWords(phase) {
                headlineIsFocused = true
                voiceOverTarget.wrappedValue = nil
            } else {
                voiceOverTarget.wrappedValue = .field
            }
        }
    }

    /// The screen's two halves, what only informs and what to ask, stacked or
    /// side by side (`isSideBySide`): what Ask is over its starters, or why it
    /// can't serve over the starters it keeps. Stacked, the gap between them
    /// is the gap inside them, so the column reads as one stack.
    ///
    /// With the keyboard up, the first half fades where there is no room for it
    /// (`aboutLeaves`).
    ///
    /// **Around a fold across the screen** (`split`), the halves part at it:
    /// each is centered in its side, at least as tall as the side, and the gap
    /// between them is the fold. The same two children in the same layout, so
    /// the bend arriving or going moves them without rebuilding them. Only
    /// for a screen with two halves (`hasTwoHalves`). The one that can't
    /// serve with no starters comes through here too, a reason over a
    /// disclosure with nothing between them to part: it keeps its gap, and
    /// `cannotServe` stands the whole of it above a bend.
    ///
    /// **Either side of a fold from top to bottom** (`part`), each half is a
    /// view of its own in its own pane, and this draws the one it is asked
    /// for: `AskScreen` puts what only informs in the leading pane and what
    /// to ask in the conversation's, over the composer.
    ///
    /// - Parameters:
    ///   - isLit: Whether the mark over the first half is lit.
    ///   - about: What only informs, under the mark.
    ///   - ask: What to ask.
    private func halves<About: View, Ask: View>(
        isLit: Bool,
        @ViewBuilder about: () -> About,
        @ViewBuilder ask: () -> Ask
    ) -> some View {
        let split = hasTwoHalves ? acrossFold : nil
        let layout = isSideBySide
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 40))
            : AnyLayout(VStackLayout(spacing: split?.gap ?? Self.spacing))
        return layout {
            if part != .ask {
                // Stacked, never wider than a paragraph should be, in a
                // column the starters may have widened (`columnWidth`).
                VStack(spacing: Self.spacing) {
                    // Over the words, which are all but gone as it reaches them.
                    AskCarried(progress: aboutLeaves ? 1 : 0, offset: markOffset) { hostMark(isLit: isLit) }
                        .opacity(markLeaves ? 0 : isLit ? 1 : 0.4)
                        .animation(AskStage.animation, value: markLeaves)
                        .zIndex(1)
                    aboutWords(about)
                }
                .frame(maxWidth: isSideBySide ? .infinity : Self.stackedWidth)
                .onGeometryChange(for: AskFirstScreenRoom?.self) { AskFirstScreenRoom(about: $0) } action: { room = $0 }
                // Reduce Motion's answer as well: the words fade, and the mark
                // moves less than the column the keyboard carries.
                .animation(AskStage.animation, value: aboutLeaves)
                .frame(minHeight: split?.above)
            }
            if part != .about {
                VStack(spacing: Self.spacing) { ask() }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: split?.below)
            }
        }
    }

    /// The host's mark in its square, lit or not, and hidden from VoiceOver.
    ///
    /// **It decorates, so no host has to remember to hide it.** The headline,
    /// the copy or the reason under it says what the screen is. A mark left
    /// in would be a stop of its own above them, read as "image" or as its
    /// symbol's name. `AskDefaultMark` hides itself as well, and a host's
    /// mark that does is hidden twice, to the same effect.
    private func hostMark(isLit: Bool) -> some View {
        mark(isLit)
            .frame(width: markSize, height: markSize)
            .accessibilityHidden(true)
    }

    /// The words of the half that only informs, which fade as the keyboard comes
    /// where there is no room for them (`aboutLeaves`), before the mark reaches
    /// them (`AskCarriedFade`).
    ///
    /// **While VoiceOver is running, in this view itself.** They never fade then,
    /// and its focus goes to the headline through this view's own state
    /// (`headlineIsFocused`), which a hosting controller's content is outside of.
    @ViewBuilder
    private func aboutWords(@ViewBuilder _ about: () -> some View) -> some View {
        let words = VStack(spacing: Self.spacing) { about() }
        if voiceOverIsRunning {
            words
        } else {
            // Nothing in them takes a tap, so it goes to the column, which puts
            // the keyboard away.
            AskCarried(progress: aboutLeaves ? 1 : 0, fades: true) { words }
                .allowsHitTesting(false)
        }
    }

    private var ready: some View {
        halves(isLit: true) {
            Text(brand.firstScreenHeadline)
                .font(.title2.weight(.semibold))
                // The screen's title, as VoiceOver's headings rotor hears it.
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headlineIsFocused)
            // What Ask is and what it reads, but not over a host's slot on a
            // phone on its side, where the half is too tall with it
            // (`trimsOverSlot`). The caveat stays: it is the line that says Ask
            // can be wrong.
            if !trimsOverSlot {
                Text(sentence)
                    .font(.body)
                    .askDeemphasizedText()
            }
            // Scope and caveat in one line: what Ask reads, and that it can
            // be wrong. Both belong on the first screen and nowhere else: a
            // per-answer disclaimer is noise the reader learns to skip.
            Text(brand.scopeCaveat)
                .font(.footnote)
                .askDeemphasizedText()
        } ask: {
            if !starters.isEmpty || actionsChip != nil {
                whatToAsk(starters)
            }
            disclosure
        }
    }

    /// A mark, a sentence and at most a button: one column, with no two
    /// halves to part. A brand with no `nothingToAskCopy` never gets
    /// here: `AskStage` shows the ready screen in its place.
    ///
    /// **In a tabletop it keeps clear of the bend** (`bend`): the mark and the
    /// sentence, which only inform, centered in the upper half, and the
    /// button, the one thing to tap, centered in the lower. With no button
    /// the lower half is empty, and the column still runs to the foot of what
    /// the bars leave, or the scroll view would center it across the bend it
    /// is there to clear.
    ///
    /// **Frames on the same children, never another child.** The mark and
    /// the sentence are a stack of their own inside the column so the two can
    /// be centered above a bend together; with no bend every frame here is
    /// nil and the gap is the column's 16 pt, so the screen is the column it
    /// was (`AskFirstScreenFoldTests` compares the renders). An empty stack
    /// standing in for a missing button would take that gap for nothing.
    /// And the bend arriving or going moves the column without rebuilding
    /// it, as it does the ready screen's halves.
    private var nothing: some View {
        VStack(spacing: bend?.gap ?? Self.spacing) {
            VStack(spacing: Self.spacing) {
                hostMark(isLit: false)
                if let copy = brand.nothingToAskCopy {
                    Text(copy)
                        .font(.body)
                        .askDeemphasizedText()
                }
            }
            .frame(minHeight: bend?.above)
            if let nothingToAskAction {
                // The label is a host's sentence, not a word, such as "Add
                // Your First Item", and `Button(_:action:)`'s own `Text` is
                // held to one line by the glass style's height, so at an
                // accessibility size it runs straight out of its capsule.
                // Spelled out with room to wrap, the capsule grows instead.
                Button(action: nothingToAskAction.handler) {
                    Text(nothingToAskAction.label)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        #if !os(visionOS)
                        // The style's white, or black where white falls
                        // under 4.5:1 on the accent, and `.primary` in a Mac
                        // window that isn't active (`AskOnAccentLabel`).
                        // visionOS's button isn't filled with the accent.
                        .modifier(AskOnAccentLabel(accent: actionAccent))
                        #endif
                }
                .askGlassButton()
                #if !os(visionOS)
                // Filled with the color its label is judged on, whatever
                // tint the host set around the screen (`actionAccent`).
                .tint(actionAccent)
                #endif
                .accessibilityIdentifier(AskAccessibility.nothingAction)
                .frame(minHeight: bend?.below)
            }
        }
        .frame(minHeight: bend?.whole, alignment: .top)
    }

    /// **The reason is a caption here, not always a wall.**
    ///
    /// An app whose Ask needs a model has nothing to offer a device that can't
    /// run one, and the unlit mark and the reason are the whole screen. An app
    /// that answers some of its own questions without a model
    /// (`AskDomain.answersWithoutModel`), such as one whose own
    /// data answers its starters, keeps its starters and its composer under
    /// the same line, because those chips work. Without that, adopting
    /// Ask would turn a working screen into a dead end on every device without
    /// Apple Intelligence. Its disclosure then says what answers instead, in
    /// its brand's words where it gives them (`AskFirstScreenDisclosure`),
    /// since no tier does.
    ///
    /// **Around iPhone Duo's fold the two are two arrangements.** With its
    /// starters the screen has two halves, the reason and what to ask, and
    /// they part at the fold as the ready screen's do (`halves`). Without
    /// them it only informs, the disclosure included, so in a tabletop the
    /// whole column stands in the upper half and the lower is empty (`bend`):
    /// frames on the column, nil with no bend, so the screen is otherwise the
    /// column it was.
    private func cannotServe(_ why: AskUnavailability) -> some View {
        // Unlit: the mark says the feature is here and not available, which is
        // different from the feature being gone.
        halves(isLit: false) {
            Text(AskError.unavailableMessage(why))
                .font(.body)
                .askDeemphasizedText()
                .accessibilityFocused($headlineIsFocused)
        } ask: {
            let answered = answersWithoutModel ? starters : []
            if !answered.isEmpty || actionsChip != nil {
                whatToAsk(answered)
            }
            disclosure
        }
        .frame(minHeight: bend?.above)
        .frame(minHeight: bend?.whole, alignment: .top)
    }

    /// The chip that lists what the chat can do, after the questions. Not in
    /// the column trimmed for its height (`trimsOverSlot`), whose bar has the
    /// button all the same.
    private var actionsChip: AskChipRow.Action? {
        trimsOverSlot ? nil : onActions.map(AskActionLines.chip)
    }

    private func whatToAsk(_ starters: [AskStarter]) -> some View {
        VStack(spacing: 10) {
            if !starters.isEmpty { tryAsking }
            AskChipRow(
                starters: Array(starters.prefix(starterBank)), kind: .starter,
                alignment: .center, trailing: actionsChip, onTap: onStarter, onDecline: onDecline
            )
        }
        .padding(.top, 4)
    }

    private var tryAsking: some View {
        Text("Try asking", bundle: #bundle, comment: "Heading above the suggested starting questions on the Ask first screen.")
            .font(.footnote.weight(.medium))
            .askDeemphasizedText()
            // A heading over the bank, so the headings rotor lands on the
            // starters from the top of the screen.
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(AskAccessibility.tryAsking)
            // "Don't Suggest This" is behind a long press, so a tip says
            // so (`AskStarterDeclineTip`), only where the chips have the
            // item and only while the screen has the bank uncovered.
            //
            // **A popover on the heading, not on a chip and not drawn
            // in the column.** The chips are glass, and a
            // popover tip on a button in glass never presented (Compact,
            // iPhone Duo and iPhone 18 Pro simulators, 2026-10-31). Drawn
            // as a view in an overlay instead, the tip was a layer
            // visionOS never showed, laid its words over the copy on the
            // Mac and on iPad's wide column, and ran off the top of
            // iPhone Duo's outer display on its side and across the fold
            // in a tabletop (2026-10-31). A popover is the system's to
            // keep on screen, clear of the fold.
            //
            // **Above the heading**, over the copy the reader has read,
            // and clear of the chips whose menu it asks them to open.
            // Outside the heading's identifier, which the popover's
            // anchor would otherwise take (`askPopoverTip`).
            .askPopoverTip(
                AskStarterDeclineTip(),
                isShown: onDecline != nil && tipGates.starterDecline && AskTips.isCurrent(AskStarterDeclineTip()),
                side: .above
            )
    }

    /// One sentence, once, on the first screen. Not a toggle and not a
    /// per-answer disclaimer: the reader is told where their question goes
    /// before they ask one, and on the screen that can't serve, what answers
    /// it instead where the domain does (`AskFirstScreenDisclosure`).
    @ViewBuilder private var disclosure: some View {
        if let line = AskFirstScreenDisclosure(phase: phase, brand: brand, answersWithoutModel: answersWithoutModel) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // Only beside the sentence saying where a tier answers: under
                // a domain's own answers it would say Apple Intelligence
                // answers what it doesn't.
                if line.showsAppleIntelligenceGlyph {
                    Image(systemName: "apple.intelligence")
                        .font(.caption)
                        // Decoration beside a sentence that already says where
                        // a question goes: VoiceOver reading the glyph's name
                        // adds a word, not information. `AskPrivateCloudCard`
                        // hides both of its decorations for the same reason.
                        .accessibilityHidden(true)
                }
                Text(line.text)
                    .font(.caption)
            }
            .askDeemphasizedText()
            .padding(.top, 8)
        }
    }
}

extension EnvironmentValues {
    /// Whether the first screen's composer rests in a host's slot over a tab
    /// bar along the bottom, which `AskScreen` sets in the environment, since
    /// it knows the slot and where the bars are. False everywhere else.
    @Entry var askFirstScreenIsOverSlot = false

    /// The space over and under the first screen's column, which `AskScreen`
    /// sets in the environment. None anywhere else.
    @Entry var askFirstScreenMargin: CGFloat = 0

    /// Which half of the first screen a view draws, which `AskScreen` sets in
    /// the environment where the screen takes both panes beside iPhone Duo's
    /// fold. Both everywhere else.
    @Entry var askFirstScreenPart = AskFirstScreenPart.whole

    /// The accent `AskScreen` was handed, which it sets in the environment for
    /// the nothing-to-ask button to be filled with and judged on
    /// (`AskFirstScreen.actionAccent`). The app's accent everywhere else, as
    /// it is `AskScreen`'s by default.
    @Entry var askFirstScreenAccent: Color = .accentColor
}

#endif
