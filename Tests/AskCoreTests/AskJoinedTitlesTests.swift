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
    private func read(
        _ request: String, in list: AskActionList, locale: String = "en_US", several: AskTitleReader.Several = .always
    ) async -> [String]? {
        let clock = TestClock(), seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        let desk = AskOrderDesk(
            actions: AskChatActions(list, readsTitles: true), filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: locale), deadline: clock.now + .seconds(45), undoable: nil
        )
        return switch await AskTitleReader(desk: desk, request: request)?.request(reading: several) {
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
                #expect(await read(request, in: list, locale: locale, several: .never) == nil)
                // None of them leaves anything to ask.
                #expect(await read(request, in: list, locale: locale, several: .whereNoModelIsNeeded) == parts)
            }
        }
    }

    /// Where no order is read, one title that has a text to ask for leaves all of them
    /// as they are, first or last, by itself or with a few names in its place. One
    /// whose answer code can read is told as those that ask for nothing are.
    @Test(arguments: Titles.wordings) func oneThatLeavesSomethingToAskIsTakenApartOnlyWhereItCanBe(_ wording: Wording) async {
        let all = Titles.things([wording.title, wording.other]), locale = wording.locale
        func lend<Input: Sendable>(_ need: AskNeed<Input>) -> AskAction<(String, Input), Never> {
            Titles.action("lend", needs: .all(Titles.book(all), need)) { "\(Titles.title($0.0, all)): \($0.1)" }.titled { wording.says(wording.lend, $0) }
        }
        func list<Input: Sendable>(_ need: AskNeed<Input>) -> AskActionList {
            AskActionList {
                lend(need)
                Titles.action("back", needs: Titles.book(all)) { wording.says(wording.back, Titles.title($0, all)) }
                Titles.action("hold", needs: .all(Titles.book(all), Titles.days)) {
                    wording.says(wording.hold, Titles.title($0.0, all), Titles.shown($0.1, wording.locale))
                }
            }
        }
        let withAText = list(.text("borrower")), withAnHour = list(.time("at"))
        let lend = wording.says(wording.lend), back = wording.says(wording.back, wording.other)
        let hold = wording.says(wording.hold, nil, Titles.shown(.seconds(3 * 86_400), locale))
        for (parts, isWhole) in [([lend, back], true), ([back, lend], true), ([hold, back], false)] {
            let request = Self.joined(parts, locale)
            #expect(await read(request, in: withAText, locale: locale) == parts, "“\(request)”")
            #expect(await read(request, in: withAText, locale: locale, several: .whereNoModelIsNeeded) == (isWhole ? nil : parts), "“\(request)”")
        }
        #expect(await read(Self.joined([back, lend], locale), in: withAnHour, locale: locale, several: .whereNoModelIsNeeded) == [back, lend])
        let names = Self.joined([wording.title, wording.other], locale)
        #expect(await read(wording.says(wording.lend, names), in: withAText, locale: locale, several: .whereNoModelIsNeeded) == nil)
        #expect(await read(wording.says(wording.back, names), in: withAText, locale: locale, several: .whereNoModelIsNeeded)?.count == 2)
        #expect(await read(wording.says(wording.lend, names), in: withAnHour, locale: locale, several: .whereNoModelIsNeeded)?.count == 2)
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

    // MARK: - Commas

    /// A comma as people type one, in whichever script their keyboard has, with a
    /// space after it and without.
    private nonisolated static let commas = [",", "，", "،", "، "]

    /// Foundation joins no list with a comma in Arabic and Thai, and with another
    /// in Chinese and Japanese. People set one between two sentences everywhere.
    @Test(arguments: Titles.wordings) func aCommaJoinsInEveryLanguage(_ wording: Wording) async {
        let list = Self.list(wording), locale = wording.locale, length = Titles.shown(.seconds(3 * 86_400), locale)
        let lend = wording.says(wording.lend), back = wording.says(wording.back, wording.other), last = wording.says(wording.lend, Self.third)
        let hold = wording.says(wording.hold, nil, length), names = [wording.title, wording.other, Self.third]
        for comma in Self.commas {
            for (parts, stop) in [([lend, back], "."), ([hold, back], ""), ([back, hold], "."), ([lend, back, last], "")] {
                let request = parts.joined(separator: comma) + stop
                #expect(await read(request, in: list, locale: locale) == parts, "“\(request)”")
            }
            #expect(await read(lend + comma + back, in: list, locale: locale, several: .never) == nil)
            // With the word for "and" before the last, and after the comma.
            let both = lend + comma + Self.joined([back, last], locale)
            #expect(await read(both, in: list, locale: locale) == [lend, back, last], "“\(both)”")
            let held = wording.says(wording.hold, names.joined(separator: comma), length)
            #expect(await read(held, in: list, locale: locale) == names.map { wording.says(wording.hold, $0, length) }, "“\(held)”")
        }
    }

    /// Anything else beside a comma leaves all of it to the model.
    @Test(arguments: Titles.wordings) func aCommaBesideWhatIsNoTitleJoinsNothing(_ wording: Wording) async {
        let list = Self.list(wording), locale = wording.locale
        let lend = wording.says(wording.lend), back = wording.says(wording.back, wording.other), not = wording.says(wording.not, wording.other)
        for comma in Self.commas {
            let near = [
                lend + comma + back + "?", lend + comma + back + "؟", lend + comma + back + "？", lend + comma + not, not + comma + lend,
                lend + comma + wording.says(wording.back, "Xyzzy"), wording.says(wording.lend, wording.title + comma + "Xyzzy"), lend + comma + lend,
                wording.says(wording.not, wording.title + comma + wording.other), lend + comma, comma + lend, lend + comma + comma + back,
                lend + comma + wording.other, wording.title + comma + lend, wording.title + comma + wording.other, lend + comma + back + " xyzzy",
                lend + comma + "xyzzy " + back, lend + comma + "xyzzy" + comma + back, lend + comma + back + comma, lend + comma + "3"
            ]
            for request in near { #expect(await read(request, in: list, locale: locale) == nil, "“\(request)”") }
        }
    }

    /// A name with a comma in it is tried as one before it is taken for two, though
    /// each half is a name as well, and whichever comma the app has in it.
    @Test(arguments: Titles.wordings) func aCommaInANameJoinsNothing(_ wording: Wording) async {
        let locale = wording.locale, back = wording.says(wording.back)
        for comma in Self.commas {
            let pair = "Alma" + comma + "Otto", list = Self.list(wording, others: [pair, "Alma", "Otto"]), lend = wording.says(wording.lend, pair)
            #expect(await read(lend, in: list, locale: locale) == ["lend b3"], "“\(lend)”")
            for request in [lend + comma + back, lend + "，" + back] {
                #expect(await read(request, in: list, locale: locale) == [lend, back], "“\(request)”")
            }
            let names = wording.says(wording.lend, pair + comma + wording.title)
            #expect(await read(names, in: list, locale: locale) == [lend, wording.says(wording.lend)], "“\(names)”")
        }
    }

    /// Whichever of the two commas they type for the one in its name, or the app has
    /// in it.
    @Test(arguments: ["人，岁月，生活", "人,岁月,生活"]) func aNameWithCommasIsOneHoweverTheyAreTyped(name: String) async {
        let all = Titles.things([name, "人", "岁月", "生活", "Dune"])
        let list = AskActionList { Titles.action("follow", needs: Titles.book(all)) { "关注 \(Titles.title($0, all))" } }
        for typed in ["人，岁月，生活", "人,岁月,生活"] {
            #expect(await read("关注 \(typed)", in: list, locale: "zh-Hans") == ["follow b0"])
            #expect(await read("关注 \(typed)，Dune", in: list, locale: "zh-Hans") == ["关注 \(typed)", "关注 Dune"])
        }
        #expect(await read("关注 岁月，生活", in: list, locale: "zh-Hans") == ["关注 岁月", "关注 生活"])
    }

    /// The start of a longer number names nothing, and so joins nothing.
    @Test func aNumberInANameIsThatNumberHereToo() async {
        let all = Titles.things(["Air Max 9", "Air Max 97", "Emma"])
        let list = AskActionList { Titles.action("pack", needs: Titles.book(all)) { "Pack \(Titles.title($0, all))" } }
        #expect(await read("Pack Air Max 97 and Air Max 9", in: list) == ["Pack Air Max 97", "Pack Air Max 9"])
        #expect(await read("Pack Air Max 97, Emma", in: list) == ["Pack Air Max 97", "Pack Emma"])
        #expect(await read("Pack Air Max 975 and Emma", in: list) == nil)
    }

    /// And by its value, in the reader's own words.
    @Test func aNumberInANameIsReadByItsValueHereToo() async {
        let all = Titles.things(["Volume 01", "Agent 7", "Agent 007", "Emma"])
        let list = AskActionList { Titles.action("pack", needs: Titles.book(all)) { "Pack \(Titles.title($0, all))" } }
        #expect(await read("Pack Volume 1 and Emma", in: list) == ["Pack Volume 1", "Pack Emma"])
        #expect(await read("Pack Emma, Volume 001", in: list) == ["Pack Emma", "Pack Volume 001"])
        #expect(await read("Pack Agent 007 and Agent 7", in: list) == ["Pack Agent 007", "Pack Agent 7"])
        #expect(await read("Pack Agent 07 and Emma", in: list) == nil)
    }

    /// "1,5" is a number, and "1, 5" two.
    @Test(arguments: Titles.wordings) func aCommaInANumberJoinsNothing(_ wording: Wording) async {
        let list = Self.list(wording, others: ["1", "5", "٣", "٧"]), locale = wording.locale
        for number in ["1,5", "1，5", "1،5", "٣،٧", "٣,٧", "1,5,1"] {
            let request = wording.says(wording.lend, number)
            #expect(await read(request, in: list, locale: locale) == nil, "“\(request)”")
        }
        let two = wording.says(wording.lend, "1, 5")
        #expect(await read(two, in: list, locale: locale) == [wording.says(wording.lend, "1"), wording.says(wording.lend, "5")], "“\(two)”")
    }

    /// As it is typed in Chinese, Japanese and Arabic, and a number that has one in
    /// German.
    @Test(arguments: [
        ("zh-Hans", "静音 Dune 两小时，关注 Blue", ["静音 Dune 两小时", "关注 Blue"]), ("zh-Hans", "静音Dune两小时，关注Blue。", ["静音Dune两小时", "关注Blue"]),
        ("zh-Hans", "关注 Dune，Blue", ["关注 Dune", "关注 Blue"]), ("zh-Hans", "关注 Dune，Blue和Emma", ["关注 Dune", "关注 Blue", "关注 Emma"]),
        ("zh-Hans", "静音Dune 两小时，静音Blue三天", ["静音Dune 两小时", "静音Blue三天"]), ("zh-Hans", "静音 Dune两小时", ["mute b0"]),
        ("zh-Hans", "静音Dune两小时左右，关注Blue", nil), ("zh-Hans", "静音Dune两小时后，关注Blue", nil),
        ("zh-Hans", "关注 Dune，静音 Blue 一会儿", nil), ("zh-Hans", "关注 Dune，好吗", nil), ("zh-Hans", "不要关注 Dune，Blue", nil),
        ("de", "Bewerte Dune mit 4,5", ["rate b0"]), ("de", "Bewerte Dune mit 4,5, bewerte Blue mit 3", ["Bewerte Dune mit 4,5", "bewerte Blue mit 3"]),
        ("de", "Bewerte Dune mit 4,5,bewerte Blue mit 3", ["Bewerte Dune mit 4,5", "bewerte Blue mit 3"]), ("de", "Bewerte Dune mit 9,5", nil)
    ] as [(String, String, [String]?)])
    func aCommaAsItIsTyped(locale: String, request: String, parts: [String]?) async {
        let all = Titles.things(["Dune", "Blue", "Emma"])
        let list = AskActionList {
            Titles.action("mute", needs: .all(Titles.book(all), Titles.days)) { _ in nil }.titled { "静音 \($0) \($1)" }
            Titles.action("follow", needs: Titles.book(all)) { "关注 \(Titles.title($0, all))" }
            Titles.action("rate", needs: .all(Titles.book(all), .number("stars", in: 1.0...5.0))) { _ in nil }.titled { "Bewerte \($0) mit \($1)" }
        }
        let read = await read(request, in: list, locale: locale)
        #expect(read == parts)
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

    // MARK: - Japanese and Korean

    nonisolated private static let eastern = Titles.things(["こころ", "砂の女", "Dune", "本", "광장", "토지", "바나나", "별", "아리랑과 나", "猫と庄造", "あと"])

    /// The book's own title and no more, or with its quotation marks; and a noun at
    /// its start, as a list of commands has it.
    private static let inJapanese = AskActionList {
        Titles.action("lend", needs: Titles.book(eastern)) { "\(Titles.title($0, eastern))を貸す" }
        Titles.action("back", needs: Titles.book(eastern)) { "返却: \(Titles.title($0, eastern))" }
        Titles.action("hold", needs: Titles.book(eastern)) { "取り置き: \(Titles.title($0, eastern))" }
        Titles.action("pack", needs: .things("book", upTo: 3).found { $0.matches(among: eastern) }) { (ids: [String]) in
            "\(ids.map { Titles.title($0, eastern) }.joined(separator: "、"))を入れる"
        }
    }

    private static let inKorean = AskActionList {
        Titles.action("lend", needs: Titles.book(eastern)) { "\(Titles.title($0, eastern)) 대여" }
        Titles.action("back", needs: Titles.book(eastern)) { "반납: \(Titles.title($0, eastern))" }
    }

    private nonisolated static let joined: [(String, String, [String])] = [
        ("ja", "こころと砂の女を貸す", ["こころを貸す", "砂の女を貸す"]), ("ja", "「こころ」と「砂の女」を貸す", ["「こころ」を貸す", "「砂の女」を貸す"]),
        ("ja", "こころ と Dune を貸す", ["こころ を貸す", "Dune を貸す"]), ("ja", "Duneとこころと砂の女を貸す", ["Duneを貸す", "こころを貸す", "砂の女を貸す"]),
        ("ja", "こころ、砂の女とDuneを貸す", ["こころを貸す", "砂の女を貸す", "Duneを貸す"]), ("ja", "返却: こころと取り置き: Dune", ["返却: こころ", "取り置き: Dune"]),
        // A name that has it, alone and with another.
        ("ja", "猫と庄造を貸す", ["lend b9"]), ("ja", "猫と庄造とこころを貸す", ["猫と庄造を貸す", "こころを貸す"]),
        // One card for an action that takes several.
        ("ja", "こころと砂の女を入れる", ["pack b0 b1"]),
        ("ko", "토지와 광장 대여", ["토지 대여", "광장 대여"]), ("ko", "광장과 토지 대여", ["광장 대여", "토지 대여"]), ("ko", "토지하고 광장 대여", ["토지 대여", "광장 대여"]),
        ("ko", "Dune과 토지 대여", ["Dune 대여", "토지 대여"]), ("ko", "Dune와 토지 대여", ["Dune 대여", "토지 대여"]),
        ("ko", "반납: 토지와 반납: 광장", ["반납: 토지", "반납: 광장"]), ("ko", "아리랑과 나 대여", ["lend b8"]),
        ("ko", "아리랑과 나와 토지 대여", ["아리랑과 나 대여", "토지 대여"])
    ]

    /// と, 와, 과 and 하고 right after a name, before another or a whole title.
    @Test(arguments: joined)
    func aParticleAfterANameJoinsIt(locale: String, request: String, parts: [String]) async {
        #expect(await read(request, in: locale == "ja" ? Self.inJapanese : Self.inKorean, locale: locale) == parts)
    }

    private nonisolated static let near: [(String, String)] = [
        ("ja", "こころを貸すと砂の女を貸す"), ("ja", "こころを貸すと返却: 砂の女"), ("ja", "こころと一緒に砂の女を貸す"), ("ja", "砂の女をこころと貸す"), ("ja", "こころとか砂の女を貸す"),
        ("ja", "こころという砂の女を貸す"), ("ja", "こころとノルウェイの森を貸す"), ("ja", "ノルウェイの森とこころを貸す"), ("ja", "こころとこころを貸す"), ("ja", "こころと砂の女"),
        ("ja", "こころと砂の女を貸す？"), ("ja", "こころとを貸す"), ("ja", "とこころを貸す"), ("ja", "こころや砂の女を貸す"),
        // By a name of one character a word is soon a name and と: あと is "after".
        ("ja", "本とこころを貸す"),
        // 와 after a consonant, and 과 after a vowel, are of some other word.
        ("ko", "바나나과 토지 대여"), ("ko", "광장와 토지 대여"), ("ko", "별과 토지 대여"), ("ko", "토지 대여하고 광장 대여"), ("ko", "토지와 함께 광장 대여"), ("ko", "토지와 사람들 대여"),
        ("ko", "토지하고 대여"), ("ko", "토지와 토지 대여"), ("ko", "토지와 광장"), ("ko", "토지와 광장 대여?"), ("ko", "토지랑 광장 대여")
    ]

    /// Near ones are the model's: と after a verb is "if" and after a name "with", and
    /// each is a part of other words.
    @Test(arguments: near)
    func aParticleElsewhereJoinsNothing(locale: String, request: String) async {
        #expect(await read(request, in: locale == "ja" ? Self.inJapanese : Self.inKorean, locale: locale) == nil)
    }

    /// In no other language.
    @Test(arguments: ["en_US", "zh-Hans"]) func aParticleIsItsLanguagesOwn(locale: String) async {
        #expect(await read("こころと砂の女を貸す", in: Self.inJapanese, locale: locale) == nil)
        #expect(await read("토지와 광장 대여", in: Self.inKorean, locale: locale) == nil)
    }

    /// A text with many commas is looked at no further.
    @Test func aLongListIsNotTakenApart() async {
        #expect(await read(Array(repeating: "add Dune", count: 15).joined(separator: ", "), in: Self.library) == nil)
    }
}

#endif
