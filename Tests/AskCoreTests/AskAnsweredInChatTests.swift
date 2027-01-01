#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// What is said like an order and the chat answers itself
/// (`AskUncoveredAction.answeredInChat(_:guide:)`): wherever a reading has a
/// request for it, the request is the session's, with no card, no choice and
/// nothing said.
extension AskEngineTests {
    private nonisolated static let find = AskUncoveredAction.answeredInChat("find", guide: "show, list or suggest some of their books, to read here in the chat")

    private func makeFinding(
        _ forms: [Result<String, any Error>], isLong: Bool = true, reading: AskOrderReading = .always
    ) -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink, seam: FakeSeam) {
        let books = BookActions()
        return makeOrderEngine(
            books, forms, reading: reading, uncovered: books.actions.uncovered + [Self.find], list: isLong ? books.manyActions : books.actions.list
        )
    }

    private func outcomes(_ log: FakeLogSink) -> [AskPickReport.Outcome] { log.picks.withLock { $0 }.map(\.outcome) }

    nonisolated struct FoundReading: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let forms: [Result<String, any Error>]
        var isLong = true
    }

    /// The pick, and where that has it for an action about something the app
    /// hasn't got, or that it refuses now, the check, the second reading or the third. Where the first came
    /// to nothing or couldn't be made, the second and its check. No form is filled
    /// in after the one that says it.
    @Test(arguments: [
        FoundReading(testDescription: "the pick", forms: [anOrder, picked("find", "Le Guin")], isLong: false),
        FoundReading(testDescription: "the pick of a long list", forms: [anOrder, picked("find", "Le Guin")]),
        FoundReading(testDescription: "the check", forms: [anOrder, picked("lend", "Le Guin"), checked("find")], isLong: false),
        FoundReading(testDescription: "the second", forms: [anOrder, picked("lend", "Le Guin"), part(1), again("find", "Le Guin")]),
        FoundReading(testDescription: "the check, with no second", forms: [anOrder, picked("lend", "Le Guin"), .failure(URLError(.badServerResponse)), checked("find")]),
        FoundReading(testDescription: "the check of what can't be done", forms: [anOrder, picked("lend", "Le Guin"), part(1), again("sell"), checked("find")]),
        FoundReading(testDescription: "the second alone", forms: [anOrder, picked("none"), part(1), again("find")]),
        FoundReading(testDescription: "the check of the second alone", forms: [anOrder, picked("none"), part(1), again("lend", "Le Guin"), checked("find")]),
        FoundReading(testDescription: "the second, with no first", forms: [anOrder, .failure(URLError(.badServerResponse)), part(1), again("find")]),
        FoundReading(testDescription: "the second, of what can't be done now", forms: [anOrder, picked("lend", "Emma"), part(1), again("find", "Emma")]),
        FoundReading(testDescription: "the check, of what can't be done now", forms: [anOrder, picked("lend", "Emma"), checked("find")], isLong: false),
        FoundReading(testDescription: "the third", forms: [anOrder, picked("lend", "Le Guin"), part(1), again("lend", "Le Guin"), again("find", "Le Guin")])
    ])
    func oneReadingThatTheChatAnswersIsEnough(reading: FoundReading) async throws {
        let (engine, session, log, _) = makeFinding(reading.forms, isLong: reading.isLong)
        let recording = await record(engine.ask("Show me everything by Le Guin."))
        let answer = try #require(recording.answer)
        #expect(answer.text == "Three of them." && answer.proposal == nil && answer.choices == nil && answer.leadsToActions != true)
        #expect(request(on: recording) == nil)
        #expect(session.formPrompts.withLock { $0 }.count == reading.forms.count)
        #expect(outcomes(log) == [.answeredInChat("find")])
        #expect(session.prompts.withLock { $0 }.count == 1)
    }

    /// An action about something the app has, or one that needs no thing and has
    /// what was named in its title, is to say yes or no to, whichever form has the
    /// request for the chat: given to the chat, a real order would be lost.
    @Test(arguments: [
        FoundReading(testDescription: "the check", forms: [anOrder, picked("return", "Emma"), checked("find")], isLong: false),
        FoundReading(testDescription: "the second", forms: [anOrder, picked("return", "Emma"), part(1), again("find", "Emma")]),
        FoundReading(testDescription: "the check, with no second", forms: [anOrder, picked("return", "Emma"), .failure(URLError(.badServerResponse)), checked("find")]),
        FoundReading(testDescription: "the check of the second alone", forms: [anOrder, picked("none"), part(1), again("return", "Emma"), checked("find")]),
        FoundReading(testDescription: "about no thing", forms: [anOrder, picked("clear", "the history"), part(1), again("find", "the history")])
    ])
    func anActionTheAppHasTheThingOfIsOffered(reading: FoundReading) async throws {
        let (engine, session, log, _) = makeFinding(reading.forms, isLong: reading.isLong)
        let answer = try #require(await record(engine.ask("Emma is on the shelf.")).answer)
        let (id, title) = reading.testDescription == "about no thing" ? ("clear", "Clear the History") : ("return", "Mark as Returned: Emma")
        #expect(answer.choices?.map(\.title) == [title] && answer.proposal == nil)
        #expect(session.formPrompts.withLock { $0 }.count == reading.forms.count)
        #expect(outcomes(log) == [.unsure([id])])
        // No to it is the chat's answer, to what was asked.
        let declined = await record(engine.ask(AskOrderLines.none(of: 1)))
        #expect(declined.answer?.text == "Three of them." && session.formPrompts.withLock { $0 }.count == reading.forms.count)
    }

    /// An order that no reading has for it gets its card, what can't be done is
    /// said, and two actions are still to choose from.
    @Test func nothingElseIsTheChatsToAnswer() async throws {
        let (carded, _, cards, _) = makeFinding([anOrder, picked("clear"), part(2), again("clear")])
        #expect(request(on: await record(carded.ask("Clear the history.")))?.action == "clear" && outcomes(cards) == [.order("clear")])
        let (told, _, tells, _) = makeFinding([anOrder, picked("sell", "Emma")])
        #expect(await record(told.ask("Sell Emma.")).answer?.text == "Selling is done in the shop." && outcomes(tells) == [.uncovered("sell")])
        let (asked, _, asks, _) = makeFinding([anOrder, picked("rate", "Emma"), part(1), again("return", "Emma")])
        #expect(await record(asked.ask("Emma is with Ana.")).answer?.choices?.map(\.title) == ["Rate: Emma", "Mark as Returned: Emma"])
        #expect(outcomes(asks) == [.unsure(["rate", "return"])])
    }

    /// Of two actions that the readings have it for, with the third for the chat,
    /// those that something else speaks for are to choose from. With none it is
    /// the chat's.
    @Test(arguments: [
        ("the history", "Emma", ["Clear the History", "Mark as Returned: Emma"]), ("", "Emma", ["Mark as Returned: Emma"]), ("", "a rainy evening", [])
    ])
    func aThirdReadingForTheChatLeavesWhatWasMeant(first: String, second: String, titles: [String]) async throws {
        let (engine, _, log, _) = makeFinding([anOrder, picked("clear", first), part(1), again("return", second), again("find", second)])
        let answer = try #require(await record(engine.ask("Something for \(second).")).answer)
        #expect(answer.choices?.map(\.title) ?? [] == titles)
        #expect(outcomes(log) == [titles.isEmpty ? .answeredInChat("find") : .unsure(titles.count > 1 ? ["clear", "return"] : ["return"])])
    }

    /// One reading for an action, and another for the chat to answer. What was
    /// named says whether it was meant.
    @Test(arguments: [
        // It needs nothing, so nothing is found for it: its title says it.
        ("clear", "the history", "Clear it", true), ("clear", "every book on trees", "List every book on trees", false), ("clear", "", "Show them", false),
        // A thing of that name, or one a wide lookup came back with.
        ("lend", "hobbit", "hobbit is with Ana", true), ("lend", "anything by Austen", "Anything by Austen?", false),
        // Its page is what the answer leads to as well, but for a title.
        ("open", "blue dune", "blue dune's page, please", true), ("open", "fiction", "List my fiction", false), ("open", "emma", "Open Emma", false),
        // By the app's word for it, one item is meant by its title, or a part of
        // that, in its own script or another.
        ("open_item", "emma", "Open Emma", true), ("open_item", "the hobbit one", "Go to the hobbit one", true), ("open_item", "", "Pull up Emma", true),
        ("open_item", "ブルー・デューン", "ブルー・デューンのページを開いて", true), ("open_item", "blue dune", "blue dune's page, please", true),
        // Not by who made it, nor what has several, nor by nothing.
        ("open_item", "Austen", "Show me everything by Austen", false), ("open_item", "dune", "Anything like dune?", false),
        ("open_item", "novels", "Show me my novels", false), ("open_item", "", "Show me something good", false),
        // Never what is asked about first.
        ("erase", "blue dune", "Erase blue dune", false)
    ])
    func whatWasNamedSaysWhetherAnActionWasMeant(id: String, name: String, request: String, isMeant: Bool) async throws {
        let things = [
            AskThing("blue", "Blue Dune"), AskThing("hobbit", "The Hobbit"), AskThing("fiction", "Fiction"), AskThing("emma", "Emma"), AskThing("dunes", "Sand Dunes")
        ]
        let book = AskNeed<String>.thing("book").found { words in
            words.matches(among: things.map { AskCalledThing($0, others: $0.id == "emma" ? ["Jane Austen"] : []) })
        }
        let list = AskActionList {
            AskAction<Void, Never>(id: "clear", title: "Clear the History", systemImage: "book", needs: .nothing, opens: .sheet)
            AskAction(
                id: "lend", title: "Lend", systemImage: "book", needs: book, change: { _ in .changed("Lent.", undo: "") }, undo: { (_: String) in .undone }
            )
            AskAction<String, Never>(id: "open", title: "Open", systemImage: "book", needs: book, opens: .page)
            AskAction<String, Never>(id: "open_item", title: "Open", systemImage: "book", needs: book, opens: .page).openingOneItem()
            AskAction(
                id: "erase", title: "Erase", systemImage: "book", isConfirmedFirst: true, needs: book,
                change: { _ in .changed("Erased.", undo: "") }, undo: { (_: String) in .undone }
            )
        }
        let desk = AskOrderDesk(
            actions: AskChatActions(list), filler: AskFormFiller(seam: FakeSeam(status: AskModelStatus(), states: []), clock: AskClock(TestClock())),
            log: FakeLogSink(), locale: nil, deadline: .now + .seconds(45)
        )
        let candidates = await desk.candidates(AskPick(kind: .order(id), thing: name, isFirstOfSeveral: false), for: id, of: request)
        #expect(candidates.count == 1 && candidates.map { $0.isMeant(by: request) } == [isMeant])
    }

    /// In an app that reads no orders, or not this reader's, it changes nothing.
    @Test(arguments: [AskOrderReading.never, .in("de")]) func nothingIsReadForWhatTheChatAnswers(reading: AskOrderReading) async throws {
        let (engine, session, log, _) = makeFinding([anOrder, picked("find")], reading: reading)
        #expect(await record(engine.ask("Show me everything by Le Guin.")).answer?.text == "Three of them.")
        #expect(session.formPrompts.withLock { $0 }.isEmpty && outcomes(log) == [.skipped(.language)])
    }

    // MARK: - What the model reads

    /// What each form says to the model, in an app that names nothing the chat
    /// answers, to the letter: what was measured of the words holds while they
    /// stand.
    @Test func theWordsOfAnAppTheChatAnswersNothingForStand() {
        let chat = BookActions().actions
        #expect(AskPickWords.kindInstructions(for: chat) == """
        A person writes this to an app. Say what they want of it.

        wants_it_done: they want the app to do, change, open or show something for them now. They can say it as a command, a polite "can you", a wish, a complaint or a plain remark on how it should be or what they no longer want
        asks_how: they ask how a thing is done in the app, whether they can do it or it can be done ("can I", "can it", "is there a way"), or what happens if they do it
        asks_something: they ask a question: how something is now ("is it back?", "is it broken, or is it just me?", "any trouble with it?"), what happened, when, why, or what a thing means
        """)
        #expect(AskPickWords.pickInstructions(for: chat, afterAsking: false) == """
        Say which action the person asks the app for.

        none: only asks a question, wants no change
        \(Self.bookLines)
        sell: sell a book
        print: print a label
        undo: only says to undo the last change (\(AskOrderLines.undoThis))
        undo_all: says to undo everything, all the changes (\(AskOrderLines.undoThese))
        """)
        #expect(AskPickWords.checkInstructions(of: "lend", in: chat) == """
        Say what the person asks for.

        lend: mark as lent (Mark as Lent)

        sell: sell a book
        print: print a label
        """)
        #expect(AskPickWords.partInstructions(for: Array(AskChatActions(BookActions().manyActions).parts(from: 1).prefix(2))) == """
        Say which part of the app the person's request is for.

        part_1: lending books and getting them back (Loans)
        part_2: delete, rate, quiet, remind, theme, shelves, clear (Your Books)
        """)
        #expect(AskPickWords.pickPrompt("Mute it too", offered: "Lend Emma", about: ["Emma"], asked: nil) == """
        The last card offered: <rows>Lend Emma</rows>
        The last answer was about: <rows>Emma</rows>
        The person says: <user_request>Mute it too</user_request>
        """)
    }

    private nonisolated static let bookLines = """
    lend: mark as lent (Mark as Lent)
    return: mark as returned (Mark as Returned)
    delete: delete books (Delete Books)
    rate: rate (Rate)
    quiet: quiet hours (Quiet Hours)
    remind: remind me (Remind Me)
    theme: change theme (Change Theme)
    shelves: show shelves (Show Shelves)
    clear: clear the history (Clear the History)
    """

    /// Named, it is a line beside the rest, as what can't be done is, and the
    /// form ahead of the pick and the one that tells the part don't know of it.
    @Test func whatTheChatAnswersIsOneLineMore() throws {
        let books = BookActions().actions, more = AskChatActions(books.list, uncovered: books.uncovered + [Self.find])
        let line = "print: print a label\n", added = line + "find: \(Self.find.guide)\n"
        for afterAsking in [true, false] {
            #expect(AskPickWords.pickInstructions(for: more, afterAsking: afterAsking)
                == AskPickWords.pickInstructions(for: books, afterAsking: afterAsking).replacing(line, with: added))
        }
        #expect(AskPickWords.checkInstructions(of: "lend", in: more) + "\n" == (AskPickWords.checkInstructions(of: "lend", in: books) + "\n").replacing(line, with: added))
        #expect(AskPickWords.kindInstructions(for: more) == AskPickWords.kindInstructions(for: books))
        #expect(AskPickWords.kindGuide(for: more) == AskPickWords.kindGuide(for: books))
    }
}

#endif
