#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// **A request that is a card's own title is that card**, before any tier is
/// asked, in an app that turns it on (`AskChatActions.readsTitles`). What such a
/// title is, `AskTitleReaderTests` has.
extension AskEngineTests {
    private func makeTitleEngine(
        _ books: BookActions, _ forms: [Result<String, any Error>] = [], states: [AskTierState] = [.serving(.onDevice)],
        reading: AskOrderReading = .always, readsTitles: Bool = true, answer: AskAnswer<FakeRow>? = nil, clock: TestClock = TestClock()
    ) -> (AskEngine<FakeDomain>, FakeSession, FakeLogSink) {
        var domain = FakeDomain()
        domain.deterministic = answer
        domain.chatActions = AskChatActions(books.titledActions, readsOrders: reading, readsTitles: readsTitles)
        let (engine, seam, log) = makeEngine(domain: domain, states: states, clock: clock, warmsBetweenTurns: false)
        for tier in [AskTier.onDevice, .privateCloud] {
            seam.session(for: tier).seeds.withLock { $0 = true }
            seam.session(for: tier).script(grounded("Three of them."))
        }
        seam.session(for: .onDevice).forms.withLock { $0 = forms }
        return (engine, seam.session(for: .onDevice), log)
    }

    @Test func aTitleIsACardWithNoModelAsked() async throws {
        let books = BookActions(), (engine, session, log) = makeTitleEngine(books)
        let recording = await record(engine.ask("Emma is back."))
        #expect(request(on: recording) == AskActionRequest(action: "return", values: ["book": .text("emma")]))
        #expect(recording.answer?.text == "" && recording.tiers.isEmpty)
        #expect(session.formPrompts.withLock { $0 }.isEmpty && session.prompts.withLock { $0 }.isEmpty)
        #expect(log.picks.withLock { $0 } == [AskPickReport(outcome: .order("return"), duration: .zero, isByTitle: true)])
        #expect(log.picks.withLock { $0 }.first?.line == "[pick] order return by its title in 0ms")
        // Offered, and nothing done.
        #expect(books.done.isEmpty)
        // The thread has it, as it has any card.
        session.forms.withLock { $0 = [anOrder, picked("return", "The Hobbit")] }
        _ = await record(engine.ask("And the other one too"))
        #expect(session.formPrompts.withLock { $0 }.first?.contains("is back") == true)
    }

    /// An app that doesn't turn it on has every request read as before.
    @Test func itIsOffUnlessTheAppTurnsItOn() async {
        #expect(!AskChatActions(BookActions().titledActions).readsTitles)
        let (engine, session, log) = makeTitleEngine(BookActions(), [anOrder, picked("return", "emma")], readsTitles: false)
        #expect(request(on: await record(engine.ask("Emma is back.")))?.action == "return")
        #expect(session.formPrompts.withLock { $0 }.count == 2)
        #expect(log.picks.withLock { $0 }.map(\.isByTitle) == [false])
    }

    /// Where the app has no order read, where the device has no model, and where
    /// nothing can serve at all.
    @Test func aTitleNeedsNoReadingAndNoModel() async {
        let cases: [(reading: AskOrderReading, states: [AskTierState])] = [
            (.never, [.serving(.onDevice)]), (.in("ja"), [.serving(.onDevice)]),
            (.always, [.serving(.privateCloud), .down(.onDevice, .modelNotReady)]), (.always, [.down(.onDevice, .modelNotReady)])
        ]
        for (reading, states) in cases {
            let (engine, session, log) = makeTitleEngine(BookActions(), [anOrder], states: states, reading: reading)
            #expect(request(on: await record(engine.ask("Emma is back")))?.action == "return")
            #expect(request(on: await record(engine.ask("Clear the history")))?.action == "clear")
            #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("return"), .order("clear")])
            #expect(session.formPrompts.withLock { $0 }.isEmpty)
        }
    }

    /// A title comes before the app's own answer, which then needs no way to tell
    /// one. Anything else is the app's as before, a title with something left to
    /// ask among it.
    @Test func aTitleComesBeforeTheAppsOwnAnswer() async {
        for states in [[AskTierState.down(.onDevice, .modelNotReady)], [.serving(.onDevice)]] {
            let (engine, _, log) = makeTitleEngine(BookActions(), states: states, answer: AskAnswer(text: "From the app."))
            #expect(request(on: await record(engine.ask("Emma is back")))?.action == "return")
            #expect(await record(engine.ask("Dune is back")).answer?.text == "Dune isn't lent.")
            #expect(log.picks.withLock { $0 }.map(\.isByTitle) == [true, true])
            #expect(await record(engine.ask("Lend Dune")).answer?.text == "From the app.")
            #expect(await record(engine.ask("Hello")).answer?.text == "From the app.")
        }
        let (engine, _, log) = makeTitleEngine(BookActions(), readsTitles: false, answer: AskAnswer(text: "From the app."))
        #expect(await record(engine.ask("Emma is back")).answer?.text == "From the app." && log.picks.withLock { $0 }.isEmpty)
    }

