import Foundation

/// The comparison every title match makes: blind to case and diacritics, by
/// the rule of the reader's locale or by the one every other language shares.
///
/// Turkish and Azerbaijani pair I with ı and İ with i. By their rule
/// "INCEPTION" isn't Inception, and by everyone else's "IŞIK" isn't Işık. A
/// reader there owns titles of both kinds, and nothing says which language a
/// title is in, so a match by either rule is one.
nonisolated struct AskTitleComparison {
    /// The locales to compare under, nil for none: one where the two rules
    /// agree, so the scan of a streamed snapshot reads its prose once.
    private let locales: [Locale?]

    init(_ locale: Locale) {
        let agrees = "I".compare("i", options: .caseInsensitive, locale: locale) == .orderedSame
        locales = agrees ? [locale] : [locale, nil]
    }

    /// Whether the two are one text.
    func equals(_ lhs: String, _ rhs: String) -> Bool {
        locales.contains { lhs.compare(rhs, options: Self.options, locale: $0) == .orderedSame }
    }

    /// The first place `needle` is in `text`, or, searching `.backwards`, the
    /// last, by either rule.
    func range(
        of needle: some StringProtocol, in text: String, _ options: String.CompareOptions = [],
        within bounds: Range<String.Index>? = nil
    ) -> Range<String.Index>? {
        let found = locales.compactMap {
            text.range(of: needle, options: options.union(Self.options), range: bounds, locale: $0)
        }
        return options.contains(.backwards)
            ? found.max { $0.lowerBound < $1.lowerBound }
            : found.min { $0.lowerBound < $1.lowerBound }
    }

    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
}
