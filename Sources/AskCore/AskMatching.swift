/// The engine's own rules for reading a title or a word in an answer, for
/// AskKit's other modules.
///
/// `AskEvaluations` holds an answer to the titles and words a test names, and
/// reads them as the engine reads the model's: a rule of its own could call a
/// tile wrong that the engine had put there by name.
nonisolated package enum AskMatching {
    /// The same title, whatever its case, its accents and the style of its
    /// punctuation, as stored or as a tool's clamp showed it
    /// (`AskAnswer.titleEquals(_:name:)`).
    package static func isTitle(_ title: String, named name: String) -> Bool {
        AskAnswer<AskNoRow>.titleEquals(title, name: name)
    }

    /// Whether `text` names the title, whole or cut short before an ellipsis
    /// (`AskAnswer.mention(of:in:locale:)`).
    static func isNamed(_ title: String, in text: String) -> Bool {
        AskAnswer<AskNoRow>.mention(of: title, in: text) != nil
    }

    /// `text` with its typographic quotation marks, dashes and ellipses made
    /// plain (`AskAnswer.plainPunctuation(_:)`).
    package static func plainPunctuation(_ text: String) -> String {
        AskAnswer<AskNoRow>.plainPunctuation(text)
    }

    /// Whether `character`'s script writes the next word straight on, with no
    /// space between (`AskScripts`).
    package static func writesWordsWithoutSpaces(_ character: Character) -> Bool {
        AskScripts.writesWordsWithoutSpaces(character)
    }
}
