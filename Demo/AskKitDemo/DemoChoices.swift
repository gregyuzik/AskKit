import Foundation

import AskActions
import AskUI
import SwiftUI

/// What the reader has set about their things: a rating, a note, what stays
/// out of the picks, the bag, and the library's own settings. The actions
/// change it (`DemoLibraryActions`), and the settings card lists it
/// (`DemoChoicesSection`). Kept between launches as the loans are (`DemoLoans`).
@Observable
final class DemoChoices {
    nonisolated struct Values: Codable, Sendable {
        /// By the thing's id, as the notes and the rests are.
        var ratings: [String: Int] = [:]
        var notes: [String: String] = [:]
        /// Until when a thing stays out of the picks.
        var rests: [String: Date] = [:]
        var bag: [String] = []
        var order = Order.year
        var dailyPick = false
        var quietHours: AskHours?
        // Optional, so what was saved before the library had them reads.
        var pickTime: AskClockTime?
        var loanLength: Duration?
        private var purchasesByThing: [String: Purchase]?
        var libraryName: String?
        private var occasionsByThing: [String: [Occasion]]?
        private var shelvesMade: [Shelf]?
        private var detailsByThing: [String: [String: String]]?

        var purchases: [String: Purchase] {
            get { purchasesByThing ?? [:] }
            set { purchasesByThing = newValue }
        }

        /// What each thing is good for, by its id.
        var occasions: [String: [Occasion]] {
            get { occasionsByThing ?? [:] }
            set { occasionsByThing = newValue }
        }

        /// One detail of one thing. Some were there before the reader wrote any.
        subscript(detail: Detail, of thing: String) -> String? {
            get { (detailsByThing ?? Detail.first)[thing]?[detail.rawValue] }
            set {
                var details = detailsByThing ?? Detail.first
                details[thing, default: [:]][detail.rawValue] = newValue
                detailsByThing = details
            }
        }

        var shelves: [Shelf] {
            get { shelvesMade ?? [] }
            set { shelvesMade = newValue }
        }
    }

    /// When something was bought, and where.
    nonisolated struct Purchase: Codable, Equatable, Sendable {
        let day: AskDay
        let shop: String?
    }

    /// A shelf for the things of one year.
    nonisolated struct Shelf: Codable, Equatable, Sendable {
        let name: String
        let year: Year

        nonisolated struct Year: RawRepresentable, Codable, Equatable, Sendable {
            let rawValue: Int

            static let all = (1950 ... 2019).map(Year.init)

            var name: String { String(rawValue) }
        }
    }

    nonisolated static let usualPickTime: AskClockTime = {
        guard let nine = AskClockTime(hour: 9) else { preconditionFailure("every clock shows nine") }
        return nine
    }()
    nonisolated static let loanLengths: [Duration] = [.seconds(7 * 86_400), .seconds(14 * 86_400), .seconds(28 * 86_400)]

    /// What can be written down of a thing, each by itself.
    nonisolated enum Detail: String, Codable, Sendable, CaseIterable {
        case place, source, dedication

        var name: String {
            switch self {
            case .place: "Where it is kept"
            case .source: "Where it came from"
            case .dedication: "What is written in it"
            }
        }

        /// What is known of the things before anyone writes more, by their ids.
        static let first = ["b6": [place.rawValue: "The shelf in the hall", source.rawValue: "A market in Hay"]]
    }

    nonisolated enum Occasion: String, Codable, Sendable, CaseIterable {
        case trip, evening, guests, gift

        var name: String {
            switch self {
            case .trip: "A trip"
            case .evening: "A quiet evening"
            case .guests: "Guests"
            case .gift: "A gift"
            }
        }
    }

    nonisolated enum Order: String, Codable, Sendable, CaseIterable {
        case year, title, kind

        var name: String {
            switch self {
            case .year: "By Year"
            case .title: "By Title"
            case .kind: "By Kind"
            }
        }
    }

