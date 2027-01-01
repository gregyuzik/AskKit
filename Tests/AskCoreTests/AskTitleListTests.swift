import AskActions
import Foundation
import Testing
@testable import AskCore

/// **A long list of things is matched as a short one is** (`AskTitleList`): it
/// leaves out only what the rules for a title would, in each language, and is made
/// once for as long as the list is the same.
@Suite(.hangBackstop) struct AskTitleListTests {
    /// Titles that a comparison can take for more than they look: of other
    /// scripts, with an i of each kind, composed and not, joined letters, marks a
    /// tool's clamp changes, one and two letters long, and one in another.
    private nonisolated static let odd = [
        "Dune", "Dune Messiah", "Inception", "INCEPTION", "Işık", "IŞIK", "İstanbul", "ıslak", "Istanbul", "Straße", "STRASSE", "Der Prozeß", "Œuvre", "ﬁnale",
        "Café", "Cafe\u{301}", "CAFÉ", "Ångström", "Đà Nẵng", "Tiếng Việt", "Łódź", "Søren", "ガンダム", "カンタム", "か\u{3099}", "が", "ｶﾞﾝﾀﾞﾑ", "三体", "人，岁月，生活",
        "토지", "\u{1110}\u{1169}\u{110C}\u{1175}", "광장", "موسم الهجرة", "مَوْسِم", "إلى", "חולית", "חוּלִית", "สี่แผ่นดิน", "Война и мир", "ЁЖ", "ёж", "Їжак", "Οδύσσεια", "ΟΔΥΣΣΕΥΣ",
        "L’Étranger", "L'Étranger", "7″", "7\"", "“Heroes”", "Wait…", "Mission: Impossible – Fallout", "[Untitled]", "It", "U2", "X", "1984", "1,5", "²", "½",
        "The Very Long Title of a Book That Nobody Reads to Its End", "🎷 Jazz", "Þór", "ǅep", "a\u{323}\u{307}", "A\u{307}\u{323}", "ÿ", "K", "Å", "  Spaces  ", "Two\tTabs"
    ]

    private nonisolated static let locales = ["en_US", "tr", "az", "lt", "de", "el"]

