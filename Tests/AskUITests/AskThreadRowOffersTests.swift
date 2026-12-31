#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// When a failure offers Try Again
/// (`AskTurn.offersRetry(isNewest:whileThinking:whileTheChatChanges:)`).
@Suite(.hangBackstop) struct AskTryAgainOfferTests {
    private func failed(isRetryable: Bool = true) -> AskTurn<UIRow> {
        var turn = AskTurn<UIRow>(question: "What's the oldest?", origin: .typed)
        turn.failure = AskTurn<UIRow>.Failure(message: "Couldn't answer that.", isRetryable: isRetryable)
        return turn
    }

    /// A failure that can be asked again, on the newest turn, offers it.
    @Test func theNewestRetryableFailureOffersTryAgain() {
        #expect(failed().offersRetry(isNewest: true, whileThinking: false))
    }

    /// **Not while a question waits to be asked.** The store is thinking from
    /// the tap, the waiting question has no turn yet, so the failed one is
    /// still the newest, and `retry` does nothing until the question has been
    /// asked: a Try Again shown then took the tap and did nothing with it.
    @Test func aQuestionWaitingToBeAskedTakesTryAgainAway() {
        #expect(!failed().offersRetry(isNewest: true, whileThinking: true))
    }

    /// **Nor while the chat changes**, Stop's word on its way to the engine
    /// included: `retry` refuses it then, as it would leave the question
    /// waiting with its turn gone from the thread.
    @Test func aChatChangingTakesTryAgainAway() {
        #expect(!failed().offersRetry(isNewest: true, whileThinking: false, whileTheChatChanges: true))
    }

    /// Only the newest turn, and only a failure that can be asked again.
    @Test func anOlderOrAnUnretryableFailureOffersNothing() {
        #expect(!failed().offersRetry(isNewest: false, whileThinking: false))
        #expect(!failed(isRetryable: false).offersRetry(isNewest: true, whileThinking: false))
        let unfailed = AskTurn<UIRow>(question: "What's the oldest?", origin: .typed)
        #expect(!unfailed.offersRetry(isNewest: true, whileThinking: false))
    }
}

/// The actions under an answer that asks which of them was meant
/// (`AskActionChoices`): when one can be chosen, and what choosing it asks.
@MainActor @Suite(.hangBackstop) struct AskActionChoicesTests {
    private func offering(for request: String = "Dune.") async throws -> (store: AskConversationStore<UIDomain>, asker: ScriptedAsker) {
        let asker = ScriptedAsker(.init(events: [.answer(try .offeringTwo())]))
        let store = makeStore(asker: asker)
        store.ask(request)
        await settle(store)
        return (store, asker)
    }

    /// They are rows of the answer's own, so they aren't among its follow-ups too.
    @Test func theyAreOfferedOnceAndAsRows() async throws {
        let (store, _) = try await offering()
        #expect(store.takesAChoice && store.followUps.isEmpty)
    }

    /// Choosing one asks it in the row's words, and says which turn that is: the
    /// one whose form opens where it was tapped.
    @Test func choosingOneAsksItInItsOwnWords() async throws {
        let (store, asker) = try await offering()
        let choice = try #require(store.turns.last?.answer?.choices?.last)
        asker.script(.init(events: [.answer(.of("Which one?"))], hangs: true))
        let turn = store.choose(choice)
        #expect(turn == store.turns.last?.id && store.turns.count == 2)
        #expect(store.turns.last?.question == "Delete: Dune" && store.turns.last?.origin == .followUp)
        // Not again while that is worked on.
        #expect(!store.takesAChoice)
    }

    /// **Once the chat has moved on they are words to read**, whatever came
    /// after: the answer to something else, and a failure.
    @Test(arguments: [true, false]) func theyCantBeChosenOnceTheChatHasMovedOn(answers: Bool) async throws {
        let (store, asker) = try await offering()
        asker.script(answers ? .init(events: [.answer(.of("Three."))]) : .init(error: AskError.privateCloudUnreachable))
        store.ask("What do I own?")
        await settle(store)
        #expect(!store.takesAChoice && store.turns.first?.answer?.choices?.count == 2)
    }

