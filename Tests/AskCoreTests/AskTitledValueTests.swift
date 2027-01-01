#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Testing
@testable import AskCore

/// **A title can have a place for a value**, where the app's own text in each
/// language has it: "Halte Dune für 2 Stunden zurück". A switch has a title for
/// on and one for off, and a choice one with the choice's own title in it
/// (`AskAction.titled(_:)`). What a title is besides, `AskTitleReaderTests` has.
@Suite(.hangBackstop) struct AskTitledValueTests {
    private typealias Titles = AskTitleReaderTests

    /// How one language's app has a length in the title of a hold, two hours and
    /// one as they are typed there, and what is near to it.
    nonisolated struct Wording: Sendable, CustomTestStringConvertible {
        let locale: String, title: String, other: String
        let keep: String, twoHours: [String], anHour: String
        let not: String, or: String
        var testDescription: String { locale }

        static func says(_ words: String, _ name: String, _ length: String) -> String {
            words.replacing("%1$@", with: name).replacing("%2$@", with: length)
        }

        func says(_ length: String, of name: String? = nil) -> String { Self.says(keep, name ?? title, length) }
    }

    nonisolated private static let wordings: [Wording] = [
        .init(
            locale: "en", title: "Dune", other: "The Peregrine",
            keep: "Put %1$@ on hold for %2$@", twoHours: ["2 hours", "two hours", "2h"], anHour: "an hour",
            not: "Don’t put %1$@ on hold for %2$@", or: "or"
        ),
        .init(
            locale: "ar", title: "موسم الهجرة", other: "الأيام",
            keep: "احجز %1$@ لمدة %2$@", twoHours: ["ساعتين"], anHour: "ساعة",
            not: "لا تحجز %1$@ لمدة %2$@", or: "أو"
        ),
        .init(
            locale: "cs", title: "Saturnin", other: "Kytice",
            keep: "Dej %1$@ na %2$@ stranou", twoHours: ["2 hodiny", "dvě hodiny"], anHour: "hodinu",
            not: "Nedávej %1$@ na %2$@ stranou", or: "nebo"
        ),
        .init(
            locale: "da", title: "Pelle Erobreren", other: "Babettes gæstebud",
            keep: "Læg %1$@ til side i %2$@", twoHours: ["2 timer", "to timer"], anHour: "en time",
            not: "Læg ikke %1$@ til side i %2$@", or: "eller"
        ),
        .init(
            locale: "de", title: "Der Prozeß", other: "Der Zauberberg",
            keep: "%1$@ für %2$@ zurücklegen", twoHours: ["2 Stunden", "zwei Stunden"], anHour: "eine Stunde",
            not: "%1$@ nicht für %2$@ zurücklegen", or: "oder"
        ),
        .init(
            locale: "es", title: "Don Quijote", other: "La colmena",
            keep: "Aparta durante %2$@ %1$@", twoHours: ["2 horas", "dos horas"], anHour: "una hora",
            not: "No apartes durante %2$@ %1$@", or: "o"
        ),
        .init(
            locale: "es-MX", title: "Pedro Páramo", other: "Aura",
            keep: "Aparta %1$@ por %2$@", twoHours: ["2 horas", "dos horas"], anHour: "una hora",
            not: "No apartes %1$@ por %2$@", or: "o"
        ),
        .init(
            locale: "fr", title: "L’Étranger", other: "La Peste",
            keep: "Mets %1$@ pendant %2$@ de côté", twoHours: ["2 heures", "deux heures"], anHour: "une heure",
            not: "Ne mets pas %1$@ pendant %2$@ de côté", or: "ou"
        ),
        .init(
            locale: "he", title: "חולית", other: "אמה",
            keep: "שמור את %1$@ למשך %2$@", twoHours: ["שעתיים", "2 שעות"], anHour: "שעה",
            not: "אל תשמור את %1$@ למשך %2$@", or: "או"
        ),
        .init(
            locale: "id", title: "Laskar Pelangi", other: "Bumi Manusia",
            keep: "Simpan %1$@ selama %2$@ dulu", twoHours: ["2 jam", "dua jam"], anHour: "satu jam",
            not: "Jangan simpan %1$@ selama %2$@ dulu", or: "atau"
        ),
        .init(
            locale: "it", title: "Il gattopardo", other: "Se questo è un uomo",
            keep: "Metti %1$@ per %2$@ da parte", twoHours: ["2 ore", "due ore"], anHour: "un’ora",
            not: "Non mettere %1$@ per %2$@ da parte", or: "o"
        ),
        .init(
            locale: "ja", title: "こころ", other: "砂の女",
            keep: "「%1$@」を%2$@取り置きして", twoHours: ["2時間", "２時間", "二時間"], anHour: "1時間",
            not: "「%1$@」を%2$@取り置きしないで", or: "か"
        ),
        .init(
            locale: "ko", title: "토지", other: "소년이 온다",
            keep: "%1$@을(를) %2$@ 동안 보관해 줘", twoHours: ["2시간", "두 시간"], anHour: "한 시간",
            not: "%1$@을(를) %2$@ 동안 보관하지 마", or: "또는"
        ),
        .init(
            locale: "nb", title: "Sult", other: "Victoria",
            keep: "Legg %1$@ til side i %2$@", twoHours: ["2 timer", "to timer"], anHour: "en time",
            not: "Ikke legg %1$@ til side i %2$@", or: "eller"
        ),
        .init(
            locale: "nl", title: "Max Havelaar", other: "De avonden",
            keep: "%1$@ %2$@ opzijleggen", twoHours: ["2 uur", "twee uur"], anHour: "een uur",
            not: "%1$@ niet %2$@ opzijleggen", or: "of"
        ),
        .init(
            locale: "pl", title: "Lalka", other: "Potop",
            keep: "Odłóż „%1$@” na %2$@ na bok", twoHours: ["2 godziny", "dwie godziny"], anHour: "godzinę",
            not: "Nie odkładaj „%1$@” na %2$@ na bok", or: "lub"
        ),
        .init(
            locale: "pt-BR", title: "Dom Casmurro", other: "Vidas Secas",
            keep: "Reserve por %2$@ %1$@", twoHours: ["2 horas", "duas horas"], anHour: "uma hora",
            not: "Não reserve por %2$@ %1$@", or: "ou"
        ),
        .init(
            locale: "ru", title: "Идиот", other: "Мёртвые души",
            keep: "Отложи «%1$@» на %2$@", twoHours: ["2 часа", "два часа"], anHour: "час",
            not: "Не откладывай «%1$@» на %2$@", or: "или"
        ),
        .init(
            locale: "sv", title: "Röde Orm", other: "Gösta Berlings saga",
            keep: "Lägg undan %1$@ i %2$@", twoHours: ["2 timmar", "två timmar"], anHour: "en timme",
            not: "Lägg inte undan %1$@ i %2$@", or: "eller"
        ),
        .init(
            locale: "th", title: "สี่แผ่นดิน", other: "คำพิพากษา",
            keep: "เก็บ %1$@ ไว้ %2$@ ก่อน", twoHours: ["2 ชั่วโมง", "สองชั่วโมง"], anHour: "หนึ่งชั่วโมง",
            not: "อย่าเก็บ %1$@ ไว้ %2$@ ก่อน", or: "หรือ"
        ),
        .init(
            locale: "tr", title: "İnce Memed", other: "Kürk Mantolu Madonna",
            keep: "%1$@'i %2$@ ayır", twoHours: ["2 saat", "iki saat"], anHour: "bir saat",
            not: "%1$@'i %2$@ ayırma", or: "veya"
        ),
        .init(
            locale: "uk", title: "Тигролови", other: "Енеїда",
            keep: "Відклади «%1$@» на %2$@", twoHours: ["2 години", "дві години"], anHour: "годину",
            not: "Не відкладай «%1$@» на %2$@", or: "або"
        ),
        .init(
            locale: "vi", title: "Số đỏ", other: "Tắt đèn",
            keep: "Giữ %1$@ trong %2$@ nhé", twoHours: ["2 giờ", "hai giờ", "2 tiếng"], anHour: "một giờ",
            not: "Đừng giữ %1$@ trong %2$@ nhé", or: "hoặc"
        ),
        .init(
            locale: "zh-Hans", title: "三体", other: "活着",
            keep: "把《%1$@》保留%2$@", twoHours: ["2小时", "两小时", "两个小时", "2 小时"], anHour: "一小时",
            not: "不要把《%1$@》保留%2$@", or: "或"
        ),
        .init(
            locale: "zh-Hant", title: "三體", other: "活著",
            keep: "把《%1$@》保留%2$@", twoHours: ["2小時", "兩小時", "兩個小時", "2 小時"], anHour: "一小時",
            not: "不要把《%1$@》保留%2$@", or: "或"
        )
    ]

