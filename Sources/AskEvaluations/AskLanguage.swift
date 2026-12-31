#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskCore
import Foundation
import NaturalLanguage

/// Which language a text is in, as Apple's Natural Language framework reads it.
nonisolated enum AskLanguage {
    /// How sure the framework has to be. Under this the text isn't judged.
    ///
    /// Measured on AskKit's own translations, 2,328 short texts in 25
    /// languages: at 0.9 it named the wrong language for 9, only one of them
    /// 20 letters long or more (Norwegian read as Danish), and was unsure of
    /// 404. At 0.5 it was wrong for 97.
    static let confidence = 0.9

    /// The language `text` is in, or nil when the framework isn't sure.
    ///
    /// - Parameter names: titles the text quotes, which are left out: an
    ///   answer in German can name three films in English. So is what the text
    ///   sets in bold, which is where an answer puts its names.
    static func language(of text: String, leavingOut names: [String] = []) -> String? {
        var words = text.replacing(/\*\*.+?\*\*/, with: " ")
        for name in names.sorted(by: { $0.count > $1.count }) where !name.isEmpty {
            words = words.replacingOccurrences(of: name, with: " ", options: [.caseInsensitive, .diacriticInsensitive])
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(words)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= confidence else { return nil }
        return best.key.rawValue
    }

    /// Whether two language codes are one language as a reader reads it
    /// (`Locale.Language.isSpoken(as:)`).
    static func isSame(_ one: String, _ other: String) -> Bool {
        Locale.Language(identifier: one).isSpoken(as: Locale.Language(identifier: other))
    }

    /// The language's name in English, for a verdict. Chinese is named with its
    /// script, which is what tells one from the other.
    static func name(_ code: String) -> String {
        let language = Locale.Language(identifier: code).filledIn, name = language.spokenCode
        let identifier = name == "zh" ? "zh-\(language.script?.identifier ?? "")" : name ?? code
        return Locale(identifier: "en").localizedString(forIdentifier: identifier) ?? code
    }
}

#endif
