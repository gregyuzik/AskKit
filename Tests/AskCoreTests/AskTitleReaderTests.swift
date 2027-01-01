#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// **A request that is a card's own title, and nothing else, is that card**
/// (`AskTitleReader`). Whatever else is in it is a model's to read: a card
/// nobody asked for is worse than a slow one.
@Suite(.hangBackstop) struct AskTitleReaderTests {
    /// What one language's app writes on its cards, and what a reader types that
    /// is near to it.
    nonisolated struct Wording: Sendable, CustomTestStringConvertible {
        let locale: String, title: String, other: String
        let lend: String, back: String, hold: String, not: String, both: String
        var testDescription: String { locale }

        func says(_ words: String, _ first: String? = nil, _ second: String = "") -> String {
            words.replacing("%1$@", with: first ?? title).replacing("%@", with: first ?? title).replacing("%2$@", with: second)
        }
    }

    nonisolated static func action<Input: Sendable>(
        _ id: String, _ title: String? = nil, needs: AskNeed<Input>, _ summary: @escaping @Sendable (Input) -> String?
    ) -> AskAction<Input, Never> {
        AskAction(id: id, title: title ?? id, systemImage: "book", needs: needs, summary: { summary($0) }, opens: .page)
    }

    nonisolated static func things(_ titles: [String]) -> [AskThing] { titles.enumerated().map { AskThing("b\($0.offset)", $0.element) } }

    nonisolated static func book(_ things: [AskThing]) -> AskNeed<String> { .thing("book").found { $0.matches(among: things) } }

    nonisolated static func title(_ id: String, _ things: [AskThing]) -> String { things.first { $0.id == id }?.title ?? id }

    nonisolated static let days = AskNeed<Duration>.length("for", in: .seconds(60) ... .seconds(90 * 86_400))

    /// `length` as the card of an app in `locale` has it.
    nonisolated static func shown(_ length: Duration, _ locale: String = "en_US") -> String {
        length.formatted(.units(allowed: [.weeks, .days, .hours, .minutes], width: .wide).locale(Locale(identifier: locale)))
    }

