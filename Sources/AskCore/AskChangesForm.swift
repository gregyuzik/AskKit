#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels

/// The generation that writes out each change a request asks for, as a request of
/// its own (`AskChatActions.readsSeveral`).
///
/// **Only where the pick has a reason for it** (`AskOrderTaker.mayAskForSeveral(_:_:)`),
/// so an order for one change, a question and a request that only sounds like two
/// never wait for it. The reason is what the model chose or what the app's lookup
/// found, and no word of any language: "and" is in "Simon and Garfunkel" too.
///
/// **The model writes them, and code only checks that they are the reader's.** What
/// two changes share has to be said of each, "for an hour" or who to, and where
/// one ends and the next begins is grammar.
///
/// **One action on two things has a field for each.** Where the pick took the order
/// to be about both ("leave Rumours and Blue out for two weeks"), how many there are
/// is settled, and asked for a list the model gave it back whole more often.
///
/// **Not on main, since it tells parts too badly.** Asked of a few dozen requests
/// for two or three changes in English, German and Japanese that nothing was tuned
/// on, over the demo's library, the on-device model lost or made up a part in more
/// than one of four, and a few of sixty requests for one change were taken apart.
/// Questions never were, and a request with no reason to ask paid nothing.
///
/// What it would need: a model that writes each part in the reader's own words,
/// without leaving one out, changing its verb or misspelling a name, and that isn't
/// refused by the guardrails for two plain orders in one sentence; a kind form that
/// takes "rate this five stars and that two" for an order and no question; and a
/// sign of the second change where neither the pick nor a name has one, as in "give
/// it four stars and leave it out for a month". Two readings that differ are no
/// such sign: that is what took most of the single requests apart.
nonisolated struct AskChangesForm: Sendable {
    /// The reader's, as the pick's.
    var locale: Locale?
    /// What the request names.
    var named = AskOrderDesk.NamedThings()

    /// The most that are written, so that what is past the most a request is read
    /// for is known, and can be said.
    static let most = 6
    /// The most tokens the form may take: that many short sentences.
    static let maximumTokens = 300

    /// The names of the fields for one thing each, or none where it is a list.
    private var fields: [String] { named.both.prefix(Self.most).indices.map { "request_\($0 + 1)" } }

    func form() throws -> AskForm {
        let isForEach = !named.both.isEmpty
        let root = DynamicGenerationSchema(name: "Request", properties: isForEach ? zip(fields, named.both).map { field, thing in
            .init(
                name: field, description: AskPickWords.changeGuide(for: AskPrompt.clamp(thing.title, AskPrompt.shortClamp)),
                schema: DynamicGenerationSchema(type: String.self)
            )
        } : [
            .init(
                name: "count", description: AskPickWords.changesCountGuide(takesSeveral: !named.together.isEmpty),
                schema: DynamicGenerationSchema(type: Int.self, guides: [.range(1...Self.most)])
            ),
            .init(
                name: "changes", description: AskPickWords.changesGuide,
                schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), minimumElements: 1, maximumElements: Self.most)
            )
        ])
        return AskForm(
            instructions: [AskPrompt.localeLine(locale ?? .current), isForEach ? AskPickWords.changeOfEachInstructions : AskPickWords.changesInstructions]
                .compactMap(\.self).joined(separator: "\n\n"),
            schema: try GenerationSchema(root: root, dependencies: []), maximumTokens: Self.maximumTokens
        )
    }

    /// What came of it.
    enum Written: Equatable {
        /// The request asks for one change.
        case one
        /// A request for each.
        case several([String])
        /// It asks for several, and what was written isn't what it says: words that
        /// aren't in it, a thing it names in none of them, or two in one where an
        /// order is for one.
        case unclear
    }

    func read(_ content: GeneratedContent, of request: String) throws -> Written {
        let fields = fields
        let written = try fields.isEmpty ? content.value([String].self, forProperty: "changes") : fields.map { try content.value(String.self, forProperty: $0) }
        return read(written, of: request)
    }

    /// The request itself is the first of them where its order is for several
    /// things, which go on one card: the form has one for each as readily, and what
    /// is asked of anything else comes after it.
    func read(_ written: [String], of request: String) -> Written {
        let written = written.map(Self.plain).filter { !$0.isEmpty }
        var changes: [String] = []
        for change in written where !changes.contains(where: { AskMatching.isTitle($0, named: change) }) { changes.append(change) }
        guard changes.count > 1 else { return .one }
        var titles = changes.map { Set(AskMatching.named(in: $0, among: named.things).map(\.title)) }
        let together = Set(named.together.map(\.title)), single = Set(named.single.map(\.title))
        // "Go ahead and…" is no thing to miss.
        let needed = named.things.map(\.title).filter { AskMatching.writes($0, in: request) }
        if !together.isEmpty {
            let others = zip(titles, changes).filter { together.isDisjoint(with: $0.0) }
            guard !others.isEmpty else { return together.isSuperset(of: needed) ? .one : .unclear }
            (titles, changes) = ([together] + others.map(\.0), [request] + others.map(\.1))
        }
        guard changes.allSatisfy({ isSaid($0, in: request) }), needed.allSatisfy({ title in titles.contains { $0.contains(title) } }),
              titles.allSatisfy({ $0.intersection(single).count < 2 }) else { return .unclear }
        // In the order they were asked for, where that can be told: now and then the
        // model has the last one first.
        let places = titles.compactMap { titles in named.things.firstIndex { titles.contains($0.title) } }
        guard places.count == changes.count else { return .several(changes) }
        return .several(zip(places, changes).enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1))
    }

    /// `change` as a request of its own: on one line, and without the full stop of
    /// the sentence it was in.
    private static func plain(_ change: String) -> String {
        let line = change.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(line.reversed().drop { [".", "。", "।", ",", "、", ";"].contains($0) }.reversed())
    }

    /// Whether `change` is made of what `request` says: of its letters beside the
    /// things it names, most are of words that are there. A few aren't, where a verb
    /// stands in another form once it is on its own, "verleih" for "verleihe". The
    /// things count for nothing: a title can be longer than all that was made up
    /// around it, and alone it asks for nothing.
    private func isSaid(_ change: String, in request: String) -> Bool {
        let bare = named.things.reduce(change) { AskMatching.leavingOut($1.title, onceOf: $0) }
        // Two letters at a time in a script that sets no words apart.
        let words = AskMatching.words(of: bare).flatMap { word in
            word.count > 2 && word.contains(where: AskScripts.writesWordsWithoutSpaces) ? zip(word, word.dropFirst()).map { "\($0)\($1)" } : [word]
        }
        guard !words.isEmpty else { return false }
        let said = words.filter { AskMatching.says($0, in: request) }
        return said.joined().count * 2 >= words.joined().count
    }
}

#endif
