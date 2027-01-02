#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI

/// The screen with AskKit's own mark and tiles, a plain evidence line and
/// nothing under the answer, which the modifiers below replace one view at a
/// time.
extension AskScreen
where Mark == AskDefaultMark, Tiles == AskDefaultTiles<Domain.Row>, Disclosure == EmptyView, Footer == EmptyView {
    /// Creates the screen for a conversation, drawing AskKit's own views: its
    /// mark (`AskDefaultMark`), a title card for each row an answer chose
    /// (`AskDefaultTiles`), a plain evidence line and nothing under the
    /// answer.
    ///
    /// The modifiers set the host's views one at a time, and document what
    /// the screen asks of each: `mark(_:)`, `tiles(_:)`,
    /// `evidenceDisclosure(_:)` and `answerFooter(_:)`, as in
    /// `AskScreen(store: store).tiles { rows in … }.answerFooter { turn in … }`.
    /// A value a view's builder captures reaches answers already drawn only
    /// through `buildersDepend(on:)`.
    ///
    /// - Parameters:
    ///   - store: The conversation to show: one for the app, held by the app
    ///     and not by a view (`AskConversationStore` says why).
    ///   - accent: The color the screen tints its own surfaces with: the
    ///     composer, the question bubbles, the reveal's caret, the wait row, a
    ///     proposal's card, the nothing-to-ask screen's button, and the face in
    ///     a host's slot. The app's accent color by default.
    ///   - spectrum: A run of colors for the spectrum look (`AskSpectrum`),
    ///     such as `.aurora`: the reveal's caret in a gradient of it in place
    ///     of the accent. Everything else keeps the accent, the composer's
    ///     send circle included, and so does the caret under Increase
    ///     Contrast. Nil by default, for none.
    ///   - nothingToAskAction: The button on the nothing-to-ask first screen,
    ///     its label and what it does, such as opening the host's sheet for
    ///     adding something (`AskNothingToAskAction`). The button shows
    ///     exactly when this is set; without it the screen shows the brand's
    ///     copy alone.
    ///   - onAttach: What the composer's photo button does: present the host's
    ///     picker, then hand the photo to
    ///     `AskConversationStore.attachPhoto(_:label:reference:)`. The button
    ///     shows only when this is set, the domain accepts photos
    ///     (`acceptsPhotoAttachments`) and there is no `composerAccessory`.
    ///     Unused while `composerAccessory` is set.
    ///   - composerAccessory: The accessory button before the composer's field,
    ///     such as a scan, in place of the photo button. The face in a host's
    ///     slot draws it too. It shows whatever the domain accepts, so the
    ///     photo button passed here (`AskComposerAccessory.photo(_:)`) shows for
    ///     a domain that takes no photos too: pass `onAttach` instead for one
    ///     that shows only where the domain takes them.
    public init(
        store: AskConversationStore<Domain>,
        accent: Color = .accentColor,
        spectrum: AskSpectrum? = nil,
        nothingToAskAction: AskNothingToAskAction? = nil,
        onAttach: (() -> Void)? = nil,
        composerAccessory: AskComposerAccessory? = nil
    ) {
        self.init(
            store: store,
            configuration: AskScreenConfiguration(
                accent: accent, spectrum: spectrum, nothingToAskAction: nothingToAskAction,
                onAttach: onAttach, composerAccessory: composerAccessory
            ),
            mark: { AskDefaultMark(isLit: $0) },
            tiles: { _, rows in AskDefaultTiles(rows: rows, logSubsystem: store.brand.logSubsystem) },
            evidenceDisclosure: { _ in EmptyView() }, answerFooter: { _ in EmptyView() }
        )
    }
}

