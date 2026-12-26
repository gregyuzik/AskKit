#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import CoreGraphics
public import SwiftUI

/// The reader's own question, trailing.
///
/// **Content-sized, never full-width.** A `Spacer(minLength: 48)` before it
/// keeps a short question short, so the thread reads as an exchange rather than
/// as two columns of blocks.
///
/// **The turn's long-press menu lives here and nowhere else.** Its actions
/// (Copy question, Copy answer, Edit & Resend, Ask again) hang off the thing that is
/// unambiguously the reader's: their question. The answer's prose has no menu
/// of AskKit's: a long press on it selects a word with the system's own Copy,
/// Look Up and Translate (`AskAnswerProse`), and "Copy answer" here copies the
/// whole answer in one tap. VoiceOver reaches the same four as the bubble's
/// actions, and Copy answer as an action of the prose's as well. On the Mac
/// the menu bar holds them for the newest turn, for a reader with only a
/// keyboard (`AskCommands`).
///
/// **A photo the question went with sits above it**, trailing like the words:
/// the pixels while this process has them, the host's thumbnail for a thread
/// read back from disk (`AskDomain.photoThumbnail(for:)`), a glyph where there
/// is neither. The frame is the same in each case, so a thumbnail that arrives
/// late moves nothing under it.
///
/// **The newest question says the menu is there** (`AskQuestionMenuTip`): a
/// popover from the bubble, never a view in the stack, so it moves no frame
/// (house rule 4). It shows only while `AskScreen` has the bubble whole
/// between the bars, which it learns from where the bubble says it is
/// (`onPlaced`).
struct AskQuestionBubble: View {
    private let question: String
    private let accent: Color
    /// Set only on a turn a chip could have just become, so the tapped chip
    /// travels here rather than vanishing while this appears. `AskChipMorph`
    /// carries why it is keyed on the question's own text.
    private let morph: Namespace.ID?
    private let photo: AskQuestionPhoto?
    private let photoImage: CGImage?
    private let photoThumbnail: (@Sendable (AskQuestionPhoto) async -> CGImage?)?
    private let onCopy: () -> Void
    private let onCopyAnswer: (() -> Void)?
    private let onEdit: () -> Void
    private let onAskAgain: () -> Void
    /// Whether the bubble points out its menu (`AskQuestionMenuTip`): the
    /// newest question's, while that tip is the one up.
    private let showsMenuTip: Bool
    /// Where the bubble is in the thread's content
    /// (`AskScrollFollow.threadContent`), each time that changes.
    private let onPlaced: ((CGRect) -> Void)?
    /// The app's language: a question asked in it reads in its direction, one
    /// that opens on a Latin name included (`AskWritingDirection`).
    @Environment(\.locale) private var locale

