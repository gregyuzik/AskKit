#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// Actions that share a name in the pick, and what code tells them apart by:
/// the kind of thing named, and whether a time was said.
@Suite(.hangBackstop) struct AskOrderNamesTests {
    private let clock = TestClock()

    /// Two services, their parts, and what can be done to either. One part and
    /// one service have the same name.
    private static let services = [AskThing("s1", "GitHub"), AskThing("s2", "Slack"), AskThing("s3", "Status")]
    private static let parts = [AskThing("p1", "GitHub Actions"), AskThing("p2", "Huddles", detail: "Slack"), AskThing("p3", "Status", detail: "Slack")]

    private static func thing(_ kind: String, _ things: [AskThing], nickname: String? = nil) -> AskNeed<String> {
        .thing(kind).found { words in
            words.name == nickname ? [things[0]] : words.matches(among: things)
        }
    }

    private static func action<Input: Sendable>(_ id: String, _ title: String, _ name: String? = nil, needs: AskNeed<Input>) -> AskAction<Input, Never> {
        let action = AskAction(
            id: id, title: title, guide: title.lowercased(), systemImage: "bell", needs: needs, summary: { "\(id) \($0)" }, opens: .page
        )
        return name.map { action.known(as: $0) } ?? action
    }

    private static let long = AskNeed<Duration>.length("for", in: .seconds(60) ... .seconds(7 * 86_400))

    private static let list = AskActionList {
        action("mute_service", "Mute", "mute", needs: .all(thing("service", services, nickname: "GH"), long))
        action("mute_part", "Mute Part", "mute", needs: .all(thing("part", parts), long))
        action("quiet_hours", "Quiet Hours", "mute", needs: .hours("hours"))
        action("star", "Star", needs: thing("service", services))
        action("watch", "Watch", needs: thing("service", services))
        action("watch_for", "Watch for a While", "watch", needs: .all(thing("service", services), long))
        action("check_one", "Check Again", "check", needs: thing("service", services))
        action("check_all", "Check All", "check", needs: .nothing)
    }

