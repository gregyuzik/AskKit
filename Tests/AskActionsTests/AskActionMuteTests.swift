@testable import AskActions
import Foundation
import Testing

/// An action on one thing for a length of time, "Mute for 4 Hours": what its
/// button says, what follows from it, whether it can be done before the length
/// is chosen, and the length itself.
struct AskActionMuteTests {
    /// Services to mute, some of which can't be.
    @MainActor private final class Services {
        var isOffline = false
        var asked: [String] = []

        nonisolated private static let hour = Duration.seconds(3_600)

        nonisolated func mute(
            for length: AskNeed<Duration> = .length("seconds", in: .seconds(60)...(.seconds(30 * 86_400)))
        ) -> AskAction<(String, Duration), String> {
            AskAction(
                id: "mute", title: "Mute", detail: "Its alerts wait.", systemImage: "bell.slash",
                needs: .all(
                    .thing("service").refusing { @MainActor [self] id in
                        asked.append(id)
                        return id == "status" ? "Status can't be muted." : nil
                    },
                    length.refusing { $0 > .seconds(7 * 86_400) ? "That's over a week." : nil }
                ),
                summary: { id, _ in "Mute \(id)" },
                button: { _, length in length < Self.hour ? nil : "Mute for \(length.components.seconds / 3_600) Hours" },
                consequence: { id, _ in id == "mail" ? "Its badge goes too." : nil },
                refusal: { @MainActor [self] _ in isOffline ? "You're offline." : nil },
                change: { id, _ in .changed("Muted.", undo: id) },
                undo: { (_: String) in .undone }
            )
        }
    }

    private let services = Services()

    private func seconds(_ number: Double, of service: String = "mail") -> AskActionRequest {
        AskActionRequest(action: "mute", values: ["service": .text(service), "seconds": .number(number)])
    }

    // MARK: What it says of one request

    @Test func itsButtonAndWhatFollowsAreWrittenFromWhatWasAsked() async {
        let mute = services.mute(), list = AskActionList { mute }
        let long = mute.request("mail", .seconds(4 * 3_600)), short = mute.request("chat", .seconds(600))
        #expect(await list.button(of: long) == "Mute for 4 Hours")
        #expect(await list.consequence(of: long) == "Its badge goes too.")
        // No words of its own for these: the action's.
        #expect(await list.button(of: short) == "Mute")
        #expect(await list.consequence(of: short) == "Its alerts wait.")
        #expect(await list.button(of: AskActionRequest(action: "mute")) == "Mute", "Nothing was chosen.")
        #expect(await list.button(of: AskActionRequest(action: "ban")) == nil)
        #expect(await list.consequence(of: AskActionRequest(action: "ban")) == nil)
    }

    // MARK: Asked with only the thing known

    @Test func aThingIsRefusedBeforeTheRestIsChosen() async throws {
        let mute = services.mute(), list = AskActionList { mute }
        #expect(await mute.refusal(knowing: "mail") == nil)
        #expect(await mute.refusal(knowing: "status") == AskActionFailure(.refused, line: "Status can't be muted."))
        #expect(await list.refusal(knowing: AskActionRequest(action: "mute", values: ["service": .text("status")]))?.line == "Status can't be muted.")
        #expect(await list.refusal(knowing: AskActionRequest(action: "mute")) == nil)
        #expect(await list.refusal(knowing: AskActionRequest(action: "ban"))?.reason == .unknown)
        // Known, and not one it can take: the same as when it is run.
        for values in [["service": .number(1)], ["seconds": .number(1)], ["shelf": .text("mail")]] as [[String: AskActionValue]] {
            #expect(await list.refusal(knowing: AskActionRequest(action: "mute", values: values))?.reason == .unreadable)
        }
        // Not chosen yet, a thing is asked nothing about.
        services.asked = []
        #expect(await list.offered().map(\.id) == ["mute"])
        #expect(services.asked.isEmpty)
    }

    /// Whatever is known, and however it is asked, what the action refuses with
    /// nothing chosen holds.
    @Test func theActionsOwnRefusalHoldsForAThingToo() async {
        services.isOffline = true
        let mute = services.mute(), list = AskActionList { mute }
        #expect(await mute.refusal(knowing: "mail")?.line == "You're offline.")
        #expect(await list.offered().isEmpty)
        #expect(await list.refusal(of: mute.request("mail", .seconds(600)))?.line == "You're offline.")
    }

