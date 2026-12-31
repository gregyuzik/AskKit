#if os(iOS) || os(macOS)

import SwiftUI

/// What the menu bar's Earlier Chats and Actions act on (`AskCommands`): a list
/// the focused window's screen opens, which the screen hands up with
/// `focusedSceneValue`.
///
/// **A flag and an object, and no closure**, as the composer's Send and Stop
/// are (`AskComposerCommand` says why).
struct AskListCommand: Equatable {
    /// Whether there is a list to open.
    let isOffered: Bool
    let actions: AskListActions

    init(isOffered: Bool, actions: AskListActions) {
        self.isOffered = isOffered
        self.actions = actions
    }

    /// The list of earlier chats, which there is on a domain that keeps them,
    /// and while they aren't on screen already in the pane beside iPhone Duo's
    /// fold.
    init(offersHistory: Bool, listsChats: Bool, actions: AskListActions) {
        self.init(isOffered: offersHistory && !listsChats, actions: actions)
    }

    /// Opens the list, as the toolbar's button does.
    func show() {
        actions.show()
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isOffered == rhs.isOffered && lhs.actions === rhs.actions
    }
}

/// The screen's way to one of its lists as the menu bar calls it
/// (`AskListCommand`), handed the closure as each pass of the screen's body
/// builds it. Not observable, and nothing reads it in a body.
final class AskListActions {
    private var shows: () -> Void = {}

    /// This, holding `show` from here on.
    func holding(show: @escaping () -> Void) -> AskListActions {
        shows = show
        return self
    }

    func show() {
        shows()
    }
}

extension FocusedValues {
    /// The focused window's list of earlier chats.
    @Entry var askHistory: AskListCommand?
    /// The focused window's list of what the chat can do.
    @Entry var askActions: AskListCommand?
}

#endif