    private func desk(
        _ forms: [String] = [], thread: String = "", list: AskActionList = Self.list, locale: String = "en_US",
        seam: FakeSeam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
    ) -> AskOrderDesk {
        seam.session(for: .onDevice).forms.withLock { $0 = forms.map { .success($0) } }
        return AskOrderDesk(
            actions: AskChatActions(list), filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: locale), deadline: clock.now + .seconds(45), thread: thread
        )
    }

    private func take(_ name: String, _ thing: String, _ request: String, _ desk: AskOrderDesk) async throws -> AskOrderStep {
        try await desk.take(AskPick(kind: .order(name), thing: thing, isFirstOfSeveral: false), for: name, of: request)
    }

    // MARK: - What tells them apart

    /// The kind of thing the name is of. A title that is all of the name comes
    /// before one that is a word of it, or has it among others.
    @Test(arguments: [
        ("Slack", "mute_service", "s2"), ("Huddles", "mute_part", "p2"), ("GitHub", "mute_service", "s1"), ("GitHub Actions", "mute_part", "p1"),
        ("the github actions", "mute_part", "p1"), ("Actions", "mute_part", "p1")
    ])
    func theThingNamedTellsTheAction(thing: String, action: String, id: String) async throws {
        let step = try await take("mute", thing, "Mute \(thing) for an hour", desk([#"{"for":"an hour"}"#]))
        #expect(step.request == AskActionRequest(action: action, values: [action == "mute_service" ? "service" : "part": .text(id), "for": .number(3600)]))
    }

    /// With no name in the pick, the whole request is looked in.
    @Test func aThingIsLookedForInTheRequest() async throws {
        #expect(try await take("mute", "", "Mute GitHub Actions for an hour", desk([#"{"for":"an hour"}"#])).request?.action == "mute_part")
    }

    @Test(arguments: [
        ("Watch Slack", "watch", nil), ("Watch Slack for two hours", "watch_for", 7200), ("Watch Slack until noon", "watch", nil)
    ] as [(String, String, Double?)])
    func aLengthSaidTellsTheAction(request: String, action: String, seconds: Double?) async throws {
        let step = try await take("watch", "Slack", request, desk([#"{"for":"two hours"}"#]))
        #expect(step.request?.action == action && step.request?.values["for"] == seconds.map { .number($0) })
    }

    /// "1日" is a day and the first of the month, and where a length is wanted it
    /// can only be the one.
    @Test func aLengthThatCouldBeADateIsTakenAsTheLength() async throws {
        let step = try await take("watch", "Slack", "Slackを1日見張って", desk([#"{"for":"1日"}"#], locale: "ja_JP"))
        #expect(step.request == AskActionRequest(action: "watch_for", values: ["service": .text("s2"), "for": .number(86_400)]))
    }

    /// A time that is the thing's own name isn't one that was said.
    @Test func aTimeInTheNameIsNone() async throws {
        let shows = [AskThing("t1", "24 Hours")]
        let list = AskActionList {
            Self.action("watch", "Watch", needs: Self.thing("show", shows))
            Self.action("watch_for", "Watch for a While", "watch", needs: .all(Self.thing("show", shows), Self.long))
        }
        #expect(try await take("watch", "24 Hours", "Watch 24 Hours", desk(list: list)).request?.action == "watch")
        #expect(try await take("watch", "24 Hours", "Watch 24 Hours for 2 hours", desk([#"{"for":"2 hours"}"#], list: list)).request?.action == "watch_for")
    }

    @Test func hoursSaidTellTheAction() async throws {
        let step = try await take("mute", "", "No alerts from 22:00 to 07:00", desk([#"{"hours":"22:00 to 07:00"}"#]))
        #expect(step.request == AskActionRequest(action: "quiet_hours", values: ["hours": .text("22:00-07:00")]))
        // The thing comes first: these are hours for one service, which it can't
        // have, so how long is asked.
        #expect(try await take("mute", "Slack", "Mute Slack from 22:00 to 07:00", desk(["{}"])).question?.order?.action.id == "mute_service")
    }

    /// Of two that are called "Status", the one its action refuses now isn't
    /// asked about. Where both are refused the reader is asked as before.
    @Test(arguments: [(["s3"], "unwatch_part"), (["p3"], "unwatch"), (["s3", "p3"], nil), ([], nil)] as [(Set<String>, String?)])
    func oneThatIsRefusedIsNotAskedAbout(refused: Set<String>, action: String?) async throws {
        func refusing(_ need: AskNeed<String>) -> AskNeed<String> { need.refusing { refused.contains($0) ? "It isn't watched." : nil } }
        let list = AskActionList {
            Self.action("unwatch", "Stop Watching", "stop_watching", needs: refusing(Self.thing("service", Self.services)))
            Self.action("unwatch_part", "Stop Watching Part", "stop_watching", needs: refusing(Self.thing("part", Self.parts)))
        }
        let step = try await take("stop_watching", "Status", "Stop watching Status", desk(list: list))
        #expect(step.request?.action == action && step.question?.choices.count == (action == nil ? 2 : nil))
    }

    // MARK: - Nothing named

    /// Two services' switches, and one for them all.
    private static let watching = AskActionList {
        action("unwatch", "Stop Watching", "stop_watching", needs: thing("service", services))
        action("unwatch_part", "Stop Watching Part", "stop_watching", needs: thing("part", parts))
        action("unwatch_all", "Stop Watching All", needs: .nothing).known(as: "stop_watching", whenNothingIsNamed: true)
    }

    /// The one the app keeps for it is meant where nothing was named, and no
    /// model is asked.
    @Test func nothingNamedIsTheOneTheAppKeepsForIt() async throws {
        #expect(try await take("stop_watching", "", "Stop watching", desk(list: Self.watching)).request == AskActionRequest(action: "unwatch_all"))
        #expect(try await take("stop_watching", "Slack", "Stop watching Slack", desk(list: Self.watching)).request?.action == "unwatch")
    }

    /// Where the app keeps none for it, which one is still asked, though only
    /// one of them needs nothing.
    @Test func nothingNamedIsAskedWhereTheAppKeepsNoneForIt() async throws {
        let question = try #require(try await take("check", "", "Check again", desk()).question)
        #expect(question.choices.map(\.title) == ["Check Again", "Check All"] && question.name == "check")
    }

    /// The pick writes something for "everything" as it does for a name nobody
    /// has, and the model says which of the two it is. A name is then said not
    /// to be there, and never taken for all of them.
    @Test func aNameNothingHasIsAllOfThemOrIsNotFound() async throws {
        let all = desk([#"{"action":"unwatch_all"}"#], list: Self.watching)
        #expect(try await take("stop_watching", "all services", "Stop watching everything", all).request == AskActionRequest(action: "unwatch_all"))
        let one = desk([#"{"action":"unwatch"}"#], list: Self.watching)
        #expect(try await take("stop_watching", "Ulysses", "Stop watching Ulysses", one).said == AskOrderLines.notFound("Ulysses"))
        let two = AskActionList {
            Self.action("unwatch", "Stop Watching", "stop_watching", needs: Self.thing("service", Self.services))
            Self.action("unwatch_all", "Stop Watching All", needs: .nothing).known(as: "stop_watching", whenNothingIsNamed: true)
        }
        let step = try await take("stop_watching", "Ulysses", "Stop watching Ulysses", desk([#"{"action":"unwatch"}"#], list: two))
        #expect(step.said == AskOrderLines.notFound("Ulysses"))
        // Nobody wrote this one, so nothing is said of it, and all are to choose from.
        let made = try await take("stop_watching", "services", "Stop watching", desk([#"{"action":"unwatch"}"#], list: two))
        #expect(made.question?.choices.map(\.title) == ["Stop Watching", "Stop Watching All"])
    }

    /// "It" can be what the thread was on, and then the model is asked too.
    @Test func itIsWhatTheThreadWasOnOrAllOfThem() async throws {
        let it = desk([#"{"action":"unwatch"}"#], thread: "Slack", list: Self.watching)
        let question = try #require(try await take("stop_watching", "", "Stop watching it", it).question)
        #expect(question.choices.map(\.title) == ["Slack"])
        let all = desk([#"{"action":"unwatch_all"}"#], thread: "Slack", list: Self.watching)
        #expect(try await take("stop_watching", "", "Stop watching", all).request?.action == "unwatch_all")
    }

    /// With no answer from the model nothing is guessed: all of them are there
    /// to choose from.
    @Test func whichItIsIsAskedWhereTheModelCantSay() async throws {
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        let desk = desk(list: Self.watching, seam: seam)
        seam.session(for: .onDevice).forms.withLock { $0 = [.failure(CocoaError(.fileNoSuchFile))] }
        let question = try #require(try await take("stop_watching", "all services", "Stop watching all services", desk).question)
        #expect(question.choices.map(\.title) == ["Stop Watching", "Stop Watching Part", "Stop Watching All"])
        #expect(try await desk.take(question.choices[2], for: question).request == AskActionRequest(action: "unwatch_all"))
    }

    /// A time that was said comes first, and one the app keeps for nothing named
    /// can still ask for its own.
    @Test func aTimeSaidLeavesOutTheOneForNothingNamed() async throws {
        let list = AskActionList {
            Self.action("mute_service", "Mute", "mute", needs: .all(Self.thing("service", Self.services), Self.long))
            Self.action("alerts", "Alerts", needs: .onOff()).known(as: "mute", whenNothingIsNamed: true)
        }
        #expect(try await take("mute", "", "Mute for an hour", desk(list: list)).question?.name == "mute")
        #expect(try await take("mute", "", "Mute", desk(["{}"], list: list)).question?.order?.action.id == "alerts")
        let hours = AskActionList {
            Self.action("star", "Star", "mute", needs: Self.thing("service", Self.services))
            Self.action("quiet_hours", "Quiet Hours", needs: .hours("hours")).known(as: "mute", whenNothingIsNamed: true)
        }
        #expect(try await take("mute", "", "Mute", desk(["{}"], list: hours)).question?.order?.action.id == "quiet_hours")
    }

    // MARK: - What is asked

    /// Two kinds have a thing of this name, and each choice says which.
    @Test func aNameInTwoKindsIsTheReadersToChoose() async throws {
        let desk = desk([#"{"for":"an hour"}"#])
        let question = try #require(try await take("mute", "Status", "Mute Status for an hour", desk).question)
        #expect(question.text == AskOrderLines.which && question.choices.map(\.title) == ["Status (Mute)", "Status (Slack)"])
        let choice = try #require(question.choice("Status (Slack)"))
        #expect(try await desk.take(choice, for: question).request == AskActionRequest(action: "mute_part", values: ["part": .text("p3"), "for": .number(3600)]))
    }

    /// One the app finds by a nickname is as likely as one whose title has it.
    @Test func aNicknameIsNoWorseThanATitle() async throws {
        #expect(try await take("mute", "GH", "Mute GH for an hour", desk([#"{"for":"an hour"}"#])).request?.values["service"] == .text("s1"))
    }

    /// A name nothing has is said to be, and with a name that could be the
    /// reader's word for all of them the actions are there to choose from.
    @Test func aNameNothingHasIsSaidOrAsked() async throws {
        let things = AskActionList {
            Self.action("mute_service", "Mute", "mute", needs: Self.thing("service", Self.services))
            Self.action("mute_part", "Mute Part", "mute", needs: Self.thing("part", Self.parts))
        }
        #expect(try await take("mute", "Ulysses", "Mute Ulysses", desk(list: things)).said?.contains("Ulysses") == true)
        let desk = desk()
        let question = try #require(try await take("check", "everything", "Check everything", desk).question)
        #expect(question.choices.map(\.title) == ["Check Again", "Check All"])
        #expect(try await desk.take(try #require(question.choice("Check All")), for: question).request == AskActionRequest(action: "check_all"))
    }

    /// Nothing named, and what the thread was on is there to choose from, of
    /// either kind. The rest of the request is still read.
    @Test func nothingNamedOffersWhatTheThreadWasOn() async throws {
        let things = AskActionList {
            Self.action("mute_service", "Mute", "mute", needs: .all(Self.thing("service", Self.services), Self.long))
            Self.action("mute_part", "Mute Part", "mute", needs: .all(Self.thing("part", Self.parts), Self.long))
        }
        let desk = desk([#"{"for":"an hour"}"#], thread: "Slack\nHuddles", list: things)
        let question = try #require(try await take("mute", "", "Mute it for an hour", desk).question)
        #expect(question.choices.map(\.title) == ["Slack", "Huddles"])
        #expect(try await desk.take(question.choices[1], for: question).request
            == AskActionRequest(action: "mute_part", values: ["part": .text("p2"), "for": .number(3600)]))
    }

    /// Answered in words, the name is looked for in the answer, and a length in
    /// both.
    @Test(arguments: [("Mute it for an hour", "Huddles", "Huddles"), ("Mute it", "Huddles, for an hour", "Huddles")])
    func anAnswerInWordsTellsTheAction(request: String, reply: String, thing: String) async throws {
        let things = AskActionList {
            Self.action("mute_service", "Mute", "mute", needs: .all(Self.thing("service", Self.services), Self.long))
            Self.action("mute_part", "Mute Part", "mute", needs: .all(Self.thing("part", Self.parts), Self.long))
        }
        let desk = desk([#"{"for":"an hour"}"#], list: things)
        let question = try #require(try await take("mute", "", request, desk).question)
        #expect(question.choices.isEmpty)
        #expect(try await desk.take(reply, naming: thing, for: question).request
            == AskActionRequest(action: "mute_part", values: ["part": .text("p2"), "for": .number(3600)]))
    }

    /// A length that was said leaves out the one that takes hours, though it is
    /// the only one that needs no thing. With no time said it needs one, and is
    /// no likelier than the others.
    @Test func theOneWithNoThingHasToTakeWhatWasSaid() async throws {
        let desk = desk([#"{"for":"an hour"}"#])
        let timed = try #require(try await take("mute", "", "Mute for an hour", desk).question)
        #expect(timed.choices.isEmpty && timed.name == "mute")
        #expect(try await desk.take("Slack", naming: "Slack", for: timed).request?.action == "mute_service")
        let bare = try #require(try await take("mute", "", "Mute", desk).question)
        #expect(bare.choices.map(\.title) == ["Mute", "Mute Part", "Quiet Hours"])
    }

    /// The pick writes a name as the app does, or leaves it to be looked for, and
    /// the time in it is still the name's.
    @Test(arguments: ["24 Hours", "24 HOURS", ""])
    func aTimeInTheNameIsNoneHoweverItIsWritten(thing: String) async throws {
        let shows = [AskThing("t1", "24 Hours")]
        let list = AskActionList {
            Self.action("watch", "Watch", needs: Self.thing("show", shows))
            Self.action("watch_for", "Watch for a While", "watch", needs: .all(Self.thing("show", shows), Self.long))
        }
        #expect(try await take("watch", thing, "Watch 24 hours", desk(list: list)).request?.action == "watch")
        // More in the name than the title is no part of it.
        #expect(try await take("watch", "Slack for two hours", "Watch Slack for two hours", desk([#"{"for":"two hours"}"#])).request?.action == "watch_for")
    }

    /// What was answered the first time counts when it is asked again, and so
    /// does a thing the request named and the answer didn't.
    @Test func anAnswerThatSettlesOneOfTwoIsKept() async throws {
        let desk = desk([#"{"for":"an hour"}"#, #"{"for":"an hour"}"#], thread: "Slack\nHuddles")
        let first = try #require(try await take("mute", "", "Mute it", desk).question)
        let second = try #require(try await desk.take("For an hour", naming: "", for: first).question)
        #expect(second.choices.map(\.title) == ["Slack", "Huddles"])
        #expect(try await desk.take(second.choices[0], for: second).request
            == AskActionRequest(action: "mute_service", values: ["service": .text("s2"), "for": .number(3600)]))

        let again = AskActionList {
            Self.action("watch_part", "Watch Part", "watch", needs: .all(Self.thing("part", Self.parts), Self.long))
            Self.action("watch", "Watch", needs: .all(Self.thing("service", Self.services), .hours("hours")))
        }
        let timing = self.desk([#"{"for":"an hour"}"#], list: again)
        let which = try #require(try await take("watch", "", "Watch Status", timing).question)
        #expect(which.choices.count == 2)
        #expect(try await timing.take("for an hour", naming: "", for: which).request
            == AskActionRequest(action: "watch_part", values: ["part": .text("p3"), "for": .number(3600)]))
    }

    // MARK: - What the pick is told

    /// One name is one line, with what each action says of itself, and one id
    /// to choose.
    @Test func aNameIsOneLine() throws {
        let actions = AskChatActions(Self.list, uncovered: [AskUncoveredAction("fix", guide: "fix a service")])
        #expect(actions.names == ["mute", "star", "watch", "check"] && actions.mistakes == actions.unlisted)
        let lines = AskPicker(actions: actions, asked: nil).instructions.split(separator: "\n")
        #expect(lines.contains("mute: mute; mute part; quiet hours (Mute, Mute Part, Quiet Hours)"))
        #expect(lines.count { $0.hasPrefix("mute") } == 1)
        #expect(throws: Never.self) { try AskPicker(actions: actions, asked: nil).form() }
        let check = try #require(AskPickCheck(of: "star", in: actions, locale: Locale(identifier: "de_DE")))
        #expect(try check.form().instructions == "The person's locale is de_DE.\n\nSay what the person asks for.\n\nstar: star (Star)\n\nfix: fix a service"
            .replacing("The person's locale is de_DE.", with: try #require(AskPrompt.localeLine(Locale(identifier: "de_DE")))))
        #expect(AskPickCheck(of: "mute_part", in: actions, locale: nil) == nil, "An id the pick doesn't know.")
        #expect(AskPickCheck(of: "star", in: AskChatActions(Self.list), locale: nil) == nil)
    }

    /// A name can't be that of what the app can't do, or one of the pick's own.
    @Test func aNameTwoThingsHaveIsAMistake() {
        let list = AskActionList { Self.action("a", "A", "undo", needs: .nothing); Self.action("b", "B", "fix", needs: .nothing) }
        #expect(AskChatActions(list, uncovered: [AskUncoveredAction("fix", guide: "fix it")]).mistakes == [
            "two things a request can be read as are called fix", "two things a request can be read as are called undo"
        ])
    }
}

nonisolated private extension AskOrderStep {
    var request: AskActionRequest? { card?.payload(as: AskActionRequest.self) }
}

#endif
