#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI
import TipKit

/// The id of the 12 pt spacer under the last turn: the scroll target for the
/// follow and for the scroll that brings a new question into view. Scrolled to
/// the bottom edge, it puts the foot just above the composer. A constant, not a
/// turn id: the place both scrolls want outlives every turn. At file scope
/// because `AskScreen` is generic, and a generic type can't hold a static
/// stored property.
private let askThreadFoot = "ask.thread.foot"

/// The id of the thread's `LazyVStack` itself: the pill's scroll target, and
/// an opening chat's.
///
/// **Not the foot, because the foot lives inside the lazy stack and the pill is
/// the one scroll that starts far from it.** A reader far up the thread is out
/// of the stack's built range at the foot, and a `scrollTo` whose target isn't
/// built doesn't end where it lands: SwiftUI keeps the correction pending (a
/// drag doesn't clear it, nor does a later `scrollTo` to a built target) and
/// applies it at the content's next change of height. Traced on an iPhone 17
/// Pro simulator: the pill from the top, a drag up a screen, a card opened in
/// place, and the offset went 149 → 871 → 557 in two frames, throwing the
/// reader back toward a foot they had just left. The stack is always built, so
/// a scroll to its bottom leaves nothing behind: the same sequence held four
/// times on a two-turn thread (at 149, then at 166 three runs running) and at
/// 3259 on an eight-turn one, and the pill still lands with the end of the
/// content at the bottom edge.
///
/// Every instant scroll to the end takes it but two, a resize's and the
/// follow's under Reduce Motion, which start at the foot or near it, where it
/// is built. A glide asks for no id at all (`AskThreadGlide`).
private let askThreadEnd = "ask.thread.end"

/// The Ask screen: the thread, the first screens, the wait row, the chips, the
/// composer and the toolbar.
///
/// **Everything host-specific arrives as a view builder or through `AskBrand`.**
/// The mark, the tiles under an answer, what the evidence line's chevron opens
/// and anything a host wants beneath an answer are the host's; the thread's
/// behavior is not. Holding that line is what lets every host share one
/// screen. It runs through the tiles too: each tile is the host's, and the bank
/// they sit in is `AskTileGrid`.
///
/// **Hosting it.** Show the screen in a `NavigationStack` titled with
/// `store.brand.title`. The screen sets no title of its own. It puts New Chat,
/// History for a domain that keeps its thread, and on iOS Done in the
/// navigation bar (the window's toolbar on the Mac), with the tier caption
/// under the title where the bar has room for a subtitle. Outside a
/// navigation container none of them has anywhere to render. Beside iPhone
/// Duo's fold the chats are a pane of the screen instead of History's list
/// (`AskFoldArrangement`). The generic
/// parameters are the host's domain and the types of the four views the host
/// draws in the screen: the mark, the tiles, the evidence disclosure and the
/// answer footer. `AskScreen(store:)` draws AskKit's own mark and tiles, and
/// the modifiers below it set the host's views one at a time.
///
/// **What it does on its own.** As it appears, the screen reads the saved
/// thread back, delivers any request to focus the composer that was made
/// before it existed, refreshes the store and lets it warm a session once a
/// question begins. As it goes, it releases that session. When the app comes
/// back to the foreground, it refreshes again.
///
/// Layout animates on `AskStage`, and with the keyboard, on the keyboard's own
/// animation (`AskKeyboardReader`). What an answer brings besides its words is
/// drawn in rather than laid out, a piece at a time (`AskArrival`).
public struct AskScreen<Domain: AskDomain, Mark: View, Tiles: View, Disclosure: View, Footer: View>: View {
    /// The host's row type, which the tiles and the other views are handed.
    public typealias Row = Domain.Row

    // What the host hands the screen is internal, not private: each modifier
    // makes the next screen out of it (`AskScreenModifiers.swift`).

    let store: AskConversationStore<Domain>
    /// Everything else the host hands the screen besides its four views, in
    /// one value a modifier carries over whole (`AskScreenConfiguration`).
    var configuration: AskScreenConfiguration
    let mark: (Bool) -> Mark
    /// The bank under an answer. It comes back as one view, so its tiles can
    /// only be brought in one by one from inside it, which is why the bank is
    /// AskKit's `AskTileGrid`.
    ///
    /// Handed the turn with the rows its answer chose. A host that passed the
    /// rows-only builder has it wrapped to leave the turn unread.
    let tiles: (AskTurn<Row>, [Row]) -> Tiles
    /// What the evidence line's chevron opens, and whether the line has one
    /// (`evidenceDisclosure(_:)`).
    let evidenceDisclosure: (AskTurn<Row>) -> Disclosure
    /// Drawn under every turn, always visible: a callout, not a disclosure. A
    /// call to action the reader is meant to see, such as a button, can't sit
    /// behind a chevron.
    let answerFooter: (AskTurn<Row>) -> Footer

    private var accent: Color { configuration.accent }
    private var spectrum: AskSpectrum? { configuration.spectrum }
    private var nothingToAskAction: AskNothingToAskAction? { configuration.nothingToAskAction }
    private var onAttach: (() -> Void)? { configuration.onAttach.map(tips.holding) }
    private var composerAccessory: AskComposerAccessory? {
        configuration.composerAccessory.map {
            AskComposerAccessory(
                systemImage: $0.systemImage, label: $0.label, identifier: $0.identifier,
                action: tips.holding($0.action)
            )
        }
    }
    private var buildersToken: AskBuildersToken? { configuration.buildersToken }

    @FocusState private var isComposerFocused: Bool
    /// This screen's identity to the store, which keeps the warm session each
    /// screen wants apart: one store can stand behind a screen in each of
    /// several windows (`AskConversationStore.prewarm(for:)`).
    @State private var screenID = UUID()
    @State private var follow = AskScrollFollow()
    /// Bumped by the jump pill, so its request reaches the `ScrollViewReader`
    /// proxy, which exists only inside that closure. A counter rather than an
    /// id: the pill always means the end, and tapping it twice for the same
    /// last turn has to move the thread both times.
    @State private var jumpRequest = 0
    /// When the composer is up and when it rests in a host's slot, and what
    /// the focus and the keyboard move with it. This screen tells it both.
    @State private var raise = AskComposerRaise()
    /// Whether the screen's bars are in iPhone Duo's strip at the side of the
    /// display rather than along its top (`AskBarStripReader`). False off
    /// iOS, where there is no strip.
    @State private var barsAreInStrip = false
    /// What this screen does with a host's request for the composer: takes it
    /// in the window the reader is in, and hands it to the window they turn
    /// out to be in.
    @State private var hostFocus = AskHostFocus()
    #if os(iOS) || os(visionOS)
    /// The window this screen is in, where its composer looks for an input
    /// method's marked text (`askScreenWindow`), and which on iOS the
    /// keyboard's reader lays out (`AskKeyboardReader`) and the screen and its
    /// composer's chevron put the keyboard away in (`putKeyboardAway()`): this
    /// screen's and not the key window, which with two scenes up can be
    /// another's. Found by the probe that reads `windowHeight`.
    @State private var screenWindow = AskScreenWindow()
    #endif
    /// The height of the window this screen is in, for the first screen to
    /// arrange itself by (`AskFirstScreen.isSideBySide`). Zero until measured,
    /// and measured on iOS alone, the one platform where the first screen goes
    /// side by side.
    @State private var windowHeight: CGFloat = 0
    /// What iPhone Duo's fold, where it runs through the screen, decides about
    /// the screen's arrangement (`foldArrangement`). Never a fold off iOS
    /// (`AskFold.read(from:)`).
    @State private var foldReading = AskFoldReading.none
    /// Where the first screen goes around a fold across its scroll view, read
    /// from the scroll view itself (`firstScreenFoldSplit` says when it
    /// applies, and to which first screen).
    @State private var foldSplit: AskFoldSplit?
    /// The last fold `foldSplit` read. A keyboard shortens the scroll view until
    /// the fold leaves no room for a half, and the column keeps its halves
    /// under it: it slides up as one piece, as it does with no fold
    /// (`firstScreenFoldSplit`).
    @State private var heldFoldSplit: AskFoldSplit?
    /// Which turns have their evidence rows open. Held on the screen and not
    /// in the row, whose own state doesn't outlive the lazy stack rebuilding
    /// it when it scrolls away and back. A chat opened again opens with them
    /// closed, as every chat opens (`AskShownTurn`).
    @State private var expandedEvidence: Set<AskShownTurn> = []
    /// Whether the thread is moving on this screen's own scroll, until a beat
    /// after the last one (`scrollThreadItself`). The navigation bar holds
    /// open while it is, so only the reader's scroll minimizes it
    /// (`AskNavigationBarMinimization`).
    @State private var threadScrollsItself = false
    /// Counts this screen's own scrolls of the thread, so `threadScrollsItself`
    /// clears a beat after the last of them rather than the first.
    @State private var ownThreadScrolls = 0
    /// The list of chats.
    @State private var chatsSheet = AskPresentation()
    /// The list of what the chat can do.
    @State private var actionsSheet = AskPresentation()
    /// The turn an action the reader chose in the thread comes to, whose form
    /// opens here and in no other window (`AskActionsPresentation`).
    @State private var chosenTurn: UUID?
    /// Whether the bar is showing Done.
    ///
    /// **A mirror of `isComposerFocused`, set inside `withAnimation`.** A
    /// `@FocusState` flip arrives from the system outside any transaction, so
    /// a toolbar item keyed on it appears and disappears with no animation
    /// while the bar's own layout animates around it.
    ///
    /// **A `@State`, and not `AskComposerRaise`'s with the rest.** A host can
    /// have a bar item of its own that comes back as the keyboard goes, as the
    /// demo's domain switch does. Written to a `@State`, Done leaves in an
    /// update after the one that brings the host's item, which slides in beside
    /// it. Written to an `@Observable`, both reach the bar in one, and it
    /// changes the one item for the other in place.
    @State private var showsDoneItem = false
    /// When this screen's tips may show, which the button before the field
    /// holds back from its tap on (`AskTipSurfaces.holding(_:)`).
    @State private var tips = AskTipSurfaces()
    /// Where VoiceOver's focus goes next, until the element it names takes it
    /// (`AskVoiceOverTarget`): the first screen's headline after New Chat,
    /// and the composer's field after Edit & Resend or a tap on the face in a
    /// host's slot.
    @State private var voiceOverTarget: AskVoiceOverTarget?
    /// Whether Delete All Chats, chosen in the history sheet, has left the
    /// headline's request for the sheet to make as it goes: made while the
    /// sheet is still closing, the focus goes nowhere.
    @State private var headlineAwaitsSheet = false
    #if os(iOS) || os(macOS)
    /// What the menu bar's Copy Question, Copy Answer, Edit & Resend and Ask
    /// Again call (`AskNewestTurnCommand`): one object for the screen's life,
    /// so the value handed up compares equal until what it says changes.
    @State private var newestTurnActions = AskNewestTurnActions()
    /// What the menu bar's Earlier Chats calls (`AskListCommand`), one
    /// object for the screen's life as well.
    @State private var historyActions = AskListActions()
    /// What the menu bar's Actions calls.
    @State private var actionsActions = AskListActions()
    #endif
    /// Whether the thread's first turn takes VoiceOver's focus on its wait
    /// row: set as a starter on the first screen is tapped, since the first
    /// screen and the starter with it go as the thread takes their place
    /// (`AskThreadList.firstWaitRowFocus`). Held here because the thread's
    /// rows don't exist yet at the tap.
    @State private var starterFocusesWaitRow = false
    /// The geometry a tapped chip shares with the question it becomes. Held
    /// here because the two ends are in different turns and only the screen
    /// spans both — see `AskChipMorph`.
    @Namespace private var chipMorph