/// The host's views, set one at a time, so a host spells only the ones it
/// draws: `AskScreen(store: store).tiles { rows in … }.answerFooter { turn in … }`.
/// Each modifier returns the same screen with that one view replaced, and keeps
/// the value `buildersDepend(on:)` named, so they go in any order.
extension AskScreen {
    /// Replaces the host's mark: a view for whether the mark is lit.
    ///
    /// Lit (`true`) on the ready first screen and in the wait row; unlit
    /// (`false`) on the nothing-to-ask and can't-serve first screens, where the
    /// can't-serve screen also dims it to 40% opacity. The screen frames the
    /// mark in a square, 56 pt on a first screen and 26 pt in the wait row, both
    /// scaled with Dynamic Type. Without one, the screen draws `AskDefaultMark`.
    ///
    /// The mark decorates, and VoiceOver passes over it: the first screens
    /// hide it themselves, so VoiceOver doesn't land on it above the headline
    /// and read "image" or the name of its symbol, and the wait row is read as
    /// its line alone, whatever the mark beside it would say. A mark needs
    /// nothing of its own for VoiceOver.
    ///
    /// - Parameter mark: The host's mark, handed whether it is lit.
    /// - Returns: The same screen, drawing this mark.
    public func mark<NewMark: View>(
        @ViewBuilder _ mark: @escaping (Bool) -> NewMark
    ) -> AskScreen<Domain, NewMark, Tiles, Disclosure, Footer> {
        AskScreen<Domain, NewMark, Tiles, Disclosure, Footer>(
            store: store, configuration: configuration,
            mark: mark, tiles: tiles,
            evidenceDisclosure: evidenceDisclosure, answerFooter: answerFooter
        )
    }

    /// Replaces the bank under an answer with the host's tiles, drawn from the
    /// rows it chose.
    ///
    /// Called only for an answer that chose rows. Return an `AskTileGrid` of
    /// the host's tiles, so they come in a tile at a time (house rule 4), each
    /// in an `AskItemLink`, so a tap opens its row.
    ///
    /// - Parameter tiles: The bank, handed the rows the answer chose.
    /// - Returns: The same screen, drawing these tiles.
    public func tiles<NewTiles: View>(
        @ViewBuilder _ tiles: @escaping ([Row]) -> NewTiles
    ) -> AskScreen<Domain, Mark, NewTiles, Disclosure, Footer> {
        self.tiles { _, rows in tiles(rows) }
    }

    /// Replaces the bank under an answer with the host's tiles, handed the
    /// turn as well as the rows it chose: for a tile that says something of the
    /// question, such as a caption for the kind of question it was.
    ///
    /// The rows-only `tiles(_:)` says when the bank is called and what to
    /// return. Read the turn from here, never look it up in the store: two
    /// answers can choose the same rows, so a search of `turns` for them can
    /// find the wrong turn, and a read of `turns` in a builder makes every turn
    /// redraw on every streamed snapshot.
    ///
    /// - Parameter tiles: The bank, handed the turn and the rows its answer
    ///   chose.
    /// - Returns: The same screen, drawing these tiles.
    public func tiles<NewTiles: View>(
        @ViewBuilder _ tiles: @escaping (AskTurn<Row>, [Row]) -> NewTiles
    ) -> AskScreen<Domain, Mark, NewTiles, Disclosure, Footer> {
        AskScreen<Domain, Mark, NewTiles, Disclosure, Footer>(
            store: store, configuration: configuration,
            mark: mark, tiles: tiles,
            evidenceDisclosure: evidenceDisclosure, answerFooter: answerFooter
        )
    }

    /// Replaces the bank under an answer with the host's tiles, handed the
    /// turn, the rows it chose and a way to open a row: the host's
    /// `askItemOpener`, typed by the row's id, for a tile to call rather than
    /// read the environment itself. Otherwise as the `tiles(_:)` handed the
    /// turn.
    ///
    /// `open` is nil where there is nowhere to go: no opener, or one wired for
    /// another id type, which is logged once for each id type. A tile handed
    /// nil stays inert, as `askItemOpener` asks of every tile. The screen's
    /// tiles type is opaque, since the builder is wrapped to hand it `open`.
    ///
    /// - Parameter tiles: The bank, handed the turn, the rows its answer chose
    ///   and how to open one of them.
    /// - Returns: The same screen, drawing these tiles.
    public func tiles<NewTiles: View>(
        @ViewBuilder _ tiles: @escaping (AskTurn<Row>, [Row], ((Row.ID) -> Void)?) -> NewTiles
    ) -> AskScreen<Domain, Mark, some View, Disclosure, Footer> {
        let subsystem = store.brand.logSubsystem
        return self.tiles { turn, rows in
            AskOpeningTiles(turn: turn, rows: rows, logSubsystem: subsystem, tiles: tiles)
        }
    }

