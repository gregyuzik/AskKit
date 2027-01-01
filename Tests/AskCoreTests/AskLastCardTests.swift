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
        let (engine, session, log, _) = makeOrderEngine(BookActions(), [anOrder] + card + forms, list: BookActions().manyActions)
        #expect(await record(engine.ask(isForAThing ? "Emma is back." : "Clear it.")).answer?.proposal != nil)
        session.formPrompts.withLock { $0 = [] }
        log.picks.withLock { $0 = [] }
        return (engine, session, log)
    }

    private static let cardLine = "The last card offered: <rows>"

    /// Drawn to the card's thing and to an action that goes with one, the first
    /// reading no longer has the second with it: the reader chooses.
    @Test func anActionTheCardDrewIsAskedAbout() async throws {
        let (engine, session, log) = await makeAfterACard([anOrder, picked("rate", "Emma"), part(2), again("clear"), again("none")])
        let answer = await record(engine.ask("No more history.")).answer
        #expect(answer?.proposal == nil && answer?.text == AskOrderLines.didYouMean)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.unsure(["rate", "clear"])])
        // What kind it is, and the first reading, are told beside the card. Both
        // steps of the second, and the form for what else it can be, are word
        // for word a new chat's.
        let prompts = session.formPrompts.withLock { $0 }, bare = "The person says: " + AskPrompt.fencedQuestion("No more history.")
        #expect(prompts.count == 5 && prompts.prefix(2).allSatisfy { $0.contains(Self.cardLine) })
        #expect(prompts.dropFirst(2).allSatisfy { $0 == bare })
    }

    /// "And give it four stars": read without the card it is for the same
    /// action, so it is about the card's thing, and takes no form more.
    @Test func anOrderThatPointsBackHasTheCardsThing() async throws {
        let (engine, session, log) = await makeAfterACard([anOrder, picked("rate", "Emma"), part(1), again("rate"), filled(#"{"stars":4}"#)])
        #expect(request(on: await record(engine.ask("And give it four stars.")))?.values == ["book": .text("emma"), "stars": .number(4)])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("rate")])
        #expect(session.formPrompts.withLock { $0 }.map { $0.contains(Self.cardLine) } == [true, true, false, false, false])
    }

    /// An order for an action that needs no thing has nothing to do with the
    /// card's. After a card that is about no thing the card stays: "turn it off
    /// again" is about that.
    @Test(arguments: [true, false]) func anOrderForNoThingIsReadAgainWithoutTheCardsThing(isForAThing: Bool) async throws {
        let (engine, session, _) = await makeAfterACard(forAThing: isForAThing, [anOrder, picked("clear"), part(2), again("clear")])
        #expect(request(on: await record(engine.ask("Clear it again.")))?.action == "clear")
        #expect(session.formPrompts.withLock { $0 }.map { $0.contains(Self.cardLine) } == [true, true, !isForAThing, !isForAThing])
    }

    /// An order that names its thing, in the app's words or in others, is read
    /// twice beside the card, as before. So is one with a word for it that the
    /// app finds nothing by: that is the request's own.
    @Test(arguments: [("Dune Messiah is back.", "Dune Messiah"), ("Gib die Nummer zwei zurück.", "The Hobbit"), ("Ulysses is back.", "Ulysses")])
    func anOrderThatNamesItsThingKeepsTheCard(request: String, thing: String) async throws {
        let (engine, session, _) = await makeAfterACard([anOrder, picked("return", thing), part(1), again("return", thing)])
        _ = await record(engine.ask(request))
        #expect(session.formPrompts.withLock { $0 }.prefix(4).map { $0.contains(Self.cardLine) } == [true, true, true, true])
    }

    /// A list short enough to be read once is read as it was, after a card too:
    /// with the one reading there is nothing to set against it.
    @Test func aListReadOnceIsReadAsItWas() async throws {
        let (engine, session, _, _) = makeOrderEngine(
            BookActions(), [anOrder, picked("return", "emma"), anOrder, picked("rate", "Emma"), filled(#"{"stars":4}"#)]
        )
        _ = await record(engine.ask("Emma is back."))
        #expect(request(on: await record(engine.ask("Four stars.")))?.values == ["book": .text("emma"), "stars": .number(4)])
        let prompts = session.formPrompts.withLock { $0 }
        #expect(prompts.count == 5 && prompts[2...3].allSatisfy { $0.contains(Self.cardLine) })
    }

    /// The second reading goes without the card where it is all there is too: the
    /// first had the order for nothing, or couldn't be made.
    @Test(arguments: [picked("none"), picked("none", "Emma"), .failure(URLError(.badServerResponse))])
    func theSecondReadingAloneHasNoCard(first: Result<String, any Error>) async throws {
        let (engine, session, log) = await makeAfterACard([anOrder, first, part(2), again("rate")])
        #expect(await record(engine.ask("I want to rate a book.")).answer?.choices?.map(\.title) == ["Rate"])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.unsure(["rate"])])
        #expect(session.formPrompts.withLock { $0 }.map { $0.contains(Self.cardLine) } == [true, true, false, false])
    }

    /// Nor has the form for what else an order can be that names something the
    /// app doesn't have: "it" is that, and not the card's thing.
    @Test func whatElseANameNothingHasCanBeForHasNoCard() async throws {
        let (engine, session, _) = await makeAfterACard([anOrder, picked("return", "Ulysses"), part(1), again("return", "Ulysses"), again("clear")])
        #expect(await record(engine.ask("Ulysses is done with.")).answer?.choices?.map(\.title) == ["Clear the History", "Mark as Returned"])
        #expect(session.formPrompts.withLock { $0 }.map { $0.contains(Self.cardLine) } == [true, true, true, true, false])
    }

    /// "I want to write a review of it" is told for a question about the card's
    /// thing beside the card, and for an order without it. So the pick tells it
    /// once more, beside the card, and it is about that.
    @Test(arguments: [AskPickWords.Kind.wantsItDone, .tellsIt]) func anOrderThatIsAQuestionOnlyBesideTheCardIsOne(kind: AskPickWords.Kind) async throws {
        let (engine, session, log) = await makeAfterACard([aQuestion, told(kind), picked("rate", "Emma", kind: "order"), part(1), again("rate"), filled(#"{"stars":4}"#)])
        #expect(request(on: await record(engine.ask("I want to give it four stars.")))?.values == ["book": .text("emma"), "stars": .number(4)])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("rate")])
        // The second prompt is a new chat's, to the letter.
        let prompts = session.formPrompts.withLock { $0 }, bare = "The person says: " + AskPrompt.fencedQuestion("I want to give it four stars.")
        #expect(prompts.map { $0.contains(Self.cardLine) } == [true, false, true, false, false, false] && prompts[1] == bare)
        #expect(session.formFields.withLock { $0 }.suffix(6).prefix(3) == [["kind"], ["kind"], ["kind", "action", "thing", "second"]])
    }

    /// A question either way is the session's after that one form more, and so is
    /// one the pick has for a question too, or that couldn't be told again.
    @Test(arguments: [
        [aQuestion], [told(.asksHow)], [anOrder, picked("rate", "Emma", kind: "question")], [.failure(URLError(.badServerResponse))]
    ] as [[Result<String, any Error>]])
    func aQuestionAfterACardIsStillOne(forms: [Result<String, any Error>]) async throws {
        let (engine, session, log) = await makeAfterACard([aQuestion] + forms)
        #expect(await record(engine.ask("Who wrote it?")).answer?.text == "Three of them.")
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.question])
        #expect(session.formPrompts.withLock { $0 }.count == 1 + forms.count)
    }

    /// One on how to do something isn't told again, nor is any after a card that
    /// is about no thing, which the prompt has nothing of to leave out.
    @Test(arguments: [(true, AskPickWords.Kind.asksHow), (false, .asksSomething)])
    func aQuestionTheCardDoesntDrawIsToldOnce(isForAThing: Bool, kind: AskPickWords.Kind) async throws {
        let (engine, session, log) = await makeAfterACard(forAThing: isForAThing, [told(kind)])
        #expect(await record(engine.ask("How is it done?")).answer?.text == "Three of them.")
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [kind == .asksHow ? .howTo : .question])
        #expect(session.formPrompts.withLock { $0 }.count == 1)
    }

    /// With no card before it every form of an order is read by the same prompt
    /// to the letter.
    @Test func withNoCardBeforeItTheReadingsAreAsTheyWere() async throws {
        let (engine, session, _, _) = makeOrderEngine(BookActions(), [anOrder, picked("rate"), part(1), again("rate")], list: BookActions().manyActions)
        #expect(await record(engine.ask("I want to rate a book.")).answer?.text == AskOrderLines.which)
        let bare = "The person says: " + AskPrompt.fencedQuestion("I want to rate a book.")
        #expect(session.formPrompts.withLock { $0 } == [bare, bare, bare, bare])
    }
}

#endif