    /// A fold a host asked the screen to arrange itself around on a device
    /// with none (`askSimulatedFold(_:)`): read in place of the device's own.
    @Environment(\.askSimulatedFold) private var simulatedFold
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    /// A host's UI test drawing the screen at rest (`askDrawsAtRest(_:)`).
    @Environment(\.askDrawsAtRest) private var drawsAtRest
    /// Whether the screen moves nothing of its own: under Reduce Motion, where
    /// it already moves nothing (its fades ride an animation of `.none`), and
    /// under `askDrawsAtRest`, which takes that answer without the system's.
    private var reduceMotion: Bool { systemReducesMotion || drawsAtRest }
    @Environment(\.scenePhase) private var scenePhase
    /// What a card's hand-off opens with: an action that opens something is
    /// listed only where the host has one (`offersActions`).
    @Environment(\.askDraftOpener) private var draftOpener
    /// The window's, to tell its own Undo from another window's
    /// (`AskConversationStore.systemUndo`).
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Whether the host rests the composer in its tab bar's slot
    /// (`askComposerSlot`), which keeps this screen's own composer down until
    /// its keyboard is up (`composerRests`).
    @Environment(\.askComposerRestsInSlot) private var composerRestsInSlot
    /// A tap on the face in this window's slot, asking this screen and no
    /// other for the composer (`askComposerSlotFocusRequest`).
    @Environment(\.askComposerSlotFocusRequest) private var slotFocusRequest
    /// Whether this screen's window is the one the reader is in, which takes
    /// a host's request for the composer (`AskHostFocus`).
    ///
    /// **The window's active appearance, not the key window.** With two
    /// windows of the demo side by side on an iPad mini (iOS 27.2), each read
    /// `isKeyWindow` true, its own scene's key window, while this read true in
    /// the window in front alone (UIKit's `activeAppearance`, which SwiftUI
    /// bridges). It moves to a window the reader taps only after the tap's
    /// action has run, which `AskHostFocusHandOver` makes up for. On the Mac
    /// it is AppKit's key window, which a click makes key before its action.
    /// In one window, as on every iPhone, it reads true while the app is in
    /// front, so the screen takes the request as it always has.
    ///
    /// UIKit documents it as the app's being in front on an iPhone and for a
    /// full-screen iPad app, so in iPhone Duo's Split View both windows may
    /// read true (not seen), and on visionOS it wasn't read at all. Wherever
    /// two screens read true, the store gives the request to the first to
    /// claim it, one window and not both
    /// (`AskConversationStore.claimComposerFocus(_:)`). And where none does,
    /// as when the app isn't in front, the request waits for the first window
    /// that comes to the front, rather than going to one picked at random.
    @Environment(\.appearsActive) private var windowAppearsActive
    /// Whether the host has a page of its own pushed over this screen.
    @Environment(\.askItemIsPushed) private var hostPageIsPushed
    /// Whether AskKit has (`askItemDestination`).
    @Environment(\.askItemDestinationIsPushed) private var itemPageIsPushed
    /// Whether anything is pushed over this screen, from the push's own
    /// update, which keeps the navigation bar from minimizing
    /// (`AskNavigationBarMinimization`) and takes the face out of a host's slot
    /// (`AskComposerSlotCover`).
    private var itemIsPushed: Bool { hostPageIsPushed || itemPageIsPushed }
    // A tab bar along the bottom is where the composer has a capsule to line
    // up with: `composerMargin` says what with. iPadOS hangs the bar off the
    // top in regular width and there is nothing below to match, and the Mac
    // has no size class at all. Outside a tab view, compact width stands in
    // for the placement.
    #if os(iOS)
    @Environment(\.tabBarPlacement) private var tabBarPlacement
    /// Where a host's slot hears whether the tab bar runs along the bottom,
    /// which this screen reports from inside its tab
    /// (`AskComposerSlotPolicy.tabBarRunsAlongBottom`).
    /// Set for as long as the host has a slot, whichever tab is up, so the
    /// branch on it never changes under a screen (`withComposer(_:)`).
    @Environment(\.askComposerSlotTabBar) private var slotTabBar
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    // Compact height is a phone on its side, where the first screen never
    // makes room for the keyboard: `firstScreenIsMakingRoom` says why.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    /// The screen for `store` with `configuration` and the host's four views:
    /// where the public initializer and every modifier end up.
    init(
        store: AskConversationStore<Domain>,
        configuration: AskScreenConfiguration,
        mark: @escaping (Bool) -> Mark,
        tiles: @escaping (AskTurn<Row>, [Row]) -> Tiles,
        evidenceDisclosure: @escaping (AskTurn<Row>) -> Disclosure,
        answerFooter: @escaping (AskTurn<Row>) -> Footer
    ) {
        self.store = store
        self.configuration = configuration
        self.mark = mark
        self.tiles = tiles
        self.evidenceDisclosure = evidenceDisclosure
        self.answerFooter = answerFooter
    }

    private var stage: AskStage { store.stage }

    /// Whether the app has a list of what the chat can do.
    private var offersActions: Bool { store.offersActions(opens: draftOpener != nil) }

    /// How the screen sits around iPhone Duo's fold, from the last reading:
    /// two panes where the domain keeps its chats and both sides fit
    /// (`AskFoldArrangement.resolve(fold:width:listsChats:)`).
    private var foldArrangement: AskFoldArrangement {
        foldReading.arrangement(listsChats: store.offersHistory)
    }

    /// Whether a fold is on its way through this screen, reported or not:
    /// the bars in iPhone Duo's strip at regular width, which is its inner
    /// display on its side. The outer display has the strip at compact width,
    /// and the inner display upright has no strip. Until the system reports
    /// the fold, a frame after the scene is active, the screen stands in two
    /// even panes (`AskFoldArrangement.awaitingFold(width:)`).
    private var expectsFold: Bool {
        #if os(iOS)
        barsAreInStrip && horizontalSizeClass == .regular
        #else
        false
        #endif
    }

    /// The reader's chats in the pane beside the fold (`AskChatsPane`), loaded
    /// as the pane appears. A chat opens in the conversation beside it, and
    /// the pane stays.
    private var chatsPane: some View {
        AskChatsPane(
            current: store.currentSummary,
            history: store.history,
            accent: accent,
            onOpen: openChat,
            onDelete: deleteChat,
            onDeleteAll: deleteAllChats
        )
        .task { await store.loadHistory() }
    }

