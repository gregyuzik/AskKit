@testable import AskActions
import Foundation
import Testing

/// A request as it is saved, and what of it an action takes.
struct AskActionRequestTests {
    private let shelf = Shelf()

    private func request(_ json: String) throws -> AskActionRequest {
        try JSONDecoder().decode(AskActionRequest.self, from: Data(json.utf8))
    }

    // MARK: On disk

    /// What a saved chat holds. A change to this breaks every card saved
    /// before it.
    @Test func aRequestIsSavedAsItsActionAndItsValuesByName() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let saved = try #require(String(bytes: encoder.encode(shelf.lend.request("dune", "Ana")), encoding: .utf8))
        #expect(saved == #"{"action":"lend","kind":"action","values":{"book":"dune","borrower":"Ana"}}"#)
        #expect(try request(saved) == shelf.lend.request("dune", "Ana"))
    }

    @Test func eachKindOfValueComesBackAsItWas() throws {
        let need = AskNeed<((Bool, Int, Double), (AskDay, AskHours.Time, AskHours))>.all(
            .all(.onOff(), .number("stars", in: 1...5), .number("price", in: 0...1_000)),
            .all(.day("day"), .time("time"), .hours("hours"))
        )
        let action = AskAction(id: "all", title: "All", systemImage: "star", needs: need, opens: .page)
        let day = try #require(AskDay(year: 2027, month: 2, day: 28))
        let time = try #require(AskHours.Time(hour: 7, minute: 5))
        let night = try AskHours(from: #require(AskHours.Time(hour: 22)), to: #require(AskHours.Time(hour: 6, minute: 30)))
        let request = action.request((true, 4, 19.5), (day, time, night))
        #expect(request.values == [
            "on": .flag(true), "stars": .number(4), "price": .number(19.5), "day": .text("2027-02-28"),
            "time": .text("07:05"), "hours": .text("22:00-06:30")
        ])
        let read = try #require(action.input(of: kept(request)))
        #expect(read.0 == (true, 4, 19.5))
        #expect(read.1 == (day, time, night))
    }

    @Test func thingsKeepTheirOrderAndTheirOwnKindOfID() throws {
        let ids = [UUID(), UUID()]
        let action = AskAction(
            id: "wear", title: "Wear", systemImage: "tshirt", needs: AskNeed<[UUID]>.things("garment", upTo: 2), opens: .page)
        #expect(action.request(ids).values == ["garment": .list(ids.map(\.uuidString))])
        #expect(try action.input(of: kept(action.request(ids))) == ids)
        #expect(action.input(of: action.request([])) == nil)
        #expect(action.input(of: action.request(ids + [UUID()])) == nil)
        #expect(action.input(of: AskActionRequest(action: "wear", values: ["garment": .list(["dune"])])) == nil)
    }

    @Test func anAbsentOptionalValueIsReadAsNone() throws {
        let action = AskAction(
            id: "remind", title: "Remind", systemImage: "bell", needs: .all(.text("what"), .optional(.text("when"))), opens: .page)
        #expect(action.request("water", nil).values == ["what": .text("water")])
        let plain = try #require(action.input(of: action.request("water", nil)))
        #expect(plain == ("water", nil))
        let timed = try #require(action.input(of: action.request("water", "at six")))
        #expect(timed == ("water", "at six"))
        // There, and not one it can take: not the same as absent.
        #expect(action.input(of: AskActionRequest(action: "remind", values: ["what": .text("water"), "when": .flag(true)])) == nil)
    }

    // MARK: Whose it is

    /// An app has other payloads, and each is tried against a card in turn.
    @Test(arguments: [
        #"{"kind":"setting","setting":"daily","on":true}"#,
        #"{"action":"lend","values":{"book":"dune","borrower":"Ana"}}"#,
        #"{"kind":"action","values":{}}"#,
        #"{"kind":"action","action":"lend"}"#,
        #""dune""#
    ])
    func nothingElseReadsAsARequest(_ json: String) {
        #expect(throws: DecodingError.self) { try request(json) }
    }

    @Test func noOtherActionTakesARequest() {
        let other = AskAction(
            id: "return", title: "Return", systemImage: "book", needs: .all(.thing("book"), .text("borrower")),
            change: { (_: String, _: String) in .unchanged("") }, undo: { (_: Shelf.Loan) in .undone })
        #expect(other.input(of: shelf.lend.request("dune", "Ana")) == nil)
        #expect(shelf.statistics.input(of: AskActionRequest(action: "statistics")) != nil)
        #expect(shelf.statistics.input(of: AskActionRequest(action: "stats")) == nil)
    }

    // MARK: What doesn't fit

    /// Whole or not at all: a value the action doesn't know can change what
    /// was asked for.
    @Test(arguments: [
        ["book": .text("dune")],
        ["book": .text("dune"), "borrower": .number(1)],
        ["book": .list(["dune"]), "borrower": .text("Ana")],
        ["book": .text("dune"), "borrower": .text("Ana"), "until": .text("2027-01-03")],
        ["book": .text("dune"), "borrower": .text("A name of over twenty")]
    ] as [[String: AskActionValue]])
    func aRequestThatDoesNotFitIsNotRead(_ values: [String: AskActionValue]) async {
        let request = AskActionRequest(action: "lend", values: values)
        #expect(shelf.lend.input(of: request) == nil)
        await #expect(throws: AskActionFailure(.unreadable)) { try await shelf.actions.run(request) }
        #expect(shelf.books["dune"]?.borrower == nil)
    }

    @Test func aChoiceIsOneOfItsList() {
        #expect(shelf.pickTheme.input(of: AskActionRequest(action: "theme", values: ["theme": .text("night")])) == .night)
        #expect(shelf.pickTheme.input(of: AskActionRequest(action: "theme", values: ["theme": .text("sepia")])) == nil)
    }

    @Test(arguments: [0, 6, 2.5, .infinity, .nan, 1e300])
    func aWholeNumberIsWholeAndInItsRange(_ number: Double) {
        let rate = AskAction(id: "rate", title: "", systemImage: "", needs: AskNeed<Int>.number("stars", in: 1...5), opens: .page)
        #expect(rate.input(of: AskActionRequest(action: "rate", values: ["stars": .number(number)])) == nil)
    }

    @Test(arguments: ["2027-02-29", "2027-2-28", "27-02-28", "2027-02-28T00:00", "", "2027-13-01", "-027-02-28", "+027-02-28"])
    func aDayThatIsNotOneIsNotRead(_ text: String) {
        #expect(AskDay(text) == nil)
    }

    @Test(arguments: ["24:00", "7:05", "07:60", "0705", "07:05:00", "-1:05", "+7:05", ""])
    func aTimeThatIsNotOneIsNotRead(_ text: String) {
        #expect(AskHours.Time(text) == nil)
        #expect(AskHours(text + "-07:00") == nil)
    }

    /// A day is the reader's, whichever calendar and time zone they are in.
    @Test func aDayIsTheOneItsDateFallsOn() throws {
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo")), la = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let late = Date(timeIntervalSince1970: 1_798_729_200) // 2026-12-31 15:00 UTC
        #expect(AskDay(late, in: tokyo) == AskDay(year: 2027, month: 1, day: 1))
        #expect(AskDay(late, in: la) == AskDay(year: 2026, month: 12, day: 31))
        let start = try #require(AskDay(late, in: tokyo).start(in: tokyo))
        #expect(start == late)
    }
}
