import AskActions
@testable import AskIntents
import Foundation
import Testing

/// The undo of what an intent did, from the undo manager the system gave it to
/// the app's own window. `Shelf.swift` is a link to AskActionsTests' own.
struct AskIntentUndoTests {
    private let shelf = Shelf()
    private let undo = AskIntentUndo()
    private let window = UndoManager()
    /// What the system gives an intent it runs with no window.
    private let standIn = UndoManager()

    // MARK: No window

    @Test func theFirstWindowUndoesWhatWasDoneWithNone() async throws {
        try await lend("dune", undoManager: nil)
        #expect(undo.isWaiting)
        undo.handOver(to: window)
        #expect(!undo.isWaiting)
        #expect(window.undoActionName == "Mark as Lent")
        // A second window gets none of it.
        let second = UndoManager()
        undo.handOver(to: second)
        #expect(!second.canUndo)

        window.undo()
        await settled { shelf.borrowers == [nil, nil] }
        window.redo()
        await settled { shelf.borrowers == ["Ana", nil] }
        window.undo()
        await settled { shelf.borrowers == [nil, nil] }
    }

    /// The last done is the first undone, above what the window did itself.
    @Test func whatWasDoneOneByOneIsUndoneOneByOne() async throws {
        _ = try await shelf.actions.run(shelf.pickTheme.request(.night), undoManager: window)
        try await lend("dune", undoManager: nil)
        try await lend("emma", undoManager: nil)
        undo.handOver(to: window)
        window.undo()
        await settled { shelf.borrowers == ["Ana", nil] }
        window.undo()
        await settled { shelf.borrowers == [nil, nil] }
        #expect(shelf.theme == .night)
        window.undo()
        await settled { shelf.theme == .plain }
    }

    @Test func whatChangedNothingWaitsForNoWindow() async throws {
        shelf.books["dune"]?.borrower = "Ben"
        try await lend("dune", undoManager: nil)
        #expect(!undo.isWaiting)
        try await undo.run([], of: shelf.actions, undoManager: nil, onUndo: nil)
        #expect(!undo.isWaiting)
    }

    // MARK: A stand-in for one

    /// On both stacks, and undone from either it is off the other: two undos of
    /// one change would say that it had been changed since.
    @Test(arguments: [true, false])
    func undoneFromOneStackItLeavesTheOther(inTheWindow: Bool) async throws {
        try await lend("dune", undoManager: standIn)
        undo.handOver(to: window)
        #expect(standIn.canUndo && window.canUndo)
        let (chosen, other) = inTheWindow ? (window, standIn) : (standIn, window)
        chosen.undo()
        #expect(!other.canUndo && !other.canRedo)
        await settled { shelf.borrowers == [nil, nil] }
        #expect(chosen.canRedo)
        chosen.redo()
        await settled { shelf.borrowers == ["Ana", nil] }
        #expect(chosen.canUndo && !other.canUndo)
    }

    @Test func whatWasUndoneBeforeTheWindowCameIsNotHandedOver() async throws {
        try await lend("dune", undoManager: standIn)
        standIn.undo()
        undo.handOver(to: window)
        #expect(!window.canUndo && !undo.isWaiting)
        await settled { shelf.borrowers == [nil, nil] }
    }

    // MARK: With a window

    @Test func aWindowTheAppHasTakesItAtOnce() async throws {
        undo.add(window) { _ in }
        try await lend("dune", undoManager: window)
        #expect(!undo.isWaiting)
        window.undo()
        await settled { shelf.borrowers == [nil, nil] }
        #expect(!window.canUndo)
    }

    // MARK: Changed since

