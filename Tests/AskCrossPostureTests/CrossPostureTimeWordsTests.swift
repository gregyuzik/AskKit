#if canImport(FoundationModels) && !os(tvOS)

import AskCore
import Foundation
import FoundationModels
import Testing

// MARK: - The guide's sample

// docs/ADOPTING.md's "The rules for tools" shows this code, so the two change
// together. Built here with none of the package's settings, as a host's target
// may be.

@Generable
nonisolated struct QuietHoursRequest {
    @Guide(description: "The hours the user names, in the user's own words")
    var hours: String
}

/// `set_quiet_hours`: offers to hold reminders back for part of the day.
nonisolated struct SetQuietHours: Tool {
    let name = "set_quiet_hours"
    let description = "Offers to hold reminders back during the hours the user names."

    let context: AskToolContext<Book>
    let words: AskTimeWords

    @concurrent func call(arguments: QuietHoursRequest) async throws -> String {
        await context.withToolCall { _ in
            switch words.hours(in: arguments.hours) {
            case .said(.span(let from, let until)):
                let quiet = QuietHours(from: from, until: until)
                let said = await context.offer {
                    try AskProposal(title: quiet.title, actionLabel: "Set", payload: quiet)
                }
                return (said, report: nil)
            case .unclear:
                return ("Nothing was offered. Ask the user if they mean morning or evening hours.", report: nil)
            default:
                return ("Nothing was offered. Ask the user from when until when.", report: nil)
            }
        }
    }
}

// What the guide leaves out.

/// The app's own hours, in minutes after midnight.
nonisolated struct QuietHours: Codable, Equatable {
    var from: Int
    var until: Int

    init(from: AskClockTime, until: AskClockTime) {
        self.from = from.hour * 60 + from.minute
        self.until = until.hour * 60 + until.minute
    }

    var title: String { "Quiet Hours" }
}

// MARK: - The tests

/// `AskTimeWords` as a host without the posture calls it, off the main actor.
@Suite(.timeLimit(.minutes(1))) struct CrossPostureTimeWordsTests {
    private func words() throws -> AskTimeWords {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        return AskTimeWords(calendar: calendar)
    }

    @Test(arguments: [
        ("between 10pm and 7am", true), ("from 10 to 7", false), ("after 9 pm", false), ("at night", false)
    ])
    func theGuidesToolOffersOnlyHoursItCanTell(hours: String, isOffered: Bool) async throws {
        let context = AskToolContext<Book>(
            collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true
        )
        let tool = SetQuietHours(context: context, words: try words())
        let said = try await tool.call(arguments: QuietHoursRequest(hours: hours))
        #expect((said == AskProposal.modelReceipt) == isOffered)
        let proposal = await context.collector.turnProposal
        #expect((proposal != nil) == isOffered)
        guard let ten = AskClockTime(hour: 22), let seven = AskClockTime(hour: 7), isOffered else { return }
        #expect(proposal?.payload(as: QuietHours.self) == QuietHours(from: ten, until: seven))
    }

    @Test @concurrent func everyReadingIsAValueAnyActorCanUse() async throws {
        let words = try words()
        // January 13, 2027, a Wednesday, at noon in New York.
        let now = try Date("2027-01-13T17:00:00Z", strategy: .iso8601)
        #expect(words.calendar.timeZone.identifier == "America/New_York")

        #expect(words.day(in: "next Saturday") == .said(.weekday(.saturday, .next)))
        #expect(words.day(in: "tomorrow") == .said(.tomorrow))
        #expect(Set([AskNamedDay.yesterday, .today, .tomorrow, .weekend(.coming)]).count == 4)
        #expect(words.day(in: "January 3, 2027") == .said(.date(DateComponents(year: 2027, month: 1, day: 3))))
        #expect(words.partOfDay(in: "in the evening") == .said(.evening))

        let noon = try #require(AskClockTime(hour: 12))
        #expect(words.hours(in: "until noon") == .said(.until(noon)))
        #expect(words.hours(in: "a walk") == .notSaid)
        #expect(words.hours(in: "after 9").readings.count == 2)
        #expect(words.length(in: "half an hour") == .said(DateComponents(minute: 30)))
        #expect(words.duration(in: "half an hour", now: now) == .said(.seconds(1_800)))

        let tomorrow = try #require(words.date(in: "tomorrow", now: now).readings.first)
        #expect(words.date(of: .tomorrow, now: now) == .said(tomorrow))
        #expect(tomorrow.duration == 86_400)
        // Both of a Wednesday's "next Saturday".
        #expect(Set(words.date(in: "next Saturday", now: now).readings).count == 2)
    }

    /// The open enums, as a host switches over them.
    @Test func theOpenOnesTakeAnUnknownDefault() throws {
        guard case .said(let hours) = try words().hours(in: "10 pm to 7 am") else {
            Issue.record("not read")
            return
        }
        let text = switch hours {
        case .at(let time): "\(time.hour)"
        case .span(let from, let until): "\(from.hour)-\(until.hour)"
        case .after(let time), .until(let time): "\(time.hour)"
        @unknown default: "later"
        }
        #expect(text == "22-7")
    }
}

#endif
