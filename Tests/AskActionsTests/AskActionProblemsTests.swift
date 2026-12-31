@testable import AskActions
@testable import AskActionsTesting
import Foundation
import Testing

/// The test kit, on actions that are right and on one wrong in each way.
struct AskActionProblemsTests {
    private let shelf = Shelf()

    /// An action that rates Dune, with its change and its undo as given.
    private func rating(
        change: @escaping @MainActor @Sendable (Shelf) -> AskChange<Int> = { $0.books["dune"]?.rating = 5; return .changed("Rated.", undo: 5) },
        undo: @escaping @MainActor @Sendable (Shelf, Int) -> AskUndoOutcome
    ) -> AskActionList {
        let shelf = shelf
        return AskActionList {
            AskAction(
                id: "five", title: "Rate Five", systemImage: "star", needs: .nothing,
                change: { @MainActor _ in change(shelf) }, undo: { @MainActor (wrote: Int) in undo(shelf, wrote) })
        }
    }

    private func kinds(_ actions: AskActionList) async -> [AskActionProblem.Kind] {
        let shelf = shelf
        return await actions.problems(
            with: [AskActionSample(AskActionRequest(action: "five")) { @MainActor in shelf.books["dune"]?.rating = 1 }],
            reading: { shelf.books }
        ).map(\.kind)
    }

    @Test func actionsThatAreRightHaveNoProblems() async {
        let shelf = shelf
        let problems = await shelf.actions.problems(
            with: [
                AskActionSample(shelf.lend.request("dune", "Ana")) { @MainActor in shelf.books["dune"]?.borrower = "Ben" },
                AskActionSample(shelf.pickTheme.request(.night)) { @MainActor in shelf.theme = .plain },
                AskActionSample(shelf.rate.request("dune")) { @MainActor in
                    let before = shelf.books["dune"]?.rating
                    shelf.books["dune"]?.rating = 5
                    return shelf.rate.done("Rated.", undo: AskRewrite(before: before, after: 5))
                } changedSince: { @MainActor in
                    shelf.books["dune"]?.rating = 1
                },
                AskActionSample(opening: shelf.statistics.request())
            ],
            reading: { State(books: shelf.books, theme: shelf.theme) }
        )
        #expect(problems.isEmpty, "\(problems)")
    }

    private struct State: Equatable {
        let books: [String: Shelf.Book]
        let theme: Shelf.Theme
    }

    @Test func anActionWithNoSampleIsNamed() async {
        let shelf = shelf
        let problems = await shelf.actions.problems(with: [AskActionSample(opening: shelf.statistics.request())], reading: { 0 })
        #expect(problems.map(\.action) == ["lend", "theme", "rate"])
        #expect(problems.allSatisfy { $0.kind == .noSample })
        #expect(problems.first?.description == "lend: no sample runs it")
    }

