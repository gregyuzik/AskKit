#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **An order is read before the session sees it**, and carried to its card by
/// code. A question, and a request that couldn't be read, is the session's as
/// if the domain had no actions.
extension AskEngineTests {
    /// An engine whose domain has `books`' actions, on sessions that fill in
    /// `forms`, one each, and answer whatever else they are asked.
    /// On a clock that stands still unless a test moves it: a pick held here
    /// would run out of its few seconds on a busy machine. What the app can't do
    /// is left out unless a test is about it, since each order is then checked by
    /// a form more.
    ///
    /// - Parameter list: the actions, or nil for the few `books` has.
    func makeOrderEngine(
        _ books: BookActions, _ forms: [Result<String, any Error>]?,
        states: [AskTierState] = [.serving(.onDevice)], clock: TestClock = TestClock(),
        reading: AskOrderReading = .always, locale: Locale? = nil, uncovered: [AskUncoveredAction] = [], list: AskActionList? = nil
    ) -> (AskEngine<FakeDomain>, FakeSession, FakeLogSink, FakeSeam) {
        var domain = FakeDomain()
        domain.chatActions = AskChatActions(list ?? books.actions.list, uncovered: uncovered, readsOrders: reading)
        let (engine, seam, log) = makeEngine(domain: domain, states: states, clock: clock, warmsBetweenTurns: false, locale: locale)
        for tier in [AskTier.onDevice, .privateCloud] {
            let session = seam.session(for: tier)
            session.seeds.withLock { $0 = true }
            session.script(grounded("Three of them."))
        }
        seam.session(for: .onDevice).forms.withLock { $0 = forms }
        return (engine, seam.session(for: .onDevice), log, seam)
    }

    func request(on recording: TurnRecording) -> AskActionRequest? {
        recording.answer?.proposal?.payload(as: AskActionRequest.self)
    }

    // MARK: - What is read, and what isn't

    @Test func aDomainWithNoActionsAsksNothingMore() async throws {
        let (engine, seam, log) = makeEngine(states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = [picked("lend")] }
        seam.session(for: .onDevice).script(grounded("Three of them."))
        #expect(await record(engine.ask("Lend Dune to Sam.")).answer?.text == "Three of them.")
        #expect(seam.session(for: .onDevice).formPrompts.withLock { $0 }.isEmpty)
        #expect(log.picks.withLock { $0 }.isEmpty)
        #expect(log.routings.withLock { $0 }.allSatisfy { !$0.contains("[pick]") })
    }

    @Test func aQuestionGoesOnToTheSession() async throws {
        let (engine, session, log, seam) = makeOrderEngine(BookActions(), [aQuestion])
        let recording = await record(engine.ask("Who has Dune?"))
        #expect(recording.answer?.text == "Three of them.")
        #expect(session.prompts.withLock { $0 }.count == 1)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.question])
        // Read by a session of its own, on the device, through the gate.
        #expect(seam.built(.onDevice).count == 2)
        #expect(seam.generationsGated.withLock { $0 } == 2)
        #expect(session.formPrompts.withLock { $0 }.allSatisfy { $0.contains(AskPrompt.fencedQuestion("Who has Dune?")) })
    }

    @Test func anOrderIsACardAndNoWordOfTheSessions() async throws {
        let books = BookActions()
        let (engine, session, log, _) = makeOrderEngine(books, [anOrder, picked("return", "emma")])
        let recording = await record(engine.ask("Emma is back."))
        #expect(request(on: recording) == AskActionRequest(action: "return", values: ["book": .text("emma")]))
        #expect(recording.answer?.text == "" && recording.answer?.grounding == nil)
        #expect(session.prompts.withLock { $0 }.isEmpty)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("return")])
        // Offered, and nothing done.
        #expect(books.done.isEmpty)
    }

