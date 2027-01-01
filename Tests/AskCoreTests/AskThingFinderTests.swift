import AskActions
@testable import AskCore
import Foundation
import Testing

/// What people call one of an app's things, and which it finds
/// (`AskThingWords.matches(among:)`).
@Suite struct AskThingFinderTests {
    private nonisolated static let things = [
        ("blue", "Kind of Blue", ["Miles Davis"]), ("train", "Blue Train", ["John Coltrane"]), ("road", "Abbey Road", ["The Beatles"]),
        ("tetris", "Tetris", ["Nintendo"]), ("margaux", "Château Margaux 2015", []), ("leica", "Leica M6", []),
        ("ram", "Random Access Memories", ["Daft Punk"]), ("falcon", "Millennium Falcon", ["LEGO"]), ("castle", "Hogwarts Castle", ["LEGO"]),
        ("zelda", "The Legend of Zelda: Breath of the Wild", ["Nintendo"]), ("gatsby", "The Great Gatsby", ["F. Scott Fitzgerald"]),
        ("hobbit", "The Hobbit", ["J. R. R. Tolkien"]), ("thriller", "Thriller", ["Michael Jackson"]), ("rumours", "Rumours", ["Fleetwood Mac"]),
        ("dune", "デューン 砂の惑星", ["フランク・ハーバート"]), ("akira", "아키라", ["오토모 가쓰히로"])
    ].map { AskCalledThing(AskThing($0.0, $0.1), others: $0.2) }

    private func found(_ name: String, among things: [AskCalledThing] = things, in request: String? = nil) -> [String] {
        AskThingWords(name, in: request ?? name).matches(among: things).map(\.id).sorted()
    }