    /// An action written elsewhere is refused what it refuses itself, and then
    /// what its list has to say, before and as it runs.
    @Test func anActionIsRefusedMoreFromOutside() async {
        let mute = services.mute()
        let stricter = mute.refusing { input in input.map { $0.0 == "mail" } == true ? "Mail stays." : nil }
        let list = AskActionList { stricter }
        #expect(await list.refusal(knowing: AskActionRequest(action: "mute")) == nil)
        #expect(await stricter.refusal(knowing: "mail") == nil, "Not everything is chosen yet.")
        #expect(await list.refusal(of: stricter.request("mail", .seconds(600))) == AskActionFailure(.refused, line: "Mail stays."))
        #expect(await list.refusal(of: stricter.request("status", .seconds(600)))?.line == "Status can't be muted.")
        await #expect(throws: AskActionFailure(.refused, line: "Mail stays.")) { try await list.run(stricter.request("mail", .seconds(600))) }
        #expect(await AskActionList { mute }.refusal(of: mute.request("mail", .seconds(600))) == nil)
    }

    /// And a value refused is refused as it is run, from a card saved before.
    @Test func aRefusedValueIsNotRun() async {
        let mute = services.mute(), list = AskActionList { mute }
        await #expect(throws: AskActionFailure(.refused, line: "Status can't be muted.")) {
            try await list.run(mute.request("status", .seconds(600)))
        }
        await #expect(throws: AskActionFailure(.refused, line: "That's over a week.")) {
            try await list.run(mute.request("mail", .seconds(8 * 86_400)))
        }
    }

    @Test func theFirstOfThreeAndAnOptionalOneAreAskedAbout() async {
        let action: AskAction<(String, String?, Bool), Never> = AskAction(
            id: "move", title: "Move", systemImage: "folder",
            needs: .all(
                .thing("book").refusing { $0 == "dune" ? "Dune stays." : nil },
                .optional(AskNeed<String>.thing("shelf").refusing { $0 == "attic" ? "The attic is shut." : nil }), .onOff()
            ).refusing { book, shelf, _ in book == shelf ? "That's itself." : nil },
            opens: .page)
        let list = AskActionList { action }
        #expect(await action.refusal(knowing: "dune")?.line == "Dune stays.")
        #expect(await action.refusal(knowing: "emma") == nil)
        #expect(await list.refusal(of: action.request("emma", nil, true)) == nil)
        #expect(await list.refusal(of: action.request("emma", "attic", true))?.line == "The attic is shut.")
        #expect(await list.refusal(of: action.request("emma", "emma", true))?.line == "That's itself.")
    }

    // MARK: A length of time

    /// Its seconds, as an action that took a number of them saved: a card from
    /// before is read as it was meant.
    @Test func aLengthIsKeptAsItsSeconds() throws {
        let mute = services.mute()
        let request = mute.request("mail", .seconds(14_400))
        #expect(request == seconds(14_400))
        #expect(try mute.input(of: kept(request))?.1 == .seconds(14_400))
        let counted: AskAction<(String, Int), Never> = AskAction(
            id: "mute", title: "", systemImage: "", needs: .all(.thing("service"), .number("seconds", in: 0...1_000_000)), opens: .page)
        #expect(try mute.input(of: kept(counted.request("mail", 14_400)))?.1 == .seconds(14_400))
        for whole in [60, 86_399, 604_801, 2_592_000] {
            #expect(try mute.input(of: kept(mute.request("mail", .seconds(whole))))?.1 == .seconds(whole))
        }
    }

    @Test(arguments: [59, 2_592_001, -60, .nan, .infinity, -.infinity, 1e300])
    func aLengthOutsideItsRangeIsNotRead(_ number: Double) async {
        let mute = services.mute()
        #expect(mute.input(of: seconds(number)) == nil)
        #expect(await AskActionList { mute }.refusal(of: seconds(number))?.reason == .unreadable)
    }

    /// The ends are in, a part of a second included, which no number holds
    /// exactly.
    @Test func theEndsOfItsRangeAreIn() {
        let ends = (Duration.milliseconds(100), Duration.milliseconds(1_100))
        let mute = services.mute(for: .length("seconds", in: ends.0...ends.1))
        for end in [ends.0, ends.1] { #expect(mute.input(of: mute.request("mail", end))?.1 == end) }
    }

    @Test func aClosedListTakesItsOwnLengthsAlone() {
        let choices = [Duration.seconds(3_600), .seconds(14_400), .milliseconds(1_500)]
        let mute = services.mute(for: .length("seconds", oneOf: choices))
        for choice in choices { #expect(mute.input(of: mute.request("mail", choice))?.1 == choice) }
        #expect(mute.input(of: seconds(7_200)) == nil && mute.input(of: seconds(.nan)) == nil)
        #expect(mute.erased.needs.last?.kind == .lengthChoice(choices))
        #expect(services.mute().erased.needs.last?.kind == .length(.seconds(60)...(.seconds(2_592_000))))
        #expect(services.mute(for: .length("seconds", oneOf: [])).input(of: seconds(3_600)) == nil)
    }
}
