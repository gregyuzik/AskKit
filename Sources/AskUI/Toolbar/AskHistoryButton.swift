#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
public import SwiftUI

/// The reader's earlier chats, beside New Chat: the way back to a chat New
/// Chat put away.
///
/// `AskScreen` offers it only on a domain that keeps its chats
/// (`AskConversationStore.offersHistory`). Monochrome for the reason
/// `AskNewChatButton` gives: without it, a `Label`'s icon renders black on
/// glass.
public struct AskHistoryButton: View {
    private let action: () -> Void

    /// Creates the button.
    ///
    /// - Parameter action: What a tap does. `AskScreen` loads the earlier
    ///   chats and presents a list of its own. A host's own list loads them
    ///   with `AskConversationStore.loadHistory()`, reads `history`, and opens
    ///   or deletes one with `openThread(_:)` or `deleteThread(_:)`.
    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label {
                Self.title
            } icon: {
                Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
            }
        }
        .symbolRenderingMode(.monochrome)
        // What Voice Control answers to: the label, and "History", what a
        // clock in a bar is called.
        .accessibilityInputLabels([
            Self.title,
            Text("History", bundle: #bundle, comment: "Voice Control name for the toolbar button that lists the reader's earlier Ask chats, beside its label 'Earlier Chats'.")
        ])
        .accessibilityIdentifier(AskAccessibility.history)
    }

    /// The button's name, the menu bar's (`AskCommands`) and the heading's over
    /// the chats it lists.
    static var title: Text {
        Text("Earlier chats", bundle: #bundle, comment: "The reader's earlier Ask chats: the toolbar button that lists them, the menu bar item that does the same, and the heading above them in that list.")
    }
}

/// Whether the screen's bar has the History item, decided apart from the
/// screen so the cases can be pinned (`AskHistoryItemTests`).
///
/// **Only on a domain that keeps its chats, and not while they are on screen**
/// in the pane beside iPhone Duo's fold: the button would open a second copy
/// of the list beside them.
///
/// **Not while the reader types with the bars in iPhone Duo's strip.** The
/// strip is laid out against the keyboard's frame, and the keyboard's
/// predictive bar stands above that frame, over the strip's foot. History is
/// the strip's last item, so on the closed Duo upright the predictive bar
/// covered its lower third: the strip began its items at y 418, and the
/// predictive bar began at about 374. The list is a way back, and a reader
/// mid-question has Done to put the keyboard away first. A bar along the top
/// is nowhere near the keyboard, and keeps the item.
nonisolated enum AskHistoryItem {
    static func shows(offersHistory: Bool, listsChats: Bool, isTyping: Bool, barsAreInStrip: Bool) -> Bool {
        guard offersHistory, !listsChats else { return false }
        return !(isTyping && barsAreInStrip)
    }
}

#if os(iOS) || os(macOS)
/// What the menu bar's Earlier Chats acts on (`AskCommands`): the list of the
/// focused window's screen, which the screen hands up with
/// `focusedSceneValue`.
///
/// **A flag and an object, and no closure**, as the composer's Send and Stop
/// are (`AskComposerCommand` says why).
struct AskHistoryCommand: Equatable {
    /// Whether there is a list to open: the domain keeps its chats, and they
    /// aren't on screen already in the pane beside iPhone Duo's fold.
    let isOffered: Bool
    let actions: AskHistoryActions

    init(offersHistory: Bool, listsChats: Bool, actions: AskHistoryActions) {
        isOffered = offersHistory && !listsChats
        self.actions = actions
    }

    /// Opens the list, as the toolbar's button does.
    func show() {
        actions.show()
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isOffered == rhs.isOffered && lhs.actions === rhs.actions
    }
}

/// The screen's way to its list as the menu bar calls it
/// (`AskHistoryCommand`), handed the closure as each pass of the screen's body
/// builds it. Not observable, and nothing reads it in a body.
final class AskHistoryActions {
    private var shows: () -> Void = {}

    /// This, holding `show` from here on.
    func holding(show: @escaping () -> Void) -> AskHistoryActions {
        shows = show
        return self
    }

    func show() {
        shows()
    }
}

extension FocusedValues {
    /// The focused window's list of earlier chats (`AskHistoryCommand`).
    @Entry var askHistory: AskHistoryCommand?
}
#endif

#endif