    /// What the titles' rules find is among what is left, whoever's rules they are:
    /// each title as it is, in the other case, without its accents, taken apart, and
    /// cut short as a tool shows it.
    @Test(arguments: locales) func whatATitleIsFoundByIsNeverLeftOut(locale: String) {
        let locale = Locale(identifier: locale), titles = Self.odd, list = AskTitleList(titles)
        for title in titles {
            let forms = [
                title, title.uppercased(with: locale), title.lowercased(with: locale), title.uppercased(), title.lowercased(), title.decomposedStringWithCanonicalMapping,
                title.precomposedStringWithCanonicalMapping, title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale), String(title.prefix(20)) + "…"
            ]
            for form in forms {
                for text in [form, "Lend \(form) to Ana", "lend\(form)"] {
                    let left = Set(list.possible(in: text))
                    for (index, other) in titles.enumerated() where !left.contains(index) {
                        #expect(AskAnswer<AskNoRow>.mention(of: other, in: text, locale: locale) == nil, "“\(other)” is in “\(text)”")
                        #expect(!AskAnswer<AskNoRow>.titleEquals(other, name: text, locale: locale), "“\(other)” is “\(text)”")
                    }
                }
                let holding = Set(list.possible(holding: form))
                for (index, other) in titles.enumerated() where !holding.contains(index) {
                    #expect(AskTitleComparison(locale).range(of: form, in: AskMatching.plainPunctuation(other)) == nil, "“\(other)” holds “\(form)”")
                }
            }
        }
    }

    /// And most are, or there would be no use in it.
    @Test func whatIsntThereIsLeftOut() {
        let titles = (0..<2000).map { "Shelf \($0) of Novels" } + ["Dune"], list = AskTitleList(titles)
        #expect(list.possible(in: "Lend Dune to Ana") == [2000])
        #expect(list.possible(in: "What should I read next").isEmpty)
        #expect(list.possible(holding: "1999") == [1999])
        #expect(list.possible(holding: "01999") == [1999] && list.possible(in: "Shelf 01999 of Novels").contains(1999))
    }

    /// Made once, and again for a list with one thing more, one fewer, one renamed
    /// or another order. The one it was before is thrown away once nothing asks for
    /// it, and another kind's stays.
    @Test func aListIsMadeOnceAndAgainOnceItChanges() {
        let lists = AskTitleLists(), books = (0..<100).map { "Book \($0)" }, shelves = (0..<80).map { "Shelf \($0)" }
        var before = lists.list(of: books)
        let other = lists.list(of: shelves)
        #expect(lists.list(of: books) === before && lists.list(of: shelves) === other)
        for changed in [books + ["Dune"], Array(books.dropFirst()), ["Dune"] + books.dropFirst(), books.reversed()] {
            let after = lists.list(of: changed)
            #expect(after !== before && lists.list(of: changed) === after && lists.list(of: shelves) === other)
            #expect(after.possible(in: "Lend Dune").isEmpty == !changed.contains("Dune"))
            #expect(lists.kept.count <= 3)
            before = after
        }
        #expect(!lists.kept.contains { $0.titles == books })
        // No more than a few kinds, though each is asked for.
        for kind in 0..<10 { _ = lists.list(of: (0..<70).map { "\(kind): \($0)" }) }
        #expect(lists.kept.count <= AskTitleLists.most && lists.kept.last?.titles.first == "9: 0")
    }

    /// Each letter there is stands for itself, and for what the rules take it for, the
    /// one before it in the same word or not.
    @Test(arguments: [nil, "tr", "lt", "el"] as [String?]) func aLetterIsWhatTheRulesTakeItFor(locale: String?) {
        let locale = locale.map(Locale.init(identifier:))
        var missed: [String] = []
        for value in (0xA0 as UInt32)...0x1FFFF {
            guard let scalar = Unicode.Scalar(value), scalar.properties.isAlphabetic || scalar.properties.numericType != nil else { continue }
            let text = "a\(scalar)b", plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
            guard !plain.unicodeScalars.elementsEqual(text.unicodeScalars) else { continue }
            let isLeftOut = AskTitleList([plain]).possible(in: text + "c").isEmpty || AskTitleList([text]).possible(in: plain + "c").isEmpty
            if isLeftOut { missed.append("\(scalar) U+\(String(value, radix: 16))") }
        }
        #expect(missed.isEmpty, "\(missed.count): \(missed.prefix(60))")
    }

    /// From a thing's words to the thing, in a list long enough to be made ready.
    @Test func aThingIsFoundByItsNameOfToday() {
        func found(_ name: String, in request: String, _ titles: [String]) -> [String] {
            AskThingWords(name, in: request).matches(among: titles.enumerated().map { AskThing("\($0.offset)", $0.element) }).map(\.title)
        }
        let others = (0..<500).map { "Volume \($0) of Letters" }
        #expect(found("", in: "Lend DUNE to Ana", others + ["Dune", "Dune Messiah"]) == ["Dune"])
        #expect(found("", in: "Lend Dune Messiah", others + ["Dune", "Dune Messiah"]) == ["Dune Messiah"])
        #expect(found("", in: "Lend Dune", others + ["Done", "Dune Messiah"]).isEmpty)
        #expect(found("messiah dune", in: "lend messiah dune", others + ["Dune", "Dune Messiah"]) == ["Dune Messiah"])
        #expect(found("the Hobbit book", in: "lend the Hobbit book", others + ["The Hobbit"]) == ["The Hobbit"])
        #expect(found("Lettres", in: "Lettres to lend: Dune", others + ["Dune"]).isEmpty)
        #expect(found("Café", in: "lend cafe", others + ["Cafe"]) == ["Cafe"])
        // Cut short, as a tool shows a long one.
        let long = "The Very Long Title of a Book That Nobody Reads"
        #expect(found("", in: "Lend The Very Long Title of a…", others + [long]) == [long])
    }
}