    /// The pane on the leading side of iPhone Duo's fold: the reader's chats,
    /// or the first screen's leading half, what Ask is or why it can't serve,
    /// while they have none and nothing has been asked
    /// (`firstScreenTakesBothPanes`).
    ///
    /// **Nothing until it knows which** (`AskLeadingPane`): before the saved
    /// chats are read, and before the first screen is known where there are
    /// none.
    ///
    /// The change from one to the other is the Stage's, a question asked or
    /// New Chat, or the list's own, a chat deleted, so it rides the Stage's
    /// animation as the conversation beside it does (house rule 4).
    @ViewBuilder
    private var leadingPane: some View {
        Group {
            switch leadingPaneContent {
            case .blank:
                Color.clear
            case .about:
                firstScreenAbout
                    .transition(reduceMotion ? AnyTransition(.opacity) : AnyTransition(.blurReplace))
            case .chats:
                chatsPane
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .none : AskStage.animation, value: stage)
    }

    /// Which of the three the leading pane is (`AskLeadingPane`).
    private var leadingPaneContent: AskLeadingPane {
        AskLeadingPane.resolve(
            firstScreenTakesBothPanes: firstScreenTakesBothPanes,
            chatsAreRead: store.hasRestored,
            hasChats: hasChats,
            firstScreenIsKnown: stage.firstScreenIsKnown
        )
    }

    /// Whether the reader has a chat to list: the one on screen, once a turn
    /// of it has ended, or an earlier one.
    private var hasChats: Bool {
        store.currentSummary != nil || !store.history.isEmpty
    }

    /// The banners, the first screen or the thread, the composer under them
    /// and the pill over them: everything but the reader's chats. Beside
    /// iPhone Duo's fold this is the trailing pane (`AskFoldPanes`), which is
    /// why the composer's bar and the pill ride on it and not on the screen:
    /// on the screen, the bar would inset the chats too.
    ///
    /// The banners scroll in half the height at the accessibility sizes,
    /// where they would otherwise take the thread's (`AskScreenBanners`).
    ///
    /// **Built in `AskFoldPanes`' body, not in this one's**, so what is read
    /// here runs that again and not the screen's modifiers. Internal for the
    /// test of what that is (`AskThreadShapeTests`).
    var conversation: some View {
        withComposer(
            AskScreenBanners {
                AskQuotaNotice(store: store, reduceMotion: reduceMotion)
                AskUnreadableThreadNotice(store: store, reduceMotion: reduceMotion)
            } content: {
                content
            }
            // The root identifier goes here, on the thread, and not on the
            // whole screen. One level out it swallows `ask.send`: the composer
            // rides in a `safeAreaBar`, or beside the thread on visionOS, and
            // an identifier on the view that holds it reaches the composer's
            // contents and overwrites what they set for themselves. Measured
            // on iOS 27, the send button reported `ask.root`, the identifier
            // UI tests find the screen by, so every query for the button
            // matched the screen instead. The thread's own rows kept their
            // identifiers throughout, which hid it until a device was driven.
            .accessibilityIdentifier(AskAccessibility.root)
        )
        #if os(iOS)
        // The window's height, from behind the screen rather than around it:
        // `AskWindowHeightReader` says why the window's and not a SwiftUI one.
        .background {
            AskWindowHeightReader(window: screenWindow) { height in
                windowHeight = height
                // Another window, or this one turned: a fold held from before
                // is no longer where it was (`heldFoldSplit`).
                heldFoldSplit = foldSplit
            }
        }
        .background {
            AskKeyboardReader(window: screenWindow) { isUp in
                raise.keyboardMoved(isUp: isUp, fieldIsFocused: isComposerFocused)
            } barsRose: {
                barsRose()
            }
        }
        .background { AskShakeToUndo() }
        #elseif os(visionOS)
        // For the window alone (`screenWindow`): nothing here goes by its
        // height.
        .background { AskWindowHeightReader(window: screenWindow) { _ in } }
        #endif
        // Below the bar, so the composer is inside the Stage transaction. Above
        // it, the bar's contents are outside every animation scope on the
        // screen, and the send-to-stop `symbolEffect(.replace)`, which needs a
        // transaction to run in, never runs. House rule 4 makes `stage` the one
        // key a turn can reach, and this is also how the composer inherits the
        // Reduce Motion answer rather than restating it.
        .animation(reduceMotion ? .none : AskStage.animation, value: stage)
        // The photo waiting over the composer, which the host hands over in an
        // update with no animation of its own. Out here and not on the photo
        // alone, because the first screen's column moves up for it: animated on
        // the photo, the column was there in one frame, ahead of it. A thread
        // stays where it is.
        .animation(reduceMotion ? .none : AskStage.animation, value: store.pendingPhoto != nil)
        .overlay(alignment: .bottom) {
            AskJumpPill(
                store: store, follow: follow, raise: raise, restsInSlot: composerRestsInSlot, reduceMotion: reduceMotion
            ) {
                jumpRequest += 1
                // The pill goes as it is pressed, and VoiceOver's focus with
                // it, to wherever the system put it.
                voiceOverTarget = .newestTurn
            }
        }
    }

    /// The thread or the first screen with the composer under it: in the
    /// screen's bottom bar, which they scroll under, or on visionOS below
    /// them, so they end at the composer's top.
    ///
    /// **Below on visionOS, because nothing there hides what passes under a
    /// bar.** iOS and the Mac draw an edge effect under one, and visionOS
    /// can't: `scrollEdgeEffectStyle` is unavailable there, and the
    /// composer's capsule is a faint tint on the window's glass
    /// (`askGlass`). In the bar, on the Apple Vision Pro simulator in a
    /// host's 900 × 700 window, the first screen's last starter and its
    /// disclosure printed over the composer's placeholder, and at rest an
    /// answer's tiles sat behind the capsule, legible through it. Below it,
    /// the scroll view's frame ends at the composer's top, and so does what
    /// it draws: a scroll view draws past its frame only into a safe area,
    /// and there is none between the two. Recorded there at
    /// accessibility-extra-large, the thread's text and the first screen's
    /// starters stop at the capsule's top edge. A host's tile drawn on glass
    /// of its own (`glassBackgroundEffect`) ran about 15 pt past it.
    ///
    /// Why not a fade over the bar, as the edge effect is: a mask would draw
    /// the scroll view offscreen, glass and all, and would have to be told
    /// where the bar is in a frame that may or may not reach under it.
    ///
    /// **An inset, not a bar, in a host with a slot.** A `safeAreaBar` keeps a
    /// scroll view at the safe area of a minimized tab bar once the bar has
    /// opened again, where the tab view has a bottom accessory, whatever the
    /// bar holds: the thread's last 56 pt ended under the face, in a plain tab
    /// view with no AskKit in it too, on an iPhone 18 Pro simulator with
    /// iOS 27.3. `safeAreaInset` doesn't. The bar's one difference, Apple says,
    /// is that it extends the scroll view's edge effect, which isn't missed
    /// there: the pictures with the composer over the keyboard were the same
    /// with either, and in an iPad's window, whose composer stands at the
    /// foot, neither drew one. With no slot the composer rests over the tab
    /// bar, and there the inset left what passes between the two sharp.
    @ViewBuilder
    private func withComposer(_ conversation: some View) -> some View {
        #if os(visionOS)
        VStack(spacing: 0) {
            conversation
            composerBar
        }
        #else
        #if os(iOS)
        if slotTabBar == nil {
            conversation.safeAreaBar(edge: .bottom) { composerBar }
        } else {
            conversation.safeAreaInset(edge: .bottom) { composerBar }
                // A trip to an item's page leaves the thread where it was,
                // though the face leaves the slot under the page.
                .modifier(AskSlotSpaceKeeper(
                    composerRests: composerRests, composerIsHeldUp: raise.isHeldUp, itemIsPushed: itemIsPushed
                ))
        }
        #else
        conversation.safeAreaBar(edge: .bottom) { composerBar }
        #endif
        #endif
    }

    public var body: some View {
        // Around iPhone Duo's fold where one runs through the screen: the
        // reader's chats beside the conversation, the first screen's two
        // halves before there are any, or the conversation clear of a bend
        // (`AskFoldArrangement`). Everywhere else the conversation is the
        // whole screen.
        AskFoldPanes(arrangement: foldArrangement, showsHairline: leadingPaneContent == .chats) {
            leadingPane
        } conversation: {
            conversation
        }
        .modifier(AskDrawsSettledTips(tips: tips))
        // Inside the sheet below, whose ground is the system's and not the
        // host's, so the chats there keep AskKit's gray.
        .environment(\.askQuietTextColor, configuration.quietTextColor)
        #if os(visionOS)
        // **A resize takes a popover tip away on visionOS** and nothing
        // brings it back: resized with the starter tip up, the window drew
        // none, at the new size or back at the old one, while TipKit held the
        // tip current and its gate stayed open (Apple Vision Pro simulator,
        // 2026-10-31). So the tips leave as the size changes and come back
        // once it has held, as a gate that closes and opens again does, and
        // not at every step of a resize.
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { _ in
            tips.windowResized()
        }
        #endif
        #if os(iOS)
        // Read in the panes' own space, so the fold's x counts from the
        // screen's leading edge, mirrored right to left, and from the screen's
        // whole width, chats included. A reading that decides nothing new, a
        // keyboard changing the screen's height, writes nothing.
        .onGeometryChange(for: AskFoldReading.self) { [simulatedFold, expectsFold] proxy in
            AskFoldReading(
                fold: AskFold.read(from: proxy, simulated: simulatedFold),
                width: proxy.size.width, expectsFold: expectsFold
            )
        } action: { reading in
            foldReading = reading
        }
        #endif
        .toolbar {
            AskScreenToolbar(
                hasTurns: store.hasTurns, isTyping: showsDoneItem,
                showsHistory: AskHistoryItem.shows(
                    offersHistory: store.offersHistory, listsChats: foldArrangement.listsChats,
                    isTyping: showsDoneItem, barsAreInStrip: barsAreInStrip
                ),
                showsActions: offersActions,
                onDone: putKeyboardAway, onHistory: openHistory, onActions: openActions,
                onNewChat: { withAnimation(reduceMotion ? .none : AskStage.animation) { store.startOver(from: screenID) } }
            )
        }
        #if os(iOS) || os(macOS)
        // What the menu bar's items act on (`AskCommands`), for the window this
        // screen is in, with Send and Stop for its question bar.
        .modifier(AskMenuValues(
            store: store, askedFrom: configuration.askedFrom,
            // The newest turn's: flags from the thread's shape, which this
            // body reads already, and closures that look the turn up as they
            // run (`AskNewestTurn`), so the value changes as a turn arrives or
            // writes its first word, and not with every word.
            newestTurn: AskNewestTurnCommand(
                store: store,
                actions: newestTurnActions.holding(
                    copy: { AskNewestTurn.question(in: store).map(copy) },
                    copyAnswer: { AskNewestTurn.answer(in: store).map(copy) },
                    // As the bubble's Edit & Resend: the reader goes to the
                    // field with the question, VoiceOver's focus included.
                    edit: { AskNewestTurn.turn(in: store).map(editAndResend) },
                    askAgain: {
                        AskQuestionMenuTip().invalidate(reason: .actionPerformed)
                        AskNewestTurn.askAgain(in: store)
                    }
                )
            ),
            // Earlier Chats, this window's list.
            history: AskListCommand(
                offersHistory: store.offersHistory, listsChats: foldArrangement.listsChats,
                actions: historyActions.holding(show: openHistory)
            ),
            actions: AskListCommand(isOffered: offersActions, actions: actionsActions.holding(show: openActions))
        ))
        #endif
        // The screen's own scroll lets the bar go a beat after its last step
        // (`AskScrollFollow.barHoldAfterAScroll`), a glide's once it arrives.
        // On the screen and not the thread, so a thread that goes mid-scroll,
        // as New Chat takes it, can't leave the bar held open.
        .task(id: [ownThreadScrolls, follow.isGliding ? 1 : 0]) {
            guard threadScrollsItself, !follow.isGliding else { return }
            try? await Task.sleep(for: .seconds(AskScrollFollow.barHoldAfterAScroll))
            guard !Task.isCancelled else { return }
            threadScrollsItself = false
        }
        #if os(iOS)
        .modifier(AskScreenBars(
            follow: follow, showsDoneItem: showsDoneItem, itemIsPushed: itemIsPushed,
            threadScrollsItself: threadScrollsItself, barsAreInStrip: $barsAreInStrip
        ))
        #endif
        // **The headline takes VoiceOver's focus once the sheet has gone.**
        // Delete All Chats closes the sheet as it empties the thread, and a
        // focus set while a sheet is still on screen goes nowhere: the request
        // was spent behind it, and the focus went back wherever the system put
        // it as the sheet went (`headlineAwaitsSheet`).
        .askSheet(chatsSheet) {
            guard headlineAwaitsSheet else { return }
            headlineAwaitsSheet = false
            voiceOverTarget = .headline
        } content: {
            AskThreadHistorySheet(
                current: store.currentSummary,
                history: store.history,
                onOpen: openChat,
                onDelete: deleteChat,
                onDeleteAll: {
                    headlineAwaitsSheet = true
                    deleteAllChats()
                }
            )
            // Set again here: the sheet is presented from outside the
            // modifier that sets it for the screen.
            .modifier(AskDrawsSettledTips(tips: tips))
        }
        .modifier(AskActionsPresentation(
            store: store, sheet: actionsSheet, chosenTurn: $chosenTurn, voiceOverTarget: $voiceOverTarget
        ))
        #if !os(macOS)
        .environment(\.askScreenWindow, screenWindow)
        #endif
        // Under the title beside iPhone Duo's bar strip as well, where the
        // title stands over the content, so it needs no `barsAreInStrip`
        // (`AskTierCaption` has what was seen).
        .askTierCaption(store.captionTier)
        .task {
            await store.restoreIfNeeded()
            // Not for a screen already gone, which would spend a host's
            // request for the composer on a field that isn't there, leaving
            // none for the screen the reader comes back to.
            guard !Task.isCancelled else { return }
            // After a suspension, so the field is in the hierarchy to take it:
            // a request made before this screen existed is still waiting.
            deliverComposerFocus(hostFocus.screenIsReady(isInFront: windowAppearsActive, store: store))
            // Arms the warm session too, rather than making one: it is made as
            // a question begins, since a warm session on Private Cloud Compute
            // costs a request of the reader's daily quota.
            await store.refresh(warmingFor: screenID)
        }
        .modifier(AskSlotReports(
            raise: raise, accent: accent, accessory: slotFaceAccessory, askedFrom: configuration.askedFrom,
            itemIsPushed: itemIsPushed,
            foldNarrowsConversation: foldArrangement.narrowsConversation, reduceMotion: reduceMotion
        ))
        // Where this begins the reader's visit, the tips hear of it
        // (`AskVisits`).
        .onAppear { AskTips.screenAppeared(screenID) }
        .modifier(AskTipsSettle(
            store: store, tips: tips, follow: follow, raise: raise,
            // The list of actions covers the screen as a pushed page does, and
            // a list still to come up waits for a tip to go.
            itemIsPushed: itemIsPushed || actionsSheet.isWanted || chatsSheet.isWaiting,
            chatsSheetIsUp: chatsSheet.isUp,
            paneListsChats: foldArrangement.listsChats && leadingPaneContent == .chats
        ))
        // The warm session is released on the way out, unless another
        // window's screen is up; the engine keeps it while a conversation is
        // kept.
        .onDisappear {
            tips.screenDisappeared(windowIsInFront: windowAppearsActive)
            // The visit ends, unless an item pushed over the screen is what
            // took it (`AskVisits`).
            AskTips.screenDisappeared(screenID, underPushedItem: itemIsPushed)
            raise.screenDisappeared()
            hostFocus.screenDisappeared()
            Task { [screenID] in await store.screenDisappeared(screenID) }
        }
        .onChange(of: scenePhase) { _, phase in
            // A tier that was downloading, or off, may be ready now, and a warm
            // session made before the app left may have aged out, which
            // matters only to a question already half-typed. The warm waits for
            // the tiers' state, so it is built on the tier that serves now.
            guard phase == .active else { return }
            Task { await store.refreshAndRewarm() }
        }
        // New Chat or Delete All emptied the thread: the reader goes to the
        // composer for the next question, and VoiceOver's focus, which was on
        // the thread or the button that emptied it, to the first screen's
        // headline (`AskVoiceOverTarget`). A starter tapped before the last
        // chat ended never reached its wait row, and is forgotten with it.
        //
        // The focus goes to the screen that emptied it, or to every screen
        // where the host did (`threadEndOrigin`). The screen in another window
        // on the store empties too, and takes no focus. From the history
        // sheet, it goes once the sheet has gone (`headlineAwaitsSheet`).
        .onChange(of: store.threadGeneration) { _, _ in
            starterFocusesWaitRow = false
            guard store.threadEndOrigin.map({ $0 == screenID }) ?? true else { return }
            isComposerFocused = true
            guard !headlineAwaitsSheet else { return }
            voiceOverTarget = .headline
        }
        .onChange(of: store.composerFocusRequest) { taken, request in
            deliverComposerFocus(hostFocus.requestChanged(
                from: taken, to: request, isInFront: windowAppearsActive, fieldIsFocused: isComposerFocused, store: store
            ))
        }
        .onChange(of: windowAppearsActive) { _, active in
            guard active else { return hostFocus.windowWentBack(fieldIsFocused: isComposerFocused, store: store) }
            deliverComposerFocus(hostFocus.windowCameToFront(store: store))
        }
        // The face in this window's slot was tapped: the field here takes
        // focus, and the keyboard coming raises the composer over the face.
        // VoiceOver's focus goes to the field too, since the face it was on
        // goes under the composer, and the field takes it as the composer
        // comes up (`AskVoiceOverTarget`). Not through the store, whose
        // request goes to the window that appears active, which the face's
        // own window, tapped from the back, isn't yet
        // (`AskHostFocusHandOver`): the face's tap is the screen's under it.
        .onChange(of: slotFocusRequest) { _, request in
            guard request != nil else { return }
            isComposerFocused = true
            voiceOverTarget = .field
        }
        .onChange(of: store.isThinking) { _, thinking in
            follow.streamingChanged(thinking)
            // A question asked makes a request for the headline or the field
            // moot: the turn's own wait row, or the reader's place, is where
            // they are now.
            if thinking {
                voiceOverTarget = nil
                headlineAwaitsSheet = false
            }
            // **The keyboard leaves with the question.** A thread here is an
            // answer to read, not a chat to keep typing into, and a keyboard
            // left up hides half a phone's screen while the answer arrives.
            //
            // Keyed on the turn starting rather than on the send button, so a
            // starter, a follow-up chip, a coaching chip, Try Again and Ask
            // again all take the keyboard with them. Touch platforms only: on
            // the Mac, focus is the field's resting state and there is no
            // keyboard to put away.
            //
            // **Through `AskKeyboard`, as the screen's own ways out are.** This
            // runs inside SwiftUI's update, and a resign from inside one is the
            // failure `AskKeyboard` describes. Recorded with the keyboard up on
            // the first screen, a starter's tap written here as
            // `isComposerFocused = false` took the composer to the bottom edge
            // in one frame, behind the keyboard still sliding away, and out of
            // sight for a tenth of a second until the keyboard uncovered it.
            // Put away from the next turn of the main queue, it rode the
            // keyboard down, as it did under a question typed and sent from the
            // thread. A turn started while a host's field is being typed into
            // leaves that field its keyboard: `putKeyboardAway()` acts only
            // while the composer has focus.
            #if os(iOS) || os(visionOS)
            if thinking { putKeyboardAway() }
            #else
            if thinking, isComposerFocused, store.draft.isEmpty { AskSentTyping.forget(in: undoManager) }
            #endif
        }
        .onChange(of: isComposerFocused) { _, focused in
            let animation: Animation? = reduceMotion ? .none : AskStage.animation
            withAnimation(animation) { showsDoneItem = focused }
            raise.focusChanged(focused, inSlot: composerRestsInSlot, animation: animation)
        }
        #if os(iOS)
        // The fallback for raising the composer out of a host's slot, where no
        // keyboard comes to raise it.
        .task(id: showsDoneItem) { await raise.awaitKeyboard(inSlot: composerRestsInSlot) }
        #endif
        .onChange(of: store.lastShownTurn) { _, turn in
            tips.turnChanged()
            // **A new question lands at the foot of the thread, and the
            // thread follows its own foot as the answer arrives.**
            // `AskScrollFollow` is the whole of that behavior. Why not pin the
            // question to the top: ARCHITECTURE.md, Rejected designs.
            //
            // The reset is meant to land before the first height the new row
            // publishes, so the previous turn's height isn't read as the new
            // one's. **On a send it lands after:** traced, the new row's first
            // height arrived as a shrink from the last turn's, 283 to 78 pt,
            // before this closure ran. A shrink arms nothing, and the next
            // growth still measures up from the zero written here, so nothing
            // was seen to go wrong. The reset also turns the follow on for the
            // first snapshot, which `onScrollGeometryChange` would report too
            // late to be of use. `thread`'s `.task(id:)` does the scrolling,
            // one layout pass later, when the `LazyVStack` has built a row for
            // it to reach.
            //
            // **The two don't run in the order they're written.** Traced on the
            // demo, the `.task` body runs before this closure does: a
            // `.task(id:)` starts as the update is applied, and this fires
            // after. Neither the reset nor the scroll depends on the other.
            guard turn != nil else {
                // The thread is gone, and what was measured of it goes too.
                // Kept, the next chat's first short turn would pass the scroll
                // guard on the last thread's `isScrollable` and lift itself
                // under the bar.
                follow = AskScrollFollow()
                return
            }
            follow.turnStarted()
        }
        .modifier(AskScreenAnnouncements(store: store))
    }

    @ViewBuilder
    private var content: some View {
        if case .thread = stage.phase {
            thread
        } else if stage.firstScreenIsKnown {
            firstScreen
                .transition(reduceMotion ? AnyTransition(.opacity) : AnyTransition(.blurReplace))
        } else {
            // No first screen until the library has been read, while every
            // library reads as empty (`AskStage.firstScreenIsKnown`). Clear
            // rather than absent, so the composer keeps its place at the bottom
            // of the screen.
            Color.clear
        }
    }

    /// **A scroll view, because the first screen has to survive a reader who
    /// needs large text.** Centered and unscrollable, it truncates instead of
    /// wrapping at Accessibility XXL: the headline, the sentence, the caveat
    /// and the disclosure each cut to one line with an ellipsis, on the one
    /// screen whose whole job is to say what Ask can do and where the question
    /// goes. A `VStack` given less height than it needs compresses its text
    /// rather than overflowing, and nothing about that is visible at the
    /// default size.
    ///
    /// **Two anchors, neither keyed on focus.**
    /// `.defaultScrollAnchor(.center)` alone centers the content whether or not
    /// it fits, so a column taller than the viewport opens scrolled to its own
    /// middle: the mark cut in half by the navigation bar and the disclosure
    /// under the composer, clipped at both ends with nothing to say either is
    /// there. A keyboard makes that ordinary: it takes about half the screen,
    /// leaving this column about 436 pt on an iPhone 17 Pro against the 525 pt
    /// or so it wants at the default text size.
    /// - `.initialOffset` opens an overflowing column at the top: at the
    ///   accessibility sizes, the headline is what a reader wants first. Built
    ///   with the keyboard up, as New Chat builds it, a column making room opens
    ///   at its end instead, where the keyboard would have brought it.
    /// - `.alignment` centers a column that fits.
    ///
    /// Neither moves a column for the keyboard, nor takes it back down:
    /// `AskKeyboardScrollTarget` does.
    ///
    /// **Under the keyboard, the column slides up whole.** The scroll view goes
    /// to the column's end, which puts what to ask right over the composer, and
    /// nothing in the column but the mark moves against the rest of it: the same
    /// gaps, the same lines. So the whole move is the scroll view's, and the
    /// scroll view's is the keyboard's (`AskKeyboardReader`). What no longer fits
    /// at the top, the words that only inform, fades as it goes, and the mark
    /// goes to the middle of the room they leave (`AskFirstScreen`).
    ///
    /// Closing the column's gaps instead kept the mark and the headline in
    /// sight on a tall phone. But that is SwiftUI's layout inside the scroll
    /// view, and on the keyboard's own spring it still started two to three
    /// frames behind the keyboard, with the suggestions trailing the composer.
    ///
    /// **The anchors are chosen, not measured.** Why not measure the column:
    /// ARCHITECTURE.md, Rejected designs. The window's height is read
    /// (`AskWindowHeightReader`), from UIKit and not from this scroll view, and
    /// only to choose the column's arrangement.
    private var firstScreen: some View {
        ScrollView {
            // What to ask alone where the screen takes both panes beside iPhone
            // Duo's fold: what only informs is in the leading pane
            // (`firstScreenAbout`).
            firstScreenView(firstScreenTakesBothPanes ? .ask : .whole)
                .frame(maxWidth: .infinity)
                // Around a fold across it, where there is one: what only
                // informs above the fold and what to tap below
                // (`AskFoldSplit`).
                .environment(\.askFoldSplit, firstScreenFoldSplit)
                // Trimmed on a phone on its side over a host's slot, where the
                // tab bar and the face take the foot of the screen
                // (`AskFirstScreenArrangement.trimsOverSlot`).
                .environment(\.askFirstScreenIsOverSlot, firstScreenIsOverSlot)
                .askDismissesKeyboardOnTap { putKeyboardAway() }
        }
        #if os(iOS)
        // A fold across the scroll view, read from the scroll view and not
        // from its content, which moves as it scrolls: the scroll view's
        // frame holds still, so the split never chases the scroll. What the
        // bars and the composer leave is that frame, whole, because the
        // scroll view is laid out inside them
        // (`AskFoldSplit.around(_:height:)`).
        .onGeometryChange(for: AskFoldSplit?.self) { [simulatedFold] proxy in
            AskFoldSplit.around(AskFold.read(from: proxy, simulated: simulatedFold), height: proxy.size.height)
        } action: { split in
            foldSplit = split
            if let split { heldFoldSplit = split }
        }
        #endif
        .defaultScrollAnchor(firstScreenIsMakingRoom ? .bottom : .top, for: .initialOffset)
        .defaultScrollAnchor(.center, for: .alignment)
        // Where the column goes as the keyboard comes and goes, on iOS alone,
        // where one does. A target behavior also decides where a finger's
        // scroll comes to rest.
        #if os(iOS)
        .scrollTargetBehavior(AskKeyboardScrollTarget(showsEnd: firstScreenIsMakingRoom))
        #endif
        // `.always` on iOS, so a drag has travel when the column fits: a drag
        // puts the keyboard away, and a scroll view that won't move for a
        // column shorter than itself gives the finger nothing to drag.
        // Everywhere else a column that fits stays still.
        #if os(iOS)
        .scrollBounceBehavior(.always)
        #else
        .scrollBounceBehavior(.basedOnSize)
        #endif
        // The edge effect under the bar and the keyboard on a drag, as the
        // thread takes them (`askScreenScrollChrome()`): the first screen
        // passes under the same bar the moment the keyboard makes it
        // scrollable, and the composer sits under it too, so the keyboard can
        // be up here just as over the thread.
        .askScreenScrollChrome(composerHasFocus: isComposerFocused) { putKeyboardAway() }
    }

    /// Whether the first screen makes room for the keyboard: its column slides
    /// up until its end stands over the composer, and the half that only informs
    /// fades where there is no room left for it (`firstScreen`,
    /// `AskFirstScreen`).
    ///
    /// **A screen with two halves alone** (`firstScreenHasTwoHalves`): what it
    /// makes room for is what to ask, and the nothing-to-ask screen and the one
    /// that can't serve with no starters have only something to read.
    ///
    /// **Not at the accessibility sizes**, where the starters alone are taller
    /// than what the keyboard leaves and the reader scrolls the column: it stays
    /// where they have it.
    ///
    /// **Nor in compact height**, a phone on its side, where the halves are side
    /// by side and the keyboard leaves about 50 pt: the column's end there is
    /// its disclosure and no starter, so the scroll view keeps the column's
    /// middle.
    private var firstScreenIsMakingRoom: Bool {
        raise.isOverKeyboard && firstScreenHasTwoHalves && !isCompactHeight && !dynamicTypeSize.isAccessibilitySize
    }

    /// The first screen's column, whole or one half of it
    /// (`AskFirstScreenPart`). The same arguments either way, so the two
    /// halves in two panes are drawn as one column's are.
    private func firstScreenView(_ part: AskFirstScreenPart) -> some View {
        AskFirstScreen(
            phase: stage.phase,
            brand: store.brand,
            sentence: configuration.firstScreenSentence,
            starters: store.availableStarters,
            answersWithoutModel: store.domain.answersWithoutModel,
            isMakingRoom: firstScreenIsMakingRoom,
            windowHeight: windowHeight,
            onStarter: { starter in
                starterFocusesWaitRow = true
                store.ask(starter)
            },
            nothingToAskAction: nothingToAskAction,
            onDecline: { starter in
                AskStarterDeclineTip().invalidate(reason: .actionPerformed)
                withAnimation(reduceMotion ? .none : AskStage.animation) { store.decline(starter) }
                // The chip beside it takes VoiceOver's focus (`AskChipRow`),
                // and the words over the bank where it was the last.
                if store.availableStarters.isEmpty { voiceOverTarget = .headline }
            },
            onActions: offersActions ? { openActions() } : nil,
            mark: mark
        )
        .environment(\.askFirstScreenPart, part)
        .environment(\.askFirstScreenMargin, firstScreenMargin)
        // The headline, or the reason Ask can't serve, takes VoiceOver's focus
        // after New Chat.
        .environment(\.askVoiceOverTarget, $voiceOverTarget)
        // The nothing-to-ask button is filled with the host's accent, and its
        // label judged on it (`AskFirstScreen.actionAccent`).
        .environment(\.askFirstScreenAccent, accent)
    }

    /// The space over and under the first screen's column: 24 pt, 12 where there
    /// is little height to spare, in compact height and on visionOS, whose
    /// starters are 60 pt tall each, and none where it is arranged around a fold
    /// across it, whose halves are measured from the bars' edges.
    private var firstScreenMargin: CGFloat {
        #if os(visionOS)
        12
        #else
        firstScreenFoldSplit != nil ? 0 : isCompactHeight ? 12 : 24
        #endif
    }

    /// Whether the first screen on show has two halves to part around iPhone
    /// Duo's fold: the ready one, and the one that can't serve while it keeps
    /// its starters (`AskFirstScreenArrangement.hasTwoHalves`). From the
    /// starters the screen is handed, the ones the reader hasn't passed over.
    private var firstScreenHasTwoHalves: Bool {
        AskFirstScreenArrangement.hasTwoHalves(
            phase: stage.phase,
            answersWithoutModel: store.domain.answersWithoutModel,
            hasStarters: !store.availableStarters.isEmpty, offersActions: offersActions
        )
    }

    /// Whether the first screen takes both panes beside iPhone Duo's fold:
    /// what only informs in the leading pane, where the reader's chats will
    /// be listed once there is one, and what to ask in the conversation's
    /// (`AskFirstScreenArrangement.takesBothPanes`). Not before the first
    /// screen is known, when the conversation's pane shows none.
    private var firstScreenTakesBothPanes: Bool {
        AskFirstScreenArrangement.takesBothPanes(
            hasTwoPanes: foldArrangement.listsChats,
            hasTwoHalves: firstScreenHasTwoHalves && stage.firstScreenIsKnown,
            hasChats: hasChats,
            chatsAreRead: store.hasRestored,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    /// What only informs, in the pane on the leading side of iPhone Duo's
    /// fold: the first screen's other half, what Ask is or why it can't
    /// serve, while the reader has no chats to list there.
    ///
    /// **On one line with the half across the fold.** The conversation's
    /// column is centered in what its composer leaves, so this one keeps the
    /// same lead and the same space under it, and stands clear of the
    /// composer's height as if the bar ran under it too. Without that it is
    /// centered in the whole pane, half the bar's height lower than the
    /// starters it belongs beside.
    ///
    /// A scroll view for the reason the conversation's is one: at a large
    /// text size, or over a keyboard, the copy wraps and scrolls rather than
    /// being cut. Centered where it fits, which is nearly always.
    private var firstScreenAbout: some View {
        ScrollView {
            firstScreenView(.about)
                .frame(maxWidth: .infinity)
                .askDismissesKeyboardOnTap { putKeyboardAway() }
        }
        .defaultScrollAnchor(.top, for: .initialOffset)
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaPadding(.bottom, composerBarHeight)
    }

    /// Where the first screen goes around a fold across it: iPhone Duo's
    /// inner display upright, flat or bent into a tabletop.
    ///
    /// **Two halves part at the fold, flat or bent**: the ready screen's, and
    /// those of the one that can't serve while it keeps its starters
    /// (`firstScreenHasTwoHalves`). **A screen with none keeps clear of a
    /// bend alone**: the nothing-to-ask screen and the one that can't serve
    /// with no starters stand in the upper half of a tabletop, and lying flat
    /// they get no split, so they stay the one column they are with no fold
    /// (`AskFirstScreenArrangement.foldSplit(_:hasTwoHalves:)`).
    ///
    /// **With this screen's keyboard up, the split stays as it was**
    /// (`heldFoldSplit`). The keyboard covers the lower half, and the column
    /// slides up whole from where it stood, the space around the fold with it,
    /// as it does on any phone.
    ///
    /// **Not at the accessibility sizes**, where a half outgrows its side and
    /// the column scrolls anyway.
    private var firstScreenFoldSplit: AskFoldSplit? {
        guard !dynamicTypeSize.isAccessibilitySize else { return nil }
        let split = foldSplit ?? (isComposerFocused || raise.isOverKeyboard ? heldFoldSplit : nil)
        return AskFirstScreenArrangement.foldSplit(split, hasTwoHalves: firstScreenHasTwoHalves)
    }

    /// Whether the first screen sits over a host's slot with a tab bar along
    /// the bottom under it: the composer rests in the slot, and the tab bar is
    /// under the face rather than in iPhone Duo's strip at the side, where it
    /// takes none of the screen's height. `tabBarPlacement` reads `.bottomBar`
    /// in the strip too, so the strip is asked for by name (`barsAreInStrip`).
    private var firstScreenIsOverSlot: Bool {
        #if os(iOS)
        composerRestsInSlot && tabBarRunsAlongBottom && !barsAreInStrip
        #else
        false
        #endif
    }

    /// A phone on its side, or iPhone Duo's outer display turned.
    private var isCompactHeight: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    // MARK: - The thread

    /// The follow holds while the last of a finished answer's prose is still
    /// being drawn, and then takes the reader to the foot.
    ///
    /// **A turn's last growth is everything under the prose at once.** The
    /// turn settles, and in that one layout the tiles, the evidence line, the
    /// cards, the callout and the chips all land together, several hundred
    /// points of them, while the sentence above them is still being drawn.
    /// Following that growth to the foot carries the sentence off the top of
    /// the viewport mid-sweep, so the reader scrolls back up to prose that
    /// finished drawing without them, which is indistinguishable from prose
    /// that never drew at all: to the reader, the text popped in with no
    /// animation once the tiles were showing.
    ///
    /// **A cloud-tier shape.** The on-device tier writes a few characters at a
    /// time, and each sweep is over long before the answer is, so the ink has
    /// always finished by the last growth. One chunk the size of a Private
    /// Cloud Compute snapshot lands *with* the answer and is still drawing when
    /// the rest of the answer arrives under it. The demo, which answers on
    /// device, never shows it.
    ///
    /// **Only at the end of a turn.** Mid-stream a growth arrives about every
    /// 180 ms and a chunk takes 330 ms to settle, so a wait on every growth
    /// would hold every follow for longer than the gap to the next one, and the
    /// thread would never keep up at all. The chips land a frame later and
    /// restart the task with whatever ink is left, so the remainder is measured
    /// again rather than waited twice.
    ///
    /// Bounded by the sweep itself: `AskArrivals.settle(forLength:)` stops
    /// growing at 0.75 s (the 0.5 s longest sweep and the 0.25 s fade), so this
    /// waits at most 0.75 s, and less in practice, since the prose lands a beat
    /// before the rest. A clock set back meanwhile adds no more than
    /// `AskArrivals.mergeAge` to that (`AskArrivals.age(since:at:)`). Nothing
    /// under Reduce Motion, where there is no sweep to wait for.
    private func waitForChunksToSettle() async {
        guard !reduceMotion, let turn = store.turns.last, turn.isComplete else { return }
        // The same clock the stamps were written against and the same one
        // `AskArrival` reads: the store's, whose default this is.
        let remaining = AskArrivals.timeUntilSettled(turn.chunks, at: Date.timeIntervalSinceReferenceDate)
        guard remaining > 0 else { return }
        try? await Task.sleep(for: .seconds(remaining))
    }

    /// Scrolls the thread on this screen's own account, never the reader's,
    /// and holds an open navigation bar open until a beat after
    /// (`threadScrollsItself`).
    ///
    /// **A bar the reader minimized is left minimized.** The scroll is down
    /// the thread, which `.onScrollDown` never answers by opening the bar, and
    /// `.never` would open it: measured on an iPhone 18 Pro simulator, a bar
    /// the reader's scroll had minimized opened as the pill's jump began.
    /// Whether the reader's scroll minimized it is the follow's reading
    /// (`AskScrollFollow.barLooksMinimized`); one wrong that way leaves the
    /// hold off, and the scroll minimizes the bar.
    private func scrollThreadItself(_ scroll: () -> Void) {
        if !follow.barLooksMinimized { threadScrollsItself = true }
        ownThreadScrolls += 1
        scroll()
    }

    /// Takes the thread to its end on a glide, or with `jump` under Reduce
    /// Motion, which takes the position without the travel (house rule 8), and
    /// for a chat that is opening (`AskScrollFollow.isOpening`).
    private func glideThread(jump: () -> Void) {
        scrollThreadItself {
            if reduceMotion || follow.isOpening { jump() } else { follow.glideToEnd() }
        }
    }

    #if os(iOS)
    /// The bars under the thread took more of its foot: the reader tapped a
    /// minimized tab bar, and it opened with the slot above it. One at rest at
    /// the thread's end goes up with it, and one anywhere else stays where they
    /// are (`AskScrollFollow.restsAtItsEnd(at:)`).
    ///
    /// Under Reduce Motion the glide goes at once, where the screen's other
    /// scrolls ask the `ScrollViewReader` for the end by name: the end is on
    /// screen here, so its place is known and needs no building.
    private func barsRose() {
        guard follow.restsAtItsEnd() else { return }
        scrollThreadItself { follow.glideToEnd(atOnce: reduceMotion) }
    }
    #endif

    private var thread: some View {
        ScrollViewReader { proxy in
            threadScroll
                // **`.task(id:)`, not `onChange`.** Both see the new turn, but
                // only this one runs after the update that appended it has been
                // laid out, and a scroll issued before the `LazyVStack` has
                // built the row resolves against the content as it was and does
                // nothing at all. Measured through three spellings of the
                // scroll (`scrollPosition(id:)`, `ScrollPosition.scrollTo` and
                // this proxy): the timing, not the API, decides it.
                //
                // It also runs on the thread's first appearance, which is
                // right: arriving at a restored conversation should show its
                // end. **And it runs again each time the thread comes back into
                // view**, from under a pushed item or from another tab, with
                // the same last turn, and that is no arrival: the follow sends
                // the thread to its end only for a last turn it hasn't seen
                // arrive, or for a reader it was following down a streaming
                // answer as the thread went (`AskScrollFollow.threadAppeared`).
                // Sent there, a reader who had scrolled up to an earlier answer
                // and opened one of its tiles came back to the foot, and
                // carrying the reader back from somewhere they chose to be is
                // the one thing this screen never does.
                //
                // **With whatever is streaming as it runs**, since this screen
                // may be built mid-answer, in a second window or a rebuilt
                // split view's detail, where `onChange(of: store.isThinking)`
                // has nothing to report, and a stream may have started or
                // stopped while the thread was out of view.
                // Not by giving that closure `initial: true`, which on every
                // screen built mid-stream would clear VoiceOver's next stop
                // and put the keyboard away, racing a host's request for the
                // composer.
                .task(id: store.lastShownTurn) {
                    guard let lastTurn = store.lastShownTurn,
                          follow.threadAppeared(
                              lastTurn: lastTurn, streaming: store.isThinking,
                              opens: store.turns.last?.isComplete == true
                          ) else { return }
                    // **The end of the thread, whatever brought us here.** One
                    // target and one anchor: a question the reader just sent
                    // is at the end, and so is the answer they came back to on
                    // a restored conversation, or followed before they went.
                    // Why not the top of the screen: ARCHITECTURE.md, Rejected
                    // designs.
                    //
                    // A question just asked is glided to. A chat read back or
                    // opened is there at once, and kept there as its rows are
                    // measured (`AskScrollFollow.isOpening`).
                    guard follow.isScrollable else { return }
                    glideThread { proxy.scrollTo(askThreadEnd, anchor: .bottom) }
                }
                // Whether the follow was following a stream as the thread
                // went, which the task above reads as it comes back.
                .onDisappear { follow.threadDisappeared() }
                // **The follow.** Keyed on the last turn's measured height
                // rather than on its text, so it fires once per layout that
                // actually grew: the reveal repainting the same glyphs can't
                // reach it, and neither can a keyboard or a composer growing a
                // line.
                //
                // **A glide** (`AskThreadGlide`). House rule 4 is about what the
                // reveal does to the text, and carrying the reader to text
                // already drawn doesn't pace it. An instant follow jumps the
                // thread by a line every 180 ms, and by a whole tile grid when
                // the tiles land. What grows while one is under way only moves
                // its end, so a turn's last growths, 20 to 50 ms apart, are one
                // motion.
                //
                // **And it lets a finished answer's ink finish first**:
                // `waitForChunksToSettle` has the whole of that, and why it
                // reaches no other growth.
                //
                // It runs again as the thread comes back into view, and its
                // guard moves only a reader `followsGrowth` still holds at the
                // foot, never one who had scrolled away from it.
                .task(id: follow.lastTurnHeight) {
                    guard !Task.isCancelled, follow.lastTurnHeight > 0, follow.followsGrowth else { return }
                    await waitForChunksToSettle()
                    // Asked again, because the wait is long enough for a reader
                    // to have put a finger on the thread, and carrying them
                    // back from somewhere they chose to be is the one thing
                    // this screen never does.
                    guard !Task.isCancelled, follow.followsGrowth else { return }
                    glideThread { proxy.scrollTo(askThreadFoot, anchor: .bottom) }
                }
                // **A resize keeps a reader at the foot there**: a phone turned
                // on its side, a window dragged, iPhone Duo opened or closed.
                // `AskScrollFollow.geometryChanged(_:at:)` decides who is kept,
                // and asks again for every sample the resize leaves short.
                // Instant, because the resize is already the motion: a glide
                // after it would be a second one.
                //
                // Asked again rather than read off the count, because the task
                // also runs each time the thread appears, with whatever count
                // the last resize left: beside the glide that brings a new last
                // turn into view, or, back from a pushed item or another tab,
                // over a reader who may be anywhere in the thread.
                //
                // **Read here and not in a modifier of its own**, though each
                // request then runs this closure again, and so does each line
                // an answer gains (`lastTurnHeight`, above). With the follow's
                // counts read in modifiers, a phone turned on its side came to
                // rest short of the foot now and then
                // (`testAThreadAtItsFootStaysThereOnItsSide`).
                .task(id: follow.footRequests) {
                    guard follow.keepsFootThroughResize, follow.isScrollable else { return }
                    follow.endGlide()
                    scrollThreadItself { proxy.scrollTo(askThreadFoot, anchor: .bottom) }
                }
                // **An answered card leaves the thread at its end**
                // (`AskScrollFollow.cardAnswered(of:)`). Instant, and from
                // `onChange` where the scrolls above are tasks: the row is built
                // already, and a task's scroll could come a frame after the card
                // moved.
                .onChange(of: follow.endRequests) { _, _ in
                    scrollThreadItself { proxy.scrollTo(askThreadEnd, anchor: .bottom) }
                }
                // **What came of a tap on a card is shown**, and no further than
                // it takes (`AskScrollFollow.outcomeArrived(of:)`). Instant, as
                // the card's change is.
                .onChange(of: follow.arrivedOutcome) { _, outcome in
                    guard let outcome else { return }
                    follow.endGlide()
                    scrollThreadItself { proxy.scrollTo(outcome.place) }
                }
                // **What the system's Undo or Redo changed is shown**, where the
                // reader has scrolled away from its card: "Show the results of
                // an undo or redo", to "keep people from thinking that the
                // action had no effect" (Human Interface Guidelines, *Undo and
                // redo*). In the window it was chosen in, and no further than
                // it takes: a card on screen moves nothing.
                .onChange(of: store.systemUndo) { _, undo in
                    guard let undo, let undoManager, undo.manager == ObjectIdentifier(undoManager),
                          follow.isScrollable else { return }
                    follow.endGlide()
                    scrollThreadItself { proxy.scrollTo(undo.turn) }
                }
                .onChange(of: jumpRequest) { _, _ in
                    // The stack's bottom, not the foot inside it:
                    // `askThreadEnd` has the trace.
                    glideThread { proxy.scrollTo(askThreadEnd, anchor: .bottom) }
                }
        }
    }

    private var threadScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AskScrollFollow.turnSpacing) {
                // The one body on the screen that reads `turns`:
                // `AskThreadList` says why it is a view of its own.
                AskThreadList(
                    store: store,
                    follow: follow,
                    expandedEvidence: $expandedEvidence,
                    firstWaitRowFocus: $starterFocusesWaitRow,
                    voiceOverTarget: $voiceOverTarget,
                    accent: accent,
                    spectrum: spectrum,
                    morph: chipMorph,
                    mark: mark,
                    tiles: tiles,
                    evidenceDisclosure: evidenceDisclosure,
                    answerFooter: answerFooter,
                    buildersToken: buildersToken,
                    onCopy: { copy($0) },
                    onEdit: { editAndResend($0) },
                    onActions: openActions,
                    onChosen: { chosenTurn = $0 }
                )
                // Read by each answer's prose, beside Button Shapes, so a
                // change reaches the rows the thread's comparison would skip.
                .environment(\.askProseLinkLook, configuration.proseLinkLook)
                // A 12 pt spacer under the last turn, so the newest line is
                // never pinned against the bar, and the scroll target for the
                // follow and for the scroll that brings a new question into
                // view, both of which want the end of what has been written.
                // The pill wants the same place and asks for it through the
                // stack's own id; `askThreadEnd` says why.
                //
                // A constant, and the only thing kept under the last turn. Why
                // not a screen's height of space for a question pinned at the
                // top to be answered into: ARCHITECTURE.md, Rejected designs.
                Color.clear
                    .frame(height: AskScrollFollow.restingTrailingSpace)
                    .id(askThreadFoot)
            }
            .id(askThreadEnd)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .askReadingColumn()
            // A hook a host can act on. Without it, a host that wants to redact
            // the thread (backgrounding, screen sharing, an app lock) has
            // nothing to reach for and has to blur the whole screen.
            //
            // **SwiftUI acts on it too, by drawing the thread twice.** As the
            // scene goes inactive it keeps the thread as it was and builds a
            // redacted copy beside it, with `.privacy` in the copy's
            // `redactionReasons` (2026-11-23). Anything handed down by value
            // from above this line is shared by both copies, which is how
            // `chipMorph` came to have two sources for every chip
            // (`AskChipMorph.joinsTheMorph(under:)`); state a view below makes
            // for itself is the copy's own.
            .privacySensitive()
            .askDismissesKeyboardOnTap { putKeyboardAway() }
            // The content's own space, the one `onScrollGeometryChange`'s
            // offset counts in, where the newest question says where it is
            // (`AskScrollFollow.questionPlaced(_:of:)`). On the whole of the
            // content, paddings included, so its origin is the content's.
            .coordinateSpace(AskScrollFollow.threadContent)
            // The stage's animation, for what the rows draw (a follow-up flying
            // to the question it becomes), given back inside the scroll view
            // that goes without it (below).
            .animation(reduceMotion ? .none : AskStage.animation, value: stage)
        }
        // **Not for the scroll view itself.** In an animated update the scroll
        // view animates its own offset as its content changes size, over
        // whatever the follow asks of it. Traced on an iPhone 18 Pro
        // simulator: a follow-up tapped took 190 pt of bank away as its
        // question arrived, and the thread dropped 190 pt in a frame and came
        // back up on the stage's spring, with every step of the glide asking
        // for where it had been.
        .animation(nil, value: stage)
        // The edge effect under the bar and the keyboard on a drag, each
        // platform's own (`askScreenScrollChrome()`).
        .askScreenScrollChrome(composerHasFocus: isComposerFocused) { putKeyboardAway() }
        // `.alignment` puts a thread too short to fill the screen at the top
        // rather than floating it in the middle.
        //
        // **No `.sizeChanges` anchor once a chat has opened, and that is a
        // measurement, not an omission:** it holds a reader at the thread's end
        // through every change of size, the rows they open in place included,
        // and cuts into the glide. So the follow and a tab bar's rise are glides
        // of the screen's own, and the keyboard's is the scroll target's below.
        // What was measured: ARCHITECTURE.md, Rejected designs.
        .defaultScrollAnchor(.top, for: .alignment)
        // A chat read back or opened is at its end from its first frame, and
        // stays there as its rows go from estimated heights to their own.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(threadHoldsItsEnd ? .bottom : nil, for: .sizeChanges)
        .task(id: follow.isOpening) {
            guard follow.isOpening else { return }
            try? await Task.sleep(for: .seconds(AskScrollFollow.ownGrowthWindow))
            guard !Task.isCancelled else { return }
            follow.chatOpened()
        }
        // **All five numbers, raw**, because two consecutive samples are what
        // say whether the reader moved or the thread grew away from them:
        // `AskThreadGeometry` does the arithmetic and carries the trace for
        // both halves. Two of them don't mean what they look like:
        // `containerSize` is the space between the bars, 670 pt where the
        // scroll view itself is 874, and `contentOffset.y` rests at
        // `-contentInsets.top`, not at zero. A distance computed without that
        // inset reads 116 pt at the foot of every thread on this screen, which
        // is past the follow boundary.
        //
        // **None while a chat opens** (`AskScrollFollow.holdsItsEnd`): more of
        // them come in a frame then than SwiftUI takes.
        .onScrollGeometryChange(for: AskThreadGeometry?.self) { [threadHoldsItsEnd] geometry in
            threadHoldsItsEnd ? nil : AskThreadGeometry(
                contentHeight: geometry.contentSize.height,
                containerHeight: geometry.containerSize.height,
                insetTop: geometry.contentInsets.top,
                offset: geometry.contentOffset.y,
                containerWidth: geometry.containerSize.width
            )
        } action: { _, metrics in
            if let metrics { follow.geometryChanged(metrics) }
        }
        // What lets a hand on the thread take it from a glide, and the follow
        // leave a scroll of the reader's alone.
        .onScrollPhaseChange { _, phase in
            follow.scrollPhaseChanged(phase)
        }
        // **The thread's end comes up with the keyboard**, for a reader who was
        // left there, and goes back down with it: on the keyboard's own
        // animation, as the first screen's column does. One who had scrolled up
        // stays where they are. Only under the composer's own keyboard.
        #if os(iOS)
        .scrollTargetBehavior(AskKeyboardScrollTarget(
            showsEnd: raise.isOverKeyboard && follow.wasLeftAtItsEnd && !follow.isGliding, isOff: threadHoldsItsEnd
        ))
        #endif
        .modifier(AskThreadGliding(follow: follow))
        .transition(reduceMotion ? AnyTransition(.opacity) : AnyTransition(.blurReplace))
    }

