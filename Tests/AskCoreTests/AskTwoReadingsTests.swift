#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **An order for one of many actions is read twice**, each time another way: a
/// card where both readings have it for the same, and where they don't, the few
/// it can be for the reader to choose from, or none.
extension AskEngineTests {
    /// An engine over the long list, on sessions that fill in `forms`: the pick,
    /// the part, the action in it, and what follows.
    private func makeTwice(
        _ forms: [Result<String, any Error>], books: BookActions = BookActions(), clock: TestClock = TestClock(), checks: Bool = false
    ) -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink, seam: FakeSeam) {
        makeOrderEngine(books, forms, clock: clock, uncovered: checks ? books.actions.uncovered : [], list: books.manyActions)
    }

    private func outcomes(_ log: FakeLogSink) -> [AskPickReport.Outcome] { log.picks.withLock { $0 }.map(\.outcome) }

    private nonisolated static let none = AskOrderLines.none(of: 2)

    // MARK: - How many times

    /// A question is told ahead of the first reading, so it pays for neither.
    @Test func aQuestionIsReadOnce() async throws {
        let (engine, session, log, _) = makeTwice([aQuestion])
        #expect(await record(engine.ask("Who has Dune?")).answer?.text == "Three of them.")
        #expect(session.formPrompts.withLock { $0 }.count == 1)
        #expect(outcomes(log) == [.question])
    }

    /// An undo names what it takes back on its card, and what can't be done is
    /// said, both by the first reading alone.
    @Test(arguments: [("undo", AskPickReport.Outcome.order("undo")), ("sell", .uncovered("sell"))])
    func whatIsForNoActionIsReadOnce(action: String, outcome: AskPickReport.Outcome) async throws {
        let (engine, session, log, _) = makeTwice([anOrder, picked(action)], checks: true)
        _ = await record(engine.ask("Undo that."))
        #expect(session.formPrompts.withLock { $0 }.count == 2)
        #expect(outcomes(log) == [outcome])
    }

    /// A short list, and one with no sections to tell apart, is read as it
    /// always was, by the same words.
    @Test func aListWithNoTwoPartsIsReadOnce() throws {
        let books = BookActions(), many = books.manyActions.actions
        #expect(AskChatActions(books.manyActions).parts().map(\.names.count) == [2, 7, AskChatActions.fewestToReadTwice])
        #expect(AskChatActions(AskActionList { many.filter { $0.section == "More" } }).parts().isEmpty)
        #expect(AskChatActions(books.actions.list).parts().isEmpty)
    }

    /// The second goes about it another way: what part of the app, with the
    /// app's own line for it or what can be done there, and then that part's
    /// actions beside what can't be done.
    @Test func theSecondReadingIsByParts() async throws {
        let (engine, session, _, seam) = makeTwice([anOrder, picked("return", "emma"), part(1), again("return", "emma")], checks: true)
        _ = await record(engine.ask("Emma is back."))
        let prompts = session.formPrompts.withLock { $0 }, instructions = seam.instructionsSeen.withLock { $0.suffix(2) }
        #expect(prompts.count == 4 && Set(prompts).count == 1)
        let parts = try #require(instructions.first), actions = try #require(instructions.last)
        #expect(parts.contains("part_1: lending books and getting them back (Loans)\npart_2: delete, rate, quiet, remind, theme, shelves, clear (Your Books)"))
        #expect(actions.contains("lend: mark as lent (Mark as Lent)\nreturn: mark as returned (Mark as Returned)\nsell: sell a book\nprint: print a label\nundo: "))
        #expect(!actions.contains("rate:"))
    }

    // MARK: - They agree

    /// It is a card, as with one reading, and needs no check: the second had
    /// what can't be done beside it.
    @Test func anOrderBothHaveForOneActionIsItsCard() async throws {
        let (engine, session, log, _) = makeTwice([anOrder, picked("return", "emma"), part(1), again("return", "emma")], checks: true)
        let recording = await record(engine.ask("Emma is back."))
        #expect(request(on: recording) == AskActionRequest(action: "return", values: ["book": .text("emma")]))
        #expect(recording.answer?.choices == nil)
        #expect(outcomes(log) == [.order("return")])
        #expect(session.formPrompts.withLock { $0 }.count == 4)
    }

    /// One that names the thing is the one taken, whichever that is.
    @Test(arguments: [("", "Emma"), ("Emma", "")]) func theReadingWithTheThingIsTaken(first: String, second: String) async throws {
        let (engine, _, _, _) = makeTwice([anOrder, picked("return", first), part(1), again("return", second)])
        #expect(request(on: await record(engine.ask("Emma is back.")))?.values == ["book": .text("emma")])
    }

    /// And so is one that names it closer: "Dune" may be either.
    @Test(arguments: [("Dune", "Blue Dune"), ("Blue Dune", "Dune")]) func theReadingThatKnowsMoreIsTaken(first: String, second: String) async throws {
        let books = BookActions([.init(id: "red", title: "Red Dune", borrower: "Ana"), .init(id: "blue", title: "Blue Dune", borrower: "Leo")])
        let (engine, _, _, _) = makeTwice([anOrder, picked("return", first), part(1), again("return", second)], books: books)
        #expect(request(on: await record(engine.ask("That one is back.")))?.values == ["book": .text("blue")])
    }

    // MARK: - They don't

    /// Up to three, best first, each by its title and what it is about, and a
    /// last one that it was none of these. Nothing is done, and no card is up.
    @Test func whereTheyDifferTheReaderChooses() async throws {
        let books = BookActions()
        let (engine, session, log, _) = makeTwice([anOrder, picked("clear"), part(1), again("return", "Emma"), again("delete", "Emma")], books: books)
        let answer = try #require(await record(engine.ask("Do something with Emma.")).answer)
        #expect(answer.text == AskOrderLines.didYouMean && answer.proposal == nil)
        #expect(answer.choices?.map(\.title) == ["Clear the History", "Mark as Returned: Emma", "Delete Books: Emma"])
        #expect(answer.followUps == ["Clear the History", "Mark as Returned: Emma", "Delete Books: Emma", Self.none])
        #expect(outcomes(log) == [.unsure(["clear", "return", "delete"])])
        #expect(session.prompts.withLock { $0 }.isEmpty && books.done.isEmpty)
    }

    /// Two readings about one thing have the order half right, and it is one of
    /// them: no third is waited for.
    @Test func twoAboutOneThingAreEnough() async throws {
        let (engine, session, log, _) = makeTwice([anOrder, picked("rate", "Emma"), part(1), again("return", "emma")])
        #expect(await record(engine.ask("Do something with Emma.")).answer?.choices?.map(\.title) == ["Rate: Emma", "Mark as Returned: Emma"])
        #expect(outcomes(log) == [.unsure(["rate", "return"])] && session.formPrompts.withLock { $0 }.count == 4)
    }

    /// The third is what the order is for if it is for neither, from a list
    /// without them. Where that is nothing, can't be done or can't be told, the
    /// two are enough.
    @Test(arguments: [again("none"), again("print"), again("undo"), .failure(URLError(.badServerResponse))])
    func twoAreEnoughWhereThereIsNoThird(third: Result<String, any Error>) async throws {
        let (engine, session, _, seam) = makeTwice([anOrder, picked("clear"), part(1), again("return", "Emma"), third], checks: true)
        let recording = await record(engine.ask("Do something with Emma."))
        #expect(recording.error == nil && recording.answer?.choices?.map(\.title) == ["Clear the History", "Mark as Returned: Emma"])
        #expect(session.formPrompts.withLock { $0 }.count == 5)
        let instructions = try #require(seam.instructionsSeen.withLock { $0 }.last)
        #expect(instructions.contains("\nlend: ") && instructions.contains("\nmore_1: ") && instructions.contains("\nsell: "))
        #expect(!instructions.contains("\nclear: ") && !instructions.contains("\nreturn: "))
    }

    /// The same action for two things is two choices, and the same thing twice
    /// is one.
    @Test func aChoiceIsAnActionForAThing() async throws {
        let (engine, _, _, _) = makeTwice([anOrder, picked("return", "Emma"), part(1), again("return", "The Hobbit"), again("none")])
        let answer = await record(engine.ask("Emma or The Hobbit is back.")).answer
        #expect(answer?.choices?.map(\.title) == ["Mark as Returned: Emma", "Mark as Returned: The Hobbit"])
    }

    /// An order for nothing the list has leaves what the first has: sure of it is
    /// neither.
    @Test(arguments: [[part(3), again("none")], [part(3), again("undo")]])
    func aSecondReadingWithNoActionLeavesTheFirsts(forms: [Result<String, any Error>]) async throws {
        let (engine, _, log, _) = makeTwice([anOrder, picked("clear")] + forms + [again("none")])
        let answer = await record(engine.ask("Clear it all.")).answer
        #expect(answer?.text == AskOrderLines.didYouMeanThis && answer?.followUps == ["Clear the History", AskOrderLines.none(of: 1)])
        #expect(outcomes(log) == [.unsure(["clear"])])
    }

    /// "Everything" is no name, though the pick writes it as one. The model says
    /// which it is, as where the readings agree, and the action the app keeps
    /// for nothing named is then the one offered. For a name nobody has it comes
    /// after the other, and where that can't be told both are there.
    @Test(arguments: [
        ("tidy_all", ["Tidy Up", "Mark as Returned: Emma"]),
        ("tidy", ["Tidy a Book", "Mark as Returned: Emma", "Tidy Up"]),
        (nil, ["Tidy a Book", "Mark as Returned: Emma", "Tidy Up"])
    ] as [(String?, [String])])
    func everythingIsNoNameBetweenTheReadings(meant: String?, titles: [String]) async throws {
        let books = BookActions()
        let scope: Result<String, any Error> = meant.map { checked($0) } ?? .failure(URLError(.badServerResponse))
        let (engine, session, log, seam) = makeOrderEngine(
            books, [anOrder, picked("tidy", "everything"), part(1), again("return", "Emma"), again("none"), scope], list: books.tidyingActions)
        let answer = try #require(await record(engine.ask("Tidy everything up.")).answer)
        #expect(answer.proposal == nil && answer.choices?.map(\.title) == titles)
        #expect(outcomes(log) == [.unsure(["tidy", "return"])])
        #expect(session.formPrompts.withLock { $0 }.count == 6)
        #expect(seam.instructionsSeen.withLock { $0 }.last?.hasSuffix("tidy: tidy a book (Tidy a Book)\ntidy_all: tidy up (Tidy Up)") == true)
    }

    /// Where the name is a book's, or nothing was named, no model is asked.
    @Test(arguments: [("Dune", ["Tidy a Book: Dune", "Mark as Lent: Dune"]), ("", ["Tidy Up", "Mark as Lent: Emma"])])
    func aNameThatIsThereIsNoneToTell(thing: String, titles: [String]) async throws {
        let books = BookActions([.init(id: "dune", title: "Dune"), .init(id: "emma", title: "Emma")])
        let (engine, session, _, _) = makeOrderEngine(
            books, [anOrder, picked("tidy", thing), part(1), again("lend", thing.isEmpty ? "Emma" : thing), again("none")], list: books.tidyingActions)
        let offered = await record(engine.ask("Tidy \(thing) up.")).answer?.choices?.map(\.title)
        #expect(offered == titles)
        #expect(session.formPrompts.withLock { $0 }.count == (thing.isEmpty ? 5 : 4))
    }

    // MARK: - One is left

    /// What its action refuses now is no choice where the other can be done:
    /// Emma is lent, so it can be taken back and not lent. It is the card where
    /// one more reading, of the two alone, has it for that.
    @Test(arguments: [("lend", "return", "Emma", "emma"), ("return", "lend", "Emma", "emma"), ("return", "lend", "Dune Messiah", "messiah")])
    func whatIsRefusedNowIsNoChoice(first: String, second: String, thing: String, id: String) async throws {
        let able = id == "emma" ? "return" : "lend"
        let (engine, session, log, seam) = makeTwice([
            anOrder, picked(first, thing), part(1), again(second, thing), again(able, thing), filled(#"{"borrower":"Sam"}"#)
        ])
        let card = request(on: await record(engine.ask("\(thing) goes to Sam.")))
        #expect(card?.action == able && card?.values["book"] == .text(id))
        #expect(outcomes(log) == [.order(able)])
        #expect(session.formPrompts.withLock { $0 }.count == (able == "return" ? 5 : 6))
        let instructions = seam.instructionsSeen.withLock { $0 }[4]
        #expect(instructions.contains("\nlend: ") && instructions.contains("\nreturn: ") && !instructions.contains("\nrate: "))
    }

    /// Where that one has it for what can't be done, or for neither, or can't be
    /// made, the reader may want what is so already. They are told that it is,
    /// and asked about the other: a card would do the opposite of what they said.
    @Test(arguments: [again("lend", "Emma"), again("none"), .failure(URLError(.badServerResponse))])
    func whatIsSoAlreadyIsSaidBesideTheOther(third: Result<String, any Error>) async throws {
        let (engine, _, log, _) = makeTwice([anOrder, picked("return", "Emma"), part(1), again("lend", "Emma"), third])
        let answer = try #require(await record(engine.ask("Ana is to have Emma.")).answer)
        #expect(answer.text == "Ana has it.\n\n" + AskOrderLines.didYouMeanThis && answer.proposal == nil)
        #expect(answer.followUps == ["Mark as Returned: Emma", AskOrderLines.none(of: 1)])
        #expect(outcomes(log) == [.unsure(["return"])])
        #expect(request(on: await record(engine.ask("Mark as Returned: Emma")))?.action == "return")
    }

    /// Where nothing it can be for can be done, the answer is why, in the app's
    /// own words. Of two, a reading of those alone says for which.
    @Test(arguments: [(again("lend", "Emma"), "lend"), (again("return", "Dune Messiah"), "return"), (again("none"), "lend"), (.failure(URLError(.badServerResponse)), "lend")])
    func whatIsAllRefusedSaysWhy(third: Result<String, any Error>, action: String) async throws {
        let (engine, session, log, _) = makeTwice([anOrder, picked("lend", "Emma"), part(1), again("return", "Dune Messiah"), third])
        let answer = try #require(await record(engine.ask("Emma goes to Sam, and Dune Messiah is back.")).answer)
        #expect(answer.text == (action == "lend" ? "Ana has it." : "Dune Messiah isn't lent.") && answer.choices == nil && answer.proposal == nil)
        #expect(outcomes(log) == [.order(action)] && session.formPrompts.withLock { $0 }.count == 5)
    }

    /// So it is for one reading that is all there is.
    @Test(arguments: [[picked("lend", "Emma"), .failure(URLError(.badServerResponse))], [picked("none"), part(1), again("lend", "Emma")]])
    func whatOneReadingHasAndIsRefusedSaysWhy(forms: [Result<String, any Error>]) async throws {
        let (engine, session, log, _) = makeTwice([anOrder] + forms)
        let answer = try #require(await record(engine.ask("Emma goes to Sam.")).answer)
        #expect(answer.text == "Ana has it." && answer.choices == nil && answer.proposal == nil)
        #expect(outcomes(log) == [.order("lend")] && session.formPrompts.withLock { $0 }.count == forms.count + 1)
    }

    /// One reading alone isn't sure, though the other came to nothing: what is
    /// left of two is a card, and what is all of one is to say yes or no to.
    @Test func oneReadingAloneIsNoCard() async throws {
        let (engine, _, _, _) = makeTwice([anOrder, picked("return", "Emma"), part(1), again("none"), again("lend", "Emma")])
        let answer = await record(engine.ask("Emma is back.")).answer
        #expect(answer?.proposal == nil && answer?.choices?.map(\.title) == ["Mark as Returned: Emma"])
    }

    /// The name of a book is no use to an action that takes none, so that
    /// reading is of the book alone, and the one that is about it is the card.
    @Test(arguments: [("return", "quiet"), ("quiet", "return"), ("return", "clear")])
    func anActionWithNoUseForTheThingIsNoChoice(first: String, second: String) async throws {
        let (engine, session, log, _) = makeTwice([anOrder, picked(first, "Emma"), part(1), again(second, "emma")])
        #expect(request(on: await record(engine.ask("Emma is back.")))?.action == "return")
        #expect(outcomes(log) == [.order("return")] && session.formPrompts.withLock { $0 }.count == 4)
    }

    /// An action that can take the name as a choice or as words of the reader's
    /// own is one to choose, and so is one that was read for no book the app has.
    @Test(arguments: [("theme", "Night", "Change Theme"), ("name", "Night", "Name the Library"), ("quiet", "the night", "Quiet Hours")])
    func anActionThatCanTakeTheNameIsAChoice(second: String, thing: String, title: String) async throws {
        let books = BookActions([.init(id: "night", title: "Night")])
        let list = AskActionList {
            books.manyActions.actions
            AskAction(id: "name", title: "Name the Library", systemImage: "book", needs: .text("name", upTo: 20), summary: { $0 }, opens: .page)
        }
        let (engine, _, _, _) = makeOrderEngine(books, [anOrder, picked("rate", "Night"), part(1), again(second, thing), again("none")], list: list)
        #expect(await record(engine.ask("Make it Night.")).answer?.choices?.map(\.title) == ["Rate: Night", title])
    }

    /// Two actions the app calls the same, for the same book, are one row: with
    /// nothing else to choose it is the card, and the first that can be done is
    /// the one it is for.
    @Test(arguments: [("return", "twin", "return"), ("twin", "return", "twin"), ("lent_twin", "return", "return")])
    func twoOfOneTitleAreOneRow(first: String, second: String, id: String) async throws {
        let books = BookActions()
        let list = AskActionList {
            books.manyActions.actions
            AskActionSection("Shelves") {
                for (id, line) in [("twin", nil), ("lent_twin", "It is out.")] {
                    AskAction(
                        id: id, title: "Mark as Returned", systemImage: "book",
                        needs: AskNeed<String>.thing("book").found { @MainActor in $0.matches(among: books.books.map { AskThing($0.id, $0.title) }) }.refusing { _ in line },
                        summary: { $0 }, opens: .page
                    )
                }
            }
        }
        let (engine, _, log, _) = makeOrderEngine(books, [anOrder, picked(first, "Emma"), part(1), again(second, "Emma")], list: list)
        #expect(request(on: await record(engine.ask("Emma is back.")))?.action == id)
        #expect(outcomes(log) == [.order(id)])
        // Beside another action it is one of two.
        let (asked, _, _, _) = makeOrderEngine(
            books, [anOrder, picked("clear"), part(1), again("return", "Emma"), again("twin", "Emma")], list: list)
        #expect(await record(asked.ask("Emma.")).answer?.choices?.map(\.title) == ["Clear the History", "Mark as Returned: Emma"])
    }

    // MARK: - What can't be done

    /// Said to be so by the second reading and by the check, it gets neither a
    /// card nor a choice. By one of them alone it is still to choose from.
    @Test(arguments: [true, false])
    func whatCantBeDoneIsNoChoice(checkAgrees: Bool) async throws {
        let (engine, _, log, _) = makeTwice(
            [anOrder, picked("return", "Emma"), part(1), again("sell", "Emma"), checked(checkAgrees ? "sell" : "return"), again("rate", "Emma")], checks: true
        )
        let answer = try #require(await record(engine.ask("Sell Emma.")).answer)
        #expect(answer.proposal == nil)
        #expect((answer.leadsToActions == true) == checkAgrees && (answer.choices == nil) == checkAgrees)
        #expect(outcomes(log) == [checkAgrees ? .uncovered("sell") : .unsure(["return", "rate"])])
        if checkAgrees { #expect(answer.text == "Selling is done in the shop.") }
    }

    // MARK: - One fails, or both

    /// Refused, cut off or with a form that isn't whole at either step, the
    /// second reading says nothing, and one alone isn't sure of it: what it read
    /// is offered, with no wait for another. The check goes on. So it is where the
    /// guardrails pass one form's words and not the next one's.
    @Test(arguments: [0, 1], [
        LanguageModelError.guardrailViolation(.init(debugDescription: "blocked")), AskTokenCapReached.fillCap, URLError(.badServerResponse),
        CancellationError(), nil
    ] as [(any Error)?])
    func aFailedSecondReadingLeavesAChoice(step: Int, failure: (any Error)?) async throws {
        let failed: Result<String, any Error> = failure.map { .failure($0) } ?? .success("{}")
        let (engine, session, log, _) = makeTwice(
            [anOrder, picked("clear")] + (step == 0 ? [failed] : [part(2), failed]) + [checked("clear")], checks: true
        )
        let recording = await record(engine.ask("Clear the history."))
        #expect(recording.error == nil && recording.answer?.choices?.map(\.title) == ["Clear the History"])
        #expect(outcomes(log) == [.unsure(["clear"])])
        #expect(session.formPrompts.withLock { $0 }.count == step + 4)
        let line = try #require(log.routings.withLock { $0 }.first { $0.contains("a second time") })
        if let failure { #expect(line.hasSuffix(AskTriage.tag(for: failure))) }
    }

    // MARK: - Time

    /// Both steps of the second reading have the time of one form.
    @Test func aSlowSecondReadingIsLetGoOf() async throws {
        let clock = TestClock()
        let (engine, session, log, _) = makeTwice([anOrder, picked("clear"), part(2), again("clear")], clock: clock)
        session.formHold.arm()
        async let recording = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        for _ in 1...2 {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        clock.advance(by: AskFormFiller.limit - .seconds(1))
        session.formHold.release(holdingTheNext: true)
        await session.formHold.isReached()
        clock.advance(by: .seconds(1))
        #expect(await recording.answer?.followUps == ["Clear the History", AskOrderLines.none(of: 1)])
        #expect(log.picks.withLock { $0 } == [AskPickReport(outcome: .unsure(["clear"]), duration: AskFormFiller.limit)])
        session.formHold.release()
    }

    /// The turn's deadline falls between them: it ends as any that ran out of
    /// time does, with no choice from the half that was read.
    @Test func theDeadlineBetweenTheReadingsEndsTheTurn() async throws {
        let clock = TestClock()
        let (engine, session, log, _) = makeTwice([anOrder, picked("clear"), part(2), again("clear")], clock: clock)
        session.formHold.arm()
        async let recording = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        for _ in 1...2 {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        clock.advance(by: .seconds(45))
        #expect(await recording.askError == .couldNotAnswer)
        #expect(outcomes(log).isEmpty)
        session.formHold.release()
        // Try Again reads it afresh.
        session.forms.withLock { $0 = [anOrder, picked("clear"), part(2), again("clear")] }
        #expect(request(on: await record(engine.ask("Clear the history.")))?.action == "clear")
    }

    /// Something else asked while the second reading is on is the one answered,
    /// and nothing of the first comes up.
    @Test func aRequestDuringTheSecondReadingIsTheOneRead() async throws {
        let (engine, session, log, _) = makeTwice([anOrder, picked("clear"), aQuestion])
        session.formHold.arm()
        async let first = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        for _ in 1...2 {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        async let second = record(engine.ask("Who has Dune?"))
        #expect(await first.answer == nil)
        session.formHold.release()
        #expect(await second.answer?.text == "Three of them.")
        #expect(outcomes(log) == [.question])
    }

    /// So it is while the last one is on, which has the two alone to tell apart.
    @Test func aRequestWhileTheTwoAreToldApartIsTheOneRead() async throws {
        let (engine, session, log, _) = makeTwice([anOrder, picked("return", "Emma"), part(1), again("lend", "Emma"), aQuestion])
        session.formHold.arm()
        async let first = record(engine.ask("Emma is back."))
        await session.formHold.isReached()
        for _ in 1...4 {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        async let second = record(engine.ask("Who has Dune?"))
        #expect(await first.answer == nil)
        session.formHold.release()
        #expect(await second.answer?.text == "Three of them.")
        #expect(outcomes(log) == [.question])
    }

    // MARK: - Choosing one

    /// The one chosen is an order from there: its values are read from the
    /// request, and it is a card, with nothing done.
    @Test func theOneChosenIsItsCard() async throws {
        let books = BookActions()
        let (engine, session, log, _) = makeTwice(
            [anOrder, picked("rate", "Emma"), part(1), again("return", "Emma"), filled(#"{"stars":4}"#)], books: books
        )
        _ = await record(engine.ask("Four for Emma."))
        let card = await record(engine.ask("Rate: Emma"))
        #expect(request(on: card) == AskActionRequest(action: "rate", values: ["book": .text("emma"), "stars": .number(4)]))
        #expect(outcomes(log).last == .skipped(.choice))
        #expect(session.formPrompts.withLock { $0 }.last?.contains("Four for Emma.") == true && books.done.isEmpty)
    }

    /// What it still needs has a form, with what was said in it. The chat asks
    /// too, for a reader who closes that.
    @Test func whatTheChosenOneNeedsIsAskedForInItsForm() async throws {
        let (engine, _, _, _) = makeTwice([
            anOrder, picked("rate", "Emma"), part(1), again("return", "Emma"), filled("{}"), anOrder, picked("return"), part(1), again("return")
        ])
        _ = await record(engine.ask("Emma."))
        let answer = try #require(await record(engine.ask("Rate: Emma")).answer)
        #expect(answer.form == AskActionRequest(action: "rate", values: ["book": .text("emma")]))
        #expect(answer.followUps == ["1", "2", "3", "4", "5"])
        // Only of one they chose: any other order is asked about in the chat.
        #expect(await record(engine.ask("It is back.")).answer?.form == nil)
        // It is for the screen it was chosen on, and isn't saved.
        let saved = try JSONDecoder().decode(AskAnswer<FakeRow>.self, from: try JSONEncoder().encode(answer))
        #expect(saved.form == nil && saved.followUps == answer.followUps)
    }

    /// Two things of that name are the reader's to tell apart in the chat, which
    /// has the two, where a form has every book.
    @Test func whichOfTwoThingsHasNoForm() async throws {
        let books = BookActions([.init(id: "a", title: "Dune", year: "1965"), .init(id: "b", title: "Dune", year: "2003")])
        let (engine, _, _, _) = makeTwice([anOrder, picked("rate", "Dune"), part(1), again("lend", "Dune")], books: books)
        #expect(await record(engine.ask("Dune.")).answer?.choices?.map(\.title) == ["Rate", "Mark as Lent"])
        let answer = await record(engine.ask("Rate")).answer
        #expect(answer?.followUps == ["Dune (1965)", "Dune (2003)"] && answer?.form == nil)
    }

    /// Typed, "the second one" is the model's to tell, and what it can't tell is
    /// asked again.
    @Test func aChoiceCanBeSaidInWords() async throws {
        let (engine, session, _, seam) = makeTwice([
            anOrder, picked("rate", "Emma"), part(1), again("return", "Emma"),
            picked("answer", kind: "order"), .failure(URLError(.badServerResponse)), picked("answer", kind: "order"), checked("second")
        ])
        let offered = await record(engine.ask("Emma.")).answer
        #expect(await record(engine.ask("The second one.")).answer?.choices == offered?.choices)
        #expect(request(on: await record(engine.ask("The second one.")))?.action == "return")
        let instructions = try #require(seam.instructionsSeen.withLock { $0 }.last)
        #expect(instructions.hasSuffix("first: Rate: Emma\nsecond: Mark as Returned: Emma\nnone: none of these"))
        #expect(session.prompts.withLock { $0 }.isEmpty)
    }

    /// Asked something else, the chat has moved on, and the choice is no
    /// answer any more.
    @Test func aChoiceIsForTheNextRequestAlone() async throws {
        let (engine, _, log, _) = makeTwice([anOrder, picked("clear"), part(1), again("lend"), again("delete"), picked("none", kind: "question"), aQuestion])
        _ = await record(engine.ask("Clear it."))
        _ = await record(engine.ask("Who has Dune?"))
        #expect(await record(engine.ask("Clear the History")).answer?.text == "Three of them.")
        #expect(outcomes(log) == [.unsure(["clear", "lend", "delete"]), .question, .question])
    }

    // MARK: - What a row says of the values

    /// Keeping a book aside for a while, for a button that says for how long or
    /// one that doesn't.
    private func holding(_ books: BookActions, button: @escaping @Sendable (Duration) -> String) -> AskActionList {
        let all = books.manyActions.actions
        return AskActionList {
            AskActionSection("Loans") {
                all.filter { $0.id == "lend" }
                AskAction(
                    id: "hold", title: "Put on Hold", systemImage: "hourglass",
                    needs: .all(
                        AskNeed<String>.thing("book").found { @MainActor in $0.matches(among: books.books.map { AskThing($0.id, $0.title) }) },
                        .length("for", in: .seconds(3_600) ... .seconds(30 * 86_400))
                    ),
                    summary: { "Hold \($0) for \($1.components.seconds) s" }, button: { button($1) },
                    change: { _, _ in .changed("Held.", undo: "before") }, undo: { (_: String) in .undone }
                )
            }
            all.filter { $0.id != "lend" }
        }
    }

    /// Where the request says how long, the row is worded as its card's button
    /// will be, and its card has that length, with no form for it.
    @Test func aRowSaysWhatItsCardsButtonWill() async throws {
        let books = BookActions(), list = holding(books) { "Hold for \($0.formatted(.units(allowed: [.days], width: .wide)))" }
        let (engine, session, _, _) = makeOrderEngine(books, [anOrder, picked("hold", "Emma"), part(1), again("return", "Emma")], list: list)
        let offered = await record(engine.ask("Keep Emma for 7 days.")).answer
        #expect(offered?.choices?.map(\.title) == ["Hold for 7 days: Emma", "Mark as Returned: Emma"])
        let card = await record(engine.ask("Hold for 7 days: Emma"))
        #expect(card.answer?.proposal?.actionLabel == "Hold for 7 days")
        #expect(request(on: card)?.values == ["book": .text("emma"), "for": .number(7 * 86_400)])
        #expect(session.formPrompts.withLock { $0 }.count == 4)
    }

    /// A button that names the thing too is the row whole.
    @Test func aRowNamesItsThingOnce() async throws {
        let books = BookActions(), list = holding(books) { _ in "Hold Emma for 7 Days" }
        let (engine, _, _, _) = makeOrderEngine(books, [anOrder, picked("hold", "Emma"), part(1), again("return", "Emma")], list: list)
        #expect(await record(engine.ask("Keep Emma for 7 days.")).answer?.choices?.first?.title == "Hold Emma for 7 Days")
    }

    /// Where the button says nothing of it, or can't be made for want of the
    /// thing, the row says it after the action's title.
    @Test(arguments: [("Emma", "Put on Hold: Emma (1 week)"), ("Ulysses", "Put on Hold: 1 week")])
    func aRowSaysWhatItsButtonDoesnt(thing: String, title: String) async throws {
        let books = BookActions(), list = holding(books) { _ in "Set Aside" }
        let (engine, _, _, _) = makeOrderEngine(books, [anOrder, picked("hold", thing), part(1), again("return", "Emma"), again("none")], list: list)
        #expect(await record(engine.ask("Keep \(thing) for 7 days.")).answer?.choices?.first?.title == title)
    }

    /// One action alone says it too, with no thing to go by.
    @Test func theOneActionOfferedSaysItsValue() async throws {
        let (engine, session, _, _) = makeTwice([anOrder, picked("remind"), part(3), again("none"), again("none")])
        let answer = await record(engine.ask("In two hours, please.")).answer
        #expect(answer?.text == AskOrderLines.didYouMeanThis && answer?.choices?.map(\.title) == ["Remind Me: 2 hours"])
        #expect(request(on: await record(engine.ask("Remind Me: 2 hours")))?.values == ["length": .number(7_200)])
        #expect(session.formPrompts.withLock { $0 }.count == 5)
    }

    /// What wasn't said, can be two things or is for the action or for another
    /// one isn't on the row. Nor is a time in a thing's own name.
    @Test(arguments: [
        ("Remind me.", "none", "Remind Me"), ("Remind me in two or three hours.", "none", "Remind Me"),
        ("Remind me, and be quiet for two hours.", "quiet", "Remind Me"), ("Remind me of 24 Hours.", "none", "Remind Me")
    ])
    func aRowSaysNoValueItIsntSureOf(request: String, second: String, title: String) async throws {
        let (engine, _, _, _) = makeTwice([
            anOrder, picked("remind", request.contains("24") ? "24 Hours" : "", second: second), part(1), again("return", "Emma"), again("none")
        ])
        #expect(await record(engine.ask(request)).answer?.choices?.first?.title == title)
    }

    /// The value is kept with the row, so a chat opened again on another day has
    /// the card its row says.
    @Test func whatARowSaysIsKeptWithIt() async throws {
        let books = BookActions()
        let (before, _, _, _) = makeTwice([anOrder, picked("remind"), part(1), again("return", "Emma"), again("none")], books: books)
        let answer = try #require(await record(before.ask("Remind me in two hours.")).answer)
        let saved = try JSONDecoder().decode(AskAnswer<FakeRow>.self, from: try JSONEncoder().encode(answer))
        #expect(saved.choices?.map(\.values) == [["length": .number(7_200)], nil])
        let (engine, session, _, _) = makeTwice([], books: books)
        await engine.resume(from: [AskThreadTail(question: "Remind me in two hours.", answer: saved)])
        #expect(request(on: await record(engine.ask("Remind Me: 2 hours")))?.values == ["length": .number(7_200)])
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
    }

    // MARK: - None of these

    /// The session answers the request, as if none had been offered: by the
    /// last row's words or by the request once more, which is what AskUI sends.
    /// Asked again, as Try Again does, it isn't offered anything either.
    @Test(arguments: [none, "Clear the history."])
    func noneOfTheseIsTheSessionsToAnswer(reply: String) async throws {
        let (engine, session, log, _) = makeTwice([aQuestion, anOrder, picked("clear"), part(1), again("lend"), again("delete")])
        _ = await record(engine.ask("Who has Dune?"))
        _ = await record(engine.ask("Clear the history."))
        #expect(await record(engine.ask(reply)).answer?.text == "Three of them.")
        let prompt = try #require(session.prompts.withLock { $0 }.last)
        #expect(prompt.contains(AskPrompt.fencedQuestion("Clear the history.")) && !prompt.contains(Self.none))
        let seed = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seed.count == 1 && seed.allSatisfy { $0.prompt.contains("Who has Dune?") })
        #expect(await record(engine.ask("Clear the history.")).answer?.text == "Three of them.")
        #expect(outcomes(log).suffix(2) == [.skipped(.choice), .skipped(.choice)])
        #expect(session.formPrompts.withLock { $0 }.count == 6)
    }

    /// A request in the very words of a row is that action when the row is
    /// tapped, and the last row's words are still none of them.
    @Test(arguments: [true, false]) func aRowInTheRequestsOwnWordsCanBeChosen(chooses: Bool) async throws {
        let (engine, _, _, _) = makeTwice([anOrder, picked("clear"), part(1), again("lend"), again("none")])
        #expect(await record(engine.ask("Clear the History")).answer?.choices?.first?.title == "Clear the History")
        let recording = await record(engine.ask(chooses ? "Clear the History" : Self.none))
        #expect(request(on: recording)?.action == (chooses ? "clear" : nil))
        #expect(recording.answer?.text == (chooses ? "" : "Three of them."))
    }

    /// Declined, and something else asked, the same request later is read again.
    @Test func aDeclinedRequestIsReadAgainLater() async throws {
        let (engine, _, log, _) = makeTwice([
            anOrder, picked("clear"), part(1), again("lend"), again("none"), aQuestion, anOrder, picked("clear"), part(2), again("clear")
        ])
        for request in ["Clear it.", Self.none, "Who has Dune?"] { _ = await record(engine.ask(request)) }
        #expect(request(on: await record(engine.ask("Clear it.")))?.action == "clear")
        #expect(outcomes(log).last == .order("clear"))
    }

    // MARK: - A chat opened again

    /// What was offered is saved with the answer, and a chat left on it can be
    /// told which, by the request it was offered for.
    @Test func aChatOpenedAgainCanStillBeToldWhich() async throws {
        let books = BookActions()
        let (before, _, _, _) = makeTwice([anOrder, picked("rate", "Emma"), part(1), again("return", "Emma")], books: books)
        var answer = try #require(await record(before.ask("Four for Emma.")).answer)
        // For the turn that gave it alone.
        #expect(answer.asksBack)
        answer.asksBack = false
        let saved = try JSONDecoder().decode(AskAnswer<FakeRow>.self, from: try JSONEncoder().encode(answer))
        #expect(saved == answer && saved.choices?.count == 2)

        let (engine, session, log, _) = makeTwice([filled(#"{"stars":4}"#)], books: books)
        await engine.resume(from: [AskThreadTail(question: "Four for Emma.", answer: saved)])
        #expect(request(on: await record(engine.ask("Rate: Emma")))?.values == ["book": .text("emma"), "stars": .number(4)])
        #expect(session.formPrompts.withLock { $0 }.last?.contains("Four for Emma.") == true)
        #expect(outcomes(log) == [.skipped(.choice)])
    }

    /// A thread keeps a request as it was written, and the engine asks it without
    /// what draws nothing: said again, it is still that request.
    @Test func noneOfTheseIsSoInAChatOpenedAgain() async throws {
        let books = BookActions(), written = "Four for \u{200F}Emma. " + String(repeating: "Please. ", count: 100)
        let (before, _, _, _) = makeTwice([anOrder, picked("rate", "Emma"), part(1), again("return", "Emma")], books: books)
        let answer = try #require(await record(before.ask(written)).answer)
        let (engine, session, log, _) = makeTwice([], books: books)
        await engine.resume(from: [AskThreadTail(question: written, answer: answer)])
        #expect(await record(engine.ask(written)).answer?.text == "Three of them.")
        #expect(outcomes(log) == [.skipped(.choice)] && session.formPrompts.withLock { $0 }.isEmpty)
        let seeds = session.seededRecords.withLock { $0.map(\.record.count) }
        #expect(seeds.allSatisfy { $0 == 0 })
    }

    /// One the app no longer has is no choice any more, and with none left
    /// there is nothing to answer.
    @Test func whatTheAppNoLongerHasIsNoChoice() throws {
        let books = BookActions(), kept = ["rate", "gone"].map {
            AskActionChoice(title: $0, systemImage: "book", action: $0, thing: "", isFirstOfSeveral: false)
        }
        let question = try #require(AskOrderQuestion(restoring: kept, of: "Emma.", in: books.actions))
        #expect(question.choices.map(\.title) == ["rate", AskOrderLines.none(of: 1)])
        #expect(AskOrderQuestion(restoring: [kept[1]], of: "Emma.", in: books.actions) == nil)
    }

    // MARK: - The words' own list

    /// The words can be for other actions than the list has: one it leaves out
    /// is never offered, and one only it has is run and undone like any.
    @Test func theWordsCanHaveAListOfTheirOwn() async throws {
        let books = BookActions(), all = books.actions.list.actions
        let spoken = AskAction(
            id: "tidy", title: "Tidy Up", guide: "tidy the shelves", systemImage: "book", needs: .nothing,
            change: { .changed("Tidied.", undo: "before") }, undo: { (_: String) in .undone }
        )
        var domain = FakeDomain()
        domain.chatActions = AskChatActions(
            AskActionList { all }, inWords: AskActionList { all.filter { $0.id != "clear" }; spoken.known(as: "clean") }
        )
        let actions = try #require(domain.chatActions)
        #expect(actions.mistakes.isEmpty && actions.names.contains("clean") && !actions.names.contains("clear"))
        #expect(actions.list["clear"] != nil && actions.list["tidy"] == nil)
        let (engine, seam, _) = makeEngine(domain: domain, states: [.serving(.onDevice)], warmsBetweenTurns: false)
        seam.session(for: .onDevice).forms.withLock { $0 = [anOrder, picked("clean")] }
        let card = try #require(await record(engine.ask("Tidy up.")).answer?.proposal)
        let done = try await domain.performWithUndo(card)
        #expect(done.line == "Tidied.")
        #expect(try await domain.undo(done, of: card) == nil)
    }

    /// One action is one, whichever list has it.
    @Test func anActionInBothListsNeedsTheSame() {
        let books = BookActions()
        let other = AskAction(id: "rate", title: "Rate", systemImage: "star", needs: .nothing, opens: .page)
        #expect(AskChatActions(books.actions.list, inWords: AskActionList { other }).mistakes == [
            "rate needs something else in the words' own list (AskChatActions.words)"
        ])
    }
}

#endif