    init(
        question: String,
        accent: Color,
        morph: Namespace.ID? = nil,
        photo: AskQuestionPhoto? = nil,
        photoImage: CGImage? = nil,
        photoThumbnail: (@Sendable (AskQuestionPhoto) async -> CGImage?)? = nil,
        showsMenuTip: Bool = false,
        onPlaced: ((CGRect) -> Void)? = nil,
        onCopy: @escaping () -> Void,
        onCopyAnswer: (() -> Void)? = nil,
        onEdit: @escaping () -> Void,
        onAskAgain: @escaping () -> Void
    ) {
        self.question = question
        self.accent = accent
        self.morph = morph
        self.photo = photo
        self.photoImage = photoImage
        self.photoThumbnail = photoThumbnail
        self.showsMenuTip = showsMenuTip
        self.onPlaced = onPlaced
        self.onCopy = onCopy
        self.onCopyAnswer = onCopyAnswer
        self.onEdit = onEdit
        self.onAskAgain = onAskAgain
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            // A photo sent alone is the question itself, drawn in `bubble`.
            if let photo, !question.isEmpty {
                HStack {
                    Spacer(minLength: 48)
                    AskQuestionPhotoView(photo: photo, image: photoImage, thumbnail: photoThumbnail)
                }
            }
            bubble
        }
    }

    /// What the menu hangs on and the chip flies to: the words in their fill,
    /// or the photo of a question that has no words.
    @ViewBuilder
    private var content: some View {
        if question.isEmpty, let photo {
            AskQuestionPhotoView(photo: photo, image: photoImage, thumbnail: photoThumbnail)
            #if !os(macOS)
                .contentShape(.contextMenuPreview, .rect(cornerRadius: AskQuestionPhotoView.corner))
            #endif
        } else {
            words
        }
    }

    private var words: some View {
        Text(AskWritingDirection.directed(question, in: locale))
            .font(.body)
            // **Menu-bearing, not selectable.** Copy question, Copy answer, Edit &
            // Resend and Ask again reach a reader's touch through this
            // menu and nowhere else in AskUI (VoiceOver has them as
            // actions too, below), and the question's tip tells the reader
            // to open it. Selectable, the words competed for the same
            // press: on the Mac a selectable text view took the
            // right-click and the Control-click for its own Cut, Copy,
            // Paste and Font, so the question's menu opened only from the
            // bubble's padding, the 14 by 10 points round the words (macOS
            // 27.2); on an iPad a long press on the words selected one and
            // showed the system's Copy, Look Up and Translate in two of
            // three first presses (iPad mini simulator, iOS 27.2; both
            // 2026-10-31). The menu's Copy copies the whole question. The
            // demo's `testTheQuestionBubblesContextMenuIsReachable` keeps
            // measuring that a long press reaches the menu.
            // Black or white on the fill as contrast decides, not always
            // `.primary` (`AskOnFill`).
            .foregroundStyle(AskOnFill(fill: fill))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            // **A fill of the accent, not glass.** A question is content,
            // and glass belongs to the navigation layer: as the thread
            // scrolled, every bubble passing under the navigation bar was
            // glass under glass, an accent-colored question ghosting in
            // the bar's own glass (ARCHITECTURE.md, Rejected designs, the
            // `.hard` top edge). visionOS has no Liquid Glass to keep off
            // content, and its `askGlass` is already a faint fill on the
            // window's glass, so it keeps that.
            #if os(visionOS)
            .askGlass(.tint(fill), in: .rect(cornerRadius: Self.corner))
            #else
            .background(fill, in: .rect(cornerRadius: Self.corner))
            // The lifted preview takes the bubble's corners rather than
            // the system's rounded rectangle round its words. A Mac menu
            // lifts no preview, and the kind doesn't exist there.
            #if !os(macOS)
            .contentShape(.contextMenuPreview, .rect(cornerRadius: Self.corner))
            #endif
            #endif
    }

    private var bubble: some View {
        HStack(alignment: .top) {
            Spacer(minLength: 48)
            content
                .askContextMenu {
                    Group {
                        if !question.isEmpty {
                            Button {
                                onCopy()
                            } label: {
                                Label {
                                    Self.copyTitle
                                } icon: {
                                    Image(systemName: "document.on.document")
                                }
                            }
                            .accessibilityIdentifier(AskAccessibility.questionCopy)
                        }
                        // **Optional, and nil is a real state.** A turn with no
                        // prose yet (waiting for its first word, stopped before
                        // it, failed outright) has nothing to put on the
                        // clipboard, and an item that copies an empty string is
                        // worse than no item. The answer's own prose selects a
                        // word or a range with the system's menu
                        // (`AskAnswerProse`); this item copies the whole answer in
                        // one tap.
                        if let onCopyAnswer {
                            Button {
                                onCopyAnswer()
                            } label: {
                                Label {
                                    Self.copyAnswerTitle
                                } icon: {
                                    Image(systemName: "document.on.clipboard")
                                }
                            }
                            .accessibilityIdentifier(AskAccessibility.questionCopyAnswer)
                        }
                        if canAskAgain {
                            Button {
                                onEdit()
                            } label: {
                                Label {
                                    Self.editTitle
                                } icon: {
                                    Image(systemName: "pencil")
                                }
                            }
                            .accessibilityIdentifier(AskAccessibility.questionEdit)
                            Button {
                                onAskAgain()
                            } label: {
                                Label {
                                    Self.askAgainTitle
                                } icon: {
                                    Image(systemName: "arrow.clockwise")
                                }
                            }
                            .accessibilityIdentifier(AskAccessibility.questionAskAgain)
                        }
                    }
                    // Menu-item icons are hidden by default on iPadOS 27 and
                    // in macOS 27 context menus, so the items' symbols would
                    // vanish on iPad and the Mac while the phone kept them.
                    // Inside the menu: on the Mac a style set round
                    // `.contextMenu` doesn't reach its items.
                    .labelStyle(.titleAndIcon)
                }
                // **The tip on the bubble, not the `HStack`**, whose spacer
                // would put the arrow in the middle of the row. Its anchor
                // comes and goes behind the bubble (`askPopoverTip`), so the
                // bubble keeps its identity as it becomes the newest or stops
                // being it. Scrolled from between the bars, the bubble takes
                // the tip with it (`AskScreen.tipGates`).
                //
                // **Above or below, whichever has room**, on iOS and
                // visionOS (`menuTipSide`).
                .askPopoverTip(AskQuestionMenuTip(), isShown: showsMenuTip, side: Self.menuTipSide)
                // Where the bubble is in the thread, read in the content's own
                // space, which a scroll doesn't change: it reports when the
                // rows above it move, not at every frame of a scroll.
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: AskScrollFollow.threadContent)
                } action: { frame in
                    onPlaced?(frame)
                }
                // On the bubble itself and not on the `HStack`, so the geometry
                // that travels is the capsule's. The stack is full width with a
                // `Spacer` holding the bubble trailing, so matching it would
                // fly the chip to the leading edge and stretch it across the
                // column on the way.
                .askChipMorph(question, in: morph)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.yourQuestion)
        .accessibilityValue(spokenValue)
        // **Voice Control reaches a question by its own words.** By the label
        // alone, every bubble and the composer's field were "Your question",
        // and "Tap" or "Long press" with the words on screen matched nothing.
        // The question's opening words lead, so Voice Control shows them as
        // its name, then the whole question and "Your question".
        .accessibilityInputLabels(AskSpokenName.inputLabels(showing: question, named: Self.yourQuestion))
        // **A heading, so VoiceOver's headings rotor moves a turn at a time.**
        // Each turn starts with its question, and without it a long thread
        // could only be swiped through element by element.
        .accessibilityAddTraits(.isHeader)
        // **The menu's items as actions of their own.** The bubble is one
        // combined element, and a long press isn't a gesture every reader can
        // make, so the turn's actions are reached through VoiceOver's actions
        // too, as `AskChipRow`'s "Don't suggest this" is.
        .accessibilityActions {
            if !question.isEmpty {
                Button(action: onCopy) { Self.copyTitle }
            }
            if let onCopyAnswer {
                Button(action: onCopyAnswer) { Self.copyAnswerTitle }
            }
            if canAskAgain {
                Button(action: onEdit) { Self.editTitle }
                Button(action: onAskAgain) { Self.askAgainTitle }
            }
        }
        .accessibilityIdentifier(AskAccessibility.question)
    }

    /// Whether Edit & Resend and Ask again have something to ask
    /// (`AskTurn.canAskAgain`).
    private var canAskAgain: Bool {
        !question.isEmpty || photoImage != nil
    }

    /// The words, or for a photo sent alone, what the photo shows.
    private var spokenValue: Text {
        guard question.isEmpty, let photo else { return Text(verbatim: question) }
        return AskQuestionPhotoView.label(for: photo)
    }

    /// How strongly the bubble wears the accent. The composer's capsule wears
    /// it at half, or less on a light accent in dark mode (`AskComposer`).
    static let fillOpacity = 0.6

    private static let corner: CGFloat = 20

    /// The side the menu's tip stands on (`askPopoverTip`).
    ///
    /// **Above or below on iOS and visionOS, never beside.** The system takes
    /// the one with room: under the first question, which sits just below
    /// the bar, and above a newest question low on a long thread, over the
    /// answer before it, which the reader has read (iPhone 18 Pro simulator,
    /// 2026-10-31). Either edge, fixed, put the tip over the bar or the
    /// composer in the other case. Left free to go beside, it stood on the
    /// bubble's leading side wherever the column had room: over the first
    /// line of the answer on an iPad at regular width (iPad mini simulator),
    /// and across iPhone Duo's fold over the chats and their Delete All
    /// Chats, open flat on its side (iPhone Duo simulator; both 2026-10-31).
    ///
    /// **Under the bubble on the Mac.** Left to choose, the system stood it
    /// above, over the toolbar and past the window's top edge, as it did
    /// fixed above. Beside the bubble it stayed in a wide window, but in one
    /// 380 points wide, where the popover keeps its width, it hung 250 points
    /// off the window's leading edge; under it, 125 off the trailing one
    /// (macOS 27.2, 2026-10-31).
    private static var menuTipSide: AskTipSide {
        #if os(macOS)
        .below
        #else
        .aboveOrBelow
        #endif
    }

    /// The bubble's fill: the accent at `fillOpacity`.
    private var fill: Color {
        accent.opacity(Self.fillOpacity)
    }

    private static var yourQuestion: Text {
        Text("Your question", bundle: #bundle, comment: "VoiceOver label for the reader's own question in the Ask thread.")
    }

    // One spelling of each item, for the menu, its VoiceOver action and the
    // Mac menu bar's item for the newest turn (`AskCommands`).

    /// **"Copy question", not "Copy".** On the Mac, macOS adds an empty row to
    /// the top of a context menu with an item called exactly "Copy", so the
    /// menu opened 33 pt above the click: measured in a SwiftUI app of nothing
    /// else, where "Copy question", "Cut" and "Share" opened at it (macOS
    /// 27.3).
    static var copyTitle: Text {
        Text("Copy question", bundle: #bundle, comment: "Menu item that copies the reader's own Ask question to the clipboard; and the Mac menu item, in the File menu, that copies the newest question.")
    }

    /// Also the prose's VoiceOver action (`AskAnswerProse`).
    static var copyAnswerTitle: Text {
        Text("Copy answer", bundle: #bundle, comment: "Menu item that copies the answer to the reader's Ask question to the clipboard; and the Mac menu item, in the File menu, that copies the newest answer.")
    }

    static var editTitle: Text {
        Text("Edit & Resend", bundle: #bundle, comment: "Menu item that puts the reader's Ask question back in the composer to change and send again; and the Mac menu item, in the File menu, that does it to the newest question.")
    }

    static var askAgainTitle: Text {
        Text("Ask again", bundle: #bundle, comment: "Menu item that asks the same Ask question over, for a different answer; and the Mac menu item, in the File menu, that asks the newest question over.")
    }
}

/// The host's thumbnail for a photo a thread read back from disk no longer has
/// the pixels of (`AskDomain.photoThumbnail(for:)`), asked off every actor.
///
/// **A read of the reader's own photo, so never on the main actor.** A plain
/// `nonisolated async` requirement runs where it is called from, and the
/// bubble awaits it from its view's task, on the main actor, so a host that
/// left its read unmarked would decode a photo there and hitch the thread as
/// it scrolled. `@concurrent` takes it off, whatever the host's own build
/// settings, as the store's read of the overview is.
nonisolated enum AskQuestionThumbnail {
    /// What the bubble awaits for a photo's thumbnail: `domain`'s, read off
    /// every actor.
    static func loader<Domain: AskDomain>(for domain: Domain) -> @Sendable (AskQuestionPhoto) async -> CGImage? {
        { photo in await thumbnail(of: photo, from: domain) }
    }

    @concurrent static func thumbnail<Domain: AskDomain>(of photo: AskQuestionPhoto, from domain: Domain) async -> CGImage? {
        await domain.photoThumbnail(for: photo)
    }
}

/// The photo above a question: content, so a clipped image and no glass.
///
/// Its own VoiceOver stop, beside the question's rather than combined with it,
/// read as an image by the host's words for it.
private struct AskQuestionPhotoView: View {
    let photo: AskQuestionPhoto
    let image: CGImage?
    let thumbnail: (@Sendable (AskQuestionPhoto) async -> CGImage?)?

    /// What the host drew for a photo this process has no pixels for.
    @State private var loaded: CGImage?
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 120

    static let corner: CGFloat = 16

    var body: some View {
        // A photo read back with its thread lands after the bubble is drawn,
        // so it comes into focus rather than popping over the symbol.
        AskPictureArrival(image ?? loaded) { shown in
            Image(decorative: shown, scale: 1)
                .resizable()
                .scaledToFill()
                // **A photo keeps its colors under Smart Invert**, as the
                // system keeps a photo's elsewhere: inverted, the reader's
                // own photo reads as a negative of itself. The glyph drawn in
                // its place is not a photo, and inverts with the screen.
                .accessibilityIgnoresInvertColors()
        } placeholder: {
            Image(systemName: "photo")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.fill.tertiary)
        }
        // Capped, so the largest text sizes grow the photo without letting it
        // take the column from the question under it.
        .frame(width: min(side, 220), height: min(side, 220))
        .clipShape(.rect(cornerRadius: Self.corner))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.label(for: photo))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier(AskAccessibility.questionPhoto)
        .task(id: photo) {
            guard image == nil, loaded == nil, let thumbnail else { return }
            loaded = await thumbnail(photo)
        }
    }

    static func label(for photo: AskQuestionPhoto) -> Text {
        photo.label.isEmpty
            ? AskPhotoChip.attachedLabel
            : Text(verbatim: photo.label)
    }
}

#endif