    /// They come up as rows, before the store knows that the engine keeps the
    /// chat, and take no tap until then.
    @Test func theyAreRowsFromTheFirst() async throws {
        let asker = ScriptedAsker(.init(events: [.answer(try .offeringTwo())]))
        asker.parksKeptConversationRead.withLock { $0 = true }
        let store = makeStore(asker: asker)
        store.ask("Dune.")
        await asker.keptConversationReadIsParked()
        #expect(store.isThinking && store.takesAChoice)
        let choice = try #require(store.turns.last?.answer?.choices?.first)
        #expect(store.choose(choice) == nil && store.turns.count == 1)
        asker.releaseKeptConversationRead()
        await settle(store)
        #expect(store.takesAChoice && store.choose(choice) != nil)
    }

    /// None of these is the request once more.
    @Test func noneOfThemAsksTheRequestAgain() async throws {
        let (store, asker) = try await offering()
        asker.script(.init(events: [.answer(.of("It is a novel."))]))
        store.chooseNone()
        await settle(store)
        #expect(asker.questions.withLock { $0.map(\.0) } == ["Dune.", "Dune."])
        #expect(store.turns.last?.answer?.text == "It is a novel." && !store.takesAChoice)
    }

    /// Unless the request is in a row's own words, which asked again are that
    /// row's.
    @Test func noneOfThemIsSaidWhereTheRequestIsARowsWords() async throws {
        let (store, asker) = try await offering(for: "Delete: Dune")
        store.chooseNone()
        await settle(store)
        #expect(asker.questions.withLock { $0.map(\.0) } == ["Delete: Dune", "None of these"])
    }

    /// The row is drawn again when they stop taking a tap: nothing else about
    /// the turn changes then.
    @Test func theRowIsDrawnAgainWhenTheyStopTakingATap() throws {
        let morph = try drawnNamespace()
        var turn = AskTurn<UIRow>(question: "Dune.", origin: .typed)
        turn.settle(try .offeringTwo(), at: 0)
        var open = threadRow(turn, morph: morph)
        open.takesAChoice = true
        #expect(open != threadRow(turn, morph: morph))
    }
}

/// The wait row's live line: the phrase, and the count joined to it by each
/// locale's own separator (`AskWaitRowLine`).
@Suite(.hangBackstop) struct AskWaitRowLineTests {
    /// The join's key, as `String(localized:)` writes the interpolation.
    private static let key = "%@ · %@"

    /// Before the turn has read anything the line is the phrase alone, and
    /// after, the phrase and the count.
    @Test func theCountFollowsThePhraseOnceThereIsOne() {
        #expect(AskWaitRowLine.joining("Searching", read: nil) == "Searching")
        let joined = AskWaitRowLine.joining("Searching", read: "12 read")
        #expect(joined.hasPrefix("Searching"))
        #expect(joined.hasSuffix("12 read"))
    }

    /// **Every locale has the join**, so a language with its own separator
    /// says it its own way. Spelled into the code, " · " was the one part of
    /// the line no translation could change. English is the key itself, and
    /// its table holds only the lines that differ from their keys.
    @Test func everyLocaleTranslatesTheJoin() throws {
        let missing = "\u{0}missing"
        let locales = Bundle.module.localizations.filter { $0 != "Base" && $0 != "en" }
        #expect(locales.count >= 24, "every locale the package translates")
        for locale in locales {
            let url = try #require(Bundle.module.url(forResource: locale, withExtension: "lproj"), "\(locale)")
            let table = try #require(Bundle(url: url), "\(locale)")
            let line = table.localizedString(forKey: Self.key, value: missing, table: nil)
            #expect(line != missing, "\(locale)")
            #expect(line.components(separatedBy: "%").count == 3, "\(locale): two placeholders")
        }
    }
}

#endif