    nonisolated private static func list(_ wording: Wording) -> AskActionList {
        let all = Titles.things([wording.title, wording.other])
        return AskActionList {
            Titles.action("hold", needs: .all(Titles.book(all), Titles.days)) { "Hold \(Titles.title($0.0, all))" }
                .titled { wording.says($1, of: $0) }
        }
    }

    @Test func everyLanguageOfTheAppsIsHere() { #expect(Set(Self.wordings.map(\.locale)).count == 25) }

    /// Where the app's text has it, in figures, in words, and as the system
    /// writes it.
    @Test(arguments: wordings) func aLengthIsReadWhereTheLanguageHasIt(_ wording: Wording) async {
        let list = Self.list(wording), locale = wording.locale
        for (length, seconds) in wording.twoHours.map({ ($0, 7_200) }) + [
            (wording.anHour, 3_600), (Titles.shown(.seconds(7_200), locale), 7_200), (Titles.shown(.seconds(3 * 86_400), locale), 259_200)
        ] {
            for (index, name) in [wording.title, wording.other].enumerated() {
                let written = wording.says(length, of: name)
                for request in [written, written.lowercased() + ".", written.uppercased()] {
                    #expect(await Titles.card(request, in: list, locale: locale) == "hold b\(index) for=\(seconds)", "“\(request)”")
                }
            }
        }
    }

    /// The same words with more in them, or something else meant.
    @Test(arguments: wordings) func whatIsOnlyNearToItIsTheModels(_ wording: Wording) async {
        let list = Self.list(wording), two = wording.twoHours[0], three = Titles.shown(.seconds(3 * 86_400), wording.locale)
        let kept = wording.says(two)
        let near = [
            kept + "?", kept + "？", kept + "؟", kept + "!", kept + "...", "\(kept) \(kept)", "\(kept) 3", "3 \(kept)", "\(kept) xyz", "xyz \(kept)",
            Wording.says(wording.not, wording.title, two), wording.says("\(two) \(wording.or) \(three)"), wording.says("\(two) \(three)"),
            wording.says("xyz \(two)"), wording.says("\(two) xyz"), wording.says("-\(two)"), wording.says(""), wording.says("xyz"), wording.says("3"),
            wording.says(Titles.shown(.seconds(200 * 86_400), wording.locale)), wording.says(two, of: ""), wording.says(two, of: "xyz"),
            wording.says(two, of: "\(wording.title) \(wording.other)"), wording.says(two, of: "\(wording.title) \(two)"), two, "\(wording.title) \(two) xyz"
        ]
        for request in near {
            #expect(await Titles.card(request, in: list, locale: wording.locale) == nil, "“\(request)”")
        }
    }

    /// Turkish ends a name by its last vowel, and an app's text has one ending
    /// for all of them.
    @Test(arguments: [
        ("Dune'u 2 saat ayır", "hold b0 for=7200"), ("dune’yi iki saat ayır.", "hold b0 for=7200"), ("Kürk Mantolu Madonna’yı 2 saat ayır", "hold b1 for=7200"),
        ("Dune'ı 2 saat ayır", "hold b0 for=7200"), ("Dune'da 2 saat ayır", nil), ("Dune'dan 2 saat ayır", nil), ("Dune 2 saat ayır", nil), ("Dune'un 2 saat ayır", nil)
    ] as [(String, String?)])
    func aNamesEndingInTurkish(request: String, card: String?) async {
        let all = Titles.things(["Dune", "Kürk Mantolu Madonna"])
        let list = AskActionList {
            Titles.action("hold", needs: .all(Titles.book(all), Titles.days)) { "Hold \(Titles.title($0.0, all))" }.titled { "\($0)'i \($1) ayır" }
        }
        #expect(await Titles.card(request, in: list, locale: "tr") == card)
    }

    // MARK: - Where the place is, and what goes there

    /// Before the name or after it, at either end, beside a mark, and written
    /// onto the word before it, as Hebrew and Arabic write "for".
    @Test(arguments: [
        ("For %2$@, keep %1$@", "For 2 hours, keep Dune"), ("%2$@ of rest for %1$@", "two hours of rest for dune"),
        ("Keep %1$@ (%2$@)", "keep Dune (2 hours)."), ("%1$@: %2$@", "Dune: 2 hours"), ("Rest %1$@ %2$@", "Rest Dune 2 hours"),
        ("שמור את %1$@ ל%2$@", "שמור את Dune לשעתיים"), ("احجز %1$@ ل%2$@", "احجز Dune لساعتين")
    ])
    func thePlaceIsTheApps(words: String, request: String) async {
        let all = Titles.things(["Dune", "24 Hours", "Blue 2"]), locale = request.contains("ש") ? "he" : request.contains("س") ? "ar" : "en_US"
        let list = AskActionList {
            Titles.action("hold", needs: .all(Titles.book(all), .optional(Titles.days))) { "Hold \(Titles.title($0.0, all))" }
                .titled { Wording.says(words, $0, $1) }
        }
        for (index, name) in ["Dune", "24 Hours", "Blue 2"].enumerated() {
            let request = request.replacing("dune", with: "Dune").replacing("Dune", with: name)
            #expect(await Titles.card(request, in: list, locale: locale) == "hold b\(index) for=7200", "“\(request)”")
            for near in [request + "?", "not " + request] { #expect(await Titles.card(near, in: list, locale: locale) == nil, "“\(near)”") }
        }
    }

    private nonisolated enum Key: String, CaseIterable { case year, title, lastName = "last name" }

    /// A number, a day, a time of day, the hours and a choice, with and without a
    /// thing. What can be left out is read where the app has words for it.
    @Test(arguments: [
        ("Give Dune 4 stars", "rate b0 stars=4"), ("give dune four stars", "rate b0 stars=4"), ("Give Dune 6 stars", nil), ("Give Dune 4 or 5 stars", nil),
        ("Give Dune 4.5 stars", nil), ("Give Dune not 4 stars", nil), ("Give Dune stars", nil), ("Give Dune 4 stars and Blue 5", nil), ("Give Dune -4 stars", nil),
        ("Lend Dune until January 3, 2024", "lend b0 due=2024-01-03"), ("Lend Dune until January 3", nil), ("Lend Dune until 2 hours", nil), ("Lend Dune until January 3, 2024 to Ana", nil),
        ("Move Blue to the title shelf", "move b1 to=title"), ("move blue to the last name shelf.", "move b1 to=last name"), ("Move Blue to the author shelf", nil),
        ("Move Blue to the title and year shelf", nil), ("Move Blue to the shelf", nil), ("Move Blue to the title shelf?", nil), ("Don’t move Blue to the title shelf", nil),
        ("Wake me at 7 am every day", "wake at=07:00"), ("Wake me at 7 every day", nil), ("Wake me at 7 am and 8 am every day", nil), ("Wake me every day", nil),
        ("No alerts from 10 pm to 7 am", "quiet hours=22:00-07:00"), ("No alerts from 10 pm", nil), ("No alerts 10 pm to 7 am", nil),
        ("Keep all books for two days or so", nil), ("Keep all books for two days", "keep for=172800"), ("Keep all books for", nil), ("two days", nil),
        ("Sort by last name first", "sort by=last name"), ("Sort by year first", "sort by=year"), ("Sort by author first", nil), ("Sort by year and title first", nil)
    ] as [(String, String?)])
    func everyKindOfValue(request: String, card: String?) async {
        let all = Titles.things(["Dune", "Blue"])
        let list = AskActionList {
            Titles.action("rate", needs: .all(Titles.book(all), .number("stars", in: 1...5))) { _ in nil }.titled { "Give \($0) \($1) stars" }
            Titles.action("lend", needs: .all(Titles.book(all), .text("borrower"), .optional(.day("due")))) { _ in nil }.titled { "Lend \($0) until \($1)" }
            Titles.action("move", needs: .all(Titles.book(all), .choice("to", Key.allCases) { $0.rawValue.capitalized })) { _ in nil }.titled { "Move \($0) to the \($1) shelf" }
            Titles.action("wake", needs: .time("at")) { _ in nil }.titled { "Wake me at \($0) every day" }
            Titles.action("quiet", needs: .hours("hours")) { _ in nil }.titled { "No alerts from \($0)" }
            Titles.action("keep", needs: Titles.days) { _ in nil }.titled { "Keep all books for \($0)" }
            Titles.action("sort", needs: .choice("by", Key.allCases) { $0.rawValue.capitalized }) { _ in nil }.titled { "Sort by \($0) first" }
        }
        #expect(list.mistakes.isEmpty)
        #expect(await Titles.card(request, in: list) == card)
    }

    /// It goes with the title for the thing alone, and with what stands at the
    /// end.
    @Test func everyTitleOfAnActionIsRead() async {
        let all = Titles.things(["Dune", "Blue"])
        let hold = Titles.action("hold", needs: .all(Titles.book(all), Titles.days)) { "Hold \(Titles.title($0.0, all)) for \(Titles.shown($0.1))" }
        let both = AskActionList { hold.titled { "Keep \($0)" }.titled { "Keep \($0) aside for \($1)" } }
        for (request, card) in [
            ("Hold Dune for 2 hours", "hold b0 for=7200"), ("Keep Dune", "hold b0"), ("Keep Dune 2 hours", "hold b0 for=7200"),
            ("Keep Dune aside for 2 hours", "hold b0 for=7200"), ("Keep Dune aside", nil)
        ] {
            #expect(await Titles.card(request, in: both) == card, "“\(request)”")
        }
        // Two actions of one title are neither.
        let twice = AskActionList {
            hold.titled { "Keep \($0) for \($1)" }
            Titles.action("rest", needs: .all(Titles.book(all), Titles.days)) { _ in nil }.titled { "Keep \($0) for \($1)" }
        }
        #expect(await Titles.card("Keep Dune for 2 hours", in: twice) == nil)
        // One that doesn't say which thing, or has no place for the value.
        let vague = AskActionList { hold.titled { _, length in "Keep it for \(length)" } }, short = AskActionList { hold.titled { name, _ in "Keep \(name) a while" } }
        #expect(await Titles.card("Keep it for 2 hours", in: vague) == nil)
        #expect(await Titles.card("Keep Dune a while", in: short) == nil)
    }

    // MARK: - Switches

    /// On by one title and off by another, with or without a setting of
    /// AskKit's.
    @Test(arguments: [
        ("Turn on quiet hours", "quiet on=true"), ("turn OFF quiet hours.", "quiet on=false"), ("Ruhezeiten einschalten", "alerts on=true"),
        ("ruhezeiten ausschalten", "alerts on=false"), ("Quiet Hours", nil), ("Turn quiet hours", nil), ("Turn on quiet hours?", nil),
        ("Don’t turn on quiet hours", nil), ("Turn on quiet hours for Dune", nil), ("Turn on and turn off quiet hours", nil), ("Turn on", nil), ("Same either way", nil)
    ] as [(String, String?)])
    func aSwitchIsToldByTwo(request: String, card: String?) async {
        let setting = AskSetting(id: "quiet", title: "Quiet Hours", isOn: { false }, set: { _ in }).titled(on: "Turn on quiet hours", off: "Turn off quiet hours")
        let list = AskActionList {
            setting.action
            Titles.action("alerts", needs: .onOff()) { _ in nil }.titled(on: "Ruhezeiten einschalten", off: "Ruhezeiten ausschalten")
            Titles.action("same", needs: .onOff()) { _ in nil }.titled(on: "Same either way", off: "Same either way")
            AskSetting(id: "plain", title: "Plain", isOn: { false }, set: { _ in }).action
        }
        #expect(list.mistakes.isEmpty)
        #expect(await Titles.card(request, in: list) == card)
    }

    // MARK: - Mistakes

    @Test func aTitleWithAPlaceNeedsOneValueForIt() {
        let book = Titles.book([]), days = Titles.days
        let list = AskActionList {
            Titles.action("lend", needs: .all(book, .text("borrower"))) { _ in nil }.titled { "Lend \($0) to \($1)" }
            Titles.action("plan", needs: .all(book, days, .day("on"))) { _ in nil }.titled { "Plan \($0) for \($1)" }
            Titles.action("rest", needs: days) { _ in nil }.titled { "Rest \($0) for \($1)" }
            Titles.action("quiet", needs: .all(.time("from"), .time("until"))) { _ in nil }.titled { "Quiet from \($0)" }
            Titles.action("hold", needs: .all(book, days)) { _ in nil }.titled { "Hold \($0) for \($1)" }
        }
        #expect(list.mistakes == [
            "lend has a title with a value in it, and needs none that can be read there", "plan has a title with a value in it, and needs more than one that could be it",
            "rest has a title for a thing, and needs none",
            "quiet has a title with a value in it, and needs more than one that could be it"
        ])
    }
}

#endif