    /// Sets what the evidence line's chevron opens: a view beneath the line,
    /// handed the turn, such as the rows the line counts (`AskEvidenceRows`
    /// over `turn.answer?.matches`).
    ///
    /// The line gets its chevron from this view alone, keyed on its type: any
    /// type but `EmptyView` puts a chevron on every evidence line with rows
    /// behind it, a count or the domain's own words
    /// (`AskDomain.evidence(for:)`), whatever the view draws for that turn.
    /// A line saying the answer isn't from the app's data has none, and
    /// neither does a turn the domain gives no line. Each turn's line opens
    /// and closes on its own.
    ///
    /// - Parameter disclosure: The view the chevron opens, handed the turn.
    /// - Returns: The same screen, with a chevron on its evidence lines.
    public func evidenceDisclosure<NewDisclosure: View>(
        @ViewBuilder _ disclosure: @escaping (AskTurn<Row>) -> NewDisclosure
    ) -> AskScreen<Domain, Mark, Tiles, NewDisclosure, Footer> {
        AskScreen<Domain, Mark, Tiles, NewDisclosure, Footer>(
            store: store, configuration: configuration,
            mark: mark, tiles: tiles,
            evidenceDisclosure: disclosure, answerFooter: answerFooter
        )
    }

    /// Sets a callout under every turn, always on show, such as a button the
    /// reader is meant to see.
    ///
    /// It sits below the evidence line and any open disclosure, and above a
    /// proposal's card. It's called for every turn, one still in flight or one
    /// that failed included, so it draws nothing for a turn it has nothing for.
    /// Pieces that use `askArrival` count their steps from 0 and arrive after
    /// the evidence line; a proposal's card arrives on the footer's step 2.
    ///
    /// - Parameter footer: The callout, handed the turn.
    /// - Returns: The same screen, drawing this callout.
    public func answerFooter<NewFooter: View>(
        @ViewBuilder _ footer: @escaping (AskTurn<Row>) -> NewFooter
    ) -> AskScreen<Domain, Mark, Tiles, Disclosure, NewFooter> {
        AskScreen<Domain, Mark, Tiles, Disclosure, NewFooter>(
            store: store, configuration: configuration,
            mark: mark, tiles: tiles,
            evidenceDisclosure: evidenceDisclosure, answerFooter: footer
        )
    }

    /// Names what the host's views draw from besides the turn and rows they
    /// are handed, so a change to it redraws the answers already on screen.
    ///
    /// A finished answer is drawn again only when something it shows changes,
    /// and SwiftUI can't compare the builders, which are closures. So a value a
    /// builder captures, such as a flag in the host's state or a setting,
    /// reaches the answers on screen only when it is part of `value`. Pass every
    /// such value that can change while the screen is up, together in one
    /// `Equatable` value; a second call replaces the first. A change redraws
    /// every turn on the thread. A value that a host's own view reads from an
    /// `@Observable` in its body needs nothing, since that view redraws itself.
    ///
    /// The value reaches the mark, the tiles, the disclosure and the footer as
    /// the thread draws them. The modifiers that set those views keep it, so it
    /// can be named before or after them.
    ///
    /// - Parameter value: Everything the builders capture that can change.
    /// - Returns: The same screen, redrawing its answers when `value` changes.
    public func buildersDepend(on value: some Equatable) -> Self {
        var screen = self
        screen.configuration.buildersToken = AskBuildersToken(value)
        return screen
    }