    /// Whether a chat is opening, and the scroll view keeps its own end.
    private var threadHoldsItsEnd: Bool {
        follow.holdsItsEnd(opening: store.lastShownTurn, streaming: store.isThinking)
    }

    /// Edit & Resend: the question goes back in the composer with what it was
    /// asked with (`AskConversationStore.edit(_:)`), and the reader with it,
    /// VoiceOver's focus included: the menu it was chosen from closes, and
    /// the focus would go wherever the system put it, not to the field
    /// holding the question to edit.
    ///
    /// One of the question's menu, so its tip goes (`AskQuestionMenuTip`):
    /// from the menu, VoiceOver's action or the menu bar, which all
    /// come here.
    private func editAndResend(_ turn: AskTurn<Row>) {
        AskQuestionMenuTip().invalidate(reason: .actionPerformed)
        store.edit(turn)
        isComposerFocused = true
        voiceOverTarget = .field
    }

    /// Opens an earlier chat in the conversation, from the sheet or the pane
    /// beside iPhone Duo's fold, and tells the list how it went.
    private func openChat(_ summary: AskThreadSummary, reporting report: @escaping @MainActor (AskChatOpenOutcome) -> Void) {
        Task { await store.openThread(summary, reporting: report) }
    }

    /// Deletes one earlier chat, from the sheet or the pane beside iPhone
    /// Duo's fold, by its swipe, its menu or VoiceOver's action, and retires
    /// the tip that says how (`AskChatDeleteTip`).
    private func deleteChat(_ summary: AskThreadSummary) {
        AskChatDeleteTip().invalidate(reason: .actionPerformed)
        Task { await store.deleteThread(summary) }
    }

