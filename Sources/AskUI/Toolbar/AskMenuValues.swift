#if os(iOS) || os(macOS)

import AskCore
import SwiftUI

/// Hands the menu bar what its items act on (`AskCommands`), for the window
/// the screen is in: the newest turn, the lists of earlier chats and of actions, and
/// the question bar's Send and Stop.
///
/// **All at once, and only once the screen is up.** SwiftUI updates a
/// scene's focused values once a frame, and logs a fault for a second update in
/// one ("FocusedValue update tried to update multiple times per frame"). Two
/// things made a second:
///
/// - The composer handing up its own. It is the content of a `safeAreaBar`,
///   which SwiftUI builds as it lays the screen out, once the screen has handed
///   up the other two.
/// - A saved chat, read back as the screen first appears: the newest turn's
///   value changed in the frame that had brought it.
///
/// A task starts once the screen has appeared, and what it sets is drawn in a
/// frame of its own.
///
/// **A modifier of its own**, since it reads the draft: a keystroke runs this
/// body, which draws nothing, and not the screen's (`AskComposerBar`).
struct AskMenuValues<Domain: AskDomain>: ViewModifier {
    let store: AskConversationStore<Domain>
    /// What the question bar's Send asks from (`AskScreen.askedFrom(_:)`).
    let askedFrom: String?
    let newestTurn: AskNewestTurnCommand
    let history: AskListCommand
    let actions: AskListCommand
    /// What Send and Stop call: one object for the screen's life, holding each
    /// pass's closures, so the value compares equal until what it says changes.
    @State private var composerActions = AskComposerActions()
    @State private var screenIsUp = false
    /// Whether what is round the screen leaves it enabled.
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.askNewestTurn, screenIsUp ? newestTurn : nil)
            .focusedSceneValue(\.askHistory, screenIsUp ? history : nil)
            .focusedSceneValue(\.askActions, screenIsUp ? actions : nil)
            .focusedSceneValue(\.askComposer, screenIsUp ? composer : nil)
            .task { screenIsUp = true }
    }

    private var composer: AskComposerCommand {
        AskComposerCommand(store: store, askedFrom: askedFrom, isEnabled: isEnabled, actions: composerActions)
    }
}

#endif
