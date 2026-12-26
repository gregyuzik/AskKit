#if canImport(FoundationModels) && !os(tvOS)

import FoundationModels

/// What AskKit reads from a transcript's entries and writes into them, for
/// whichever session holds them: a seed's entries, and the tool calls of a
/// generation. `AppleAskSession` writes and reads its own transcript with it,
/// and the engine counts the calls in the entries a session hands it
/// (`AskSession.newestToolEntries()`) and renders the exchanges it asks a
/// session to count (`AskSession.tokenCount(of:)`).
nonisolated enum AskTranscript {
    /// The tool calls in `entries`: one entry holds every call the model
    /// made at once, so the calls in each are counted, not the entries.
    static func callCount(of entries: some Sequence<Transcript.Entry>) -> Int {
        entries.reduce(into: 0) { count, entry in
            if case .toolCalls(let calls) = entry { count += calls.count }
        }
    }

    /// The tool calls and outputs among `entries`, in order.
    static func toolEntries(of entries: some Sequence<Transcript.Entry>) -> [Transcript.Entry] {
        entries.filter { entry in
            switch entry {
            case .toolCalls, .toolOutput: true
            default: false
            }
        }
    }

    /// The entries a seed writes for `record` (`AskSession.seed(_:)`), the
    /// first prompt with the reply's schema where `schemaOnFirstPrompt`: the
    /// engine counts an exchange without it (`AskSession.tokenCount(of:)`),
    /// since the session's fixed cost counts the schema once
    /// (`AskSession.fixedTokenCost(for:)`).
    static func entries(
        seeding record: [AskExchange], schemaOnFirstPrompt: Bool = true
    ) -> [Transcript.Entry] {
        var entries: [Transcript.Entry] = []
        for (index, exchange) in record.enumerated() {
            entries.append(prompt(exchange.prompt, shape: exchange.shape, includeSchemaInPrompt: schemaOnFirstPrompt && index == 0))
            if index == record.count - 1 || exchange.card != nil { entries += toolEntries(of: exchange.toolEntries) }
            // The card was the answer, and its tool's output says the rest.
            if exchange.card != nil { continue }
            // The schema's name as a streamed response records it.
            let schemaName = switch exchange.shape {
            case .full: String(describing: AskReply.self)
            case .prose: String(describing: AskProseReply.self)
            }
            entries.append(.response(response(exchange.reply, schemaName: schemaName)))
        }
        return entries
    }

    /// `text` as a prompt entry asking for `shape`'s reply.
    private static func prompt(_ text: String, shape: AskReplyShape, includeSchemaInPrompt: Bool) -> Transcript.Entry {
        let format = switch shape {
        case .full: Transcript.ResponseFormat(type: AskReply.self)
        case .prose: Transcript.ResponseFormat(type: AskProseReply.self)
        }
        return .prompt(Transcript.Prompt(
            segments: [.text(Transcript.TextSegment(content: text))],
            responseFormat: format,
            contextOptions: ContextOptions(includeSchemaInPrompt: includeSchemaInPrompt)
        ))
    }

    /// `reply` as a response in the schema named `schemaName`: the fields the
    /// reply has, in the schema's order, as the model writes them.
    private static func response(_ reply: AskReplySnapshot, schemaName: String) -> Transcript.Response {
        var fields: [(String, any ConvertibleToGeneratedContent)] = []
        if let answer = reply.answer { fields.append(("answer", answer)) }
        if let kind = reply.questionKind { fields.append(("questionKind", kind)) }
        if let every = reply.showsEveryMatch { fields.append(("showsEveryMatch", every)) }
        if let tiles = reply.tiles { fields.append(("tiles", tiles)) }
        if let followUps = reply.followUps { fields.append(("followUps", followUps)) }
        let content = GeneratedContent(properties: fields) { first, _ in first }
        return Transcript.Response(assetIDs: [], segments: [
            .structure(Transcript.StructuredSegment(schemaName: schemaName, content: content))
        ])
    }
}

#endif
