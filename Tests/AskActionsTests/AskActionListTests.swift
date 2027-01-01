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
            AskChoice("plain", "Plain"), AskChoice("night", "Night")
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

    // MARK: - Names

    /// The name is for a model alone: what is saved and what is run go by the
    /// id.
    @Test func anActionHasANameBesideItsID() async throws {
        #expect(shelf.lend.name == "lend")
        let lend = shelf.lend.known(as: "give")
        #expect(lend.id == "lend" && lend.name == "give")
        #expect(lend.request("dune", "Ana").action == "lend")
        let done = try await AskActionList { lend }.run(lend.request("dune", "Ana"))
        #expect(done.undo?.action == "lend")
    }

    /// So has one whose types are gone, as it is in a list, and a guide of its own
    /// with it. What is run and shown is the same.
    @Test func anActionOfAListCanBeNamedToo() async throws {
        let listed = try #require(AskActionList { shelf.lend }.actions.first), named = listed.known(as: "give", guide: "give a book away")
        #expect(named.id == "lend" && named.name == "give" && named.guide == "give a book away")
        #expect(named.title == listed.title && named.systemImage == listed.systemImage && named.needs == listed.needs)
        #expect(listed.known(as: "give").guide == listed.guide)
        #expect(!named.isForNothingNamed && listed.known(as: "give", whenNothingIsNamed: true).isForNothingNamed)
        #expect(try await AskActionList { [named] }.run(shelf.lend.request("dune", "Ana")).undo?.action == "lend")
    }

    /// Two of one name have to differ in the kind of thing they are about, or in
    /// whether they take a length of time or the hours.
    @Test func actionsOfOneNameHaveToBeToldApart() {
        func action<Input: Sendable>(_ id: String, needs: AskNeed<Input>) -> AskAction<Input, Never> {
            AskAction(id: id, title: id, systemImage: "bell", needs: needs, opens: .page).known(as: "mute")
        }
        let long = AskNeed<Duration>.length("for", in: .seconds(60) ... .seconds(86_400))
        let list = AskActionList {
            action("book", needs: AskNeed<String>.thing("book"))
            action("shelf", needs: AskNeed<String>.thing("shelf"))
            action("book_for", needs: .all(AskNeed<String>.thing("book"), long))
            action("hours", needs: .hours("hours"))
            action("all", needs: .nothing)
        }
        #expect(list.mistakes.isEmpty)

        let same = AskActionList {
            action("book", needs: AskNeed<String>.thing("book"))
            // A choice, a thing it can do without and a longer list tell nothing.
            action("books", needs: .all(AskNeed<[String]>.things("book", upTo: 3), .optional(AskNeed<String>.thing("shelf")), .onOff()))
            action("all", needs: .nothing)
            action("sound", needs: .onOff())
            action("for", needs: long)
            action("choice", needs: .length("for", oneOf: [.seconds(60)]))
        }
        #expect(same.mistakes == [
            "book and books are both known as mute, and no request tells them apart: both need a thing of the kind “book”",
            "all and sound are both known as mute, and no request tells them apart: neither needs a thing, a length of time or hours",
            "for and choice are both known as mute, and no request tells them apart: both need a length of time"
        ])
        // One for when nothing is named has to need nothing named.
        #expect(AskActionList {
            action("book", needs: AskNeed<String>.thing("book")).known(as: "mute", whenNothingIsNamed: true)
        }.mistakes == ["book is for when nothing is named, and needs a thing"])
        // An id is a name too.
        #expect(AskActionList {
            action("mute_all", needs: .nothing)
            AskAction(id: "mute", title: "Mute", systemImage: "bell", needs: .nothing, opens: .page)
        }.mistakes.count == 1)
    }

    /// What opens one item opens something, about a thing.
    @Test func anItemIsOpenedByWhatOpensAThing() {
        let book = AskNeed<String>.thing("book")
        let list = AskActionList {
            AskAction<String, Never>(id: "book", title: "Open", systemImage: "book", needs: book, opens: .page).openingOneItem()
            AskAction<Void, Never>(id: "shelves", title: "Shelves", systemImage: "book", needs: .nothing, opens: .page).openingOneItem()
            AskAction(id: "lend", title: "Lend", systemImage: "book", needs: book, change: { _ in .changed("Lent.", undo: "") }, undo: { (_: String) in .undone })
                .openingOneItem()
        }
        #expect(list.mistakes == ["shelves is said to open one item, and needs no thing", "lend is said to open one item, and opens nothing"])
        #expect(list.actions.map(\.opensOneItem) == [true, true, true])
        // For one taken from a list, and whatever it is known as.
        let taken = AskAction<String, Never>(id: "page", title: "Open", systemImage: "book", needs: book, opens: .page).erased
        #expect(!taken.opensOneItem && taken.openingOneItem().known(as: "open").opensOneItem)
    }
}