    /// Sets how the names an answer's prose links look (`AskProseLinkLook`).
    ///
    /// `.automatic`, the default, draws them in the screen's accent on iOS
    /// and the Mac, underlined where the reader's settings ask for more than
    /// color, and as `.prose` does where the accent falls under text's 4.5:1
    /// on white or on a dark window; and in the system's primary color on
    /// visionOS, always underlined. `.prose` draws them in the prose's own
    /// color, always underlined, on every platform: for an accent close to
    /// the prose's color, or faint against a ground of the host's own. The prose has links only where the host sets an
    /// `askItemOpener`. A change redraws the links on screen, and the
    /// modifiers that set the host's views keep it, so it can be named before
    /// or after them.
    ///
    /// - Parameter look: How the links look.
    /// - Returns: The same screen, drawing its prose's links this way.
    public func proseLinkLook(_ look: AskProseLinkLook) -> Self {
        var screen = self
        screen.configuration.proseLinkLook = look
        return screen
    }

    /// Sets the color of the screen's quieter text, for a screen on a ground
    /// of the host's own: the lines under an answer and the thumbs beside them,
    /// the wait's, the first screen's sentences and the chats beside iPhone
    /// Duo's fold.
    ///
    /// Nil, the default, is AskKit's own gray, measured to read at 4.5:1 or
    /// better on white, black and the system's grays (`askDeemphasizedText()`).
    /// On a color it can fall under that, and no view can read what it is drawn
    /// on: choose one that holds 4.5:1 on the hardest ground you draw, in
    /// light and in dark. Increase Contrast draws the primary color whatever
    /// this is, and text on glass and the history sheet, whose ground is the
    /// system's, keep AskKit's. The modifiers that set the host's views keep it,
    /// so it can be named before or after them.
    ///
    /// **visionOS doesn't read it.** The whole screen is on the system's glass
    /// there, which is as light or as dark as the room behind it, so no one color
    /// holds 4.5:1 on it. The quieter text is the system's primary one instead,
    /// whose vibrancy follows the glass.
    ///
    /// - Parameter color: The color, or nil for AskKit's gray.
    /// - Returns: The same screen, drawing its quieter text in `color`.
    public func quietTextColor(_ color: Color?) -> Self {
        var screen = self
        screen.configuration.quietTextColor = color
        return screen
    }

    /// Sets what the ready first screen says under its headline, in place of
    /// the brand's sentence (`AskBrand.firstScreenSentence`).
    ///
    /// The brand is read once, as the store is made. This is for a line that
    /// changes while the app runs, such as what happened since the reader was
    /// last here, and a change to it redraws the screen. Keep it as short as the
    /// brand's: it has the same room, and fades with it while the keyboard
    /// leaves none. The modifiers that set the host's views keep it, so it can be
    /// named before or after them.
    ///
    /// - Parameter sentence: The sentence, in the reader's language, or nil for
    ///   the brand's.
    /// - Returns: The same screen, saying `sentence` on its first screen.
    public func firstScreenSentence(_ sentence: String?) -> Self {
        var screen = self
        screen.configuration.firstScreenSentence = sentence
        return screen
    }

    /// Says what the reader has in front of them as they ask here: for a screen
    /// over a page of the app's, such as a sheet over a book.
    ///
    /// Each question they type goes with `scope`, which
    /// `AskDomain.scopeLine(for:)` puts into words for the model, so "who has
    /// this?" has a "this". The turn keeps it, for Try Again and Edit & Resend.
    /// A question with a scope of its own, one
    /// `AskConversationStore.prefill(_:scope:send:)` left in the composer, goes
    /// with that one until the reader empties the field. A starter, a follow-up
    /// chip and Another pick are questions of their own and take none of it.
    ///
    /// It is this screen's and not the store's: another screen on the same
    /// store, such as the app's Ask tab, asks as before. The modifiers that set
    /// the host's views keep it, so it can be named before or after them.
    ///
    /// - Parameter scope: The app's own id for what is in front of the reader,
    ///   never words from a link, or nil for nothing in particular.
    /// - Returns: The same screen, asking from there.
    public func askedFrom(_ scope: String?) -> Self {
        var screen = self
        screen.configuration.askedFrom = scope
        return screen
    }
}

#endif