    private(set) var values: Values

    @ObservationIgnored private let defaults: UserDefaults?

    static let defaultsKey = "demo.choices"

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        values = defaults?.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode(Values.self, from: $0) } ?? Values()
    }

    /// Set one of them, and return what puts it back.
    @discardableResult
    func set<Value: Codable & Equatable & Sendable>(_ part: WritableKeyPath<Values, Value>, to value: Value) -> AskRewrite<Value> {
        defer {
            values[keyPath: part] = value
            defaults?.set(try? JSONEncoder().encode(values), forKey: Self.defaultsKey)
        }
        return AskRewrite(before: values[keyPath: part], after: value)
    }

    /// Put `part` back as it was before `change`, unless it has been set since.
    func undo<Value: Codable & Equatable & Sendable>(_ change: AskRewrite<Value>, of part: WritableKeyPath<Values, Value>) -> AskUndoOutcome {
        change.putBack(over: values[keyPath: part]) { set(part, to: $0) }
    }
}

/// One thing's rating, note or rest as it was, and as an action left it.
nonisolated struct DemoThingChange<Value: Codable & Equatable & Sendable>: Codable, Sendable {
    let thing: String
    let value: AskRewrite<Value?>
}

/// One detail of one thing as it was, and as an action left it.
nonisolated struct DemoDetailChange: Codable, Sendable {
    let thing: String
    let detail: DemoChoices.Detail
    let value: AskRewrite<String?>
}

/// What the chat's cards have set, where a host's own screens would show it.
struct DemoChoicesSection: View {
    let choices: DemoChoices

    var body: some View {
        Section {
            let lines = lines
            if lines.isEmpty {
                Text(verbatim: "Nothing yet. Ask to rate something, or to turn the daily pick on.")
                    .askDeemphasizedText()
            } else {
                ForEach(lines, id: \.self) { Text(verbatim: $0) }
            }
        } header: {
            Text(verbatim: "Set in the Chat")
        }
    }

    private typealias Detail = DemoChoices.Detail

    private var lines: [String] {
        let values = choices.values
        func each<Value>(_ part: [String: Value], _ line: (String, Value) -> String) -> [String] {
            DemoRow.all.compactMap { row in part[row.id].map { line(row.title, $0) } }
        }
        let details = DemoRow.all.flatMap { row in
            Detail.allCases.compactMap { detail in
                let text = values[detail, of: row.id]
                guard text != Detail.first[row.id]?[detail.rawValue] else { return String?.none }
                return "\(row.title), \(detail.name.lowercased()): \(text ?? "nothing")"
            }
        }
        return details + each(values.ratings) { "\($0): \($1) of 5" } + each(values.notes) { "\($0): “\($1)”" }
            + each(values.purchases) { "\($0), bought on \($1.day.shown)" }
            + each(values.occasions) { "\($0) is good for \($1.map { $0.name.lowercased() }.formatted(.list(type: .and)))" }
            + each(values.rests) { "\($0) rests until \($1.formatted(date: .abbreviated, time: .omitted))" }
            + (values.bag.isEmpty ? [] : ["In the bag: " + values.bag.compactMap { DemoRow.withID($0)?.title }.formatted(.list(type: .and))])
            + (values.libraryName.map { ["The library is called \($0)"] } ?? []) + values.shelves.map { "Shelf for \($0.year.name): \($0.name)" }
            + (values.order == .year ? [] : ["Sorted \(values.order.name.lowercased())"]) + (values.dailyPick ? ["A pick every day"] : [])
            + (values.quietHours.map { ["Quiet from \($0.from.shown) to \($0.until.shown)"] } ?? [])
            + (values.pickTime.map { ["The daily pick at \($0.shown)"] } ?? [])
            + (values.loanLength.map { ["Loans of \($0.formatted(.units(allowed: [.weeks], width: .wide)))"] } ?? [])
    }
}
