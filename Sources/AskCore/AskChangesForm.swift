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
nonisolated struct AskChangesForm: Sendable {
    /// The reader's, as the pick's.
    var locale: Locale?

    /// The most that are written, so that what is past the most a request is read
    /// for is known, and can be said.
    static let most = 6
    /// The most tokens the form may take: that many short sentences.
    static let maximumTokens = 300

    func form() throws -> AskForm {
        let root = DynamicGenerationSchema(name: "Request", properties: [
            .init(
                name: "changes", description: AskPickWords.changesGuide,
                schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), minimumElements: 1, maximumElements: Self.most)
            )
        ])
        return AskForm(
            instructions: [AskPrompt.localeLine(locale ?? .current), AskPickWords.changesInstructions].compactMap(\.self).joined(separator: "\n\n"),
            schema: try GenerationSchema(root: root, dependencies: []), maximumTokens: Self.maximumTokens
        )
    }

    /// The changes written there, or none where `request` asks for one alone, or
    /// where what was written isn't what it says.
    func read(_ content: GeneratedContent, of request: String) throws -> [String] {
        let written = try content.value([String].self, forProperty: "changes").map(Self.plain).filter { !$0.isEmpty }
        var changes: [String] = []
        for change in written where !changes.contains(where: { AskMatching.isTitle($0, named: change) }) { changes.append(change) }
        guard changes.count > 1, changes.allSatisfy({ Self.isSaid($0, in: request) }) else { return [] }
        return changes
    }

    /// `change` as a request of its own: on one line, and without the full stop of
    /// the sentence it was in.
    private static func plain(_ change: String) -> String {
        let line = change.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(line.reversed().drop { [".", "。", "।", ",", "、", ";"].contains($0) }.reversed())
    }

    /// Whether `change` is made of what `request` says: most of its letters are of
    /// words that are there. A few aren't, where a verb stands in another form once
    /// it is on its own, "verleih" for "verleihe", or a thing is named in place of
    /// "it".
    private static func isSaid(_ change: String, in request: String) -> Bool {
        // Two letters at a time in a script that sets no words apart.
        let words = AskMatching.words(of: change).flatMap { word in
            word.count > 2 && word.contains(where: AskScripts.writesWordsWithoutSpaces) ? zip(word, word.dropFirst()).map { "\($0)\($1)" } : [word]
        }
        guard !words.isEmpty else { return false }
        let said = words.filter { AskMatching.says($0, in: request) }
        return said.joined().count * 2 >= words.joined().count
    }
}

#endif
