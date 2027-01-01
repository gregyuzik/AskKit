import Foundation
import Synchronization

/// The titles of a list of the app's things, made ready to be looked for in a
/// request, so that a request is compared with the few it could name and not with
/// each of thousands (`AskMatching`).
///
/// **It finds nothing by itself.** It leaves out a title only where no rule of
/// `AskTitleComparison` could find it, in any language, and those rules then read
/// what is left. So what a request names is the same with it as without.
///
/// A title and a request are held to their letters and digits alone, each without
/// its case, accents and width, and each number by its value, in the digits 0 to 9. What the rules take for the same is the same there,
/// a part of a text is a part of it there too, and no language changes it.
nonisolated final class AskTitleList: Sendable {
    let titles: [String]
    /// The letters of each title, one after another, and where each one's end.
    private let letters: [UInt8]
    private let ends: [Int]

    init(_ titles: [String]) {
        var letters: [UInt8] = [], ends: [Int] = []
        ends.reserveCapacity(titles.count)
        for title in titles {
            Self.add(title, to: &letters)
            ends.append(letters.count)
        }
        (self.titles, self.letters, self.ends) = (titles, letters, ends)
    }

    /// The places in `titles` of those that `text` could name, in their order.
    func possible(in text: String) -> [Int] {
        // One cut short is named by its start alone.
        guard !AskMatching.plainPunctuation(text).contains("...") else { return Array(titles.indices) }
        var said: [UInt8] = []
        Self.add(text, to: &said)
        return places { Self.holds(said[...], $0) }
    }

    /// The places of those that could have `text` in them.
    func possible(holding text: String) -> [Int] {
        var said: [UInt8] = []
        Self.add(text, to: &said)
        return places { Self.holds($0, said[...]) }
    }

    private func places(where isOne: (ArraySlice<UInt8>) -> Bool) -> [Int] {
        var start = 0
        return ends.enumerated().compactMap { index, end in
            defer { start = end }
            return isOne(letters[start ..< end]) ? index : nil
        }
    }

    /// Whether `text` has `part` in it. One with no letter is in every text, since
    /// what it is made of was left out of both.
    private static func holds(_ text: ArraySlice<UInt8>, _ part: ArraySlice<UInt8>) -> Bool {
        guard let first = part.first else { return true }
        var rest = text
        while rest.count >= part.count, let start = rest.prefix(rest.count - part.count + 1).firstIndex(of: first) {
            if rest[start...].starts(with: part) { return true }
            rest = rest[(start + 1)...]
        }
        return false
    }

    /// Adds the letters and digits of `text`, each by itself, so that those of two
    /// texts are those of the two together.
    private static func add(_ text: String, to letters: inout [UInt8]) {
        let text = AskMatching.plainNumbers(text)
        // Most titles, a list of them being read whole.
        guard text.utf8.contains(where: { $0 > 0x7F }) else {
            for byte in text.utf8 {
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"): letters.append(byte)
                case UInt8(ascii: "A")...UInt8(ascii: "Z"): letters.append(byte | 0x20)
                default: break
                }
            }
            return
        }
        for scalar in text.decomposedStringWithCompatibilityMapping.unicodeScalars where isKept(scalar) {
            guard scalar.properties.changesWhenCaseMapped || scalar.properties.changesWhenCaseFolded else {
                letters.append(contentsOf: String(scalar).utf8)
                continue
            }
            // Down, up and down again: ẞ, ß and SS, ς and σ, and ı and i are each one.
            let plain = scalar.properties.lowercaseMapping.uppercased().lowercased().decomposedStringWithCompatibilityMapping
            letters.append(contentsOf: String(String.UnicodeScalarView(plain.unicodeScalars.filter(isKept))).utf8)
        }
    }

    /// No accent is, which each is a mark of its own once its letter is taken apart.
    private static func isKept(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }
}

/// The lists made ready lately. An app's lookup is a closure that hands over all
/// its things each time, so whether a list is the same is told by its titles.
///
/// A list that has changed is another one, and is made ready anew. The one before
/// it goes when it hasn't been asked for from one making to the next, and so does
/// any past `most`.
nonisolated final class AskTitleLists: Sendable {
    static let shared = AskTitleLists()
    /// A few kinds of thing, and for some of them those an action can be about.
    static let most = 4
    /// A shorter list is as quickly read whole.
    static let shortest = 64

    private struct Kept {
        let list: AskTitleList
        var isAskedFor = true
    }

    /// The one asked for last comes last.
    private let known = Mutex<[Kept]>([])

    var kept: [AskTitleList] { known.withLock { $0.map(\.list) } }

    func list(of titles: [String]) -> AskTitleList {
        // Compared outside the lock, which every lookup in the app would wait for.
        if let list = kept.last(where: { $0.titles == titles }) {
            known.withLock { known in
                guard let place = known.firstIndex(where: { $0.list === list }) else { return }
                known.remove(at: place)
                known.append(Kept(list: list))
            }
            return list
        }
        let list = AskTitleList(titles)
        known.withLock { known in
            known.removeAll { !$0.isAskedFor }
            for place in known.indices { known[place].isAskedFor = false }
            known = (known + [Kept(list: list)]).suffix(Self.most)
        }
        return list
    }
}
