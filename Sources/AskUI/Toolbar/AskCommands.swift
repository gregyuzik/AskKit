#if os(iOS) || os(macOS)

public import AskCore
public import SwiftUI

/// New Chat, Earlier Chats, Actions, Send and Stop in the menu bar on the Mac and on
/// iPad, and the newest turn's Copy Question, Copy Answer, Edit & Resend and
/// Ask Again.
///
/// An app's File menu is where a new-anything belongs, and a toolbar
/// button alone leaves ⇧⌘N working only while the window has focus, and the
/// shortcut undiscoverable otherwise. AskUI ships the item rather than leaving
/// it to each host, so every host has the same item, in the same place, with
/// the same shortcut.
///
/// **On iPad too**, whose menu bar shows a scene's commands as the Mac's does
/// (Apple's "Building and customizing the menu bar with SwiftUI"). An iPhone
/// has no menu bar, and there the items with a shortcut are key commands. The
/// composer and the toolbar keep the same shortcuts on their own controls,
/// which are found first (`keyboardShortcut(_:modifiers:)`: the active scene,
/// then the command groups), so none runs twice.
///
/// Attach it beside the scene:
///
/// ```swift
/// WindowGroup { AskScreen(store: store) }
///     .commands { AskCommands(store: store) }
/// ```
///
/// That is `AskCommands(isEnabled: store.hasTurns) { store.startOver() }`,
/// the spelling for a host whose New Chat does more than start over.
///
/// **`hasTurns`, not `!turns.isEmpty`.** This is read in the scene's body,
/// and `turns` changes with every streamed snapshot, so reading it there runs
/// the scene's body again for every word an answer writes. `hasTurns` changes
/// only when the thread goes from empty to not and back.
///
/// `.newItem` is the standard placement: it puts the item under File, above
/// the separator, where ⌘N's neighbors live. The shortcut matches
/// `AskNewChatButton` exactly, since a menu item and a toolbar button that
/// disagree about their key equivalent are worse than either alone.
///
/// **Earlier Chats under it**, the toolbar's other item (`AskHistoryButton`):
/// it opens the focused window's list, which its screen hands up
/// (`AskListCommand`), and is disabled on a domain that keeps no chats and
/// while the list is already on screen beside iPhone Duo's fold.
///
/// **Actions under that**, ⇧⌘K: the list of what the chat can do
/// (`AskDomain.chatActions`), disabled in an app that has none. A shortcut, where
/// Earlier Chats has none, because for a reader whose device has no model, or
/// whose language it reads badly, the list is the way to everything.
///
/// **Send and Stop beside it**, with the composer's own ⌘Return and ⌘., so
/// the two shortcuts are in a menu where a reader can find them. They act on
/// the composer in the focused window, whose screen hands them up as it draws
/// (`AskComposerCommand`), so neither init needs more than it takes. What it
/// hands up changes only when Send or Stop turns on or off: as the reader
/// types, on the first character and the last one deleted, and as a turn
/// starts and ends, so the menu's body runs then and not with every
/// keystroke. Send is enabled while that composer has a question and no turn
/// in flight, and Stop while a turn is in flight, as the composer's circle
/// is, so neither while the composer is disabled; with no Ask window focused,
/// both are disabled.
///
/// **The newest turn's four after them**, the items of its question's menu,
/// which a long press or a right-click reaches and a keyboard alone doesn't
/// (`AskQuestionBubble`). They act on the newest turn of the thread in the
/// focused window, which its screen hands up (`AskNewestTurnCommand`), and
/// look it up as they run. Enabled while that thread has a turn, and Copy
/// Answer once the turn's answer has words, as the bubble's menu offers it.
/// No shortcuts, for them or for Earlier Chats: ⌘C is the system's Copy, and
/// the keys left free are a host's to give. In the File menu rather than Edit, where a second Copy
/// beside the system's would read as the same item.
public struct AskCommands: Commands {
    private let isEnabled: Bool
    private let action: () -> Void

    /// The focused window's composer, if it has one.
    @FocusedValue(\.askComposer) private var composer
    /// The newest turn of the focused window's thread, if it has a screen.
    @FocusedValue(\.askNewestTurn) private var newestTurn
    /// The focused window's list of earlier chats, if it has a screen.
    @FocusedValue(\.askHistory) private var history
    /// The focused window's list of what the chat can do, if it has a screen.
    @FocusedValue(\.askActions) private var actions

    /// Creates New Chat with an action of the host's own.
    ///
    /// - Parameters:
    ///   - isEnabled: Whether the item can be chosen. Pass `store.hasTurns`,
    ///     read in the scene's body, rather than anything read from `turns`.
    ///   - action: What choosing the item, or pressing ⇧⌘N, does.
    public init(isEnabled: Bool, action: @escaping () -> Void) {
        self.isEnabled = isEnabled
        self.action = action
    }

    /// Creates New Chat for `store`: enabled while its thread has a turn, and
    /// starting the thread over when chosen.
    ///
    /// Build it in the scene's body, so the scene reads `hasTurns` and builds
    /// the item again when it changes.
    ///
    /// - Parameter store: The store whose thread the item starts over.
    public init<Domain: AskDomain>(store: AskConversationStore<Domain>) {
        self.init(isEnabled: store.hasTurns) { store.startOver() }
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button {
                action()
            } label: {
                Text("New Chat", bundle: #bundle, comment: "Toolbar button, and the menu bar item, shortcut ⇧⌘N, that ends the Ask conversation and starts an empty one.")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(!isEnabled)
            Button {
                history?.show()
            } label: {
                AskHistoryButton.title
            }
            .disabled(history?.isOffered != true)
            Button {
                actions?.show()
            } label: {
                AskActionLines.title
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(actions?.isOffered != true)
            Divider()
            Button {
                composer?.send()
            } label: {
                Text("Send", bundle: #bundle, comment: "VoiceOver label for the Ask composer's send button; and the menu bar item, shortcut ⌘↩, that sends the question.")
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(composer?.sends != true)
            Button {
                composer?.stop()
            } label: {
                AskComposerWords.stop
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(composer?.stops != true)
            Divider()
            Button {
                newestTurn?.copy()
            } label: {
                AskQuestionBubble.copyTitle
            }
            .disabled(newestTurn?.hasTurn != true)
            Button {
                newestTurn?.copyAnswer()
            } label: {
                AskQuestionBubble.copyAnswerTitle
            }
            .disabled(newestTurn?.hasAnswerText != true)
            Button {
                newestTurn?.edit()
            } label: {
                AskQuestionBubble.editTitle
            }
            .disabled(newestTurn?.hasTurn != true)
            Button {
                newestTurn?.askAgain()
            } label: {
                AskQuestionBubble.askAgainTitle
            }
            .disabled(newestTurn?.hasTurn != true)
        }
    }
}

#endif