    @Test func aWindowSaysWhyAnUndoPutNothingBack() async throws {
        let said = Outcomes(), told = Outcomes()
        try await undo.run([shelf.lend.request("dune", "Ana")], of: shelf.actions, undoManager: standIn) { told.all.append($0) }
        undo.handOver(to: window) { said.all.append($0) }
        shelf.books["dune"]?.borrower = "Ben"
        window.undo()
        await settled { !said.all.isEmpty }
        #expect(said.all == [.changedSince] && told.all == [.changedSince])
        #expect(shelf.borrowers == ["Ben", nil])
        for manager in [window, standIn] { #expect(!manager.canUndo && !manager.canRedo) }
    }

    @Test func aWindowSaysNothingOfAnUndoThatWorked() async throws {
        let said = Outcomes(), told = Outcomes()
        undo.handOver(to: window) { said.all.append($0) }
        try await undo.run([shelf.lend.request("dune", "Ana")], of: shelf.actions, undoManager: window) { told.all.append($0) }
        // The next hand-over leaves the window its own way to say it.
        undo.handOver(to: window)
        window.undo()
        await settled { !told.all.isEmpty }
        #expect(told.all == [.undone] && said.all.isEmpty)
        window.redo()
        await settled { shelf.borrowers == ["Ana", nil] }
        shelf.books["dune"] = nil
        window.undo()
        await settled { !said.all.isEmpty }
        #expect(said.all == [.gone])
    }

    private func lend(_ book: String, undoManager: UndoManager?) async throws {
        try await undo.run([shelf.lend.request(book, "Ana")], of: shelf.actions, undoManager: undoManager, onUndo: nil)
    }
}

/// What an intent asks before it does what an app would have confirmed first.
struct AskIntentQuestionTests {
    @MainActor private final class Trash {
        var items = ["a", "b", "c"]
    }

    private let trash = Trash()

    private var delete: AskAction<String, String> {
        AskAction(
            id: "delete", title: "Move to Trash", detail: "It stays there for 30 days.", systemImage: "trash", isConfirmedFirst: true,
            needs: .thing("item"), summary: { "Move \($0) to the trash" }, button: { $0 == "b" ? "Move b" : nil },
            refusal: { @MainActor [trash] item in item.map { !trash.items.contains($0) } == true ? "It isn't here." : nil },
            change: { .changed("Moved.", undo: $0) }, undo: { _ in .undone })
    }

    private var empty: AskAction<Void, Int> {
        AskAction(
            id: "empty", title: "Empty Trash", systemImage: "trash.slash", isConfirmedFirst: true, needs: .nothing,
            change: { _ in .unchanged("Empty.") }, undo: { _ in .undone })
    }

    private var rename: AskAction<Void, Int> {
        AskAction(id: "rename", title: "Rename", systemImage: "pencil", needs: .nothing, change: { _ in .unchanged("Same.") }, undo: { _ in .undone })
    }

    private var actions: AskActionList {
        AskActionList {
            delete
            empty
            rename
        }
    }

    @Test func whatNeedsNoYesIsNotAskedAbout() async throws {
        #expect(try await actions.question(about: [rename.request()]) == nil)
        #expect(try await actions.question(about: []) == nil)
    }

    @Test func theQuestionIsTheActionsOwnWordsOnOneLine() async throws {
        let one = try #require(await actions.question(about: [rename.request(), delete.request("a")]))
        #expect(one.words == "Move a to the trash · It stays there for 30 days.")
        #expect(one.button == "Move to Trash")
        let both = try #require(await actions.question(about: [delete.request("a"), delete.request("c")]))
        #expect(both.words == "Move a to the trash · Move c to the trash · It stays there for 30 days.")
        #expect(both.button == "Move to Trash")
        // The button says what is so of all of them, or nothing of its own.
        #expect(try await actions.question(about: [delete.request("a"), delete.request("b")])?.button == nil)
        #expect(try await actions.question(about: [delete.request("a"), empty.request()])?.button == nil)
    }

    @Test func nobodyIsAskedAboutWhatCannotBeDone() async {
        let refused = await #expect(throws: AskActionFailure.self) {
            try await actions.question(about: [delete.request("a"), delete.request("d")])
        }
        #expect(refused?.line == "It isn't here.")
    }
}
