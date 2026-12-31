#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels

/// One part of what the app can do, as the second reading of an order chooses
/// among them: a section of the app's list (`AskActionSection`), or what is
/// listed under none.
nonisolated struct AskActionPart: Sendable, Equatable {
    /// What the model writes for it. By its place, since a title is in the
    /// reader's language and an app needn't have named it otherwise.
    let id: String
    /// What it is told of it.
    let line: String
    /// The names of its actions, each once.
    let names: [String]
}

nonisolated extension AskChatActions {
    /// The fewest actions a request can be read as for a second reading to be
    /// worth its time ("Two readings of an order" in docs/ARCHITECTURE.md).
    static let fewestToReadTwice = 16

    /// The parts a second reading chooses among first, or none where an order
    /// is read once: the list is short, or has no two sections to tell apart.
    func parts(from fewest: Int = fewestToReadTwice) -> [AskActionPart] {
        guard names.count >= fewest else { return [] }
        let sections = AskActionSection.sections(of: offerable)
        guard sections.count > 1 else { return [] }
        return sections.enumerated().map { index, section in
            let names = section.actions.map(\.name).uniqued()
            return AskActionPart(id: "part_\(index + 1)", line: AskPickWords.line(for: section, named: names), names: names)
        }
    }
}

/// The generations that read an order a second time, another way: which part of
/// the app it is for, and then which of that part's few actions.
///
/// **One reading of a long list can't say how sure it is.** The model writes an
/// id as readily where it guessed. Two that go about it differently seldom make
/// the same mistake, so where both come to one action it is that one, and where
/// they don't, the reader is asked (`AskOrderDesk.weigh(_:_:of:)`). Two of the
/// same form would: the second repeats the first.
///
/// A question never comes here, since the first reading has told it by its first
/// field, so it costs no more than it does with one.
nonisolated struct AskPartPicker: Sendable {
    let actions: AskChatActions
    let parts: [AskActionPart]
    /// The reader's, as the pick's.
    var locale: Locale?

    /// The first step: an order or a question, once more, and which part of the
    /// app it is for.
    func partForm() throws -> AskForm {
        try form("Request", fields: [
            .init(
                name: "kind", description: AskPickWords.kindGuide(for: actions),
                schema: DynamicGenerationSchema(name: "Kind", anyOf: ["question", "order"])
            ),
            .init(name: "part", schema: DynamicGenerationSchema(name: "Part", anyOf: parts.map(\.id)))
        ], by: AskPickWords.partInstructions(for: parts), maximumTokens: 60) {
            (try? $0.value(String.self, forProperty: "kind")) == "question"
        }
    }

    /// The part chosen in that form, or nil where it read a question.
    func part(in content: GeneratedContent) throws -> AskActionPart? {
        guard try content.value(String.self, forProperty: "kind") != "question" else { return nil }
        let id = try content.value(String.self, forProperty: "part")
        return parts.first { $0.id == id }
    }

    /// The second step: which of `names`, the part's actions, and for what. What
    /// the app can't do is among them, as it is in the pick's own list.
    ///
    /// Where the two readings differ it is filled in once more, with all the
    /// actions neither came to: what the order is if it is for none of those.
    /// Only an order that isn't clear waits for that.
    func form(among names: [String]) throws -> AskForm {
        let ids = ([AskPickWords.none] + names + actions.uncovered.map(\.id) + [AskPickWords.undo, AskPickWords.undoAll]).uniqued()
        return try form("Request", fields: [
            .init(name: "action", schema: DynamicGenerationSchema(name: "Action", anyOf: ids)),
            .init(name: "thing", description: AskPickWords.thingGuide, schema: DynamicGenerationSchema(type: String.self))
        ], by: AskPickWords.pickInstructions(for: actions, among: names, afterAsking: false), maximumTokens: 100)
    }

    /// The filled-in form as a pick, `isFirstOfSeveral` being the pick's to say.
    func read(_ content: GeneratedContent, isFirstOfSeveral: Bool) throws -> AskPick {
        let action = try content.value(String.self, forProperty: "action")
        return AskPick(
            kind: .order(action == AskPickWords.none ? nil : action),
            thing: try content.value(String.self, forProperty: "thing").trimmingCharacters(in: .whitespacesAndNewlines),
            isFirstOfSeveral: isFirstOfSeveral
        )
    }

    private func form(
        _ name: String, fields: [DynamicGenerationSchema.Property], by instructions: String, maximumTokens: Int,
        isEnough: @escaping @Sendable (GeneratedContent) -> Bool = { _ in false }
    ) throws -> AskForm {
        AskForm(
            instructions: [AskPrompt.localeLine(locale ?? .current), instructions].compactMap(\.self).joined(separator: "\n\n"),
            schema: try GenerationSchema(root: DynamicGenerationSchema(name: name, properties: fields), dependencies: []),
            maximumTokens: maximumTokens, isEnough: isEnough
        )
    }
}

#endif
