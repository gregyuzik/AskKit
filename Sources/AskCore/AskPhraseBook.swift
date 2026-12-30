/// Phrases to look for in an `AskTimeText`, each with what it says.
nonisolated struct AskPhraseBook<Value: Sendable>: Sendable {
    private struct Phrase {
        let words: [String]
        let value: Value
        /// Whether the last word may run on, as a weekday's name does
        /// ("saturdays", "Samstagabend", "cumartesiye").
        let runsOn: Bool
        /// Whether the phrase has to be written straight onto what is before
        /// it, as a Turkish suffix is ("22'den").
        let isSuffix: Bool
        /// The words with their accents, where those have to be there too.
        let marked: [String]?
    }

    /// By their first character, since a one-word phrase that runs on is
    /// longer in the text than here.
    private var phrases: [Character: [Phrase]] = [:]

    mutating func add(
        _ phrase: String, _ value: Value, keepsMarks: Bool,
        runsOn: Bool = false, isSuffix: Bool = false, needsAccents: Bool = false
    ) {
        let tokens = AskTimeText(phrase, keepsMarks: keepsMarks).tokens
        let words = tokens.compactMap(\.word)
        guard let first = words.first?.first, words.count == tokens.count else {
            assertionFailure("AskTimeWords can't look for the phrase “\(phrase)”")
            return
        }
        phrases[first, default: []].append(Phrase(
            words: words, value: value, runsOn: runsOn, isSuffix: isSuffix,
            marked: needsAccents ? tokens.compactMap(\.marked) : nil
        ))
    }

    /// The phrases that start at `start`, best first: how many tokens each
    /// takes, and what it says. A longer phrase comes before a shorter one, one
    /// that matches whole before one that runs on (Turkish's "pazartesi" is
    /// Monday, not its "pazar", Sunday), and a longer name before a shorter
    /// when both run on ("pazartesiye", to Monday, isn't Sunday's either).
    func matches(at start: Int, in tokens: [AskTimeText.Token]) -> [(count: Int, value: Value)] {
        guard let first = tokens[start].word?.first, let candidates = phrases[first] else { return [] }
        return candidates
            .compactMap { phrase in
                matches(phrase, at: start, in: tokens).map { isWhole in
                    (phrase, (phrase.words.count, isWhole ? 1 : 0, phrase.words.last?.count ?? 0))
                }
            }
            .sorted { $0.1 > $1.1 }
            .map { ($0.0.words.count, $0.0.value) }
    }

    /// Whether `phrase` starts at `start`: true when every word is whole, false
    /// when the last one runs on, nil when it doesn't.
    private func matches(_ phrase: Phrase, at start: Int, in tokens: [AskTimeText.Token]) -> Bool? {
        guard start + phrase.words.count <= tokens.count else { return nil }
        if phrase.isSuffix, start == 0 || tokens[start].gap == .space { return nil }
        for offset in phrase.words.indices.dropLast() where tokens[start + offset].word != phrase.words[offset] {
            return nil
        }
        if let marked = phrase.marked {
            for offset in marked.indices where tokens[start + offset].marked != marked[offset] { return nil }
        }
        guard let last = phrase.words.last, let said = tokens[start + phrase.words.count - 1].word else { return nil }
        if said == last { return true }
        return phrase.runsOn && said.hasPrefix(last) ? false : nil
    }
}
