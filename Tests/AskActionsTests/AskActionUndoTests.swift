@testable import AskActions
import Foundation
import Testing

/// A change, and taking it back: whole or not at all, and only where what it
/// wrote is still there.
struct AskActionUndoTests {
    private let shelf = Shelf()

    @Test func aChangeSaysWhatItDidAndIsTakenBack() async throws {
        let done = try await shelf.actions.run(shelf.lend.request("dune", "Ana"))
        #expect(done.line == "Lent.")
        #expect(shelf.books["dune"]?.borrower == "Ana")
        // As a chat keeps it, for weeks.
        let undo = try kept(#require(done.undo))
        #expect(await shelf.actions.undo(undo) == .undone)
        #expect(shelf.books["dune"]?.borrower == nil)
    }

    @Test func anUndoAskedForTwiceIsMadeOnce() async throws {
        let undo = try #require(await shelf.actions.run(shelf.lend.request("dune", "Ana")).undo)
        #expect(await shelf.actions.undo(undo) == .undone)
        #expect(await shelf.actions.undo(undo) == .changedSince)
        #expect(shelf.books["dune"]?.borrower == nil)
    }

    @Test func anUndoLeavesALaterChangeAlone() async throws {
        let undo = try #require(await shelf.actions.run(shelf.lend.request("dune", "Ana")).undo)
        shelf.books["dune"]?.borrower = "Ben"
        #expect(await shelf.actions.undo(undo) == .changedSince)
        #expect(shelf.books["dune"]?.borrower == "Ben")
        shelf.books["dune"] = nil
        #expect(await shelf.actions.undo(undo) == .gone)
        #expect(shelf.books["dune"] == nil)
    }

    @Test func whatChangedNothingHasNothingToUndo() async throws {
        _ = try await shelf.actions.run(shelf.lend.request("dune", "Ana"))
        let done = try await shelf.actions.run(shelf.lend.request("dune", "Ben"))
        #expect(done.line == "It's lent already.")
        #expect(done.undo == nil)
    }

    // MARK: Going wrong

    @Test func aChangeThatFailsSaysSoInTheAppsWordsOrTheLibrarys() async throws {
        shelf.isFull = true
        let failed = await #expect(throws: AskActionFailure.self) { try await shelf.actions.run(shelf.lend.request("dune", "Ana")) }
        #expect(failed?.reason == .failed)
        #expect(failed?.line == AskActionFailure(.failed).line)

        let action = AskAction(
            id: "add", title: "Add", systemImage: "plus", needs: .nothing,
            change: { _ in throw AskActionFailure("There's no room.") }, undo: { (_: Int) in .undone })
        let said = await #expect(throws: AskActionFailure.self) { try await AskActionList { action }.run(action.request()) }
        #expect(said?.line == "There's no room.")
        #expect(said.map { String(localized: $0.localizedStringResource) } == "There's no room.")
    }

    /// Siri and Shortcuts say a failure by its resource, which is a format.
    @Test func aFailuresLineIsSaidAsItIsWritten() {
        let line = #"100% of "Dune" %@ \(x)"#
        #expect(String(localized: AskActionFailure(line).localizedStringResource) == line)
    }

    @Test func anUndoThatThrowsChangedNothing() async throws {
        let undo = try #require(await shelf.actions.run(shelf.lend.request("dune", "Ana")).undo)
        shelf.isFull = true
        #expect(await shelf.actions.undo(undo) == .notSaved)
        #expect(shelf.books["dune"]?.borrower == "Ana")
        shelf.isFull = false
        #expect(await shelf.actions.undo(undo) == .undone)
    }

    @Test func anUndoCanSayWhyInTheAppsWords() async {
        let action = AskAction(
            id: "add", title: "Add", systemImage: "plus", needs: .nothing,
            change: { _ in .changed("Added.", undo: 1) }, undo: { (_: Int) in throw AskActionFailure("The photo isn't on this device.") })
        let outcome = await AskActionList { action }.undo(AskActionUndo(action: "add", value: Data("1".utf8)))
        #expect(outcome == .refused("The photo isn't on this device."))
        #expect(outcome.line == "The photo isn't on this device.")
    }

    /// A saved chat can hold an action the app has since dropped, or one whose
    /// undo value it has since changed.
    @Test func anActionThatIsGoneSaysSo() async throws {
        let done = try await shelf.actions.run(shelf.lend.request("dune", "Ana"))
        let newer = AskActionList { shelf.statistics }
        await #expect(throws: AskActionFailure(.unknown)) { try await newer.run(shelf.lend.request("emma", "Ana")) }
        let undo = try #require(done.undo)
        #expect(await newer.undo(undo) == .unknown)
        #expect(await shelf.actions.undo(AskActionUndo(action: "lend", value: Data("{}".utf8))) == .unknown)
        #expect(await shelf.actions.undo(AskActionUndo(action: "theme", value: undo.value)) == .unknown)
        #expect(shelf.books["dune"]?.borrower == "Ana")
    }

    /// Every item of a bulk change goes with it, on the undo manager's stack or
    /// in a file. Past 8 MiB the change is made by then, so it is said to be,
    /// with no undo.
    @Test func anUndoValueTooLongToKeepIsLeftOut() async throws {
        let action = AskAction(
            id: "write", title: "Write", systemImage: "pencil", needs: .text("text", upTo: .max),
            change: { .changed("Written.", undo: $0) }, undo: { (_: String) in .undone })
        let list = AskActionList { action }
        let most = String(repeating: "a", count: AskActionUndo.maxBytes - 2)
        #expect(try await list.run(action.request(most)).undo != nil)
        let done = try await list.run(action.request(most + "a"))
        #expect(done.line == "Written.")
        #expect(done.undo == nil)
    }

    // MARK: A setting

    @Test func aSettingGoesBackToWhatItWas() async throws {
        let done = try await shelf.actions.run(shelf.pickTheme.request(.night))
        #expect(done.line == "The theme is night.")
        #expect(shelf.theme == .night)
        #expect(try await shelf.actions.undo(kept(#require(done.undo))) == .undone)
        #expect(shelf.theme == .plain)
        #expect(try await shelf.actions.undo(#require(done.undo)) == .changedSince)
        #expect(try await shelf.actions.run(shelf.pickTheme.request(.plain)).undo == nil)
    }

    /// A lock, or a system that says no: the setting reads as it did.
    @Test func aSettingThatDidNotTakeIsAFailure() async throws {
        shelf.isFull = true
        await #expect(throws: AskActionFailure(.failed)) { try await shelf.actions.run(shelf.pickTheme.request(.night)) }
        shelf.isFull = false
        let undo = try #require(await shelf.actions.run(shelf.pickTheme.request(.night)).undo)
        shelf.isFull = true
        #expect(await shelf.actions.undo(undo) == .notSaved)
    }

    // MARK: The rule

    @Test func aRewriteIsPutBackOnlyOverWhatItWrote() throws {
        let rewrite = try kept(AskRewrite<String?>(before: nil, after: "Dune"))
        var name: String? = "Dune"
        #expect(rewrite.putBack(over: name) { name = $0 } == .undone)
        #expect(name == nil)
        #expect(rewrite.putBack(over: name) { name = $0 } == .changedSince)
        name = "Emma"
        #expect(rewrite.putBack(over: name) { name = $0 } == .changedSince)
        #expect(name == "Emma")
        #expect(throws: Shelf.Full.self) { try rewrite.putBack(over: "Dune") { _ in throw Shelf.Full() } }
    }

    // MARK: The system's Undo

    @Test func theSystemsUndoTakesAChangeBackAndRedoMakesItAgain() async throws {
        let manager = UndoManager()
        _ = try await shelf.actions.run(shelf.lend.request("dune", "Ana"), undoManager: manager)
        #expect(manager.undoActionName == "Mark as Lent")
        for _ in 0..<2 {
            manager.undo()
            await settled { shelf.books["dune"]?.borrower == nil }
            #expect(manager.canRedo)
            manager.redo()
            await settled { shelf.books["dune"]?.borrower == "Ana" }
            #expect(manager.canUndo)
        }
    }

    @Test func aRefusedUndoLeavesNoRedoAndSaysWhy() async throws {
        let manager = UndoManager()
        let said = Outcomes()
        _ = try await shelf.actions.run(shelf.lend.request("dune", "Ana"), undoManager: manager) { said.all.append($0) }
        shelf.books["dune"]?.borrower = "Ben"
        manager.undo()
        await settled { !said.all.isEmpty }
        #expect(said.all == [.changedSince])
        #expect(!manager.canRedo)
        #expect(shelf.books["dune"]?.borrower == "Ben")
    }

    /// Both keys before the undo has said anything. Made again, the change would
    /// write over the later one that the undo left alone.
    @Test func aRedoAfterARefusedUndoDoesNothing() async throws {
        let manager = UndoManager()
        let said = Outcomes()
        let runs = Outcomes()
        let count = AskAction(
            id: "count", title: "Count", systemImage: "plus", needs: .nothing,
            change: { @MainActor _ in runs.all.append(.undone); return .changed("Counted.", undo: 1) },
            undo: { (_: Int) in .changedSince })
        _ = try await AskActionList { count }.run(count.request(), undoManager: manager) { said.all.append($0) }
        manager.undo()
        manager.redo()
        await settled { !said.all.isEmpty && !manager.canUndo && !manager.canRedo }
        #expect(said.all == [.changedSince])
        #expect(runs.all.count == 1)
    }

    @Test func twoChangesAreTwoUndos() async throws {
        let manager = UndoManager()
        _ = try await shelf.actions.run(shelf.lend.request("dune", "Ana"), undoManager: manager)
        _ = try await shelf.actions.run(shelf.lend.request("emma", "Ana"), undoManager: manager)
        manager.undo()
        await settled { shelf.books["emma"]?.borrower == nil }
        #expect(shelf.books["dune"]?.borrower == "Ana")
        #expect(manager.canUndo)
    }

    @Test func whatChangedNothingIsNoUndoOfTheSystems() async throws {
        let manager = UndoManager()
        shelf.books["dune"]?.borrower = "Ben"
        _ = try await shelf.actions.run(shelf.lend.request("dune", "Ana"), undoManager: manager)
        #expect(!manager.canUndo)
        // No window, as for an App Intent in the background.
        _ = try await shelf.actions.run(shelf.lend.request("emma", "Ana"), undoManager: nil)
        #expect(shelf.books["emma"]?.borrower == "Ana")
    }

    @MainActor private final class Outcomes {
        var all: [AskUndoOutcome] = []
    }

    /// Waits for what an undo manager set going, which it doesn't wait for.
    private func settled(_ isSo: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<10_000 where !isSo() { await Task.yield() }
        #expect(isSo(), sourceLocation: sourceLocation)
    }
}
