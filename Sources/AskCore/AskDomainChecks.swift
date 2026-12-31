#if canImport(FoundationModels) && !os(tvOS)

import FoundationModels
import Synchronization

/// The engine's lines said once a process, whichever engine meets them
/// first: lines about the domain's words or the model's count of them, the
/// same for every engine and session the process builds, so a host's console
/// and the faults its smoke runs read carry each once, not once a session.
/// Not on `AskEngine`, which, being generic, can hold no static state.
nonisolated enum AskOncePerProcess {
    /// A line said once a process.
    enum Line: Hashable {
        /// Instructions past Apple's three paragraphs, a domain mistake.
        case longInstructions
        /// An on-device session's counted fixed cost past
        /// `AskContinuation.onDeviceSessionCost`, an advisory.
        case largeFixedCost
    }

    private static let said = Mutex<Set<Line>>([])

    /// Whether `line` is said here for the first time in the process, so the
    /// caller says it: true once, and false after.
    static func first(_ line: Line) -> Bool {
        said.withLock { $0.insert(line).inserted }
    }
}

/// The checks an engine makes of its domain, each for a mistake that is a bug
/// in the host's code and that nothing else says: as the engine is built
/// (`checkVocabulary(of:)`), and as each session is, since only then does it
/// hold the tools and the instructions (`checkTools(_:on:)` and
/// `checkInstructions(_:of:selection:tier:isConversation:)`). Each mistake is
/// said once an engine, or once a process where it says so.
nonisolated final class AskDomainChecks: Sendable {
    /// What was said, so nothing is twice.
    private struct Said {
        /// The first tool group of an on-device session past Apple's five.
        var tooManyTools = false
        /// The on-device tool groups the limit has left out, each by its
        /// tools' names: a conversation's session and a standalone one leave
        /// out different groups.
        var skippedGroups: Set<[String]> = []
        /// A session's instructions or prompt prefix naming a tool it lacks.
        var lackingTool = false
    }

    private let mistake: AskDomainMistakeLog
    private let said = Mutex(Said())

    init(_ mistake: AskDomainMistakeLog) {
        self.mistake = mistake
    }

    /// The mistakes the domain's own words show, with no session built.
    func checkVocabulary<Domain: AskDomain>(of setup: AskEngineSetup<Domain>) {
        let (domain, grounding) = (setup.domain, setup.grounding)
        // A kind the shared vocabulary doesn't contain is a typo, and its cost
        // is silent: `normalizedKind` maps the model's correct answer to
        // `other`, so the kind no longer decides whether a count shows tiles
        // (house rule 7), and nothing else says so.
        let strangers = AskQuestionKind.unrecognized(in: domain.questionKinds)
        if !strangers.isEmpty {
            mistake("questionKinds not in the schema vocabulary: \(strangers.map(\.rawValue).joined(separator: ", "))")
        }
        // The same silence for "Another pick". An answer's kind is one of
        // `questionKinds`, a superlative read as a pick where only `pick` is
        // listed, or `other` for any the model gave outside them: a rerollable
        // kind that isn't among them, or a typo of one, is never offered it.
        let unreachable = domain.rerollableKinds.subtracting(domain.questionKinds + [AskQuestionKind.other])
        if !unreachable.isEmpty {
            mistake(
                "rerollableKinds not in questionKinds, never offered Another pick: \(unreachable.map(\.rawValue).sorted().joined(separator: ", "))"
            )
        }
        // And all of them under the prose shape, whose answers the model
        // writes with no kind of its own and no tiles, and "Another pick" is
        // offered only for tiles.
        if setup.replyShape == .prose, !domain.rerollableKinds.isEmpty {
            mistake(
                "rerollableKinds under replyShape .prose — no answer the model writes has a question kind or tiles, so none offers Another pick"
            )
        }
        // And a domain with no search under the grounded retry, which a
        // domain that retrieves has: it plans `SearchArguments` and runs
        // `search`. With `AskNoSearchArguments` there is nothing to plan, so no
        // planner is asked, and the default search throws, so an answer on a
        // fresh session that calls no tool fails all the same, as under
        // `.toolCall`. Under the other policies there is no retry to reach it.
        if grounding == .retrieval, Domain.SearchArguments.self == AskNoSearchArguments.self {
            mistake("SearchArguments is AskNoSearchArguments under the grounded retry — a first answer that calls no tool has no search to plan, and the default search(_:context:) fails it as ungrounded")
        }
        // And a domain that doesn't retrieve with words for the nothing-to-ask
        // screen, whose presence is what asks for it: copy often left behind
        // from `.retrieval`. With the default overview, `.empty`, every reader
        // would get that screen. A domain that retrieves and gives none gets
        // the ready screen for an empty overview, which is a choice it states
        // by leaving the copy out, not a mistake.
        if grounding != .retrieval, domain.brand.nothingToAskCopy != nil {
            mistake("brand.nothingToAskCopy is set and grounding is \(grounding.rawValue) — an empty overview shows the nothing-to-ask first screen to a domain that doesn't retrieve")
        }
        // And an action the chat was given that no request can reach, which
        // nothing else says: the reader is told that it can't be done.
        for wrong in domain.chatActions?.mistakes ?? [] { mistake("chatActions: \(wrong)") }
    }

    /// The domain mistakes of Apple's on-device tool limit, said where the
    /// tools exist and never by building them at init: "Managing the context
    /// window", *Use tool calling efficiently*: "Provide no more than three to
    /// five tools per request." Every tool's definition rides the session's
    /// prefix, and AskKit's on-device window figures were measured with ten
    /// tools taking 1,898 of 8,192 tokens
    /// (`AskContinuation.onDeviceSessionCost`). The first group stays whole
    /// whatever its size, which keeps a domain that lists its tools in
    /// `makeTools(_:)` as it was, so past five it is a warning; a later group
    /// that would pass five was left out (`AskToolGroup.selection`), and is
    /// said once an engine for each group.
    func checkTools(_ selection: AskToolSelection, on tier: AskTier) {
        guard tier == .onDevice else { return }
        let limit = AskToolGroup.onDeviceToolLimit
        let apple = "past Apple's \"no more than three to five tools per request\""
        if let first = selection.kept.first, first.tools.count > limit, isFirst(\.tooManyTools) {
            if first.wrapsMakeTools {
                mistake(
                    "makeTools gave \(first.tools.count) tools for an on-device session, \(apple): each one's definition takes window from every turn"
                )
            } else {
                mistake(
                    "toolGroups' first group, \(Self.list(first.tools.map(\.name))), has \(first.tools.count) tools for an on-device session, \(apple): each one's definition takes window from every turn, and the first group is kept whole"
                )
            }
        }
        for group in selection.skipped {
            let names = group.tools.map(\.name)
            guard said.withLock({ $0.skippedGroups.insert(names).inserted }) else { continue }
            mistake(
                "toolGroups' group of \(Self.list(names)) would take an on-device session \(apple), so it was left out, its sentence with it"
            )
        }
    }

    /// What a session's instructions say, checked once they are written, on
    /// either tier, each a domain mistake: where the domain's own
    /// instructions or `promptPrefix` name a tool the session lacks, once an
    /// engine; and where the instructions run past Apple's three paragraphs,
    /// once a process. `text` is the domain's instructions ended with the
    /// kept groups' sentences, without AskKit's locale and language
    /// sentences (`AskPrompt.instructions`), which no domain can shorten.
    func checkInstructions(
        _ text: String, of domain: some AskDomain, selection: AskToolSelection, tier: AskTier, isConversation: Bool
    ) {
        let session = (tier == .onDevice ? "an on-device session" : "a Private Cloud Compute session")
            + (isConversation ? "" : " outside a conversation")
        if !selection.lacking.isEmpty, !said.withLock({ $0.lackingTool }) {
            // A sentence naming a tool the session doesn't hold is not a
            // spare sentence: the model calls it, the runtime has no such
            // tool, and the turn spends its budget failing.
            let found = [("instructions", text), ("promptPrefix", domain.promptPrefix)].compactMap { place, words in
                let named = selection.lacking.filter { AskToolGroup.names($0, in: words) }
                return named.isEmpty ? nil : "\(place) name \(Self.list(named))"
            }
            if !found.isEmpty, isFirst(\.lackingTool) {
                mistake(
                    "\(found.joined(separator: " and ")), which \(session) lacks: the model calls a tool it isn't given, and the turn spends its budget failing",
                    for: .missingTool
                )
            }
        }
        // "Managing the context window", *Write concise prompts and
        // instructions*: "Reduce prompts to no more than three paragraphs in
        // length", a ceiling, not a target (house rule 3). Apple's guidance
        // names no tier, and on Private Cloud Compute long instructions were
        // measured keeping the model from its search, so both are held to it.
        // Once a process (`AskOncePerProcess`).
        let paragraphs = AskToolGroup.paragraphCount(text)
        if paragraphs > 3, AskOncePerProcess.first(.longInstructions) {
            mistake(
                "instructions for \(session) run to \(paragraphs) paragraphs, past Apple's \"Reduce prompts to no more than three paragraphs in length\": long instructions drown the one that matters (house rule 3)"
            )
        }
    }

    /// Whether `line` is said here for the first time, so the caller says it.
    private func isFirst(_ line: WritableKeyPath<Said, Bool>) -> Bool {
        said.withLock { said in
            defer { said[keyPath: line] = true }
            return !said[keyPath: line]
        }
    }

    /// `names` as a log line lists them: comma-separated, in order.
    private static func list(_ names: [String]) -> String {
        names.isEmpty ? "no tools" : names.joined(separator: ", ")
    }
}

#endif