    /// Delete All Chats, from the sheet or the pane. Animated as New Chat is,
    /// since the chat on screen ends here too.
    private func deleteAllChats() {
        withAnimation(reduceMotion ? .none : AskStage.animation) { store.deleteAllThreads(from: screenID) }
    }

    /// Gives the field the focus a host's request for the composer comes to, or
    /// takes it back once another window's screen has the request
    /// (`AskHostFocus`). Nil leaves it where it is. No animation of its own;
    /// the keyboard brings its own.
    ///
    /// **The binding, not `putKeyboardAway()`, where it takes it back.** The
    /// keyboard is the other window's by then, so there's no hide here for the
    /// write to fall outside of, which is all a resign on the next turn is for.
    private func deliverComposerFocus(_ focus: Bool?) {
        guard let focus else { return }
        isComposerFocused = focus
    }

    /// Puts the composer's keyboard away (`AskKeyboard.putAway`): a turn
    /// starting, Done, or a tap on the thread or the first screen. On iOS in
    /// this screen's own window (`screenWindow`), so a put-away in one window
    /// never resigns a field in another. The composer's chevron goes there
    /// too, handed the window in the environment (`askScreenWindow`).
    ///
    /// **Only while the composer has focus.** The resign takes whatever field
    /// is first responder in the window, and a host's field keeps the keyboard
    /// the reader gave it: one beside the screen, such as a search field in a
    /// sidebar, and one in the thread's own content, such as an answer's
    /// footer, whose tap reaches the screen's tap too. `AskKeyboard` checks
    /// again as it resigns, for a tap that moves focus from the composer to
    /// such a field.
    private func putKeyboardAway() {
        guard isComposerFocused else { return }
        #if os(iOS)
        AskKeyboard.putAway($isComposerFocused, in: screenWindow)
        #else
        AskKeyboard.putAway($isComposerFocused)
        #endif
    }