    /// What the card still needs is asked, and a model reads the answer. So it is
    /// asked only where one would.
    @Test func whatATitleLeavesOutIsAsked() async throws {
        let (engine, session, log) = makeTitleEngine(BookActions(), [picked("answer", kind: "order"), filled(#"{"borrower":"Sam"}"#)])
        let asked = await record(engine.ask("Lend Dune"))
        #expect(asked.answer?.text == "Lend it to whom?" && asked.answer?.proposal == nil)
        #expect(session.formPrompts.withLock { $0 }.isEmpty && log.picks.withLock { $0 }.map(\.isByTitle) == [true])
        #expect(request(on: await record(engine.ask("Sam")))?.values == ["book": .text("dune"), "borrower": .text("Sam")])

        let (silent, other, skips) = makeTitleEngine(BookActions(), reading: .never)
        #expect(await record(silent.ask("Lend Dune")).answer?.text == "Three of them.")
        #expect(other.prompts.withLock { $0 }.count == 1 && skips.picks.withLock { $0 }.map(\.outcome) == [.skipped(.language)])
    }

    @Test func aRefusalIsSaidAsEver() async {
        let (engine, session, log) = makeTitleEngine(BookActions())
        #expect(await record(engine.ask("Dune is back")).answer?.text == "Dune isn't lent.")
        #expect(await record(engine.ask("Lend Emma")).answer?.text == "Ana has it.")
        #expect(session.prompts.withLock { $0 }.isEmpty && log.picks.withLock { $0 }.allSatisfy(\.isByTitle))
    }

    /// "Undo" is the last change still standing, and "Undo that" a model's.
    @Test func undoIsTheLastChange() async throws {
        let (engine, session, _) = makeTitleEngine(BookActions(), [aQuestion])
        let changes = ["Rename Rumours", "Rename Blue"].map { AskProposal(title: $0, actionLabel: "Rename") }
        func ask(_ request: String, _ undoable: [AskProposal]?) async -> AskAnswer<FakeRow>? {
            await record(engine.ask(request, mode: .conversation, images: [], scope: nil, isStarter: false, undoable: undoable)).answer
        }
        #expect(await ask("Undo", changes)?.proposal?.undoes.count == 1)
        #expect(await ask("Undo these changes.", changes)?.proposal?.undoes.count == 2)
        #expect(await ask("undo", [])?.text == AskOrderLines.nothingToUndo)
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
        #expect(await ask("Undo that", changes)?.text == "Three of them.")
    }

    /// What isn't read for an order for what kind of turn it is.
    @Test func aStarterAPhotoAndAnotherPickAreNoTitle() async {
        let (engine, _, log) = makeTitleEngine(BookActions())
        _ = await record(engine.ask("Clear the history", mode: .conversation, images: [], scope: nil, isStarter: true, undoable: nil))
        _ = await record(engine.ask("Clear the history", mode: .reroll, images: [], scope: nil))
        _ = await record(engine.ask("Clear the history", mode: .conversation, images: [testPhoto()], scope: nil))
        _ = await record(engine.ask("Clear the history", mode: .standalone, images: [], scope: nil))
        #expect(log.picks.withLock { $0 }.allSatisfy { !$0.isByTitle })
    }

    /// Any words can be the text the app asked for. After any other question of
    /// the app's a title is an order of its own.
    @Test func aTitleAfterAQuestionOfTheApps() async {
        let (engine, session, log) = makeTitleEngine(BookActions(), [picked("answer", kind: "order"), filled("{}")])
        _ = await record(engine.ask("Lend Dune"))
        #expect(request(on: await record(engine.ask("Clear the history")))?.values["borrower"] == .text("Clear the history"))
        _ = await record(engine.ask("Rate Dune"))
        #expect(request(on: await record(engine.ask("Clear the history")))?.action == "clear")
        #expect(session.formPrompts.withLock { $0 }.count == 2 && log.picks.withLock { $0 }.map(\.isByTitle) == [true, false, true, true])
    }

    /// A lookup that takes too long is let go of, and the request read.
    @Test func aSlowLookupHoldsNothingUp() async {
        let books = BookActions(), clock = TestClock()
        let (engine, _, log) = makeTitleEngine(books, [aQuestion], clock: clock)
        books.lookup.arm()
        async let recording = record(engine.ask("Who has Emma"))
        await books.lookup.isReached()
        clock.advance(by: AskTitleReader.limit)
        #expect(await recording.answer?.text == "Three of them.")
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.question])
        books.lookup.release()
    }
}

extension BookActions {
    /// A few of them with what they are called on a card, by their titles.
    nonisolated var titledActions: AskActionList {
        AskActionList {
            action("lend", "Mark as Lent", needs: .all(book.refusing { @MainActor [self] id in
                books.first { $0.id == id }?.borrower.map { "\($0) has it." }
            }, .text("borrower", upTo: 20).asking("Lend it to whom?"))) { "Lend \($0.0) to \($0.1)" }.titled { "Lend \($0)" }
            action("return", "Mark as Returned", needs: book.refusing { @MainActor [self] id in
                books.first { $0.id == id && $0.borrower == nil }.map { "\($0.title) isn't lent." }
            }) { "\($0) is back" }.titled { "\($0) is back" }
            action("rate", "Rate", needs: .all(book, .number("stars", in: 1...5))) { "Rate \($0.0) \($0.1)" }.titled { "Rate \($0)" }
            action("clear", "Clear the History", needs: .nothing) { _ in "Clear it" }
        }
    }
}

#endif