    @Test func aRightOneIsRight() async {
        #expect(await kinds(rating { shelf, wrote in
            guard shelf.books["dune"]?.rating == wrote else { return .changedSince }
            shelf.books["dune"]?.rating = nil
            return .undone
        }).isEmpty)
    }

    @Test func anUndoThatPutsBackSomethingElseIsNamed() async {
        #expect(await kinds(rating { shelf, _ in shelf.books["dune"]?.rating = 0; return .undone }) == [.notPutBack])
        #expect(await kinds(rating { _, _ in .gone }) == [.notPutBack])
    }

    @Test func anUndoMadeTwiceIsNamed() async {
        #expect(await kinds(rating { shelf, _ in shelf.books["dune"]?.rating = nil; return .undone }) == [.undoneTwice])
    }

    @Test func anUndoThatWritesOverALaterChangeIsNamed() async {
        #expect(await kinds(rating { shelf, _ in
            guard shelf.books["dune"]?.rating != nil else { return .changedSince }
            shelf.books["dune"]?.rating = nil
            return .undone
        }) == [.overwrote])
        // Says that it declined, having written.
        #expect(await kinds(rating { shelf, wrote in
            defer { shelf.books["dune"]?.rating = nil }
            return shelf.books["dune"]?.rating == wrote ? .undone : .changedSince
        }) == [.overwrote])
    }

    @Test func aChangeThatKeepsNoUndoOrChangesNothingIsNamed() async {
        let undo: @MainActor @Sendable (Shelf, Int) -> AskUndoOutcome = { _, _ in .undone }
        #expect(await kinds(rating(change: { $0.books["dune"]?.rating = 5; return .unchanged("Rated.") }, undo: undo)) == [.noUndo])
        shelf.books["dune"]?.rating = nil
        #expect(await kinds(rating(change: { _ in .changed("Rated.", undo: 5) }, undo: undo)) == [.changedNothing])
    }

    /// A check has nothing to undo: it is right where it leaves everything as it
    /// was, and named where it doesn't, or keeps an undo.
    @Test func aCheckHasToLeaveEverythingAsItWas() async {
        let shelf = shelf
        func kinds(_ change: @escaping @MainActor @Sendable () -> AskChange<Int>) async -> [AskActionProblem.Kind] {
            let list = AskActionList {
                AskAction(
                    id: "check", title: "Check", systemImage: "checkmark", needs: .nothing,
                    change: { @MainActor _ in change() }, undo: { @MainActor (_: Int) in .undone })
            }
            let sample = AskActionSample(changingNothing: AskActionRequest(action: "check"))
            return await list.problems(with: [sample], reading: { shelf.books }).map(\.kind)
        }
        #expect(await kinds { .unchanged("All there.") }.isEmpty)
        #expect(await kinds { shelf.books["dune"]?.rating = 4; return .unchanged("All there.") } == [.changedSomething])
        #expect(await kinds { .changed("All there.", undo: 4) } == [.changedSomething])

        let opening = await shelf.actions.problems(
            with: [AskActionSample(changingNothing: shelf.statistics.request())], reading: { shelf.books })
        #expect(opening.first { $0.action == "statistics" }?.kind == .sample)
    }

    @Test func aSampleThatShowsNothingIsNamed() async {
        let shelf = shelf
        let problems = await shelf.actions.problems(
            with: [
                AskActionSample(shelf.lend.request("ulysses", "Ana")) {},
                AskActionSample(shelf.lend.request("dune", "Ana")) {},
                AskActionSample(opening: shelf.pickTheme.request(.night)),
                AskActionSample(opening: AskActionRequest(action: "lent"))
            ],
            reading: { shelf.books }
        )
        #expect(problems.filter { $0.kind == .sample }.map(\.action) == ["lend", "lend", "theme", "lent"])
        #expect(problems.contains { $0.description == "lend: it is refused, saying “That book isn't here.”" })
    }

    /// A menu asks before a borrower is chosen, and would leave it out.
    @Test func anActionRefusedBeforeEverythingIsKnownIsNamed() async {
        let lend: AskAction<(String, String), Never> = AskAction(
            id: "lend", title: "Lend", systemImage: "book.closed", needs: .all(.thing("book"), .text("borrower")),
            refusal: { $0 == nil ? "Lend it to whom?" : nil }, opens: .sheet)
        let open: AskAction<(String, String), Never> = AskAction(
            id: "open", title: "Open", systemImage: "book", needs: .all(.thing("book").refusing { _ in nil }, .text("page")),
            refusal: { $0?.0 == "emma" ? "Emma is shut." : nil }, opens: .page)
        let list = AskActionList { lend; open }
        let problems = await list.problems(
            with: [AskActionSample(opening: lend.request("dune", "Ana")), AskActionSample(opening: open.request("dune", "1"))],
            reading: { 0 })
        #expect(problems.map(\.kind) == [.refusedEarly])
        #expect(problems.first?.description == "lend: it can be done, and with nothing known it is refused, saying “Lend it to whom?”")
    }

    @Test func aListsOwnMistakeIsNamed() async {
        let shelf = shelf
        let list = AskActionList { shelf.statistics; shelf.statistics }
        let problems = await list.problems(with: [AskActionSample(opening: shelf.statistics.request())], reading: { 0 })
        #expect(problems.map(\.kind) == [.list])
        #expect(problems.map(\.action) == [nil])
    }

    @Test func twoActionsOfOneNameThatNothingTellsApartAreNamed() async {
        let shelf = shelf
        let list = AskActionList { shelf.statistics; shelf.pickTheme.known(as: "statistics") }
        let problems = await list.problems(
            with: [
                AskActionSample(opening: shelf.statistics.request()),
                AskActionSample(shelf.pickTheme.request(.night)) { @MainActor in shelf.theme = .plain }
            ],
            reading: { shelf.theme }
        )
        #expect(problems.map(\.kind) == [.list])
        #expect(problems.first?.description.contains("both known as statistics") == true)
    }
}