    /// By its title, by who made it, or by some words of both.
    @Test(arguments: [
        ("kind of blue", "blue"), ("Zelda", "zelda"), ("the falcon", "falcon"), ("the daft punk album", "ram"), ("coltrane", "train"),
        ("the lego falcon", "falcon"), ("the beatles record", "road"), ("gatsby", "gatsby"), ("milennium falcon", "falcon")
    ])
    func itIsFoundByItsWords(name: String, id: String) { #expect(found(name) == [id]) }

    /// By how it sounds, where the reader writes another script than it has.
    @Test(arguments: [
        ("カインド・オブ・ブルー", "blue"), ("كايند أوف بلو", "blue"), ("카인드 오브 블루", "blue"), ("ゼルダ", "zelda"), ("زيلدا", "zelda"), ("젤다", "zelda"),
        ("ビートルズ", "road"), ("비틀즈", "road"), ("البيتلز", "road"), ("ギャツビー", "gatsby"), ("Akira", "akira"), ("スリラー", "thriller"),
        ("マルゴー", "margaux"), ("フリートウッド・マックのレコード", "rumours"), ("トールキンの本", "hobbit"), ("فليتوود ماك", "rumours"),
        ("الهوبيت", "hobbit"), ("テトリス", "tetris"), ("تتريس", "tetris"), ("ライカ", "leica"), ("لايكا", "leica"), ("شاتو مارغو", "margaux")
    ])
    func itIsFoundByItsSound(name: String, id: String) { #expect(found(name) == [id]) }

    /// A name nothing has finds nothing, and never the nearest.
    @Test(arguments: [
        "Pink Floyd", "بينك فلويد", "ピンク・フロイド", "핑크 플로이드", "the moon", "ムーン", "record", "パラサイト", "فيلم", "貸しているもの", "", " "
    ])
    func whatIsNotThereIsNotFound(name: String) { #expect(found(name).isEmpty) }

    /// A number is one word, and says the same number and no longer or shorter one, in
    /// any script's digits and written onto the word before it or not. Beside one of
    /// another number, a thing is found by the same and by none else. Each is a list, a
    /// name, and what it finds: with its title alone, and by what else it goes by.
    @Test(arguments: [
        (["Air Max 9"], "Air Max 97", [], []), (["Air Max 97"], "Air Max 9", [], []), (["Air Max 9", "Air Max 97"], "Air Max 97", ["Air Max 97"], ["Air Max 97"]),
        (["Air Max 9", "Air Max 97"], "Air Max 9", ["Air Max 9"], ["Air Max 9"]), (["50"], "501", [], []), (["501"], "50", [], []), (["501"], "the blue 501", ["501"], ["501"]),
        (["Air Max 97"], "Air Max ٩٧", ["Air Max 97"], ["Air Max 97"]), (["Air Max ९७"], "air max 97", ["Air Max ९७"], ["Air Max ९७"]), (["Air Max 9"], "Air Max ٩٧", [], []),
        (["Toy Story", "Toy Story 3"], "Toy Story 3", ["Toy Story 3"], ["Toy Story 3"]), (["Toy Story", "Toy Story 3"], "Toy Story", ["Toy Story"], ["Toy Story"]),
        (["Toy Story 2", "Toy Story 4"], "Toy Story 3", [], []), (["iPhone 1", "iPhone1"], "iPhone17", [], []), (["iPhone 17", "iPhone 16"], "iPhone17", [], ["iPhone 17"]),
        (["iPhone17", "iPhone16"], "iPhone17", ["iPhone17"], ["iPhone17"]), (["Windows 3"], "Windows 3.11", [], []), (["Air Max 97"], "エアマックス97", [], ["Air Max 97"]),
        (["Air Max 95"], "エアマックス97", [], [])
    ] as [([String], String, [String], [String])])
    func aNumberIsTheSameNumber(titles: [String], name: String, byTitle: [String], byAny: [String]) {
        // In a list long enough to be made ready too.
        for others in [[], (0..<100).map { "Shelf of \($0 + 1000) Letters" }] {
            let things = (titles + others).map { AskThing($0, $0) }
            for (said, request) in [(name, "Lend \(name) to Sam"), ("", "Lend \(name) to Sam")] {
                let words = AskThingWords(said, in: request)
                #expect(words.matches(among: things).map(\.title) == byTitle, "“\(said)” in “\(request)”")
                #expect(words.matches(among: things.map { AskCalledThing($0) }).map(\.title) == (said.isEmpty ? byTitle : byAny), "“\(said)” in “\(request)”")
            }
        }
        // One written onto a word stands for no other, and a title has them in any order.
        #expect(AskThingWords("U2 War", in: "U2 War").matches(among: [AskThing("war", "War (U2)"), AskThing("two", "War 2")]).map(\.id) == ["war"])
        // By the name of whoever made it.
        #expect(AskThingWords("Blink 18", in: "Blink 18").matches(among: [AskCalledThing(AskThing("enema", "Enema"), others: ["Blink 182"])]).isEmpty)
    }

    /// A number is the same however it is written: 1, 01 and ١. Each is a list, a name,
    /// and what it finds, in order.
    @Test(arguments: [
        (["Volume 01"], "Volume 1", ["Volume 01"], ["Volume 01"]), (["Volume 1"], "Volume 01", ["Volume 1"], ["Volume 1"]), (["Volume ٠١"], "volume 1", ["Volume ٠١"], ["Volume ٠١"]),
        (["Volume 001"], "Volume ١", ["Volume 001"], ["Volume 001"]), (["Volume 10", "Volume 1"], "Volume 010", ["Volume 10"], ["Volume 10"]), (["Volume 010"], "Volume 1", [], []),
        (["50"], "050", ["50"], ["50"]), (["Room 0"], "Room 00", ["Room 0"], ["Room 0"]), (["iPhone 017", "iPhone 16"], "iPhone17", [], ["iPhone 017"]),
        (["007 Legends"], "7 legends", ["007 Legends"], ["007 Legends"]), (["Volume 02"], "Volume 1", [], []),
        // What comes after a point or a colon is a part of a number.
        (["Windows 1.5"], "Windows 1.05", [], []), (["Windows 1.05"], "Windows 1.05", ["Windows 1.05"], ["Windows 1.05"]), (["Windows 01.05"], "Windows 1.05", ["Windows 01.05"], ["Windows 01.05"]),
        // The one written as they wrote it, or both where neither is.
        (["Agent 007", "Agent 7"], "Agent 7", ["Agent 7"], ["Agent 7"]), (["Agent 7", "Agent 007"], "agent 007", ["Agent 007"], ["Agent 007"]), (["Agent 007", "Agent 7"], "Agent ٧", ["Agent 7"], ["Agent 7"]),
        (["Agent 7", "Agent 007"], "Agent 07", ["Agent 7", "Agent 007"], ["Agent 7", "Agent 007"])
    ] as [([String], String, [String], [String])])
    func aNumberIsTheSameHoweverItIsWritten(titles: [String], name: String, byTitle: [String], byAny: [String]) {
        aNumberIsTheSameNumber(titles: titles, name: name, byTitle: byTitle, byAny: byAny)
    }

    /// Where a name is a part of both, the one with its number as they wrote it is the
    /// first.
    @Test(arguments: [("the agent 7 file", ["Agent 7 File", "Agent 007 File"]), ("the agent 007 file", ["Agent 007 File", "Agent 7 File"])])
    func theOneWrittenAsTheyWroteItGoesFirst(name: String, titles: [String]) {
        for name in [name, String(name.dropFirst(4).dropLast(5)) + " file"] {
            let words = AskThingWords(name, in: "Lend \(name) to Sam")
            for things in [titles, titles.reversed()] {
                let found = words.matches(among: things.map { AskCalledThing(AskThing($0, $0)) }).map(\.title)
                #expect(found.first == titles[0], "“\(name)”")
            }
        }
        let words = AskThingWords("7 agent", in: "Lend 7 agent to Sam")
        for things in [["Agent 7", "Agent 007"], ["Agent 007", "Agent 7"]] {
            #expect(words.matches(among: things.map { AskThing($0, $0) }).map(\.title) == ["Agent 7", "Agent 007"])
            #expect(words.matches(among: things.map { AskCalledThing(AskThing($0, $0)) }).map(\.title) == ["Agent 7", "Agent 007"])
        }
    }

    /// A name that was written and that nothing has isn't taken for another in the
    /// request. With none, or one that was never written, all of it is looked
    /// through.
    @Test func aNameThatWasWrittenIsTheOnlyOneLookedFor() {
        let books = Self.things + [AskCalledThing(AskThing("books", "本"))]
        #expect(found("Nevermind", in: "Lend Nevermind and Abbey Road").isEmpty)
        #expect(found("Nevermind", in: "Lend Nevermind to Akira's friend, not Thriller").isEmpty)
        #expect(found("メタリカ", among: books, in: "メタリカ、全部で6本").isEmpty)
        #expect(found("", in: "Lend Abbey Road to Sam") == ["road"])
        #expect(found("The Abbey", in: "Lend Abbey Road to Sam") == ["road"])
        #expect(found("本", among: books) == ["books"])
    }

    @Test func whatTwoShareFindsBoth() { #expect(found("the lego set") == ["castle", "falcon"]) }

    /// One that the action would change nothing about is found where no other has
    /// the name, for the action to say so.
    @Test func oneThatIsNotWantedComesLast() {
        let lent = AskCalledThing(AskThing("lent", "Kind of Blue"), isWanted: false), home = AskCalledThing(AskThing("home", "Kind of Blue"))
        #expect(found("kind of blue", among: [lent, home]) == ["home"])
        #expect(found("kind of blue", among: [lent]) == ["lent"])
    }

    @Test(arguments: [
        ("the blue 501", ["blue", "501"]), ("ゼルダの本", ["ゼルダ"]), ("my old one", []), ("젤다 책", ["젤다"])
    ])
    func aWordTellsWhereItSaysMoreThanMost(text: String, words: [String]) { #expect(AskThingWords.telling(in: text) == words) }
}
