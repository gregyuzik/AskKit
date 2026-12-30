@testable import AskActions
import Foundation
import Testing

/// A list of actions: what each says of itself, and what is offered now.
struct AskActionListTests {
    private let shelf = Shelf()

    @Test func aListSaysWhatEachActionNeeds() throws {
        let lend = try #require(shelf.actions["lend"])
        #expect(lend.title == "Mark as Lent")
        #expect(lend.guide == "mark a book as lent out")
        #expect(lend.needs == [
            AskAnyNeed(name: "book", kind: .thing("book")), AskAnyNeed(name: "borrower", kind: .text(upTo: 20))
        ])
        #expect(shelf.actions["theme"]?.needs == [AskAnyNeed(name: "theme", kind: .choice([
            AskChoice(id: "plain", title: "Plain"), AskChoice(id: "night", title: "Night")
        ]))])
        #expect(shelf.actions["statistics"]?.needs.isEmpty == true)
        #expect(AskNeed<String?>.optional(.text("when")).parts.map(\.isOptional) == [true])
        #expect(shelf.actions["lent"] == nil)
    }

    /// What an App Intent goes by before it starts, with no window up.
    @Test func anActionSaysWhetherItNeedsTheApp() {
        #expect(!shelf.lend.needsApp)
        #expect(shelf.lend.opens == nil)
        #expect(shelf.rate.needsApp)
        #expect(shelf.rate.opens == .sheet)
        #expect(shelf.statistics.opens == .page)
        #expect(!shelf.lend.isConfirmedFirst)
    }

    /// Opening is a screen's to do, so running one opens nothing and says so.
    @Test func anActionThatOpensIsNotRun() async {
        await #expect(throws: AskActionFailure(.opens)) { try await shelf.actions.run(shelf.rate.request("dune")) }
        await #expect(throws: AskActionFailure(.opens)) { try await shelf.actions.run(shelf.statistics.request()) }
    }

    @Test func whatASheetDidIsUndoneThroughTheList() async throws {
        shelf.books["dune"]?.rating = 5
        let done = shelf.rate.done("Rated.", undo: AskRewrite(before: nil, after: 5))
        #expect(done.line == "Rated.")
        #expect(try await shelf.actions.undo(kept(#require(done.undo))) == .undone)
        #expect(shelf.books["dune"]?.rating == nil)
        #expect(AskActionDone("Seen.").undo == nil)
    }

    @Test func aRequestIsSummedUpInTheAppsWords() async {
        #expect(await shelf.actions.summary(of: shelf.lend.request("dune", "Ana")) == "Lend Dune to Ana")
        // Gone, so the app has no words for it.
        #expect(await shelf.actions.summary(of: shelf.lend.request("ulysses", "Ana")) == "Mark as Lent")
        #expect(await shelf.actions.summary(of: shelf.statistics.request()) == "Show Statistics")
    }

    @Test func aRefusedActionIsNeitherOfferedNorRun() async {
        #expect(await shelf.actions.offered().map(\.id) == ["lend", "theme", "rate", "statistics"])
        #expect(await shelf.actions.refusal(of: shelf.lend.request("dune", "Ana")) == nil)
        #expect(await shelf.actions.refusal(of: shelf.lend.request("ulysses", "Ana"))?.line == "That book isn't here.")
        let failed = await #expect(throws: AskActionFailure.self) {
            try await shelf.actions.run(shelf.lend.request("ulysses", "Ana"))
        }
        #expect(failed?.reason == .refused)
        #expect(failed?.line == "That book isn't here.")

        shelf.isClosed = true
        #expect(await shelf.actions.offered().map(\.id) == ["theme", "rate", "statistics"])
        _ = await #expect(throws: AskActionFailure.self) { try await shelf.actions.run(shelf.lend.request("dune", "Ana")) }
        #expect(shelf.books["dune"]?.borrower == nil)
        #expect(await shelf.actions.refusal(of: AskActionRequest(action: "gone")) == AskActionFailure(.unknown))
    }

    @Test func aMistakeInAListIsNamedAndItsFirstActionKept() {
        let twice = AskAction(
            id: "twice", title: "Move", systemImage: "folder", needs: .all(.thing("shelf"), .thing("shelf")),
            change: { (_: String, _: String) in .unchanged("") }, undo: { (_: Int) in .undone })
        let list = AskActionList {
            shelf.lend
            twice
            AskAction(id: "lend", title: "Another", systemImage: "book", needs: .nothing, opens: .page)
        }
        #expect(list.mistakes == ["twice needs two values called shelf", "two actions are called lend"])
        #expect(list["lend"]?.title == "Mark as Lent")
        #expect(list.actions.count == 2)
        #expect(shelf.actions.mistakes.isEmpty)
    }

    @Test func aListIsBuiltFromLoopsAndConditions() {
        let list = AskActionList {
            for theme in Shelf.Theme.allCases {
                AskAction(id: theme.rawValue, title: theme.rawValue, systemImage: "paintpalette", needs: .nothing, opens: .page)
            }
            if shelf.isClosed { shelf.lend } else { shelf.rate }
            if shelf.isFull { shelf.pickTheme }
        }
        #expect(list.actions.map(\.id) == ["plain", "night", "rate"])
    }

    // MARK: Where the work runs

    /// So a switch in a view can be drawn as it was set.
    @Test func workOnTheMainActorIsDoneBeforeAViewIsDrawnAgain() {
        let shelf = shelf
        Task.immediate { _ = try? await shelf.actions.run(shelf.pickTheme.request(.night)) }
        #expect(shelf.theme == .night)
    }

    @Test func workCanLeaveTheMainActor() async throws {
        let action = AskAction(
            id: "read", title: "Read", systemImage: "book", needs: .nothing,
            change: { @concurrent _ in .unchanged(pthread_main_np() == 0 ? "off" : "on") }, undo: { (_: Int) in .undone })
        #expect(try await AskActionList { action }.run(action.request()).line == "off")
    }

    @Test func everyOutcomeButAnUndoneOneHasALine() {
        #expect(AskUndoOutcome.undone.line == nil)
        for outcome in [AskUndoOutcome.changedSince, .gone, .notSaved, .unknown] { #expect(outcome.line?.isEmpty == false) }
        for reason in [AskActionFailure.Reason.failed, .unknown, .unreadable, .opens] { #expect(!AskActionFailure(reason).line.isEmpty) }
    }
}