    // MARK: - Chrome

    /// Whether the composer is down in a host's tab bar slot rather than up in
    /// this screen's bar (`AskComposerRaise.rests(inSlot:)`).
    private var composerRests: Bool { raise.rests(inSlot: composerRestsInSlot) }

    /// The bar's height as it is now (`AskComposerRaise.barHeight(inSlot:photoWaits:)`).
    private var composerBarHeight: CGFloat {
        raise.barHeight(inSlot: composerRestsInSlot, photoWaits: store.pendingPhoto != nil)
    }

    /// The button the face in a host's slot draws before its field: the one
    /// this screen's composer draws (`AskComposerAccessory.leading`).
    private var slotFaceAccessory: AskComposerAccessory? {
        .leading(composerAccessory, acceptsAttachments: store.domain.acceptsPhotoAttachments, onAttach: onAttach)
    }

    private var composerBar: some View {
        AskComposerBar(
            store: store, raise: raise, restsInSlot: composerRestsInSlot,
            isFocused: $isComposerFocused, voiceOverTarget: $voiceOverTarget,
            accent: accent, accessory: composerAccessory, askedFrom: configuration.askedFrom, onAttach: onAttach,
            margin: composerMargin, reduceMotion: reduceMotion
        )
    }

    /// What the composer keeps between its capsule and the screen's edges.
    ///
    /// **21 pt where the tab bar runs along the bottom, because that is where
    /// its capsule ends.** The bar under the composer isn't the screen's width: it is a
    /// floating capsule sized to its own items, then clamped to the screen less
    /// 21 pt on each side. Measured at 3x on an iPhone 17 Pro (402 pt) and an
    /// iPhone 18 Pro Max (440 pt): Files' three tabs come to the same 274 and
    /// 275 pt on both, inset 64 and 82, while Fitness' four reach the clamp on
    /// both, 361 of 402 and 398 of 440, which is 21 on each side each time.
    /// Apple Music is the case this matches: on an iPhone 17 Pro its mini
    /// player and its five-tab bar measure pixel-identical, 359.9 pt wide and
    /// inset 21.05. At 12, the composer would stand 9 pt wider on each side.
    ///
    /// **So 21 is the clamp, not the bar.** It is right for a host whose tab
    /// bar reaches the clamp, as four tabs at Fitness' label lengths do, and
    /// five. A three-tab bar stops well inside the clamp, and the composer
    /// would stand about 40 pt proud of it on each side: re-measure for one.
    /// Outside a tab view compact width stands in for the placement, so a host
    /// with no tab bar gets 21 there too.
    ///
    /// Along the bottom only. In regular width iPadOS hangs the bar off the
    /// top, and there the reading column is what sets the composer's width
    /// anyway.
    private var composerMargin: CGFloat {
        #if os(iOS)
        tabBarRunsAlongBottom ? 21 : 12
        #else
        12
        #endif
    }

