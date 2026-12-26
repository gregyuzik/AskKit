#if os(iOS) || os(macOS) || os(visionOS)

import Testing

@testable import AskUI

/// When the screen's bar has the History item.
@Suite(.hangBackstop) struct AskHistoryItemTests {
    /// A domain that keeps its chats has the item, typing or not, while its
    /// bars run along the top.
    @Test func aDomainThatKeepsItsChatsHasTheItem() {
        #expect(AskHistoryItem.shows(offersHistory: true, listsChats: false, isTyping: false, barsAreInStrip: false))
        #expect(AskHistoryItem.shows(offersHistory: true, listsChats: false, isTyping: true, barsAreInStrip: false))
    }

    /// A domain that forgets a chat with the process has nothing to list.
    @Test func aDomainThatKeepsNoChatsHasNoItem() {
        #expect(!AskHistoryItem.shows(offersHistory: false, listsChats: false, isTyping: false, barsAreInStrip: false))
        #expect(!AskHistoryItem.shows(offersHistory: false, listsChats: false, isTyping: false, barsAreInStrip: true))
    }

    /// Beside iPhone Duo's fold the chats are on screen, and the item would
    /// open a second copy of them.
    @Test func theChatsOnScreenTakeTheItemAway() {
        #expect(!AskHistoryItem.shows(offersHistory: true, listsChats: true, isTyping: false, barsAreInStrip: true))
        #expect(!AskHistoryItem.shows(offersHistory: true, listsChats: true, isTyping: false, barsAreInStrip: false))
    }

    /// In iPhone Duo's strip the keyboard's predictive bar covers the strip's
    /// last item, so the item goes while the reader types and is back when
    /// the keyboard is put away.
    @Test func typingTakesTheItemOutOfTheStripAndNowhereElse() {
        #expect(!AskHistoryItem.shows(offersHistory: true, listsChats: false, isTyping: true, barsAreInStrip: true))
        #expect(AskHistoryItem.shows(offersHistory: true, listsChats: false, isTyping: false, barsAreInStrip: true))
    }
}

#if os(iOS) || os(macOS)
/// What the menu bar's Earlier Chats is handed by the focused window's screen
/// (`AskHistoryCommand`).
@Suite(.hangBackstop) @MainActor struct AskHistoryCommandTests {
    /// Offered where there is a list to open: not on a domain that keeps no
    /// chats, nor while they are on screen beside iPhone Duo's fold.
    @Test func itIsOfferedWhereThereIsAListToOpen() {
        let actions = AskHistoryActions()
        #expect(AskHistoryCommand(offersHistory: true, listsChats: false, actions: actions).isOffered)
        #expect(!AskHistoryCommand(offersHistory: false, listsChats: false, actions: actions).isOffered)
        #expect(!AskHistoryCommand(offersHistory: true, listsChats: true, actions: actions).isOffered)
    }

    /// A new pass of the screen's body hands up an equal value, so the menu
    /// isn't rebuilt, and the item runs the closure handed in last.
    @Test func aNewPassIsNoChangeAndTheItemRunsTheLatest() {
        let actions = AskHistoryActions()
        var opened = ""
        let first = AskHistoryCommand(offersHistory: true, listsChats: false, actions: actions.holding { opened = "first" })
        let second = AskHistoryCommand(offersHistory: true, listsChats: false, actions: actions.holding { opened = "second" })
        #expect(first == second)
        first.show()
        #expect(opened == "second")
        #expect(first != AskHistoryCommand(offersHistory: true, listsChats: false, actions: AskHistoryActions()))
        #expect(first != AskHistoryCommand(offersHistory: false, listsChats: false, actions: actions))
    }
}
#endif

#endif
