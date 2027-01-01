#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// **The last card doesn't draw both readings of an order that names nothing.**
/// The first reads each request beside that card, for "mute it too". The second
/// has only what was said, where the request names nothing of the app's.
extension AskEngineTests {
    /// An engine whose last answer was a card, the one that marks Emma as
    /// returned or the one that clears the history, and that reads what follows
    /// by `forms`.
    private func makeAfterACard(
        forAThing isForAThing: Bool = true, _ forms: [Result<String, any Error>]
    ) async -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink) {
        let card = isForAThing ? [picked("return", "emma"), part(1), again("return", "emma")] : [picked("clear"), part(2), again("clear")]
        let (engine, session, log, _) = makeOrderEngine(BookActions(), card + forms, list: BookActions().manyActions)
        #expect(await record(engine.ask(isForAThing ? "Emma is back." : "Clear it.")).answer?.proposal != nil)
        session.formPrompts.withLock { $0 = [] }
        log.picks.withLock { $0 = [] }
        return (engine, session, log)
    }

    private static let cardLine = "The last card offered: <rows>"

    /// Drawn to the card's thing and to an action that goes with one, the first
    /// reading no longer has the second with it: the reader chooses.
    @Test func anActionTheCardDrewIsAskedAbout() async throws {
        let (engine, session, log) = await makeAfterACard([picked("rate", "Emma"), part(2), again("clear"), again("none")])
        let answer = await record(engine.ask("No more history.")).answer
        #expect(answer?.proposal == nil && answer?.text == AskOrderLines.didYouMean)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.unsure(["rate", "clear"])])
        // Both steps of the second reading, and the form for what else it can
        // be, are word for word a new chat's.
        let prompts = session.formPrompts.withLock { $0 }, bare = "The person says: " + AskPrompt.fencedQuestion("No more history.")
        #expect(prompts.count == 4 && prompts[0].contains(Self.cardLine))
        #expect(prompts.dropFirst().allSatisfy { $0 == bare })
    }

    /// "And give it four stars": read without the card it is for the same
    /// action, so it is about the card's thing, and takes no form more.
    @Test func anOrderThatPointsBackHasTheCardsThing() async throws {
        let (engine, session, log) = await makeAfterACard([picked("rate", "Emma"), part(1), again("rate"), filled(#"{"stars":4}"#)])
        #expect(request(on: await record(engine.ask("And give it four stars.")))?.values == ["book": .text("emma"), "stars": .number(4)])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("rate")])
        #expect(session.formPrompts.withLock { $0 }.map { $0.contains(Self.cardLine) } == [true, false, false, false])
    }

    /// An order for an action that needs no thing has nothing to do with the
    /// card's. After a card that is about no thing the card stays: "turn it off
    /// again" is about that.
    @Test(arguments: [true, false]) func anOrderForNoThingIsReadAgainWithoutTheCardsThing(isForAThing: Bool) async throws {
        let (engine, session, _) = await makeAfterACard(forAThing: isForAThing, [picked("clear"), part(2), again("clear")])
        #expect(request(on: await record(engine.ask("Clear it again.")))?.action == "clear")
        #expect(session.formPrompts.withLock { $0 }.map { $0.contains(Self.cardLine) } == [true, !isForAThing, !isForAThing])
    }

    /// An order that names its thing, in the app's words or in others, is read
    /// twice beside the card, as before. So is one with a word for it that the
    /// app finds nothing by: that is the request's own.
    @Test(arguments: [("Dune Messiah is back.", "Dune Messiah"), ("Gib die Nummer zwei zurück.", "The Hobbit"), ("Ulysses is back.", "Ulysses")])
    func anOrderThatNamesItsThingKeepsTheCard(request: String, thing: String) async throws {
        let (engine, session, _) = await makeAfterACard([picked("return", thing), part(1), again("return", thing)])
        _ = await record(engine.ask(request))
        #expect(session.formPrompts.withLock { $0 }.prefix(3).map { $0.contains(Self.cardLine) } == [true, true, true])
    }

    /// A list short enough to be read once is read as it was, after a card too:
    /// with the one reading there is nothing to set against it.
    @Test func aListReadOnceIsReadAsItWas() async throws {
        let (engine, session, _, _) = makeOrderEngine(BookActions(), [picked("return", "emma"), picked("rate", "Emma"), filled(#"{"stars":4}"#)])
        _ = await record(engine.ask("Emma is back."))
        #expect(request(on: await record(engine.ask("Four stars.")))?.values == ["book": .text("emma"), "stars": .number(4)])
        let prompts = session.formPrompts.withLock { $0 }
        #expect(prompts.count == 3 && prompts[1].contains(Self.cardLine))
    }

    /// With no card before it an order is read by the same prompt to the letter,
    /// both times.
    @Test func withNoCardBeforeItTheReadingsAreAsTheyWere() async throws {
        let (engine, session, _, _) = makeOrderEngine(BookActions(), [picked("rate"), part(1), again("rate")], list: BookActions().manyActions)
        #expect(await record(engine.ask("I want to rate a book.")).answer?.text == AskOrderLines.which)
        let bare = "The person says: " + AskPrompt.fencedQuestion("I want to rate a book.")
        #expect(session.formPrompts.withLock { $0 } == [bare, bare, bare])
    }
}

#endif