    /// The pick runs on the device where Private Cloud Compute answers, and
    /// what it makes of an order is the device's.
    @Test func thePickIsTheDevicesWhateverAnswers() async throws {
        let states: [AskTierState] = [.serving(.privateCloud), .serving(.onDevice)]
        let (engine, _, _, seam) = makeOrderEngine(BookActions(), [aQuestion, anOrder, picked("clear")], states: states)
        let question = await record(engine.ask("Who has Dune?"))
        #expect(question.answer?.text == "Three of them." && question.tiers.last == .privateCloud)
        let order = await record(engine.ask("Clear the history."))
        #expect(request(on: order)?.action == "clear" && order.tiers.last == .onDevice)
        #expect(seam.session(for: .privateCloud).formPrompts.withLock { $0 }.isEmpty)
    }

    @Test func withNoModelOnTheDeviceNothingIsRead() async throws {
        let (engine, session, log, _) = makeOrderEngine(
            BookActions(), [picked("clear")], states: [.serving(.privateCloud), .down(.onDevice, .modelNotReady)]
        )
        #expect(await record(engine.ask("Clear the history.")).answer?.text == "Three of them.")
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.skipped(.noOnDeviceModel)])
    }

    @Test func whatTheAppAskedOrAPhotoIsNotRead() async throws {
        let (engine, session, log, _) = makeOrderEngine(BookActions(), [])
        _ = await record(engine.ask("What is lent?", mode: .conversation, images: [], scope: nil, isStarter: true, undoable: nil))
        _ = await record(engine.ask("What is lent?", mode: .reroll, images: [], scope: nil))
        _ = await record(engine.ask("What is this?", mode: .conversation, images: [testPhoto()], scope: nil))
        _ = await record(engine.ask("What is lent?", mode: .standalone, images: [], scope: nil))
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.skipped(.starter), .skipped(.reroll), .skipped(.photo), .skipped(.standalone)])
    }

    @Test func aSessionThatFillsInNoFormAnswers() async throws {
        let (engine, _, log, _) = makeOrderEngine(BookActions(), nil)
        #expect(await record(engine.ask("Clear the history.")).answer?.text == "Three of them.")
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.skipped(.unsupported)])
    }

    // MARK: - For which readers

    /// Where no order is read, two turns are what they are in a domain with no
    /// actions: what each session is built from, warmed with and told, how many
    /// generations run, and a card a tool of the domain's own puts up. So
    /// nothing a model reads says that there are actions.
    @Test(arguments: [AskOrderReading.never, .in("de", "ja")])
    func aRequestThatIsntReadIsATurnWithNoActions(reading: AskOrderReading) async throws {
        let rename = AskProposal(title: "Rename Rumours", actionLabel: "Rename")
        var told: [[String]] = []
        for actions in [nil, AskChatActions(BookActions().actions.list, uncovered: BookActions().actions.uncovered, readsOrders: reading)] {
            var domain = FakeDomain()
            domain.chatActions = actions
            let (engine, seam, log) = makeEngine(
                domain: domain, states: [.serving(.onDevice)], warmsBetweenTurns: false, locale: Locale(identifier: "en_GB")
            )
            let session = seam.session(for: .onDevice)
            session.seeds.withLock { $0 = true }
            session.forms.withLock { $0 = [picked("clear"), picked("undo")] }
            session.scripts([.init(toolCallsAfter: 1, proposal: rename), grounded("Undo is on its card.")])
            // The session made ready ahead of the first question among them.
            await engine.prewarm()
            let card = await record(engine.ask("Rename Rumours."))
            #expect(card.answer?.proposal == rename)
            // No reading, so no undo in words either: it is the session's.
            let undo = engine.ask("Undo that.", mode: .conversation, images: [], scope: nil, isStarter: false, undoable: [rename])
            let answer = await record(undo)
            #expect(answer.answer?.text == "Undo is on its card." && answer.answer?.proposal == nil)
            #expect(session.formPrompts.withLock { $0 }.isEmpty)
            #expect(log.picks.withLock { $0 }.map(\.outcome) == (actions == nil ? [] : [.skipped(.language), .skipped(.language)]))
            let instructions = seam.instructionsSeen.withLock { $0 }, prompts = session.prompts.withLock { $0 }
            let warmed = session.prewarmCalls.withLock { $0 }
            #expect(!instructions.isEmpty && prompts.count == 2 && warmed.count == 1)
            told.append(instructions + warmed + prompts + card.tiers.map(\.rawValue) + ["\(seam.generationsGated.withLock { $0 })"])
        }
        #expect(told[0] == told[1])
    }

    /// The reader's language is the one the pick's instructions open with. A
    /// language covers its regions, a region only itself, and a script is never
    /// taken for the other.
    @Test(arguments: [
        ("de", "de_DE", true), ("de", "de_AT", true), ("de", "en_DE", false), ("de-AT", "de_DE", false),
        ("pt-BR", "pt_BR", true), ("pt-BR", "pt", true), ("pt-BR", "pt_PT", false), ("pt", "pt_PT", true),
        ("zh-Hans", "zh_CN", true), ("zh-Hans", "zh-Hans_SG", true), ("zh-Hans", "zh_TW", false),
        ("zh-Hant", "zh_HK", true), ("zh-Hant", "zh-Hant_US", true), ("zh", "zh_TW", false),
        ("no", "nb_NO", true), ("nb", "nn_NO", false), ("pt-BR", "pt_BR@rg=dezzzz", true),
        ("es-419", "es_MX", true), ("es-419", "es_ES", false), ("es-419", "es_419", true), ("en-001", "en_GB", true)
    ])
    func aRequestIsReadInTheReadersLanguage(named: String, reader: String, isRead: Bool) async throws {
        let (engine, session, log, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("clear")], reading: .in("ja", named), locale: Locale(identifier: reader)
        )
        // In English for every reader: what they wrote isn't looked at.
        let recording = await record(engine.ask("Clear the history."))
        #expect(request(on: recording)?.action == (isRead ? "clear" : nil))
        #expect(recording.answer?.text == (isRead ? "" : "Three of them."))
        #expect(session.formPrompts.withLock { $0 }.count == (isRead ? 2 : 0))
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [isRead ? .order("clear") : .skipped(.language)])
    }

    @Test(arguments: ["en_US", "de_AT", "zh_TW"]) func everyReadersIsReadUnlessTheAppSaysOtherwise(reader: String) async throws {
        #expect(BookActions().actions.readsOrders == .always)
        let (engine, _, _, _) = makeOrderEngine(BookActions(), [anOrder, picked("clear")], locale: Locale(identifier: reader))
        #expect(request(on: await record(engine.ask("Clear the history.")))?.action == "clear")
    }

    // MARK: - A pick that fails

    /// At its cap, by the guardrails or the network, cancelled from below with
    /// nobody stopping the turn, or with a form that isn't whole.
    @Test(arguments: [AskTokenCapReached.fillCap, URLError(.badServerResponse), CancellationError(), nil] as [(any Error)?])
    func aFailedPickLeavesTheRequestToTheSession(failure: (any Error)?) async throws {
        let (engine, _, log, _) = makeOrderEngine(BookActions(), [anOrder, failure.map { .failure($0) } ?? .success("{}")])
        let recording = await record(engine.ask("Clear the history."))
        #expect(recording.answer?.text == "Three of them." && recording.error == nil)
        guard case .failed(let tag) = log.picks.withLock({ $0 }).first?.outcome else { Issue.record("not a failure"); return }
        if let failure { #expect(tag == AskTriage.tag(for: failure)) }
    }

    @Test func aSlowPickIsLetGoOf() async throws {
        let clock = TestClock()
        let (engine, session, log, _) = makeOrderEngine(BookActions(), [anOrder, picked("clear")], clock: clock)
        session.formHold.arm()
        async let recording = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        session.formHold.release(holdingTheNext: true)
        await session.formHold.isReached()
        clock.advance(by: AskFormFiller.limit)
        #expect(await recording.answer?.text == "Three of them.")
        #expect(log.picks.withLock { $0 } == [AskPickReport(outcome: .failed("timedOut"), duration: AskFormFiller.limit)])
        #expect(session.formHold.cancellations == 1)
    }

    /// Stop during the pick, or during the form ahead of it, is the turn's stop:
    /// nothing is answered, and the conversation goes on in the session it had.
    @Test(arguments: [false, true]) func stopDuringThePickStopsTheTurn(isTold: Bool) async throws {
        let (engine, session, log, seam) = makeOrderEngine(BookActions(), [aQuestion, anOrder, aQuestion])
        _ = await record(engine.ask("What is lent?"))
        session.formHold.arm()
        async let stopped = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        if isTold {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        await engine.stop()
        let recording = await stopped
        #expect(recording.answer == nil && recording.error is CancellationError)
        #expect(log.picks.withLock { $0 }.count == 1)
        session.formHold.release()
        session.forms.withLock { $0 = [aQuestion] }
        let sessions = seam.built(.onDevice).filter { !$0.prompts.withLock { $0 }.isEmpty }
        _ = await record(engine.ask("And what isn't?"))
        #expect(sessions.map { $0.prompts.withLock { $0 }.count } == [2])
    }

    @Test func newChatDuringThePickLeavesNothingOfIt() async throws {
        let (engine, session, _, _) = makeOrderEngine(BookActions(), [anOrder, picked("lend", "Dune"), filled("{}")])
        session.formHold.arm()
        async let left = record(engine.ask("Lend Dune."))
        await session.formHold.isReached()
        await engine.reset()
        #expect(await left.answer == nil)
        session.formHold.release()
        #expect(await engine.hasKeptConversation == false)
        // Nothing was asked in this chat, so this is no answer to it.
        session.forms.withLock { $0 = [anOrder, picked("clear")] }
        #expect(request(on: await record(engine.ask("Clear the history.")))?.action == "clear")
        let prompt = try #require(session.formPrompts.withLock { $0 }.last)
        #expect(!prompt.contains("just asked"))
    }

    /// The second stops the first, as two questions do, and only its card
    /// comes up.
    @Test func aRequestDuringThePickOfAnotherIsTheOneRead() async throws {
        let (engine, session, log, _) = makeOrderEngine(BookActions(), [anOrder, picked("return", "hobbit")])
        session.formHold.arm()
        async let first = record(engine.ask("Emma is back."))
        await session.formHold.isReached()
        async let second = record(engine.ask("The Hobbit is back."))
        #expect(await first.answer == nil)
        session.formHold.release()
        #expect(request(on: await second)?.values == ["book": .text("hobbit")])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("return")])
    }

    // MARK: - The check

    /// An order is looked at again beside what the app can't do, with nothing
    /// else to choose from, and stands where it is what it was read as.
    @Test func anOrderIsCheckedBesideWhatCantBeDone() async throws {
        let books = BookActions()
        let (engine, session, log, seam) = makeOrderEngine(books, [anOrder, picked("return", "emma"), checked("return")], uncovered: books.actions.uncovered)
        #expect(request(on: await record(engine.ask("Emma is back.")))?.values == ["book": .text("emma")])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("return")])
        // The same prompt, and a list of its own.
        let prompts = session.formPrompts.withLock { $0 }
        #expect(prompts.count == 3 && Set(prompts).count == 1)
        let instructions = try #require(seam.instructionsSeen.withLock { $0 }.last)
        #expect(instructions.hasSuffix("return: mark as returned (Mark as Returned)\n\nsell: sell a book\nprint: print a label"))
    }

    /// One that is for something the app can't do says so, as if the pick had.
    @Test(arguments: [("sell", "Selling is done in the shop."), ("print", "be done in this chat. Some of what can:")])
    func anOrderTheCheckTakesBackSaysItCantBeDone(id: String, line: String) async throws {
        let books = BookActions()
        let (engine, session, log, _) = makeOrderEngine(books, [anOrder, picked("return", "emma"), checked(id)], uncovered: books.actions.uncovered)
        let answer = try #require(await record(engine.ask("Sell Emma.")).answer)
        #expect(answer.proposal == nil && answer.leadsToActions == true && answer.text.contains(line))
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.uncovered(id)])
        #expect(log.routings.withLock { $0 }.contains { $0.contains("an order for return is one for \(id)") })
        #expect(session.prompts.withLock { $0 }.isEmpty)
    }

    /// Refused, cut off, out of time or with a form that isn't whole, the check
    /// says nothing against the order.
    @Test(arguments: [AskTokenCapReached.fillCap, URLError(.badServerResponse), CancellationError(), nil] as [(any Error)?])
    func aFailedCheckLetsTheOrderStand(failure: (any Error)?) async throws {
        let books = BookActions()
        let (engine, _, log, _) = makeOrderEngine(books, [anOrder, picked("clear"), failure.map { .failure($0) } ?? .success("{}")], uncovered: books.actions.uncovered)
        let recording = await record(engine.ask("Clear the history."))
        #expect(request(on: recording)?.action == "clear" && recording.error == nil)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("clear")])
        let line = try #require(log.routings.withLock { $0 }.first { $0.contains("couldn't be checked") })
        if let failure { #expect(line.hasSuffix(AskTriage.tag(for: failure))) }
    }

    @Test func aSlowCheckIsLetGoOf() async throws {
        let clock = TestClock(), books = BookActions()
        let (engine, session, log, _) = makeOrderEngine(books, [anOrder, picked("clear"), checked("sell")], clock: clock, uncovered: books.actions.uncovered)
        session.formHold.arm()
        async let recording = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        for _ in 1...2 {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        clock.advance(by: AskFormFiller.limit)
        #expect(request(on: await recording)?.action == "clear")
        #expect(log.picks.withLock { $0 } == [AskPickReport(outcome: .order("clear"), duration: AskFormFiller.limit)])
    }

    /// A question, an undo, an answer to what the app asked and what can't be
    /// done anyway have nothing to check, and nor has any order of an app that
    /// says nothing of what it can't do.
    @Test(arguments: [[aQuestion], [anOrder, picked("undo")], [anOrder, picked("sell", "Emma")], [anOrder, picked("none")]])
    func whatIsNoOrderForAnActionIsntChecked(forms: [Result<String, any Error>]) async throws {
        let books = BookActions()
        let (engine, session, _, _) = makeOrderEngine(books, forms + [checked("print")], uncovered: books.actions.uncovered)
        _ = await record(engine.ask("Undo that."))
        #expect(session.formPrompts.withLock { $0 }.count == forms.count)
    }

    @Test func anAnswerIsntChecked() async throws {
        let books = BookActions()
        let (engine, session, _, _) = makeOrderEngine(
            books, [anOrder, picked("return"), checked("return"), picked("answer", "Emma", kind: "order"), checked("sell")], uncovered: books.actions.uncovered
        )
        _ = await record(engine.ask("It is back."))
        #expect(request(on: await record(engine.ask("The Emma one.")))?.values == ["book": .text("emma")])
        #expect(session.formPrompts.withLock { $0 }.count == 4)
    }

    /// Stop while an order is checked is the turn's stop.
    @Test func stopDuringTheCheckStopsTheTurn() async throws {
        let books = BookActions()
        let (engine, session, log, _) = makeOrderEngine(books, [anOrder, picked("clear"), checked("clear")], uncovered: books.actions.uncovered)
        session.formHold.arm()
        async let stopped = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        for _ in 1...2 {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        await engine.stop()
        let recording = await stopped
        #expect(recording.answer == nil && recording.error is CancellationError)
        #expect(log.picks.withLock { $0 }.isEmpty)
        session.formHold.release()
    }

    // MARK: - What the next request goes by

    /// An order while a card waits is a card of its own, and "it" is the
    /// thing the last one was about.
    @Test func anOrderWhileACardWaitsKnowsWhatItIsAbout() async throws {
        let (engine, session, _, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("return", "emma"), anOrder, picked("rate", "Emma"), filled(#"{"stars":4}"#)]
        )
        let first = await record(engine.ask("Emma is back."))
        #expect(first.answer?.proposal != nil)
        let second = await record(engine.ask("And give it four stars."))
        #expect(request(on: second) == AskActionRequest(action: "rate", values: ["book": .text("emma"), "stars": .number(4)]))
        // Told for an order, and for which, by the same prompt.
        let prompts = session.formPrompts.withLock { $0.dropFirst(2).prefix(2) }
        #expect(prompts.count == 2 && Set(prompts).count == 1)
        #expect(prompts.allSatisfy { $0.contains("emma is back") && $0.contains("Emma") })
    }

    /// The session that answers next is told the order and what became of
    /// its card, as it is of a card a tool put up.
    @Test func theNextQuestionKnowsOfTheCard() async throws {
        let (engine, session, _, _) = makeOrderEngine(BookActions(), [anOrder, picked("clear"), aQuestion])
        let card = try #require(await record(engine.ask("Clear the history.")).answer?.proposal)
        await engine.noteOutcome(.confirmed("Cleared."), of: card)
        #expect(await record(engine.ask("What did I just do?")).answer?.text == "Three of them.")
        let seed = try #require(session.seededRecords.withLock { $0 }.last?.record.last)
        #expect(seed.prompt.contains("Clear the history."))
        #expect("\(seed.toolEntries)".contains("Clear it"))
    }

    @Test func aQuestionBackIsAnsweredByAChip() async throws {
        let (engine, session, log, _) = makeOrderEngine(BookActions(), [anOrder, picked("rate", "Emma"), filled("{}")])
        let asked = await record(engine.ask("Rate Emma."))
        #expect(asked.answer?.proposal == nil)
        #expect(asked.answer?.followUps == ["1", "2", "3", "4", "5"])
        let card = await record(engine.ask("4"))
        #expect(request(on: card)?.values == ["book": .text("emma"), "stars": .number(4)])
        // Code read it: no form more.
        #expect(session.formPrompts.withLock { $0 }.count == 3)
        #expect(log.picks.withLock { $0 }.last?.outcome == .skipped(.choice))
    }

    /// "Give it four stars", where the model lost what "it" is: what the thread
    /// was on is there to choose from, and the stars aren't asked for again.
    @Test func whatTheThreadWasOnIsThereToChoose() async throws {
        let (engine, _, _, _) = makeOrderEngine(BookActions(), [anOrder, picked("return", "Emma"), anOrder, picked("rate"), filled(#"{"stars":4}"#)])
        _ = await record(engine.ask("Emma is back."))
        #expect(await record(engine.ask("Give it four stars.")).answer?.followUps == ["Emma"])
        #expect(request(on: await record(engine.ask("Emma")))?.values == ["book": .text("emma"), "stars": .number(4)])
    }

    @Test func aQuestionBackIsAnsweredInWords() async throws {
        let (engine, _, _, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("lend", "Dune Messiah"), filled("{}"), picked("answer", "Sam", kind: "order"), filled(#"{"borrower":"Sam"}"#)]
        )
        #expect(await record(engine.ask("Lend Dune Messiah.")).answer?.text == "Lend it to whom?")
        #expect(request(on: await record(engine.ask("To Sam.")))?.values == ["book": .text("messiah"), "borrower": .text("Sam")])
    }

    /// The model can take a bare answer for the same order again. It is one
    /// only where it is about something else.
    @Test(arguments: [("Four stars.", "stars", "emma", 4), ("Give The Hobbit 4 stars.", "The Hobbit", "hobbit", 4)])
    func anAnswerReadAsTheOrderAgainIsAnAnswer(reply: String, thing: String, book: String, stars: Double) async throws {
        let (engine, _, _, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("rate", "Emma"), filled("{}"), picked("rate", thing, kind: "order"), filled(#"{"stars":4}"#)]
        )
        _ = await record(engine.ask("Rate Emma."))
        #expect(request(on: await record(engine.ask(reply)))?.values == ["book": .text(book), "stars": .number(stars)])
    }

    /// The order given again, about something the app doesn't have, isn't an
    /// answer: the value in it was never for the first one.
    @Test func theOrderAgainAboutSomethingMissingIsNoAnswer() async throws {
        let (engine, _, _, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("rate", "Emma"), filled("{}"), picked("rate", "Ulysses", kind: "order"), filled(#"{"stars":4}"#)]
        )
        _ = await record(engine.ask("Rate Emma."))
        let answer = await record(engine.ask("Rate Ulysses four stars.")).answer
        #expect(answer?.proposal == nil && answer?.text.contains("Ulysses") == true)
    }

    /// A word of the answer's own taken for a thing is still the answer.
    @Test(arguments: ["Four stars.", "I’d say four stars."]) func aWordOfTheAnswersIsNoThing(reply: String) async throws {
        let (engine, _, _, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("rate", "Emma"), filled("{}"), picked("rate", "stars", kind: "order"), filled(#"{"stars":4}"#)]
        )
        _ = await record(engine.ask("Rate Emma."))
        #expect(request(on: await record(engine.ask(reply)))?.values == ["book": .text("emma"), "stars": .number(4)])
    }

    /// Asked once: a question in between drops it.
    @Test func whatWasAskedIsAskedOfOneRequest() async throws {
        let (engine, session, _, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("rate", "Emma"), filled("{}"), picked("none", kind: "question"), aQuestion]
        )
        _ = await record(engine.ask("Rate Emma."))
        #expect(await record(engine.ask("What is lent?")).answer?.text == "Three of them.")
        #expect(await record(engine.ask("4")).answer?.text == "Three of them.")
        #expect(session.formPrompts.withLock { $0 }.last?.contains("just asked") == false)
    }

    /// A starter in between drops it as well, though nothing reads one.
    @Test func aStarterDropsWhatWasAsked() async throws {
        let (engine, _, log, _) = makeOrderEngine(BookActions(), [anOrder, picked("rate", "Emma"), filled("{}"), aQuestion])
        _ = await record(engine.ask("Rate Emma."))
        _ = await record(engine.ask("What is lent?", mode: .conversation, images: [], scope: nil, isStarter: true, undoable: nil))
        #expect(await record(engine.ask("4")).answer?.text == "Three of them.")
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("rate"), .skipped(.starter), .question])
    }

    /// Try Again sends the same words, and they are still the answer.
    @Test func anAnswerThatRanOutOfTimeCanBeGivenAgain() async throws {
        let clock = TestClock()
        let books = BookActions()
        let (engine, _, _, _) = makeOrderEngine(
            books, [anOrder, picked("return"), picked("answer", "Emma", kind: "order"), picked("answer", "Emma", kind: "order")], clock: clock
        )
        #expect(await record(engine.ask("It is back.")).answer?.text == AskOrderLines.which)
        books.lookup.arm()
        async let recording = record(engine.ask("Emma."))
        await books.lookup.isReached()
        clock.advance(by: .seconds(45))
        #expect(await recording.askError == .couldNotAnswer)
        books.lookup.release()
        #expect(request(on: await record(engine.ask("Emma.")))?.values == ["book": .text("emma")])
    }

    // MARK: - Undo in words

    /// The engine is told what can be undone and puts it on a card. The log
    /// says that it was an order, and the session hears nothing.
    @Test func undoThatIsACardForTheNewestChange() async throws {
        let (engine, session, log, _) = makeOrderEngine(BookActions(), [anOrder, picked("undo"), anOrder, picked("undo_all"), anOrder, picked("undo")])
        let changes = [AskProposal(title: "Lend Dune", actionLabel: "Lend"), AskProposal(title: "Rate Emma", actionLabel: "Rate")]
        func undone(_ request: String, _ undoable: [AskProposal]?) async -> AskAnswer<FakeRow>? {
            await record(engine.ask(request, mode: .conversation, images: [], scope: nil, isStarter: false, undoable: undoable)).answer
        }
        #expect(await undone("Undo that.", changes)?.proposal?.undoes == [changes[0].id])
        #expect(await undone("Undo everything.", changes)?.proposal?.undoes == changes.map(\.id))
        #expect(await undone("Undo that.", [])?.text == AskOrderLines.nothingToUndo)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("undo"), .order("undo_all"), .order("undo")])
        #expect(session.prompts.withLock { $0 }.isEmpty)
    }

    // MARK: - The deadline

    @Test func aLookupThatNeverReturnsEndsAtTheDeadline() async throws {
        let clock = TestClock()
        let books = BookActions()
        let (engine, _, _, _) = makeOrderEngine(books, [anOrder, picked("return", "emma")], clock: clock)
        books.lookup.arm()
        async let recording = record(engine.ask("Emma is back."))
        await books.lookup.isReached()
        clock.advance(by: .seconds(45))
        #expect(await recording.askError == .couldNotAnswer)
        books.lookup.release()
    }
}

#endif
