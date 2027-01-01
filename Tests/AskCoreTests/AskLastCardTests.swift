#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// **An order that names nothing is about the last card's thing only where it
/// points back.** The pick reads each request beside that card, for "mute it
/// too", and gives its thing to one that says nothing of which as readily.
extension AskEngineTests {
    /// An engine whose last answer was the card that marks Emma as returned, on
    /// sessions that go on to fill in `forms`.
    private func makeAfterACard(
        _ forms: [Result<String, any Error>], clock: TestClock = TestClock(), list: AskActionList? = nil
    ) async throws -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink, seam: FakeSeam) {
        let (engine, session, log, seam) = makeOrderEngine(BookActions(), [picked("return", "emma")] + (list == nil ? [] : [part(1), again("return", "emma")]) + forms, clock: clock, list: list)
        #expect(request(on: await record(engine.ask("Emma is back.")))?.values == ["book": .text("emma")])
        session.formPrompts.withLock { $0 = [] }
        seam.instructionsSeen.withLock { $0 = [] }
        log.picks.withLock { $0 = [] }
        return (engine, session, log, seam)
    }

    private static let pointsBack = checked(AskPickWords.onTheCard), saysNothing = checked(AskPickWords.notSaid)

    // MARK: - It doesn't point back

    /// It is read once more with nothing of the card, which is word for word how
    /// a new chat reads it, and comes to what that does.
    @Test func anOrderThatNamesNothingIsReadAsInANewChat() async throws {
        let (engine, session, log, seam) = try await makeAfterACard([picked("rate", "Emma"), Self.saysNothing, picked("rate"), filled(#"{"stars":4}"#)])
        let answer = await record(engine.ask("I want to rate a book.")).answer
        #expect(answer?.proposal == nil && answer?.text == AskOrderLines.which)
        // The card's thing is there to choose, and no more than that.
        #expect(answer?.followUps == ["Emma"])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("rate")])

        let (new, fresh, _, unseen) = makeOrderEngine(BookActions(), [picked("rate")])
        #expect(await record(new.ask("I want to rate a book.")).answer?.text == AskOrderLines.which)
        let prompts = session.formPrompts.withLock { $0 }, instructions = seam.instructionsSeen.withLock { $0 }
        #expect(prompts.count == 3 && prompts[0] == prompts[1] && prompts[0].contains("The last card offered: <rows>emma is back</rows>"))
        #expect(prompts[2] == fresh.formPrompts.withLock { $0 }.first)
        #expect(instructions[2] == unseen.instructionsSeen.withLock { $0 }.first)
    }

    /// The card draws the action too, and the reading without it has the one
    /// that was meant.
    @Test func theActionIsTheOneReadWithoutTheCard() async throws {
        let (engine, _, log, _) = try await makeAfterACard([picked("rate", "Emma"), Self.saysNothing, picked("clear")])
        #expect(request(on: await record(engine.ask("No more history.")))?.action == "clear")
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("clear")])
    }

    /// Read without the card as a question, or not at all, it is still the order
    /// it was, for nothing named.
    @Test(arguments: [picked("none", kind: "question"), .success("{}"), .failure(URLError(.badServerResponse))])
    func anOrderStaysOneWithoutTheCard(again: Result<String, any Error>) async throws {
        let (engine, session, _, _) = try await makeAfterACard([picked("rate", "Emma"), Self.saysNothing, again])
        #expect(await record(engine.ask("I want to rate a book.")).answer?.text == AskOrderLines.which)
        #expect(session.prompts.withLock { $0 }.isEmpty)
    }

    /// What follows goes by the prompt without the card too: both steps of a
    /// second reading, which would have its thing back.
    @Test func theSecondReadingHasNoCardEither() async throws {
        let (engine, session, log, _) = try await makeAfterACard(
            [picked("rate", "Emma"), Self.saysNothing, picked("rate"), part(2), again("rate")], list: BookActions().manyActions
        )
        #expect(await record(engine.ask("I want to rate a book.")).answer?.text == AskOrderLines.which)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("rate")])
        let prompts = session.formPrompts.withLock { $0 }
        #expect(prompts.map { $0.contains("emma is back") } == [true, true, false, false, false])
    }

    /// An order for an action that needs no thing has nothing to do with the
    /// card's, and its second reading can't be drawn to it. It takes no form
    /// more. After a card that is about no thing the card stays: "turn it off
    /// again" is about that.
    @Test(arguments: [true, false]) func anOrderForNoThingIsReadAgainWithoutTheCardsThing(isCardForAThing: Bool) async throws {
        let card = isCardForAThing ? [picked("return", "emma"), part(1), again("return", "emma")] : [picked("clear"), part(2), again("clear")]
        let (engine, session, _, _) = makeOrderEngine(BookActions(), card + [picked("clear"), part(2), again("clear")], list: BookActions().manyActions)
        let request = isCardForAThing ? "Emma is back." : "Clear it."
        #expect(await record(engine.ask(request)).answer?.proposal != nil)
        #expect(self.request(on: await record(engine.ask("Clear it again.")))?.action == "clear")
        let prompts = session.formPrompts.withLock { Array($0.dropFirst(3)) }
        #expect(prompts.map { $0.contains("The last card offered") } == (isCardForAThing ? [true, false, false] : [true, true, true]))
    }

    // MARK: - It points back

    /// "And give it four stars": the order stands as it was read.
    @Test func anOrderThatPointsBackHasTheCardsThing() async throws {
        let (engine, session, log, _) = try await makeAfterACard([picked("rate", "Emma"), Self.pointsBack, filled(#"{"stars":4}"#)])
        #expect(request(on: await record(engine.ask("And give it four stars.")))?.values == ["book": .text("emma"), "stars": .number(4)])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("rate")])
        #expect(session.formPrompts.withLock { $0 }.count == 3)
    }

    /// Where it can't be told, the card's thing stays: the reader has a card to
    /// say no to.
    @Test(arguments: [AskTokenCapReached.fillCap, URLError(.badServerResponse), CancellationError(), nil] as [(any Error)?])
    func whereItCantBeToldTheOrderStands(failure: (any Error)?) async throws {
        let (engine, _, log, _) = try await makeAfterACard([
            picked("rate", "Emma"), failure.map { .failure($0) } ?? .success("{}"), filled(#"{"stars":4}"#)
        ])
        #expect(request(on: await record(engine.ask("Four stars.")))?.values == ["book": .text("emma"), "stars": .number(4)])
        let line = try #require(log.routings.withLock { $0 }.first { $0.contains("last card's thing couldn't be told") })
        if let failure { #expect(line.hasSuffix(AskTriage.tag(for: failure))) }
    }

    // MARK: - What isn't asked

    /// An order that names its thing, in the words the app has for it or in
    /// others, one that needs none, a question and an undo: each is read as
    /// before, with no form more.
    @Test(arguments: [
        ("Dune Messiah is back.", picked("return", "Dune Messiah"), 1), ("Gib die Nummer zwei zurück.", picked("return", "The Hobbit"), 1),
        ("Ulysses is back.", picked("return", "Ulysses"), 1), ("Clear the history.", picked("clear", "emma"), 1),
        ("Who has it?", picked("return", "emma", kind: "question"), 1), ("Undo that.", picked("undo", "emma"), 1)
    ])
    func anyOtherRequestTakesNoFormMore(request: String, form: Result<String, any Error>, count: Int) async throws {
        let (engine, session, _, _) = try await makeAfterACard([form, Self.saysNothing])
        _ = await record(engine.ask(request))
        #expect(session.formPrompts.withLock { $0 }.count == count)
    }

    /// With no card before it a request is read as it always was, by the same
    /// prompt to the letter, whatever it names.
    @Test func withNoCardBeforeItTheReadingIsAsItWas() async throws {
        let (engine, session, _, _) = makeOrderEngine(BookActions(), [picked("rate"), picked("none", kind: "question"), picked("rate", "Emma")])
        #expect(await record(engine.ask("I want to rate a book.")).answer?.text == AskOrderLines.which)
        _ = await record(engine.ask("What is lent?"))
        _ = await record(engine.ask("I want to rate a book."))
        #expect(session.formPrompts.withLock { $0 }.first == "The person says: " + AskPrompt.fencedQuestion("I want to rate a book."))
        // Each once, and the values of the last.
        #expect(session.formPrompts.withLock { $0 }.count == 4)
    }

    // MARK: - Time

    @Test func aSlowCheckOfWhatItIsAboutIsLetGoOf() async throws {
        let clock = TestClock()
        let (engine, session, log, _) = try await makeAfterACard([picked("return", "Emma"), Self.saysNothing], clock: clock)
        session.formHold.arm()
        async let recording = record(engine.ask("It is back."))
        await session.formHold.isReached()
        session.formHold.release(holdingTheNext: true)
        await session.formHold.isReached()
        clock.advance(by: AskFormFiller.limit)
        #expect(request(on: await recording)?.values == ["book": .text("emma")])
        #expect(log.picks.withLock { $0 } == [AskPickReport(outcome: .order("return"), duration: AskFormFiller.limit)])
    }

    /// A stop while it is asked is the turn's.
    @Test func stopDuringTheCheckOfWhatItIsAboutStopsTheTurn() async throws {
        let (engine, session, log, _) = try await makeAfterACard([picked("return", "Emma"), Self.pointsBack])
        session.formHold.arm()
        async let stopped = record(engine.ask("It is back."))
        await session.formHold.isReached()
        session.formHold.release(holdingTheNext: true)
        await session.formHold.isReached()
        await engine.stop()
        let recording = await stopped
        #expect(recording.answer == nil && recording.error is CancellationError)
        #expect(log.picks.withLock { $0 }.isEmpty)
        session.formHold.release()
    }
}

#endif
