#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskActions
import AskCore
import Evaluations
import Foundation
import FoundationModels
import Synchronization
import TabularData
import Testing

@testable import AskEvaluations

/// One sample put through the real engine, with the model's side scripted.
@Suite(.timeLimit(.minutes(1))) struct AskEvaluationTests {
    private static let count = AskSample("How many books do I own?", expecting: AskExpectation(says: [["4", "four"]]))

    // MARK: - The record

    /// Everything a turn did is in its record: what was asked and answered,
    /// each tool call with what it was passed and what it returned, and what
    /// the model was sent, word for word.
    @Test func aRecordHoldsEverythingTheTurnDid() async throws {
        let sample = AskSample("Lend 1984 to Sam.", expecting: AskExpectation(card: "perform"))
        let scripted = try await Scripted([sample]) { _ in
            ScriptedReply(
                calls: [("search_books", #"{"query": "1984"}"#), ("lend_book", #"{"title": "1984", "to": "Sam"}"#)],
                answer: "Never read: the card is the answer."
            )
        }
        let record = try await scripted.record(of: sample)
        let turn = try #require(record.turns.first)
        #expect(record.evaluation == "Shelf" && record.label == "test" && record.sample.id == sample.id)
        #expect(turn.question == "Lend 1984 to Sam.")
        #expect(turn.outcome == .modelAnswered && turn.error == nil)
        #expect(turn.tier == .onDevice)
        #expect(turn.text.isEmpty && turn.kind == nil && turn.followUps.isEmpty)
        #expect(turn.tiles == ["1984"] && turn.rowsRead == ["1984"])
        #expect(turn.grounding == .toolCall)
        #expect(turn.payload == #"{"found":1}"#)
        #expect(turn.card == .init(
            name: "perform", title: "Lend 1984", detail: "To Sam", actionLabel: "Lend", payload: #"{"title":"1984","to":"Sam"}"#
        ))
        #expect(turn.toolCalls.map(\.name) == ["search_books", "lend_book"])
        #expect(turn.toolCalls.first == .init(name: "search_books", arguments: #"{"query": "1984"}"#, output: "1984"))
        #expect(turn.seconds > 0 && turn.secondsToFirstWord == nil)

        let generation = try #require(turn.generations.first)
        let request = try #require(scripted.seam.requests.first)
        #expect(turn.generations.count == 1 && scripted.seam.requests.count == 1)
        #expect(generation.purpose == .answer && generation.tier == .onDevice)
        #expect(generation.instructions == request.instructions && generation.instructions.contains("Answer about the books."))
        #expect(generation.prompt == request.prompt && generation.prompt.contains("Lend 1984 to Sam."))
        #expect(generation.tools == ["search_books", "lend_book"])
        #expect(turn.isRight)
    }

    /// The app names its cards and writes their payloads.
    @Test func theAppNamesItsCards() async throws {
        let sample = AskSample("Lend 1984 to Sam.", expecting: AskExpectation(card: "loan"))
        var scripted = try await Scripted([sample]) { _ in
            ScriptedReply(calls: [("lend_book", #"{"title": "1984", "to": "Sam"}"#)], answer: "Confirm it.")
        }
        scripted.evaluation.cardName = { $0.payload(as: LendBook.self) == nil ? "other" : "loan" }
        scripted.evaluation.cardPayload = { $0.payload(as: LendBook.self).map { "\($0.title) → \($0.to)" } ?? "" }
        let turn = try #require(try await scripted.record(of: sample).turns.first)
        #expect(turn.card?.name == "loan" && turn.card?.payload == "1984 → Sam")
        #expect(turn.isRight)
    }

    // MARK: - An order

    nonisolated private static let lending = AskChatActions(AskActionList {
        AskAction(
            id: "lend", title: "Lend", systemImage: "book",
            needs: .all(
                .thing("book").found { words in words.matches(among: Book.shelf.map { AskThing($0.id, $0.title) }) },
                .text("to").asking("To whom?")
            ),
            change: { (book: String, _: String) in .changed("Lent.", undo: book) },
            undo: { (_: String) in .undone }
        )
    })
    /// What kind of request it is, which comes first, and then which order.
    nonisolated private static let anOrder = #"{"kind": "wants_it_done"}"#, aQuestion = #"{"kind": "asks_something"}"#
    nonisolated private static let picked = #"{"action": "lend", "thing": "1984", "second": "none"}"#

    /// An order's record says what it was taken for and how long that took,
    /// and its card what it would do, each held to what was expected. The
    /// forms are generations of their own, before any of the session's.
    @Test func anOrdersRecordHasThePickAndTheActionsValues() async throws {
        let expected = AskExpectation(card: "lend", values: ["book": .text("b4"), "to": .text("Sam")])
        let sample = AskSample("Lend 1984 to Sam.", expecting: expected)
        var scripted = try await Scripted([sample], domain: ShelfDomain(chatActions: Self.lending)) { request in
            ScriptedReply(answer: [Self.anOrder, Self.picked, #"{"to": "Sam"}"#][request.number])
        }
        scripted.evaluation.clock = AskClock(StillClock())
        let turn = try #require(try await scripted.record(of: sample).turns.first)
        #expect(turn.pick?.isOrder == true && turn.pick?.action == "lend" && turn.pick?.unread == nil)
        #expect(turn.generations.map(\.purpose) == [.form, .form, .form])
        #expect(turn.card?.name == "lend")
        #expect(turn.card?.request == AskActionRequest(action: "lend", values: ["book": .text("b4"), "to": .text("Sam")]))
        #expect(turn.isRight, "\(turn.checks)")
    }

    /// A question says so, one on how to do something like any other, and what
    /// couldn't be read says why and is the session's, as it would be without
    /// actions.
    @Test(arguments: [
        (aQuestion, nil), (#"{"kind": "asks_how"}"#, nil),
        (nil, "failed, ScriptError")
    ] as [(String?, String?)])
    func whatIsntAnOrderIsTheSessions(_ form: String?, _ unread: String?) async throws {
        var scripted = try await Scripted([Self.count], domain: ShelfDomain(chatActions: Self.lending)) { request in
            guard request.number == 0 else { return .reading("You own four books.") }
            return form.map { ScriptedReply(answer: $0) } ?? ScriptedReply(error: ScriptError(what: "a form"))
        }
        scripted.evaluation.clock = AskClock(StillClock())
        let turn = try #require(try await scripted.record(of: Self.count).turns.first)
        #expect(turn.pick?.isOrder == false && turn.pick?.action == nil)
        #expect(turn.pick?.unread?.hasPrefix(unread ?? "") == (unread == nil ? nil : true), "\(turn.pick?.unread ?? "read")")
        #expect(turn.generations.map(\.purpose) == [.form, .answer])
        #expect(turn.isRight)
    }

    /// What a request was read as is held to what it is, card or none: an order
    /// that only asked back shows no card, and one that wasn't read at all is
    /// wrong whatever was expected.
    @Test(arguments: [
        ([aQuestion], AskExpectation.Reading.question, "a question"), ([#"{"kind": "asks_how"}"#], .question, "a question"),
        ([anOrder, #"{"action": "lend", "thing": "", "second": "none"}"#, #"{"action": "lend"}"#], .order, "an order, lend"),
        ([anOrder, picked, #"{"action": "sell"}"#], .uncovered, "an order for what it can't do, sell"),
        ([anOrder, #"{"action": "find", "thing": "", "second": "none"}"#], .question, "what the chat answers itself, find"),
        ([anOrder, #"{"action": "none", "thing": "", "second": "none"}"#], .uncovered, "an order for what it can't do"),
        ([], nil, "failed, ScriptError")
    ] as [([String], AskExpectation.Reading?, String)])
    func aRequestIsHeldToWhatItWasReadAs(_ forms: [String], _ reading: AskExpectation.Reading?, _ what: String) async throws {
        let actions = AskChatActions(
            Self.lending.list, uncovered: [AskUncoveredAction("sell", guide: "sell a book"), .answeredInChat("find", guide: "show some of their books in the chat")]
        )
        for expected in [AskExpectation.Reading.question, .order, .uncovered] {
            let sample = AskSample("Can I lend it?", expecting: AskExpectation(reading: expected))
            var scripted = try await Scripted([sample], domain: ShelfDomain(chatActions: actions)) { request in
                if request.number < forms.count { return ScriptedReply(answer: forms[request.number]) }
                return forms.isEmpty && request.number == 0 ? ScriptedReply(error: ScriptError(what: "a form")) : .reading("You can.")
            }
            scripted.evaluation.clock = AskClock(StillClock())
            let turn = try #require(try await scripted.record(of: sample).turns.first)
            let check = try #require(turn.checks.first { $0.name == AskMetric.reading.name })
            #expect(check.passed == (expected == reading) && turn.card == nil)
            #expect(turn.pick?.isUncovered == (reading == .uncovered))
            if expected != reading { #expect(check.reason == "read as \(what), \(expected.rawValue) expected") }
        }
    }

    /// An order two readings don't agree on has the reader choose, and its
    /// record says from what.
    @Test func anOrderThatIsntClearIsRecordedWithItsChoices() async throws {
        let list = AskActionList {
            AskActionSection("Loans") { Self.lending.list.actions }
            AskActionSection("Others") {
                for number in 1...30 { AskAction(id: "more_\(number)", title: "More \(number)", systemImage: "book", needs: .nothing, opens: .page) }
            }
        }
        let forms = [
            Self.anOrder, Self.picked, #"{"part": "part_2"}"#, #"{"action": "more_2", "thing": ""}"#, #"{"action": "more_1", "thing": ""}"#
        ]
        let sample = AskSample("Do something with 1984.", expecting: AskExpectation(card: .offeredOrAmongChoices("more_2"), reading: .order))
        var scripted = try await Scripted([sample], domain: ShelfDomain(chatActions: AskChatActions(list))) { request in
            ScriptedReply(answer: forms[request.number])
        }
        scripted.evaluation.clock = AskClock(StillClock())
        let record = try await scripted.record(of: sample), turn = try #require(record.turns.first)
        #expect(turn.choices?.map(\.title) == ["Lend: 1984", "More 2", "More 1"] && turn.choices?.map(\.action) == ["lend", "more_2", "more_1"])
        #expect(turn.pick?.among == ["lend", "more_2", "more_1"] && turn.pick?.isOrder == true && turn.pick?.action == nil)
        #expect(turn.isRight && turn.checks.contains { $0.name == AskMetric.choice.name }, "\(turn.checks)")
        #expect(record.lines.contains { $0.contains("a choice of lend, more_2, more_1") } && record.lines.contains { $0.contains("an order for one of lend, more_2, more_1") })
    }

    /// A record kept before one said whether an order was for something the
    /// chat can't do is still read.
    @Test func aPickKeptWithoutItIsRead() throws {
        let kept = try JSONDecoder().decode(AskTurnRecord.Pick.self, from: Data(#"{"isOrder":true,"action":"lend","seconds":1.5}"#.utf8))
        #expect(kept.isOrder && kept.action == "lend" && !kept.isUncovered)
    }

    /// Whose Mac a sample is asked on decides whether its request is read.
    @Test(arguments: [("de_DE", nil), ("fr_FR", "skipped, language")] as [(String, String?)])
    func aSamplesLocaleSaysWhetherItIsRead(_ locale: String, _ unread: String?) async throws {
        let sample = AskSample("Lend 1984 to Sam.", locale: Locale(identifier: locale), expecting: AskExpectation())
        let actions = AskChatActions(Self.lending.list, readsOrders: .in("de"))
        var scripted = try await Scripted([sample], domain: ShelfDomain(chatActions: actions)) { request in
            guard unread == nil else { return .reading("You own four books.") }
            return ScriptedReply(answer: [Self.anOrder, Self.picked, #"{"to": "Sam"}"#][request.number])
        }
        scripted.evaluation.clock = AskClock(StillClock())
        let turn = try #require(try await scripted.record(of: sample).turns.first)
        #expect(turn.pick?.unread == unread && turn.pick?.isOrder == (unread == nil))
        #expect(turn.generations.map(\.purpose) == (unread == nil ? [.form, .form, .form] : [.answer]))
    }

    // MARK: - A question the app asks too

    /// A question of the app's own (`AskScenario`), what the model replies to
    /// it, and whether that reply is right.
    nonisolated struct InBoth: Sendable, CustomTestStringConvertible {
        let scenario: AskScenario
        let reply: @Sendable () -> ScriptedReply
        let isRight: Bool

        var testDescription: String { scenario.id }

        init(_ scenario: AskScenario, isRight: Bool, _ reply: @escaping @Sendable () -> ScriptedReply) {
            self.scenario = scenario
            self.reply = reply
            self.isRight = isRight
        }
    }

    nonisolated private static let loan = (tool: "lend_book", arguments: #"{"title": "1984", "to": "Sam"}"#)

    /// One question, written once: `AskEval` in the app and `AskEvaluation` in
    /// a test find the same answer right, and the same one wrong.
    @Test(arguments: [
        InBoth(.init(id: "nothing asked", question: "Which books do I own?"), isRight: true) {
            .reading("You own 1984 and Housekeeping.", tiles: ["1984"])
        },
        InBoth(.init(id: "right kind", question: "How many books do I own?", expectedKinds: [.count]), isRight: true) {
            var reply = ScriptedReply.reading("You own four books.")
            reply.kind = "count"
            return reply
        },
        InBoth(.init(id: "wrong kind", question: "How many books do I own?", expectedKinds: [.count]), isRight: false) {
            var reply = ScriptedReply.reading("You own four books.")
            reply.kind = "lookup"
            return reply
        },
        InBoth(.init(id: "no tiles", question: "Which books do I own?", expectsNoTiles: true), isRight: true) {
            .reading("You own four books.")
        },
        InBoth(.init(id: "a tile too many", question: "Which books do I own?", expectsNoTiles: true), isRight: false) {
            .reading("You own Housekeeping.", tiles: ["Housekeeping"])
        },
        InBoth(.init(id: "a card", question: "Lend 1984 to Sam.", expectsProposal: true), isRight: true) {
            ScriptedReply(calls: [loan], answer: "Confirm it.")
        },
        InBoth(.init(id: "no card", question: "Lend 1984 to Sam.", expectsProposal: true), isRight: false) {
            .reading("You own 1984.")
        },
        InBoth(.init(id: "a card nobody asked for", question: "Do I own 1984?", expectsProposal: false), isRight: false) {
            ScriptedReply(calls: [loan], answer: "Confirm it.")
        },
        InBoth(.init(id: "either will do", question: "Lend 1984 to Sam."), isRight: true) {
            ScriptedReply(calls: [loan], answer: "Confirm it.")
        },
        InBoth(.init(id: "grounded", question: "Do I own 1984?", expectsGrounding: true), isRight: true) {
            .reading("You own 1984.")
        },
        InBoth(.init(id: "grounded for nothing", question: "Do I own 1984?", expectsGrounding: false), isRight: false) {
            .reading("You own 1984.")
        },
        InBoth(.init(id: "read", question: "Do I own 1984?", expectedTitles: ["1984", "Persuasion"]), isRight: true) {
            .reading("You own 1984.")
        },
        InBoth(.init(id: "invented", question: "Do I own 1984?", expectedTitles: ["1984", "Persuasion"]), isRight: false) {
            .reading("You own 1984 and Persuasion.")
        }
    ])
    func theAppAndTheTestAgree(_ both: InBoth) async throws {
        let sample = AskSample(both.scenario)
        let scripted = try await Scripted([sample]) { _ in both.reply() }
        let turn = try #require(try await scripted.record(of: sample).turns.first)
        #expect(turn.isRight == both.isRight, "\(turn.checks)")

        let outcome = await AskEval(domain: ShelfDomain(), seam: scripted.seam).run(both.scenario)
        #expect(outcome.isGood == both.isRight, "\(outcome.misses) \(outcome.invented)")
        // The same question in the same words, from the same place.
        #expect(outcome.failure == nil && outcome.rowsRead == turn.rowsRead.count)
    }

    /// The scenario's question, id and scope go with it, and the test adds
    /// what it alone knows.
    @Test func aScenarioIsASampleOfTheSameQuestion() throws {
        let scenario = AskScenario(
            id: "orwell", question: "What is there by Orwell?", scope: "books", expectedKinds: [.lookup],
            expectedTitles: ["1984"], expectsNoTiles: true, expectsProposal: false, expectsGrounding: true
        )
        let sample = AskSample(scenario, group: "facts", locale: Locale(identifier: "en_GB"), isHeldOut: true) { $0.names = ["1984"] }
        #expect(sample.id == "orwell" && sample.group == "facts" && sample.isHeldOut && sample.locale?.identifier == "en_GB")
        let turn = try #require(sample.turns.first)
        #expect(sample.turns.count == 1 && turn.question == scenario.question && turn.scope == "books" && turn.mode == .conversation)
        let expected = try #require(turn.expectation)
        #expect(expected.names == ["1984"] && expected.onlyIfRead == ["1984"] && expected.says.isEmpty && expected.never.isEmpty)
        #expect(expected.tiles == .noTiles && expected.card == .notOffered && expected.kinds == [.lookup] && expected.grounding == true)
        #expect(expected.tools.isEmpty && expected.language == nil)
    }

    // MARK: - The ways to ask

    /// The same words asked another way are another question, and are called
    /// so.
    @Test func aQuestionIsNamedForHowItIsAsked() {
        let plain = AskExpectation()
        #expect(AskSample("Any jazz?", expecting: plain).id == "Any jazz?")
        #expect(AskSample("Any jazz?", mode: .standalone, expecting: plain).id == "Any jazz? (on its own)")
        #expect(AskSample("Any jazz?", scope: "records", photos: [.init(label: "a sleeve")], expecting: plain).id
            == "Any jazz? (from records, with a sleeve)")
        #expect(AskSample("Any jazz?", after: ["Any rock?"], locale: Locale(identifier: "en_GB"), expecting: plain).id
            == "Any rock? → Any jazz? (en_GB)")
        #expect(AskSample("Any jazz?", id: "jazz", mode: .reroll, expecting: plain).id == "jazz")
    }

    /// A chat's first question has every tool. One asked on its own has those
    /// a one-shot turn is given.
    @Test func aQuestionIsAskedOnItsOwnOrInAChat() async throws {
        let alone = AskSample("How many books?", mode: .standalone, expecting: AskExpectation())
        let first = AskSample("How many books?", expecting: AskExpectation())
        let scripted = try await Scripted([alone, first]) { _ in .reading("You own 4.") }
        #expect(try await scripted.record(of: alone).turns.first?.generations.first?.tools == ["search_books"])
        #expect(try await scripted.record(of: first).turns.first?.generations.first?.tools == ["search_books", "lend_book"])
    }

    /// A follow-up is asked in the chat of the questions before it, and only
    /// what it did itself is in its record.
    @Test func aFollowUpIsAskedInItsChat() async throws {
        let sample = AskSample(
            "Who wrote it?", after: ["Do I own 1984?"],
            expecting: AskExpectation(says: ["Orwell"], tools: [TrajectoryExpectation(expected: "search_books")])
        )
        #expect(sample.id == "Do I own 1984? → Who wrote it?")
        let scripted = try await Scripted([sample]) { request in
            request.number == 0 ? .reading("Yes, 1984.", searching: "1984", tiles: ["1984"]) : ScriptedReply(answer: "George Orwell wrote 1984.")
        }
        let record = try await scripted.record(of: sample)
        #expect(record.turns.map(\.question) == ["Do I own 1984?", "Who wrote it?"])
        #expect(record.turns.map { $0.toolCalls.count } == [1, 0])
        // The first turn says nothing of what it expects, so it isn't scored.
        #expect(record.turns[0].checks.isEmpty && record.scored.count == 1)
        // The search the first question made doesn't count for the second.
        #expect(record.turns[1].checks.first { $0.name == "Tools" }?.passed == false)
        #expect(record.turns[1].checks.first { $0.name == "Says" }?.passed == true)
        #expect(record.turns[1].grounding == .followUp)
    }

    /// The scope and the photos go with the question they were given to.
    @Test func aScopeAndPhotosGoWithTheQuestion() async throws {
        let sample = AskSample(
            "Do I own this one?", scope: "novels", photos: [AskQuestionPhoto(label: "A blue cover", reference: "cover")],
            expecting: AskExpectation()
        )
        var scripted = try await Scripted([sample]) { _ in .reading("No.") }
        let pixel = try onePixel()
        scripted.evaluation.photo = { photo in
            #expect(photo.reference == "cover")
            return pixel
        }
        let turn = try #require(try await scripted.record(of: sample).turns.first)
        #expect(scripted.seam.requests.first?.photos == ["A blue cover"])
        #expect(turn.generations.first?.photos == ["A blue cover"])
        #expect(turn.generations.first?.prompt.contains("Asked from the shelf novels.") == true)
    }

    /// Without the app's own way to find a photo, its reference is a file.
    @Test func aPhotosReferenceIsAFile() async throws {
        let folder = TestFolder()
        try folder.make()
        let file = folder.url.appending(path: "cover.png")
        try png(onePixel()).write(to: file)
        let there = AskSample(
            "This one?", id: "there", photos: [AskQuestionPhoto(label: "cover", reference: file.path(percentEncoded: false))],
            expecting: AskExpectation()
        )
        let scripted = try await Scripted([there]) { _ in .reading("No.") }
        #expect(try await scripted.record(of: there).turns.first?.generations.first?.photos == ["cover"])

        let missing = AskSample(
            "This one?", id: "missing", photos: [AskQuestionPhoto(label: "cover", reference: "/nowhere.png")], expecting: AskExpectation()
        )
        try await withKnownIssue {
            _ = try await scripted.record(of: missing)
        } matching: { $0.comments.contains { $0.rawValue.contains("couldn't be asked") } || $0.error is CocoaError }
    }

    /// The reader's locale reaches what the model is told, in the words the
    /// app itself would use for a reader whose app runs in that language.
    @Test func aReadersLocaleReachesTheModel() async throws {
        let german = AskSample("Wie viele Bücher habe ich?", locale: Locale(identifier: "de_DE"), expecting: AskExpectation())
        let british = AskSample("How many books do I have?", locale: Locale(identifier: "en_GB"), expecting: AskExpectation())
        let plain = AskSample("How many books have I got?", expecting: AskExpectation())
        let scripted = try await Scripted([german, british, plain]) { request in
            .reading(request.number == 0 ? "Du hast vier Bücher in deinem Regal." : "You have four books on your shelf.")
        }
        let record = try await scripted.record(of: german)
        let instructions = try #require(record.turns.first?.generations.first?.instructions)
        #expect(instructions.hasPrefix("The person's locale is de_DE.\nYou MUST respond in German.\n\nAnswer about the books."))
        #expect(scripted.seam.requests.first?.instructions == instructions)
        #expect(record.turns.first?.checks == [.init(name: "Language", passed: true)])

        _ = try await scripted.record(of: british)
        #expect(scripted.seam.requests[1].instructions.hasPrefix("The person's locale is en_GB.\n\nAnswer about"))
        _ = try await scripted.record(of: plain)
        #expect(scripted.seam.requests[2].instructions.contains("Answer about the books."))
        #expect(!scripted.seam.requests[2].instructions.contains("German"))
    }

    /// The follow-ups the engine asks for on their own, after an answer that
    /// lost its place in the reply, are asked for in the reader's locale too.
    @Test func aReadersLocaleReachesTheFollowUpsRequest() async throws {
        let british = AskSample("How many books do I have?", locale: Locale(identifier: "en_GB"), expecting: AskExpectation())
        let scripted = try await Scripted([british]) { request in
            guard !request.tools.isEmpty else {
                return ScriptedReply(answer: #"{"followUps": ["Which is oldest?", "Which is newest?"]}"#)
            }
            var reply = ScriptedReply.reading("You have four books.")
            reply.losesItsPlace = true
            return reply
        }
        let turn = try #require(try await scripted.record(of: british).turns.first)
        #expect(turn.text == "You have four books." && turn.followUps == ["Which is oldest?", "Which is newest?"])
        let plan = try #require(turn.generations.first { $0.purpose == .plan }, "the follow-ups weren't asked for")
        #expect(plan.instructions.hasPrefix("The person's locale is en_GB."), "\(plan.instructions)")
    }

    /// The screen reads the overview before a reader can ask anything, so it
    /// is read before the first session is made.
    @Test func theOverviewIsReadFirst() async throws {
        let order = Mutex<[String]>([])
        var domain = ShelfDomain()
        domain.onOverview = { order.withLock { $0.append("overview") } }
        let scripted = try await Scripted([Self.count], domain: domain) { _ in
            order.withLock { $0.append("asked") }
            return .reading("You own 4.")
        }
        _ = try await scripted.record(of: Self.count)
        #expect(order.withLock(\.self).first == "overview")
        #expect(order.withLock(\.self).contains("asked"))
    }

    private nonisolated enum Reader { @TaskLocal static var name = "nobody" }

    /// `around` holds the domain being made and every turn.
    @Test func whatTheAppPutsAroundASampleHoldsAllOfIt() async throws {
        let heard = Mutex<[String]>([])
        let folder = TestFolder()
        let sample = AskSample("How many books?", after: ["Any books?"], expecting: AskExpectation())
        let seam = ScriptedSeam(status: AskModelStatus()) { _ in
            heard.withLock { $0.append("asked of \(Reader.name)") }
            return .reading("You own 4.")
        }
        var evaluation = AskEvaluation("Shelf", samples: [sample], run: AskEvaluationRun(label: "test", folder: folder.url)) { _ in
            heard.withLock { $0.append("made for \(Reader.name)") }
            return ShelfDomain()
        }
        evaluation.seam = { seam }
        evaluation.lock = nil
        evaluation.output = { _ in }
        evaluation.around = { _, ask in try await Reader.$name.withValue("Ada", operation: ask) }
        _ = try await evaluation.subject(from: sample)
        #expect(heard.withLock(\.self) == ["made for Ada", "asked of Ada", "asked of Ada"])
    }

    // MARK: - What isn't a wrong answer

    /// A turn that threw is named as one, with its seconds and what it read,
    /// and the chat ends there.
    @Test func aThrownTurnIsToldFromAWrongAnswer() async throws {
        let sample = AskSample("Who wrote it?", after: ["Do I own 1984?"], expecting: AskExpectation(says: ["Orwell"]))
        let scripted = try await Scripted([sample]) { _ in ScriptedReply(error: AskError.refused) }
        let evaluated = try await scripted.evaluation.subject(from: sample)
        let turn = try #require(evaluated.value.turns.first)
        #expect(evaluated.value.turns.count == 1, "what follows was asked anyway")
        #expect(turn.outcome == .threw && turn.error == "refused")
        #expect(turn.seconds > 0 && turn.generations.first?.error == "refused" && turn.checks.isEmpty)

        let metrics = try await scripted.metrics(of: evaluated, sample)
        #expect(metrics[AskMetric.answered]?.value == .failing)
        #expect(metrics[AskMetric.right]?.value == .failing && metrics[AskMetric.right]?.rationale == "threw refused")
        #expect(metrics[AskMetric.says]?.value == .ignore && metrics[AskMetric.seconds]?.value == .ignore)
    }

    /// The rows an attempt read go with it when the engine starts over, as they
    /// do on screen: what a failed turn is said to have read is what its last
    /// attempt did.
    @Test func rowsAreForgottenWhenATurnStartsOver() async throws {
        let both = [AskTier.onDevice, .privateCloud].map { AskTierState(tier: $0, speaksLanguage: true) }
        let scripted = try await Scripted([Self.count], states: both) { request in
            guard request.number == 0 else { return ScriptedReply(error: AskError.refused) }
            // Reads every book, and outgrows the device's window.
            var reply = ScriptedReply.reading("You own")
            reply.error = AskError.contextTooLarge
            return reply
        }
        let turn = try #require(try await scripted.record(of: Self.count).turns.first)
        #expect(turn.outcome == .threw && turn.error == "refused" && turn.tier == .privateCloud)
        #expect(turn.toolCalls.map(\.name) == ["search_books"], "the first attempt read nothing")
        #expect(turn.rowsRead.isEmpty)
    }

    /// An answer nothing grounded is thrown away by the engine. The record
    /// keeps its words, which say what the model did instead of looking.
    @Test func anAnswerTheEngineThrewAwayIsInTheLog() async throws {
        let scripted = try await Scripted([Self.count]) { request in
            request.tools.isEmpty ? ScriptedReply(error: AskError.couldNotAnswer) : ScriptedReply(answer: "Around a dozen.")
        }
        let turn = try #require(try await scripted.record(of: Self.count).turns.first)
        #expect(turn.outcome == .threw)
        #expect(turn.log.contains { $0.contains("threw an answer away, ungrounded: Around a dozen.") }, "\(turn.log)")
        // The engine asked for a search of its own, which is a request too.
        #expect(turn.generations.map(\.purpose).contains(.plan))
    }

    /// An answer the app gave without the model is never counted as the
    /// model's, right as it is.
    @Test func anAnswerFromTheAppIsNotTheModels() async throws {
        let scripted = try await Scripted([Self.count], domain: ShelfDomain(answersItself: Self.count.id)) { _ in
            .reading("never asked")
        }
        let evaluated = try await scripted.evaluation.subject(from: Self.count)
        let turn = try #require(evaluated.value.turns.first)
        #expect(turn.outcome == .appAnswered && turn.tier == nil && turn.generations.isEmpty)
        #expect(scripted.seam.requests.isEmpty)
        #expect(!turn.isRight && turn.checks.allSatisfy { $0.passed == true })

        let metrics = try await scripted.metrics(of: evaluated, Self.count)
        #expect(metrics[AskMetric.fromTheModel]?.value == .failing)
        #expect(metrics[AskMetric.right]?.value == .ignore && metrics[AskMetric.says]?.value == .ignore)
        #expect(metrics[AskMetric.answered]?.value == .passing)
    }

    /// A domain can answer by itself while the model's status says nothing
    /// can serve, as it does until somebody reads it.
    @Test func theModelsStatusIsReadBeforeTheDomainIsMade() async throws {
        let seam = ScriptedSeam(status: AskModelStatus()) { _ in .reading("You own 4 books.") }
        let readsWhenMade = Mutex<[Int]>([])
        var evaluation = AskEvaluation(
            "Shelf", samples: [Self.count], run: AskEvaluationRun(label: "test", folder: TestFolder().url)
        ) { _ in
            readsWhenMade.withLock { $0.append(seam.statusReads) }
            return ShelfDomain()
        }
        evaluation.seam = { seam }
        evaluation.lock = nil
        evaluation.output = { _ in }
        _ = try await evaluation.subject(from: Self.count)
        #expect(readsWhenMade.withLock { $0.first } == 1)
    }

    /// With no model to ask, nothing was measured: no metric passes or fails,
    /// and nothing more is asked.
    @Test func aModelThatCantServeIsNotRun() async throws {
        let off = AskTierState(tier: .onDevice, speaksLanguage: true, unavailability: .appleIntelligenceOff)
        let scripted = try await Scripted([Self.count], states: [off]) { _ in .reading("never asked") }
        // Outside a test, so that the evaluation doesn't cancel this one, as
        // it would to read as not run.
        let (evaluated, next) = try await Task.detached { [scripted] in
            let evaluated = try await scripted.evaluation.subject(from: Self.count)
            let next = await #expect(throws: AskEvaluationStopped.self) {
                try await scripted.evaluation.subject(from: Self.count)
            }
            return (evaluated, next)
        }.value
        #expect(evaluated.value.turns.map(\.outcome) == [.notRun])
        #expect(evaluated.value.turns.first?.error == "appleIntelligenceOff")
        #expect(next?.reason == "not run, no model can serve: appleIntelligenceOff")

        let metrics = try await scripted.metrics(of: evaluated, Self.count)
        #expect(metrics.allSatisfy { $0.value == .ignore }, "\(metrics)")
        #expect(scripted.evaluation.report.tally("test") == .init(notRun: 1))
    }

    /// A language the model doesn't write is one question's matter, and the
    /// next is asked.
    @Test func aLanguageTheModelDoesntWriteStopsOneQuestion() async throws {
        let mute = AskTierState(tier: .onDevice, speaksLanguage: false)
        let hebrew = AskSample("כמה ספרים יש לי?", locale: Locale(identifier: "he_IL"), expecting: AskExpectation())
        let scripted = try await Scripted([hebrew], states: [mute]) { _ in .reading("never asked") }
        // The scripted seam names Hebrew, so the tier counts as writing it.
        #expect(try await scripted.record(of: hebrew).turns.first?.outcome == .modelAnswered)

        // English needs no name, and every tier writes it.
        let british = AskSample("How many books do I have?", locale: Locale(identifier: "en_GB"), expecting: AskExpectation())
        #expect(try await scripted.record(of: british).turns.first?.outcome == .modelAnswered)
    }

    /// The engine says in its log that the instructions name a tool the
    /// session lacks. The test fails, and nothing more is asked.
    @Test func aMissingToolFailsTheRun() async throws {
        let alone = AskSample("Lend 1984 to Sam.", mode: .standalone, expecting: AskExpectation())
        let scripted = try await Scripted([alone], domain: ShelfDomain(namesAMissingTool: true)) { _ in .reading("Done.") }
        await withKnownIssue {
            await #expect(throws: AskEvaluationStopped.self) { try await scripted.evaluation.subject(from: alone) }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("lend_book") && $0.rawValue.contains("Lend 1984 to Sam.") }
        }
        let asked = scripted.seam.requests.count
        await #expect(throws: AskEvaluationStopped.self) { try await scripted.evaluation.subject(from: alone) }
        #expect(scripted.seam.requests.count == asked)
    }

    /// Two samples under one id would be counted as one question.
    @Test func twoSamplesOfOneNameFailTheRun() async throws {
        let twin = AskSample("How many novels?", id: Self.count.id, expecting: AskExpectation())
        let scripted = try await Scripted([Self.count, twin]) { _ in .reading("You own 4.") }
        await withKnownIssue {
            await #expect(throws: AskEvaluationStopped.self) { try await scripted.evaluation.subject(from: Self.count) }
        } matching: { $0.comments.contains { $0.rawValue.contains("more than one sample is called “How many books do I own?”") } }
        #expect(scripted.seam.requests.isEmpty)
    }

    /// A domain the app couldn't make is the app's fault, not the model's: the
    /// test fails, and no record counts it.
    @Test func aDomainThatCantBeMadeFailsTheTest() async throws {
        let folder = TestFolder()
        var evaluation = AskEvaluation<ShelfDomain>("Shelf", samples: [Self.count], run: .init(label: "test", folder: folder.url)) { _ in
            throw ScriptError(what: "no store")
        }
        evaluation.lock = nil
        evaluation.output = { _ in }
        try await withKnownIssue {
            _ = try await evaluation.subject(from: Self.count)
        } matching: { $0.error is ScriptError }
        #expect(evaluation.report.records.isEmpty)
    }

    // MARK: - Checks of the app's own

    /// The app's check reads the answer itself, with its rows, and counts for
    /// right. A score doesn't.
    @Test func theAppsOwnCheckReadsTheAnswer() async throws {
        let sample = AskSample(
            id: "orwell", chat: [.init("Do I own 1984?", expecting: AskExpectation()), .init("And the rest?", expecting: AskExpectation())]
        )
        var scripted = try await Scripted([sample]) { request in
            request.number == 0 ? .reading("Yes.", searching: "1984", tiles: ["1984"]) : .reading("Yes.", tiles: ["Housekeeping"])
        }
        scripted.evaluation.checks = [
            AskCheck("By Orwell") { metric, turn in
                #expect(turn.sample.id == "orwell" && turn.record.text == turn.answer.text)
                guard let author = turn.answer.tiles.first?.author else { return metric.ignore() }
                return author == "George Orwell" ? metric.passing() : metric.failing(rationale: "by \(author)")
            },
            AskCheck("Tiles so far") { metric, turn in
                metric.scoring(Double(turn.earlier.reduce(turn.answer.tiles.count) { $0 + $1.answer.tiles.count }))
            },
            AskCheck("Never applies") { metric, _ in metric.ignore() },
            AskCheck("Can't be made") { metric, turn in
                if turn.earlier.isEmpty { return metric.passing() }
                throw ScriptError(what: "no judge")
            }
        ]
        let evaluated = try await scripted.evaluation.subject(from: sample)
        let turns = evaluated.value.turns
        #expect(turns[0].checks.filter { $0.name != AskMetric.language.name } == [
            .init(name: "By Orwell", passed: true), .init(name: "Tiles so far", score: 1), .init(name: "Can't be made", passed: true)
        ])
        #expect(turns[0].isRight)
        #expect(turns[1].faults == ["By Orwell: by Marilynne Robinson", "Can't be made: couldn't be checked: ScriptError"])

        // For the sample, a check passes when it passed on every turn.
        let metrics = try await scripted.metrics(of: evaluated, sample)
        #expect(metrics[Metric("By Orwell")]?.value == .failing)
        #expect(metrics[Metric("Tiles so far")]?.value == .scoring(2))
        #expect(metrics[Metric("Never applies")]?.value == .ignore)
        #expect(metrics[AskMetric.right]?.value == .failing)
    }

    // MARK: - Which questions a run asks

    @Test func aRunAsksTheQuestionsItNames() async throws {
        let samples = [
            AskSample("One?", id: "one", group: "counts", expecting: AskExpectation()),
            AskSample("Two?", id: "two", group: "facts", expecting: AskExpectation()),
            AskSample("Three?", id: "three", group: "facts", isHeldOut: true, expecting: AskExpectation())
        ]
        func asked(only: [String] = [], heldOut: Bool = false, runs: Int = 1, label: String? = "test") async throws -> ([String], Bool) {
            let scripted = try await Scripted(samples, label: label, runs: runs, only: only, asksHeldOut: heldOut) { _ in .reading("Yes.") }
            var ids: [String] = []
            for try await sample in scripted.evaluation.dataset.stream { ids.append("\(sample.id) \(sample.run)") }
            return (ids, scripted.evaluation.isAskedFor)
        }
        // Held-out questions aren't asked unless the run asks for them, and
        // then nothing else is.
        #expect(try await asked() == (["one 1", "two 1"], true))
        #expect(try await asked(heldOut: true) == (["three 1"], true))
        #expect(try await asked(only: ["one"]) == (["one 1"], true))
        #expect(try await asked(only: ["facts"]) == (["two 1"], true))
        // Every question once, then every question again.
        #expect(try await asked(runs: 2) == (["one 1", "two 1", "one 2", "two 2"], true))
        // A run asks everything at least once, whatever it is set to.
        #expect(try await asked(runs: 0) == (["one 1", "two 1"], true))
        // With nothing to ask, or no run asked for, the test is skipped.
        #expect(try await asked(only: ["three"]) == ([], false))
        #expect(try await asked(label: nil) == (["one 1", "two 1"], false))
    }

    /// A sample is named for its question, and a question can hold the comma
    /// the list is split on. It is asked by its whole name, and by no part of
    /// it.
    @Test(arguments: [
        ("Do I own 1984, or Housekeeping?", ["Do I own 1984, or Housekeeping?"]),
        ("How many?,Do I own 1984, or Housekeeping?", ["How many?", "Do I own 1984, or Housekeeping?"]),
        ("How many?", ["How many?"]),
        ("Do I own 1984", []),
        ("or Housekeeping?, Do I own 1984", []),
        ("odd, ones", ["Any left?"])
    ]) func aNameWithACommaIsAsked(only: String, asked: [String]) {
        let samples = [
            AskSample("How many?", expecting: AskExpectation()),
            AskSample("Do I own 1984, or Housekeeping?", expecting: AskExpectation()),
            AskSample("Any left?", group: "odd, ones", expecting: AskExpectation())
        ]
        let run = AskEvaluationRun(environment: ["ASK_EVAL": "test", "ASK_EVAL_ONLY": only])
        let evaluation = AskEvaluation("Shelf", samples: samples, run: run) { _ in ShelfDomain() }
        #expect(evaluation.questions.map(\.id) == asked)
    }

    /// `runs` is a variable, and set to nothing it still counts as the one
    /// time each question is asked.
    @Test func aRunSetToNothingAsksOnce() {
        var run = AskEvaluationRun(label: "test", runs: 3)
        run.runs = 0
        #expect(run.runs == 1)
        run.runs = 2
        #expect(run.runs == 2)
    }

    /// A skipped test says which it is: no run was asked for, or the run asks
    /// other questions.
    @Test func aSkippedTestSaysWhy() async throws {
        func why(label: String?, only: [String] = []) async throws -> String? {
            try await Scripted([Self.count], label: label, only: only) { _ in .reading("You own 4.") }.evaluation.whyNotAsked
        }
        #expect(try await why(label: "test") == nil)
        #expect(try await why(label: nil)?.contains("ASK_EVAL to a label") == true)
        #expect(try await why(label: "test", only: ["misspelled"])?.contains("ASK_EVAL_ONLY") == true)
    }

    @Test func theEnvironmentSaysWhatToRun() {
        let none = AskEvaluationRun(environment: [:])
        #expect(none.label == nil && none.runs == 1 && none.only.isEmpty && !none.asksHeldOut)
        #expect(none.folder.lastPathComponent == "AskEvaluations")
        let full = AskEvaluationRun(environment: [
            "ASK_EVAL": " main ", "ASK_EVAL_RUNS": "5", "ASK_EVAL_ONLY": "one, two,", "ASK_EVAL_HELD_OUT": "1",
            "ASK_EVAL_OUT": "~/evals"
        ])
        #expect(full.label == "main" && full.runs == 5 && full.only == ["one", "two"] && full.asksHeldOut)
        #expect(full.folder.path(percentEncoded: false).hasSuffix("/evals/") && !full.folder.path().contains("~"))
        let off = AskEvaluationRun(environment: ["ASK_EVAL": "0", "ASK_EVAL_RUNS": "many", "ASK_EVAL_HELD_OUT": "0"])
        #expect(off.label == nil && off.runs == 1 && !off.asksHeldOut)
    }

    // MARK: - Apple's framework

    /// The whole of it, run by Apple's framework: the pass rate, what is
    /// counted apart, the labels, and a saved result that still holds every
    /// record.
    @Test func applesFrameworkRunsAndSavesIt() async throws {
        let samples = [
            AskSample("How many books do I own?", id: "count", group: "counts", expecting: AskExpectation(says: ["4"])),
            AskSample("Do I own 1984?", id: "orwell", group: "facts", expecting: AskExpectation(names: ["1984"])),
            AskSample("Who wrote 1984?", id: "author", group: "facts", expecting: AskExpectation(says: ["Orwell"]))
        ]
        let scripted = try await Scripted(samples, runs: 2) { request in
            if request.prompt.contains("Who wrote") { return ScriptedReply(error: AskError.refused) }
            if request.prompt.contains("How many") { return .reading(request.number < 3 ? "You own 4 books." : "You own 5 books.") }
            return .reading("Yes, you own **1984**.", searching: "1984")
        }
        let evaluation = scripted.evaluation
        let result = try await evaluation.run(info: evaluation.info)
        #expect(result.errors.inferenceFailureCount == 0 && result.errors.metricsNotFound.isEmpty)
        #expect(result.aggregateValue(.mean(of: AskMetric.right)) == 3.0 / 6)
        #expect(result.aggregateValue(.mean(of: AskMetric.answered)) == 4.0 / 6)
        #expect(result.aggregateValue(.mean(of: AskMetric.says)) == 0.5)
        #expect(result.aggregateValue(.mean(of: AskMetric.right(in: "facts"))) == 0.5)
        #expect(result.aggregateValue(.mean(of: AskMetric.toolCalls)) == 1)
        #expect(result.aggregateValue(.median(of: AskMetric.seconds)) > 0)
        #expect(result.evaluationInfo["label"] == "test" && result.evaluationInfo["questions"] == "in tuning")

        let file = try result.saveJSON(to: scripted.folder.url, includeTranscripts: true)
        let loaded = try EvaluationResult.loadJSON(from: file)
        #expect(loaded.detailed.rows.count == 6)
        #expect(loaded.aggregateValue(.mean(of: AskMetric.right)) == 0.5)

        // AskKit's own file has the same six, and the report reads it.
        let tally = evaluation.report.tally("test")
        #expect(tally.right == 3 && tally.wrong == 1 && tally.threw == 2 && tally.passRate == 0.5)
    }
}

extension Scripted {
    /// What Apple's framework is told of one sample.
    func metrics(of subject: ModelSubject<AskRecord>, _ sample: AskSample) async throws -> [Metric] {
        var metrics: [Metric] = []
        for evaluator in evaluation.evaluators { metrics += try await evaluator.metrics(subject: subject, input: sample) }
        return metrics
    }
}

#endif