    private static func read(
        _ request: String, in list: AskActionList, locale: String = "en_US", undoable: [AskProposal]? = nil
    ) async -> AskTitledOrder? {
        let clock = TestClock(), seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        let desk = AskOrderDesk(
            actions: AskChatActions(list, readsTitles: true), filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: locale), deadline: clock.now + .seconds(45), undoable: undoable
        )
        return await AskTitleReader(desk: desk, request: request)?.order()
    }

    /// The action and the values of the card `request` is, in one line, or nil
    /// where it is none.
    static func card(_ request: String, in list: AskActionList, locale: String = "en_US") async -> String? {
        guard let titled = await read(request, in: list, locale: locale) else { return nil }
        guard case .action(let order, let about) = titled.what else { return titled.name }
        let values = order.values.sorted { $0.key < $1.key }.map { name, value in
            switch value {
            case .flag(let flag): "\(name)=\(flag)"
            case .number(let number): "\(name)=\(number.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX"))))"
            case .text(let text): "\(name)=\(text)"
            case .list(let list): "\(name)=\(list.joined(separator: "+"))"
            }
        }
        return ([order.action.id] + (about?.things.map(\.id) ?? []) + values).joined(separator: " ")
    }

    // MARK: - In every language

    nonisolated static let wordings: [Wording] = [
        .init(
            locale: "en", title: "Dune", other: "The Peregrine",
            lend: "Mark %@ as lent", back: "%@ is back",
            hold: "Keep %1$@ on hold for %2$@",
            not: "Don't mark %@ as lent", both: "Mark %1$@ and %2$@ as lent"
        ),
        .init(
            locale: "ar", title: "موسم الهجرة", other: "الأيام",
            lend: "ضع علامة على %@ بأنه مُعار", back: "عاد %@",
            hold: "أبقِ %1$@ محجوزًا لمدة %2$@",
            not: "لا تضع علامة على %@ بأنه مُعار", both: "ضع علامة على %1$@ و%2$@ بأنهما مُعاران"
        ),
        .init(
            locale: "cs", title: "Saturnin", other: "Kytice",
            lend: "Označ %@ jako půjčené", back: "%@ je zpátky",
            hold: "Drž %1$@ na %2$@ stranou",
            not: "Neoznačuj %@ jako půjčené", both: "Označ %1$@ a %2$@ jako půjčené"
        ),
        .init(
            locale: "da", title: "Pelle Erobreren", other: "Babettes gæstebud",
            lend: "Markér %@ som udlånt", back: "%@ er tilbage",
            hold: "Sæt %1$@ på hold i %2$@",
            not: "Markér ikke %@ som udlånt", both: "Markér %1$@ og %2$@ som udlånt"
        ),
        .init(
            locale: "de", title: "Der Prozeß", other: "Der Zauberberg",
            lend: "Markiere %@ als verliehen", back: "%@ ist zurück",
            hold: "Halte %1$@ für %2$@ zurück",
            not: "Markiere %@ nicht als verliehen", both: "Markiere %1$@ und %2$@ als verliehen"
        ),
        .init(
            locale: "es", title: "Don Quijote", other: "La colmena",
            lend: "Marca %@ como prestado", back: "%@ ha vuelto",
            hold: "Mantén %1$@ en espera durante %2$@",
            not: "No marques %@ como prestado", both: "Marca %1$@ y %2$@ como prestados"
        ),
        .init(
            locale: "es-MX", title: "Pedro Páramo", other: "Aura",
            lend: "Marca %@ como prestado", back: "%@ ya regresó",
            hold: "Mantén %1$@ en espera por %2$@",
            not: "No marques %@ como prestado", both: "Marca %1$@ y %2$@ como prestados"
        ),
        .init(
            locale: "fr", title: "L’Étranger", other: "La Peste",
            lend: "Marque %@ comme prêté", back: "%@ est de retour",
            hold: "Mets %1$@ en attente pendant %2$@",
            not: "Ne marque pas %@ comme prêté", both: "Marque %1$@ et %2$@ comme prêtés"
        ),
        .init(
            locale: "he", title: "חולית", other: "אמה",
            lend: "סמן את %@ כמושאל", back: "%@ חזר",
            hold: "שים את %1$@ בהמתנה למשך %2$@",
            not: "אל תסמן את %@ כמושאל", both: "סמן את %1$@ ואת %2$@ כמושאלים"
        ),
        .init(
            locale: "id", title: "Laskar Pelangi", other: "Bumi Manusia",
            lend: "Tandai %@ sebagai dipinjam", back: "%@ sudah kembali",
            hold: "Tahan %1$@ selama %2$@",
            not: "Jangan tandai %@ sebagai dipinjam", both: "Tandai %1$@ dan %2$@ sebagai dipinjam"
        ),
        .init(
            locale: "it", title: "Il gattopardo", other: "Se questo è un uomo",
            lend: "Segna %@ come prestato", back: "%@ è di ritorno",
            hold: "Tieni %1$@ in sospeso per %2$@",
            not: "Non segnare %@ come prestato", both: "Segna %1$@ e %2$@ come prestati"
        ),
        .init(
            locale: "ja", title: "こころ", other: "砂の女",
            lend: "「%@」を貸し出し中にして", back: "「%@」が戻ってきた",
            hold: "「%1$@」を%2$@のあいだ取り置いて",
            not: "「%@」を貸し出し中にしないで", both: "「%1$@」と「%2$@」を貸し出し中にして"
        ),
        .init(
            locale: "ko", title: "토지", other: "소년이 온다",
            lend: "%@을(를) 대여 중으로 표시해", back: "%@ 돌아왔어",
            hold: "%1$@을(를) %2$@ 동안 보류해",
            not: "%@을(를) 대여 중으로 표시하지 마", both: "%1$@와(과) %2$@을(를) 대여 중으로 표시해"
        ),
        .init(
            locale: "nb", title: "Sult", other: "Victoria",
            lend: "Merk %@ som utlånt", back: "%@ er tilbake",
            hold: "Sett %1$@ på vent i %2$@",
            not: "Ikke merk %@ som utlånt", both: "Merk %1$@ og %2$@ som utlånt"
        ),
        .init(
            locale: "nl", title: "Max Havelaar", other: "De avonden",
            lend: "Markeer %@ als uitgeleend", back: "%@ is terug",
            hold: "Zet %1$@ voor %2$@ in de wacht",
            not: "Markeer %@ niet als uitgeleend", both: "Markeer %1$@ en %2$@ als uitgeleend"
        ),
        .init(
            locale: "pl", title: "Lalka", other: "Potop",
            lend: "Oznacz „%@” jako wypożyczone", back: "„%@” jest z powrotem",
            hold: "Odłóż „%1$@” na %2$@",
            not: "Nie oznaczaj „%@” jako wypożyczone", both: "Oznacz „%1$@” i „%2$@” jako wypożyczone"
        ),
        .init(
            locale: "pt-BR", title: "Dom Casmurro", other: "Vidas Secas",
            lend: "Marque %@ como emprestado", back: "%@ voltou",
            hold: "Mantenha %1$@ em espera por %2$@",
            not: "Não marque %@ como emprestado", both: "Marque %1$@ e %2$@ como emprestados"
        ),
        .init(
            locale: "ru", title: "Идиот", other: "Мёртвые души",
            lend: "Отметь «%@» как одолженную", back: "«%@» вернули",
            hold: "Отложи «%1$@» на %2$@",
            not: "Не отмечай «%@» как одолженную", both: "Отметь «%1$@» и «%2$@» как одолженные"
        ),
        .init(
            locale: "sv", title: "Röde Orm", other: "Gösta Berlings saga",
            lend: "Markera %@ som utlånad", back: "%@ är tillbaka",
            hold: "Reservera %1$@ under %2$@",
            not: "Markera inte %@ som utlånad", both: "Markera %1$@ och %2$@ som utlånade"
        ),
        .init(
            locale: "th", title: "สี่แผ่นดิน", other: "คำพิพากษา",
            lend: "ทำเครื่องหมาย %@ ว่าถูกยืมไปแล้ว", back: "%@ กลับมาแล้ว",
            hold: "พัก %1$@ ไว้เป็นเวลา %2$@",
            not: "อย่าทำเครื่องหมาย %@ ว่าถูกยืมไปแล้ว", both: "ทำเครื่องหมาย %1$@ และ %2$@ ว่าถูกยืมไปแล้ว"
        ),
        .init(
            locale: "tr", title: "İnce Memed", other: "Kürk Mantolu Madonna",
            lend: "%@ ödünç verildi olarak işaretle", back: "%@ geri döndü",
            hold: "%1$@ öğesini %2$@ boyunca beklemede tut",
            not: "%@ ödünç verildi olarak işaretleme", both: "%1$@ ve %2$@ öğelerini ödünç verildi olarak işaretle"
        ),
        .init(
            locale: "uk", title: "Тигролови", other: "Енеїда",
            lend: "Познач «%@» як позичене", back: "«%@» повернули",
            hold: "Відклади «%1$@» на %2$@",
            not: "Не познач «%@» як позичене", both: "Познач «%1$@» і «%2$@» як позичені"
        ),
        .init(
            locale: "vi", title: "Số đỏ", other: "Tắt đèn",
            lend: "Đánh dấu %@ là đã cho mượn", back: "%@ đã được trả lại",
            hold: "Tạm giữ %1$@ trong %2$@",
            not: "Đừng đánh dấu %@ là đã cho mượn", both: "Đánh dấu %1$@ và %2$@ là đã cho mượn"
        ),
        .init(
            locale: "zh-Hans", title: "三体", other: "活着",
            lend: "把“%@”标记为已借出", back: "“%@”已归还",
            hold: "把“%1$@”暂留%2$@",
            not: "不要把“%@”标记为已借出", both: "把“%1$@”和“%2$@”标记为已借出"
        ),
        .init(
            locale: "zh-Hant", title: "三體", other: "活著",
            lend: "把「%@」標記為已借出", back: "「%@」已歸還",
            hold: "把「%1$@」暫留%2$@",
            not: "不要把「%@」標記為已借出", both: "把「%1$@」和「%2$@」標記為已借出"
        )
    ]

    nonisolated private static func list(_ wording: Wording) -> AskActionList {
        let all = things([wording.title, wording.other])
        return AskActionList {
            action("lend", needs: book(all)) { wording.says(wording.lend, title($0, all)) }
            action("back", needs: book(all)) { wording.says(wording.back, title($0, all)) }
            action("hold", needs: .all(book(all), days)) { wording.says(wording.hold, title($0.0, all), shown($0.1, wording.locale)) }
        }
    }

    @Test func everyLanguageOfTheAppsIsHere() { #expect(Set(Self.wordings.map(\.locale)).count == 25) }

    /// As the card has it, and as somebody types it: in capitals, without its
    /// accents, its quotes or its width, with a final stop, and with quotes of
    /// another kind round the name.
    @Test(arguments: wordings) func aCardsTitleIsThatCard(_ wording: Wording) async throws {
        let list = Self.list(wording), locale = wording.locale
        for (index, title) in [wording.title, wording.other].enumerated() {
            for (action, words) in [("lend", wording.lend), ("back", wording.back)] {
                let written = wording.says(words, title), stop = ["ja", "zh-Hans", "zh-Hant"].contains(locale) ? "。" : "."
                var typed = [
                    written, written + stop, "  \(written) ", written.lowercased(), written.uppercased(), wording.says(words, "“\(title)”"),
                    wording.says(words, "«\u{A0}\(title)\u{A0}»"), written.filter { !"“”„«»「」".contains($0) },
                    "\u{2067}" + wording.says(words, "\u{2068}\(title)\u{2069}"), written.decomposedStringWithCanonicalMapping
                ]
                // Thai's marks are vowels and tones.
                if locale != "th" { typed.append(written.folding(options: .diacriticInsensitive, locale: nil)) }
                if let wide = written.applyingTransform(.fullwidthToHalfwidth, reverse: true), !["ko", "ar", "he"].contains(locale) { typed.append(wide) }
                // The particle a reader picks of the two an app writes for any name.
                if locale == "ko" { typed += [written.replacing("을(를)", with: "을"), written.replacing("을(를)", with: "를")] }
                for request in typed {
                    #expect(await Self.card(request, in: list, locale: locale) == "\(action) b\(index)", "“\(request)”")
                }
            }
        }
    }

    /// A length is one of the card's too, as the app writes it or in words.
    @Test(arguments: wordings) func aLengthInACardsTitleIsRead(_ wording: Wording) async throws {
        let length = Self.shown(.seconds(3 * 86_400), wording.locale)
        #expect(await Self.card(wording.says(wording.hold, nil, length), in: Self.list(wording), locale: wording.locale) == "hold b0 for=259200")
    }

    /// The same words with more in them, or something else meant.
    @Test(arguments: wordings) func whatIsOnlyNearToItIsTheModels(_ wording: Wording) async throws {
        let list = Self.list(wording), lend = wording.says(wording.lend), back = wording.says(wording.back)
        let near = [
            lend + "?", lend + "？", back + " ?", lend + "؟", "“\(lend)?”", wording.says(wording.not), wording.says(wording.both, nil, wording.other),
            wording.says(wording.lend, wording.title + " " + wording.other), wording.says(wording.lend, wording.title + "’s"),
            lend + " " + lend, lend + "\n" + back, wording.says(wording.lend, ""), wording.says(wording.lend, "xyz"), wording.title,
            lend + " " + Self.shown(.seconds(3 * 86_400), wording.locale), lend + " 3", lend + "!", lend + "..."
        ]
        for request in near {
            #expect(await Self.card(request, in: list, locale: wording.locale) == nil, "“\(request)”")
        }
    }

    // MARK: - Names

    nonisolated private static let odd = [
        "...And Then There Were None", "Ender’s Game", "Who Goes There?", "Mr.", "2001: A Space Odyssey", "\"Repent, Harlequin!\"", "7\" Singles",
        "S.", "Yes/No", "Lent", "Mark", "As", "Mark as Lent", "24 Hours", "1984", "U.S.A.", "WALL·E", "M*A*S*H", "😀", "Notes — Part 2"
    ]

    /// Each name as it stands, whatever is in it: a name's own punctuation, a
    /// word of the title, and a length. One that ends its title with a question
    /// mark is a question, as far as code can tell.
    @Test(arguments: odd) func aNameIsTheWholeOfIt(name: String) async throws {
        let all = Self.things(Self.odd), id = try #require(all.first { $0.title == name }).id
        let list = AskActionList {
            Self.action("lend", needs: Self.book(all)) { "Mark \(Self.title($0, all)) as lent" }
            Self.action("pack", needs: Self.book(all)) { "Pack \(Self.title($0, all))" }
            Self.action("back", needs: Self.book(all)) { "\(Self.title($0, all)) is back" }
            Self.action("rest", needs: .all(Self.book(all), Self.days)) { "Leave \(Self.title($0.0, all)) out for \(Self.shown($0.1))" }
        }
        #expect(await Self.card("Mark \(name) as lent", in: list) == "lend \(id)")
        #expect(await Self.card("\(name) is back.", in: list) == "back \(id)")
        #expect(await Self.card("leave \(name) out for three days", in: list) == "rest \(id) for=259200")
        #expect(await Self.card("Pack \(name)", in: list) == (name.hasSuffix("?") ? nil : "pack \(id)"))
    }

    @Test func aNameInALongerOneIsTheNameWritten() async {
        let all = Self.things(["Dune", "Dune Messiah", "Blue", "Kind of Blue", "Blue 5"])
        let list = AskActionList {
            Self.action("pack", needs: Self.book(all)) { "Pack \(Self.title($0, all))" }
            Self.action("rate", needs: .all(Self.book(all), .number("stars", in: 1...5))) { "Give \(Self.title($0.0, all)) \($0.1) of 5" }
                .titled { "Rate \($0)" }
        }
        #expect(await Self.card("Pack Dune", in: list) == "pack b0")
        #expect(await Self.card("Pack Dune Messiah", in: list) == "pack b1")
        #expect(await Self.card("Pack Kind of Blue", in: list) == "pack b3")
        #expect(await Self.card("Rate Kind of Blue 4", in: list) == "rate b3 stars=4")
    }

    /// A number at the end of a name is that number, and never the start of another.
    /// After a name with none it is a value, where the action takes one.
    @Test func aNumberInANameIsThatNumber() async {
        let all = Self.things(["Air Max 9", "Air Max 97", "Toy Story", "50"])
        let list = AskActionList {
            Self.action("pack", needs: Self.book(all)) { "Pack \(Self.title($0, all))" }
            Self.action("rate", needs: .all(Self.book(all), .number("stars", in: 1...9))) { _ in nil }.titled { "Rate \($0)" }.titled { "Rate \($0) \($1)" }
        }
        for (request, card) in [
            ("Pack Air Max 97", "pack b1"), ("Pack Air Max 9", "pack b0"), ("Pack Air Max ٩٧", "pack b1"), ("Pack Air Max 970", nil), ("Pack 501", nil), ("Pack 50", "pack b3"),
            ("Rate Toy Story 3", "rate b2 stars=3"), ("Rate Air Max 97 3", "rate b1 stars=3"), ("Rate Air Max ٩٧ 3", "rate b1 stars=3"), ("Pack Toy Story 3", nil)
        ] as [(String, String?)] {
            #expect(await Self.card(request, in: list) == card, "“\(request)”")
        }
    }

    /// However it is written, and with two that are written apart the one that is
    /// written as they wrote it. With neither, it is no one card.
    @Test func aNumberInANameIsReadByItsValue() async {
        let all = Self.things(["Volume 01", "Agent 7", "Agent 007", "24 Hours"])
        let list = AskActionList {
            Self.action("pack", needs: Self.book(all)) { "Pack \(Self.title($0, all))" }
            Self.action("rate", needs: .all(Self.book(all), .number("stars", in: 1...9))) { _ in nil }.titled { "Rate \($0)" }.titled { "Rate \($0) \($1)" }
        }
        for (request, card) in [
            ("Pack Volume 1", "pack b0"), ("Pack Volume 01", "pack b0"), ("Pack Volume ١", "pack b0"), ("Pack Volume 10", nil), ("Rate Volume 1 5", "rate b0 stars=5"),
            ("Rate Volume 001 5", "rate b0 stars=5"), ("Pack Agent 7", "pack b1"), ("Pack Agent 007", "pack b2"), ("Pack Agent 07", nil), ("Rate Agent 7 3", "rate b1 stars=3"),
            ("Pack 024 Hours", "pack b3")
        ] as [(String, String?)] {
            #expect(await Self.card(request, in: list) == card, "“\(request)”")
        }
    }

    /// Two things of one name are the reader's to choose between, and the name
    /// of one the app finds and doesn't call so is no name of it here.
    @Test func oneThingHasToBeMeant() async {
        func list(_ things: [AskThing]) -> AskActionList {
            AskActionList { Self.action("pack", needs: Self.book(things)) { "Pack \(Self.title($0, things))" } }
        }
        #expect(await Self.card("Pack Dune", in: list(Self.things(["Dune", "Dune"]))) == nil)
        #expect(await Self.card("Pack cafe", in: list(Self.things(["Café", "Cafe"]))) == nil)
        #expect(await Self.card("Pack Peregrine", in: list(Self.things(["The Peregrine"]))) == nil)
        // A lookup that isn't sure of it.
        let all = Self.things(["Dune", "Dune Messiah"])
        let unsure = AskActionList {
            Self.action("pack", needs: AskNeed<String>.thing("book").found { _ in all }) { "Pack \(Self.title($0, all))" }
        }
        #expect(await Self.card("Pack Dune", in: unsure) == nil)
    }

    // MARK: - Actions

    @Test func oneActionHasToBeMeant() async {
        let books = Self.things(["Dune", "Blue"]), records = [AskThing("r1", "Blue")]
        let record = AskNeed<String>.thing("record").found { $0.matches(among: records) }
        let list = AskActionList {
            Self.action("rate_book", needs: Self.book(books)) { "Rate \(Self.title($0, books))" }
            Self.action("rate_record", needs: record) { "Rate \(Self.title($0, records))" }
            Self.action("pack", "Tidy Up", needs: .nothing) { _ in nil }
            Self.action("sort", "Tidy Up", needs: .nothing) { _ in nil }
        }
        #expect(await Self.card("Rate Dune", in: list) == "rate_book b0")
        #expect(await Self.card("Rate Blue", in: list) == nil)
        #expect(await Self.card("Tidy up", in: list) == nil)
    }

    nonisolated private static func shown(_ time: AskClockTime) -> String {
        "\(time.hour % 12 == 0 ? 12 : time.hour % 12):\(time.minute < 10 ? "0" : "")\(time.minute) \(time.hour < 12 ? "AM" : "PM")"
    }

    private nonisolated enum Key: String, CaseIterable { case year, title }

    /// An action that is about no thing, by its title or by its card's. Where it
    /// needs something, its title is a label and its card's says what.
    @Test(arguments: [
        ("Back up now", "backup"), ("Show by year.", "years"), ("Your library by year", "years"), ("Turn the daily pick on", "pick on=true"),
        ("turn the daily pick off", "pick on=false"), ("Sort the library by title", "sort by=title"), ("Undo", "undo"), ("Undo.", "undo"),
        ("Undo this change", "undo"), ("Undo these changes", "undo_all"), ("Daily pick", nil), ("Sort", nil), ("Sort the library by", nil),
        ("Sort the library by title and year", nil), ("Undo that", nil), ("Undo?", nil), ("Don’t back up now", nil), ("Back up", nil),
        ("Wake me up at 7 am", "wake at=07:00"), ("Wake me up at 7:00 AM", "wake at=07:00"), ("Wake me up at 7", nil), ("Wake me up before 7 am", nil),
        ("Quiet from 10 pm to 7 am", "quiet hours=22:00-07:00"), ("Quiet from 10 pm", nil)
    ] as [(String, String?)])
    func anActionWithNoThing(request: String, card: String?) async {
        let list = AskActionList {
            Self.action("backup", "Back Up Now", needs: .nothing) { _ in nil }
            Self.action("years", "Show by Year", needs: .nothing) { _ in "Your library by year" }
            Self.action("pick", "Daily Pick", needs: .onOff("on")) { "Turn the daily pick \($0 ? "on" : "off")" }
            Self.action("sort", "Sort", needs: .choice("by", Key.allCases) { $0.rawValue }) { "Sort the library by \($0.rawValue)" }
            Self.action("wake", "Alarm", needs: .time("at")) { "Wake me up at \(Self.shown($0))" }
            Self.action("quiet", "Quiet Hours", needs: .hours("hours")) { "Quiet from \(Self.shown($0.from)) to \(Self.shown($0.until))" }
        }
        #expect(await Self.card(request, in: list) == card)
    }

    // MARK: - What is left at the end

    /// A length, a day or a number after the title, where the app's own words
    /// for it, or none, are all that stands before it.
    @Test(arguments: [
        ("Mute Dune", "mute b0"), ("Mute Dune for 2 hours", "mute b0 for=7200"), ("Mute Dune for two hours.", "mute b0 for=7200"),
        ("Mute Dune 2 hours", "mute b0 for=7200"), ("Mute Dune for half an hour", "mute b0 for=1800"),
        // None of these is for that long.
        ("Mute Dune in 2 hours", nil), ("Mute Dune within 2 hours", nil), ("Mute Dune after 2 hours", nil), ("Mute Dune for 2 hours please", nil),
        ("Mute Dune for 2 or 3 hours", nil), ("Mute Dune not for 2 hours", nil), ("Mute Dune for 2 hours?", nil), ("Mute Dune every 2 hours", nil),
        ("Mute Dune for 2 hours and Blue", nil), ("Mute Dune and Blue for 2 hours", nil), ("Mute Dune for 2 hours tomorrow", nil),
        ("Mute Dune tomorrow", nil), ("Mute Dune until Friday", nil), ("Mute Dune for 200 days", nil), ("Mute Dune for > 2 hours", nil),
        ("Rate Dune", "rate b0"), ("Rate Dune 5", "rate b0 stars=5"), ("Rate Dune five", "rate b0 stars=5"), ("Give Dune 5 of 5", "rate b0 stars=5"),
        ("Rate Dune 6", nil), ("Rate Dune -5", nil), ("Rate Dune 4.5", nil), ("Rate Dune 5 stars", nil), ("Rate Dune 5 4", nil), ("Rate Dune 4/5", nil),
        ("Rate Dune 5%", nil), ("Rate Dune not 5", nil), ("Rate Dune #5", nil),
        ("I bought Dune yesterday", "bought b0 on=day"), ("I bought Dune on January 3, 2024", "bought b0 on=2024-01-03"), ("I bought Dune January 3, 2024", "bought b0 on=2024-01-03"),
        ("Dune: bought on January 3, 2024", "bought b0 on=2024-01-03"), ("I bought Dune before yesterday", nil), ("I bought Dune not yesterday", nil),
        ("I bought Dune January 3", nil), ("I bought Dune yesterday or today", nil),
        // What can be left out is no date to guess at, and a name isn't asked of the words.
        ("Lend Dune", "lend b0"), ("Lend Dune tomorrow", nil), ("Lend Dune to Ana", nil), ("Lend Dune Ana", nil)
    ] as [(String, String?)])
    func whatIsLeftOverAtTheEnd(request: String, card: String?) async {
        let all = Self.things(["Dune", "Blue"])
        let mute = AskAction<(String, Duration?), Never>(
            id: "mute", title: "Mute", systemImage: "bell", needs: .all(Self.book(all), .optional(Self.days)),
            summary: { "Mute \(Self.title($0.0, all))" }, button: { $0.1.map { "Mute for \(Self.shown($0))" } }, opens: .page
        )
        let list = AskActionList {
            mute
            Self.action("rate", needs: .all(Self.book(all), .number("stars", in: 1...5))) { "Give \(Self.title($0.0, all)) \($0.1) of 5" }
                .titled { "Rate \($0)" }
            Self.action("bought", needs: .all(Self.book(all), .day("on"))) { book, day in
                "\(Self.title(book, all)): bought on \(day == AskDay(year: 2024, month: 1, day: 3) ? "January 3, 2024" : "another day")"
            }.titled { "I bought \($0)" }
            Self.action("lend", needs: .all(Self.book(all), .text("borrower", upTo: 40), .optional(.day("due")))) { "Lend \(Self.title($0.0, all)) to \($0.1)" }
                .titled { "Lend \($0)" }
        }
        let read = await Self.card(request, in: list)
        if card?.hasSuffix("on=day") == true {
            #expect(read?.hasPrefix("bought b0 on=20") == true)
        } else {
            #expect(read == card)
        }
    }

    /// Every request waits for the lookups, so each kind of thing is looked for
    /// once. An action that knows its title and finds other things has its own
    /// looked for where the request could be that.
    @Test func aKindOfThingIsLookedForOnce() async {
        let asked = Mutex<[String]>([])
        func list(titled: Bool) -> AskActionList {
            func book(_ id: String, _ titles: [String]) -> AskNeed<String> {
                .thing("book").found { words in
                    asked.withLock { $0.append(id) }
                    return words.matches(among: Self.things(titles))
                }
            }
            return AskActionList {
                Self.action("stop", needs: book("stop", ["Dune"])) { _ in "Stop watching Dune" }
                for number in 1...5 { Self.action("more\(number)", needs: book("more", ["Dune"])) { _ in nil } }
                let watch = Self.action("watch", needs: book("watch", ["Dune", "Blue"])) { "Watch \($0 == "b0" ? "Dune" : "Blue")" }
                titled ? watch.titled { "Watch \($0)" } : watch
            }
        }
        func lookups(_ request: String, titled: Bool) async -> [String] {
            asked.withLock { $0 = [] }
            _ = await Self.card(request, in: list(titled: titled))
            return asked.withLock { $0 }
        }
        #expect(await lookups("What is new today", titled: true) == ["stop"])
        #expect(await lookups("Tell me about Dune", titled: true) == ["stop"])
        #expect(await lookups("Watch Dune", titled: true) == ["stop", "watch"])
        #expect(await Self.card("Watch Blue", in: list(titled: true)) == "watch b1")
        #expect(await Self.card("Watch Blue", in: list(titled: false)) == nil)
    }

    /// The app's other words for it are the order without what it still needs,
    /// and are nothing where they don't say which thing.
    @Test func aTitleNamesItsThing() async {
        let all = Self.things(["Dune", "Blue"])
        let list = AskActionList {
            Self.action("lend", needs: .all(Self.book(all), .text("borrower", upTo: 40))) { "Lend \(Self.title($0.0, all)) to \($0.1)" }.titled { _ in "Lend it" }
            Self.action("delete", needs: .things("book", upTo: 3).found { $0.matches(among: all) }) { (ids: [String]) in
                "Delete \(ids.map { Self.title($0, all) }.formatted(.list(type: .and)))"
            }
            Self.action("drop", needs: Self.book(all)) { "Drop the book \($0)" }
        }
        #expect(await Self.card("Lend it", in: list) == nil)
        #expect(await Self.card("Delete Dune", in: list) == "delete b0")
        #expect(await Self.card("Delete Dune and Blue", in: list) == nil)
        #expect(await Self.card("Drop the book b0", in: list) == nil)
    }

    @Test func aTitleForAThingNeedsOne() {
        #expect(AskActionList { Self.action("backup", needs: .nothing) { _ in nil }.titled { "Back up \($0)" } }.mistakes == [
            "backup has a title for a thing, and needs none"
        ])
    }
}

#endif
