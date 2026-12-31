package import Foundation

nonisolated extension Locale.Language {
    /// The language with the script and region it most likely means filled in:
    /// "zh" is Simplified Chinese in China, "zh-Hant" Traditional Chinese in
    /// Taiwan, "pt" Portuguese in Brazil.
    package var filledIn: Locale.Language { Locale.Language(identifier: maximalIdentifier) }

    /// Whether this and `other` are one language as a reader reads it. The
    /// region doesn't count, and the script does where one language has two:
    /// "zh-Hant" is not "zh-Hans".
    package func isSpoken(as other: Locale.Language) -> Bool {
        let one = filledIn, other = other.filledIn
        return one.spokenCode == other.spokenCode && one.script == other.script
    }

    /// The language's code, with "no" written "nb", as Foundation and nearly
    /// everyone write it.
    package var spokenCode: String? {
        let code = languageCode?.identifier
        return code == "no" ? "nb" : code
    }
}

nonisolated extension Locale.Region {
    /// Whether this is `other`, or a part of the world it is in: "419" is Latin
    /// America, which holds Mexico.
    func holds(_ other: Locale.Region) -> Bool {
        self == other || subRegions.contains { $0.holds(other) }
    }
}
