#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Testing
@testable import AskCore

/// **A request that is a few cards' titles, and nothing else, is those cards**
/// (`AskJoinedTitles`), joined as Foundation joins a list in the reader's
/// language. Anything else in it, and all of it is a model's to read as one order.
@Suite(.hangBackstop) struct AskJoinedTitlesTests {
    private typealias Titles = AskTitleReaderTests
    typealias Wording = AskTitleReaderTests.Wording

    /// What `request` comes to: each order as the request it is then read as, or
    /// the one it is, or nil where a model reads it.
    private func read(_ request: String, in list: AskActionList, locale: String = "en_US", readsSeveral: Bool = true) async -> [String]? {
        let clock = TestClock(), seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        let desk = AskOrderDesk(
            actions: AskChatActions(list, readsTitles: true), filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: locale), deadline: clock.now + .seconds(45), undoable: nil
        )
        return switch await AskTitleReader(desk: desk, request: request)?.request(readsSeveral: readsSeveral) {
        case .several(let requests): requests
        case .order(let titled):
            if case .action(let order, let about) = titled.what {
                [([order.action.id] + (about?.things.map(\.id) ?? [])).joined(separator: " ")]
            } else {
                [titled.name]
            }
        case nil: nil
        }
    }

    /// As somebody types it: without the marks that set the direction of a name.
    private static func joined(_ texts: [String], _ locale: String, _ width: ListFormatStyle<StringStyle, [String]>.Width = .standard) -> String {
        listed(texts, locale, width).filter { !"\u{2068}\u{2069}".contains($0) }
    }

    private static func listed(_ texts: [String], _ locale: String, _ width: ListFormatStyle<StringStyle, [String]>.Width = .standard) -> String {
        texts.formatted(.list(type: .and, width: width).locale(Locale(identifier: locale)))
    }

    // MARK: - In every language

    private static let third = "Solaris"

    private static func list(_ wording: Wording, others: [String] = []) -> AskActionList {
        let all = Titles.things([wording.title, wording.other, third] + others)
        return AskActionList {
            Titles.action("lend", needs: Titles.book(all)) { wording.says(wording.lend, Titles.title($0, all)) }
            Titles.action("back", needs: Titles.book(all)) { wording.says(wording.back, Titles.title($0, all)) }
            Titles.action("hold", needs: .all(Titles.book(all), Titles.days)) {
                wording.says(wording.hold, Titles.title($0.0, all), Titles.shown($0.1, wording.locale))
            }
        }
    }

    /// Two titles, and three, in each width of a list, and each as it was typed.
    @Test(arguments: Titles.wordings) func titlesOneAfterAnotherAreEachACard(_ wording: Wording) async {
        let list = Self.list(wording), locale = wording.locale
        let lend = wording.says(wording.lend), back = wording.says(wording.back, wording.other), last = wording.says(wording.lend, Self.third)
        for width in [ListFormatStyle<StringStyle, [String]>.Width.standard, .short, .narrow] {
            // Thai has a space alone between the first two of three, which joins nothing.
            for parts in [[lend, back], [back, lend]] + (locale == "th" ? [] : [[lend, back, last]]) {
                let request = Self.joined(parts, locale, width)
                #expect(await read(request, in: list, locale: locale) == parts, "“\(request)”")
                #expect(await read(Self.listed(parts, locale, width), in: list, locale: locale) == parts)
                #expect(await read(request + ".", in: list, locale: locale) == parts, "“\(request).”")
                #expect(await read(request, in: list, locale: locale, readsSeveral: false) == nil)
            }
        }
    }

    /// One title with two names in its place, or three, and with a length that is
    /// for each of them.
    @Test(arguments: Titles.wordings) func namesOneAfterAnotherAreEachACard(_ wording: Wording) async {
        let list = Self.list(wording), locale = wording.locale, length = Titles.shown(.seconds(3 * 86_400), locale)
        let names = [wording.title, wording.other] + (locale == "th" ? [] : [Self.third])
        for names in [Array(names.prefix(2)), names] {
            for (words, second) in [(wording.lend, ""), (wording.hold, length)] {
                let request = wording.says(words, Self.joined(names, locale), second)
                #expect(await read(request, in: list, locale: locale) == names.map { wording.says(words, $0, second) }, "“\(request)”")
            }
        }
    }

    /// Any part that isn't a title, and a question, leave all of it to the model.
    @Test(arguments: Titles.wordings) func oneThatIsNoTitleLeavesAllToTheModel(_ wording: Wording) async {
        let list = Self.list(wording), locale = wording.locale
        let lend = wording.says(wording.lend), back = wording.says(wording.back, wording.other), not = wording.says(wording.not, wording.other)
        let near = [
            Self.joined([lend, back], locale) + "?", Self.joined([lend, not], locale), Self.joined([not, lend], locale),
            Self.joined([lend, wording.says(wording.back, "Xyzzy")], locale), wording.says(wording.lend, Self.joined([wording.title, "Xyzzy"], locale)),
            wording.says(wording.not, Self.joined([wording.title, wording.other], locale)), Self.joined([lend, lend], locale),
            wording.says(wording.lend, Self.joined([wording.title, wording.title], locale)), Self.joined([lend, wording.other], locale),
            Self.joined([wording.title, wording.other], locale), lend + " " + back, Self.joined([lend, back], locale) + " xyzzy",
            wording.says(wording.lend, wording.title + " " + wording.other)
        ]
        for request in near { #expect(await read(request, in: list, locale: locale) == nil, "“\(request)”") }
        // Said for two with an ending for two, or one of ours: both of them, or the model's.
        let both = await read(wording.says(wording.both, nil, wording.other), in: list, locale: locale)
        #expect(both == nil || both == [lend, wording.says(wording.lend, wording.other)])
    }

    /// Past three each is still told: how many come is the turn's to say.
    @Test(arguments: Titles.wordings) func fourAreFour(_ wording: Wording) async {
        let list = Self.list(wording, others: ["Ubik"]), locale = wording.locale
        let parts = [wording.says(wording.lend), wording.says(wording.back), wording.says(wording.lend, wording.other), wording.says(wording.back, "Ubik")]
        let pairs = Self.joined([Self.joined(Array(parts.prefix(2)), locale), Self.joined(Array(parts.suffix(2)), locale)], locale)
        #expect(await read(pairs, in: list, locale: locale) == parts, "“\(pairs)”")
    }

    /// A name with the joining word in it is a name, alone and among others.
    @Test(arguments: Titles.wordings) func aJoiningWordInANameJoinsNothing(_ wording: Wording) async {
        let locale = wording.locale, pair = Self.joined(["Alma", "Otto"], locale), list = Self.list(wording, others: [pair])
        let lend = wording.says(wording.lend, pair)
        #expect(await read(lend, in: list, locale: locale) == ["lend b3"], "“\(lend)”")
        let titles = Self.joined([lend, wording.says(wording.back)], locale)
        #expect(await read(titles, in: list, locale: locale) == [lend, wording.says(wording.back)], "“\(titles)”")
        let names = wording.says(wording.lend, Self.joined([pair, wording.title], locale))
        #expect(await read(names, in: list, locale: locale) == [lend, wording.says(wording.lend)], "“\(names)”")
    }

    // MARK: - In one

    nonisolated private static let books = Titles.things(["Dune", "Emma", "Blue", "War and Peace", "Dune Messiah", "U.S.A."])

    private static let library = AskActionList {
        Titles.action("lend", "Mark as Lent", needs: .all(Titles.book(books), .text("borrower", upTo: 40))) { "Lend \(Titles.title($0.0, books)) to \($0.1)" }
            .titled { "Lend \($0)" }
        Titles.action("add", "Add", needs: Titles.book(books)) { "Add \(Titles.title($0, books))" }
        Titles.action("rate", "Rate", needs: .all(Titles.book(books), .number("stars", in: 1...5))) { "Rate \(Titles.title($0.0, books)) \($0.1)" }
            .titled { "Rate \($0)" }
        Titles.action("delete", "Delete", needs: .things("book", upTo: 3).found { $0.matches(among: books) }) { (ids: [String]) in
            "Delete \(ids.map { Titles.title($0, books) }.formatted(.list(type: .and)))"
        }
        Titles.action("clear", "Clear the History", needs: .nothing) { _ in nil }
    }

    @Test(arguments: [
        // As people type it: no capital, a comma before the word and without it, no space round "&".
        ("lend dune and rate Emma 5", ["lend dune", "rate Emma 5"]),
        ("Rate Dune 4, and clear the history.", ["Rate Dune 4", "clear the history"]),
        ("Rate Dune 4,clear the history", ["Rate Dune 4", "clear the history"]),
        ("Add Dune, Emma & Blue", ["Add Dune", "Add Emma", "Add Blue"]),
        ("Add “Dune” and “Emma”", ["Add “Dune”", "Add “Emma”"]),
        ("Rate Dune and Emma 4", ["Rate Dune 4", "Rate Emma 4"]),
        ("Lend Dune and Emma and rate Blue 2", ["Lend Dune", "Lend Emma", "rate Blue 2"]),
        // The same thing twice, in two orders: whether the second can be done is its own turn's to say.
        ("Add Dune and lend Dune", ["Add Dune", "lend Dune"]),
        ("Rate Dune 4 and rate Dune 5", ["Rate Dune 4", "rate Dune 5"]),
        ("Add War and Peace", ["add b3"]),
        ("Add War and Peace and Dune Messiah", ["Add War and Peace", "Add Dune Messiah"]),
        // One card, for an action that takes several.
        ("Delete Dune and Emma", ["delete b0 b1"]),
        ("Delete Dune, Emma and clear the history", ["Delete Dune, Emma", "clear the history"]),
        // A name's own stop is its own.
        ("Add Dune and add U.S.A.", ["Add Dune", "add U.S.A."]), ("Add U.S.A. and Dune.", ["Add U.S.A.", "Add Dune"])
    ])
    func whatIsTitlesIsTakenApart(request: String, parts: [String]) async {
        #expect(await read(request, in: Self.library) == parts)
    }

    @Test(arguments: [
        // A borrower is any words, so this is no title.
        "Lend Dune to Sam and add Blue", "Add Blue and lend Dune to Sam", "Add Dune and lend it", "Add Dune and then Emma", "Please add Dune and Emma",
        "Add Dune or Emma", "Add Dune and Emma if they are new", "Add Dune and Peace", "Add Dune Messiah and", "and add Dune", "Add Dune and and Emma",
        "Add Dune but don't add Emma", "Is Dune new and is Emma new?", "Dune and Emma", "Add Dune and Emma, and Dune", "Add Dune and undo",
        // More than the card takes.
        "Delete Dune, Emma, Blue and War and Peace", "Delete Dune and Dune", "Add Dune and add Emma..", "Add Dune and add Emma...", "Andadd Dune", "Add Dune andEmma"
    ])
    func whatIsNotIsTheModels(request: String) async {
        #expect(await read(request, in: Self.library) == nil)
    }

    /// Two ways to take one request apart are for nobody here to choose between.
    @Test func twoWaysAreNone() async {
        let list = AskActionList {
            for title in ["Pack", "Sort", "Clear", "Pack, Sort"] { Titles.action(title.lowercased(), title, needs: .nothing) { _ in nil } }
        }
        #expect(await read("Pack and sort", in: list) == ["Pack", "sort"])
        #expect(await read("Pack, sort", in: list) == ["pack, sort"])
        #expect(await read("Pack, sort and clear", in: list) == nil)
    }

    /// What one action finds isn't all that another does.
    @Test func eachActionLooksForItsOwn() async {
        let watched = Titles.things(["Dune"]), all = [AskThing("b0", "Dune"), AskThing("b1", "Blue")]
        let list = AskActionList {
            Titles.action("stop", needs: Titles.book(watched)) { _ in "Stop watching Dune" }
            Titles.action("watch", needs: Titles.book(all)) { "Watch \(Titles.title($0, all))" }.titled { "Watch \($0)" }
        }
        #expect(await read("Stop watching Dune and watch Blue", in: list) == ["Stop watching Dune", "watch Blue"])
    }

    /// "y" is "e" before some names, and the Hebrew "and" has a hyphen before a
    /// name in other letters.
    @Test(arguments: [("es", "Añade ", ["Dune", "Ines"]), ("he", "הוסף ", ["אמה", "Dune"]), ("he", "הוסף ", ["Dune", "אמה"])])
    func theWordCanDependOnTheNext(locale: String, words: String, names: [String]) async {
        let things = Titles.things(names)
        let list = AskActionList { Titles.action("add", needs: Titles.book(things)) { words + Titles.title($0, things) } }
        #expect(await read(words + Self.joined(names, locale), in: list, locale: locale) == names.map { words + $0 })
    }

    /// A text with many commas is looked at no further.
    @Test func aLongListIsNotTakenApart() async {
        #expect(await read(Array(repeating: "add Dune", count: 15).joined(separator: ", "), in: Self.library) == nil)
    }
}

#endif
