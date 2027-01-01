import Foundation

/// A text with each number in it as its value is written, in digits from 0 to 9: 1 for
/// 01 and for ١, which are one number in the name of a thing.
///
/// Only the zeros a number opens with go. Digits after a mark that follows a digit, a
/// point or a colon, are a part of what is before it: 1.05 is no 1.5, and 10:05 is a
/// time.
nonisolated struct AskPlainNumbers {
    /// The text with plain digits, character for character (`AskMatching.plainDigits(_:)`).
    let text: String
    /// The same without those zeros.
    let plain: String
    /// Where each character of `plain` is in `text`, or nil where the two are the same.
    private let places: [String.Index]?

    init(_ text: String) {
        let text = AskMatching.plainDigits(text)
        self.text = text
        // Most texts have none.
        guard text.utf8.contains(UInt8(ascii: "0")) else {
            (plain, places) = (text, nil)
            return
        }
        func isDigit(_ character: Character?) -> Bool { character.flatMap(AskTimeText.digit) != nil }
        var plain = "", places: [String.Index] = [], isOpening = true, last: Character?, beforeLast: Character?
        for index in text.indices {
            let character = text[index]
            if isDigit(character), !isDigit(last) {
                isOpening = !(isDigit(beforeLast) && last.map { !$0.isLetter && !$0.isWhitespace } ?? false)
            }
            let isDropped = character == "0" && isOpening && isDigit(text[index...].dropFirst().first)
            if !isDropped {
                if isDigit(character) { isOpening = false }
                plain.append(character)
                places.append(index)
            }
            (beforeLast, last) = (last, character)
        }
        (self.plain, self.places) = places.count == text.count ? (text, nil) : (plain, places)
    }

    /// Where in `text` a place in `plain` is, with the zeros before a number it opens
    /// with.
    func inText(_ range: Range<String.Index>) -> Range<String.Index> {
        guard let places else { return range }
        func end(of index: String.Index) -> String.Index {
            let count = plain.distance(from: plain.startIndex, to: index)
            return count == 0 ? text.startIndex : text.index(after: places[count - 1])
        }
        return end(of: range.lowerBound) ..< end(of: range.upperBound)
    }
}