    #if os(iOS)
    /// Whether a tab bar runs along the bottom under this screen: what its tab
    /// hears (`tabBarPlacement`), and compact width outside a tab view.
    private var tabBarRunsAlongBottom: Bool {
        AskComposerSlotPolicy.tabBarRunsAlongBottom(
            reported: tabBarPlacement.map { $0 == .bottomBar },
            isCompactWidth: horizontalSizeClass == .compact
        )
    }
    #endif

    /// Opens the list of earlier chats, from the bar's button or the menu bar's
    /// item.
    private func openHistory() {
        Task { await store.loadHistory() }
        chatsSheet.ask()
    }

    /// Opens the list of what the chat can do, from the bar's button, a chip or
    /// the menu bar's item.
    private func openActions() { actionsSheet.ask() }

    // MARK: - Accessibility

    /// Copy the reader's own question, or the answer to it, so it doesn't
    /// travel. A question is the reader's own words about their own library,
    /// and an answer is a model's words about it: both are about what the
    /// reader owns, so both stay on this device (`AskLocalPasteboard`).
    ///
    /// Copy Question and Copy Answer are two of the question's menu, so its tip goes
    /// here (`AskQuestionMenuTip`), whichever of the menu, VoiceOver's actions
    /// or the menu bar the copy came from.
    private func copy(_ text: String) {
        AskQuestionMenuTip().invalidate(reason: .actionPerformed)
        AskLocalPasteboard.copy(text)
        // At high priority, over the bubble VoiceOver reads again as its menu
        // closes.
        AskSpeech.announce(AskAnnouncement.copied, priority: .high)
    }
}

#endif
