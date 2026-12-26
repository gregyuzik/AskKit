import Foundation

/// The comparison every title match makes: blind to case and diacritics, by
/// the rule of the reader's locale or by the one every other language shares.
///
/// Turkish and Azerbaijani pair I with ı and İ with i. By their rule
/// "INCEPTION" isn't Inception, and by everyone else's "IŞIK" isn't Işık. A
/// reader there owns titles of both kinds, and nothing says which language a
/// title is in, so a match by either rule is one.
nonisolated struct AskTitleComparison {
    /// One way to read two texts as the same: in a locale, or nil for none.
    private struct Rule {
        let locale: Locale?
        var options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    }

    /// The rules a match may be by: one where the locale's and everyone
    /// else's agree, so the scan of a streamed snapshot reads its prose once.
    private let rules: [Rule]

    init(_ locale: Locale) {
        let agrees = "I".compare("i", options: .caseInsensitive, locale: locale) == .orderedSame
        // The locale's again with diacritics told apart: a search blind to
        // them takes the dot off İ before it pairs the cases, so by the first
        // rule alone "PAZARTESİ" in prose isn't Pazartesi, though comparing
        // the two whole says it is.
        rules = agrees ? [Rule(locale: locale)]
            : [Rule(locale: locale), Rule(locale: nil), Rule(locale: locale, options: .caseInsensitive)]
    }

    /// Whether the two are one text.
    func equals(_ lhs: String, _ rhs: String) -> Bool {
        rules.contains { lhs.compare(rhs, options: $0.options, locale: $0.locale) == .orderedSame }
    }

    /// The first place `needle` is in `text`, or, searching `.backwards`, the
    /// last, by any of the rules.
    func range(
        of needle: some StringProtocol, in text: String, _ options: String.CompareOptions = [],
        within bounds: Range<String.Index>? = nil
    ) -> Range<String.Index>? {
        let found = rules.compactMap {
            text.range(of: needle, options: options.union($0.options), range: bounds, locale: $0.locale)
        }
        return options.contains(.backwards)
            ? found.max { $0.lowerBound < $1.lowerBound }
            : found.min { $0.lowerBound < $1.lowerBound }
    }
}
