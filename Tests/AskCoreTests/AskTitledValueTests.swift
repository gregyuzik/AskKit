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

    /// How one language's app has a length in the title of a hold, lengths as they
    /// are typed there, two hours and some by their minutes, and what is near to it.
    nonisolated struct Wording: Sendable, CustomTestStringConvertible {
        let locale: String, title: String, other: String
        let keep: String, twoHours: [String], others: [String: Int]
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
            keep: "Put %1$@ on hold for %2$@", twoHours: ["2 hours", "two hours", "2h"],
            others: ["an hour": 60, "half an hour": 30, "an hour and a half": 90, "a week": 10080],
            not: "Don’t put %1$@ on hold for %2$@", or: "or"
        ),
        .init(
            locale: "ar", title: "موسم الهجرة", other: "الأيام",
            keep: "احجز %1$@ لمدة %2$@", twoHours: ["ساعتين"],
            others: ["ساعة": 60, "نصف ساعة": 30, "ساعة ونصف": 90, "أسبوع": 10080, "يومين": 2880],
            not: "لا تحجز %1$@ لمدة %2$@", or: "أو"
        ),
        .init(
            locale: "cs", title: "Saturnin", other: "Kytice",
            keep: "Dej %1$@ na %2$@ stranou", twoHours: ["2 hodiny", "dvě hodiny"],
            others: ["hodinu": 60, "půl hodiny": 30, "hodinu a půl": 90, "týden": 10080, "jeden den": 1440],
            not: "Nedávej %1$@ na %2$@ stranou", or: "nebo"
        ),
        .init(
            locale: "da", title: "Pelle Erobreren", other: "Babettes gæstebud",
            keep: "Læg %1$@ til side i %2$@", twoHours: ["2 timer", "to timer"],
            others: ["en time": 60, "en halv time": 30, "halvanden time": 90, "en uge": 10080],
            not: "Læg ikke %1$@ til side i %2$@", or: "eller"
        ),
        .init(
            locale: "de", title: "Der Prozeß", other: "Der Zauberberg",
            keep: "%1$@ für %2$@ zurücklegen", twoHours: ["2 Stunden", "zwei Stunden"],
            others: ["eine Stunde": 60, "eine halbe Stunde": 30, "anderthalb Stunden": 90, "einen Tag": 1440],
            not: "%1$@ nicht für %2$@ zurücklegen", or: "oder"
        ),
        .init(
            locale: "es", title: "Don Quijote", other: "La colmena",
            keep: "Aparta durante %2$@ %1$@", twoHours: ["2 horas", "dos horas"],
            others: ["una hora": 60, "media hora": 30, "una hora y media": 90, "un día": 1440],
            not: "No apartes durante %2$@ %1$@", or: "o"
        ),
        .init(
            locale: "es-MX", title: "Pedro Páramo", other: "Aura",
            keep: "Aparta %1$@ por %2$@", twoHours: ["2 horas", "dos horas"],
            others: ["una hora": 60, "media hora": 30, "hora y media": 90, "una semana": 10080],
            not: "No apartes %1$@ por %2$@", or: "o"
        ),
        .init(
            locale: "fr", title: "L’Étranger", other: "La Peste",
            keep: "Mets %1$@ pendant %2$@ de côté", twoHours: ["2 heures", "deux heures"],
            others: ["une heure": 60, "une demi-heure": 30, "une heure et demie": 90, "une journée": 1440],
            not: "Ne mets pas %1$@ pendant %2$@ de côté", or: "ou"
        ),
        .init(
            locale: "he", title: "חולית", other: "אמה",
            keep: "שמור את %1$@ למשך %2$@", twoHours: ["שעתיים", "2 שעות"],
            others: ["שעה": 60, "חצי שעה": 30, "שעה וחצי": 90, "יומיים": 2880],
            not: "אל תשמור את %1$@ למשך %2$@", or: "או"
        ),
        .init(
            locale: "id", title: "Laskar Pelangi", other: "Bumi Manusia",
            keep: "Simpan %1$@ selama %2$@ dulu", twoHours: ["2 jam", "dua jam"],
            others: ["satu jam": 60, "setengah jam": 30, "satu setengah jam": 90, "seminggu": 10080],
            not: "Jangan simpan %1$@ selama %2$@ dulu", or: "atau"
        ),
        .init(
            locale: "it", title: "Il gattopardo", other: "Se questo è un uomo",
            keep: "Metti %1$@ per %2$@ da parte", twoHours: ["2 ore", "due ore"],
            others: ["un’ora": 60, "mezz’ora": 30, "un’ora e mezza": 90, "un giorno": 1440],
            not: "Non mettere %1$@ per %2$@ da parte", or: "o"
        ),
        .init(
            locale: "ja", title: "こころ", other: "砂の女",
            keep: "「%1$@」を%2$@取り置きして", twoHours: ["2時間", "２時間", "二時間"],
            others: ["1時間": 60, "30分": 30, "1時間半": 90, "1週間": 10080],
            not: "「%1$@」を%2$@取り置きしないで", or: "か"
        ),
        .init(
            locale: "ko", title: "토지", other: "소년이 온다",
            keep: "%1$@을(를) %2$@ 동안 보관해 줘", twoHours: ["2시간", "두 시간"],
            others: ["한 시간": 60, "30분": 30, "1시간 반": 90, "일주일": 10080, "하루": 1440],
            not: "%1$@을(를) %2$@ 동안 보관하지 마", or: "또는"
        ),
        .init(
            locale: "nb", title: "Sult", other: "Victoria",
            keep: "Legg %1$@ til side i %2$@", twoHours: ["2 timer", "to timer"],
            others: ["en time": 60, "en halvtime": 30, "halvannen time": 90, "et døgn": 1440],
            not: "Ikke legg %1$@ til side i %2$@", or: "eller"
        ),
        .init(
            locale: "nl", title: "Max Havelaar", other: "De avonden",
            keep: "%1$@ %2$@ opzijleggen", twoHours: ["2 uur", "twee uur"],
            others: ["een uur": 60, "een half uur": 30, "anderhalf uur": 90, "een week": 10080],
            not: "%1$@ niet %2$@ opzijleggen", or: "of"
        ),
        .init(
            locale: "pl", title: "Lalka", other: "Potop",
            keep: "Odłóż „%1$@” na %2$@ na bok", twoHours: ["2 godziny", "dwie godziny"],
            others: ["godzinę": 60, "pół godziny": 30, "półtorej godziny": 90, "jeden dzień": 1440],
            not: "Nie odkładaj „%1$@” na %2$@ na bok", or: "lub"
        ),
        .init(
            locale: "pt-BR", title: "Dom Casmurro", other: "Vidas Secas",
            keep: "Reserve por %2$@ %1$@", twoHours: ["2 horas", "duas horas"],
            others: ["uma hora": 60, "meia hora": 30, "uma hora e meia": 90, "um dia": 1440],
            not: "Não reserve por %2$@ %1$@", or: "ou"
        ),
        .init(
            locale: "ru", title: "Идиот", other: "Мёртвые души",
            keep: "Отложи «%1$@» на %2$@", twoHours: ["2 часа", "два часа"],
            others: ["час": 60, "полчаса": 30, "полтора часа": 90, "неделю": 10080, "один день": 1440],
            not: "Не откладывай «%1$@» на %2$@", or: "или"
        ),
        .init(
            locale: "sv", title: "Röde Orm", other: "Gösta Berlings saga",
            keep: "Lägg undan %1$@ i %2$@", twoHours: ["2 timmar", "två timmar"],
            others: ["en timme": 60, "en halvtimme": 30, "en och en halv timme": 90, "ett dygn": 1440],
            not: "Lägg inte undan %1$@ i %2$@", or: "eller"
        ),
        .init(
            locale: "th", title: "สี่แผ่นดิน", other: "คำพิพากษา",
            keep: "เก็บ %1$@ ไว้ %2$@ ก่อน", twoHours: ["2 ชั่วโมง", "สองชั่วโมง"],
            others: ["หนึ่งชั่วโมง": 60, "ครึ่งชั่วโมง": 30, "ชั่วโมงครึ่ง": 90, "หนึ่งวัน": 1440],
            not: "อย่าเก็บ %1$@ ไว้ %2$@ ก่อน", or: "หรือ"
        ),
        .init(
            locale: "tr", title: "İnce Memed", other: "Kürk Mantolu Madonna",
            keep: "%1$@'i %2$@ ayır", twoHours: ["2 saat", "iki saat"],
            others: ["bir saat": 60, "yarım saat": 30, "bir buçuk saat": 90, "bir hafta": 10080],
            not: "%1$@'i %2$@ ayırma", or: "veya"
        ),
        .init(
            locale: "uk", title: "Тигролови", other: "Енеїда",
            keep: "Відклади «%1$@» на %2$@", twoHours: ["2 години", "дві години"],
            others: ["годину": 60, "пів години": 30, "півтори години": 90, "один день": 1440],
            not: "Не відкладай «%1$@» на %2$@", or: "або"
        ),
        .init(
            locale: "vi", title: "Số đỏ", other: "Tắt đèn",
            keep: "Giữ %1$@ trong %2$@ nhé", twoHours: ["2 giờ", "hai giờ", "2 tiếng"],
            others: ["một giờ": 60, "nửa tiếng": 30, "một tiếng rưỡi": 90, "một tuần": 10080],
            not: "Đừng giữ %1$@ trong %2$@ nhé", or: "hoặc"
        ),
        .init(
            locale: "zh-Hans", title: "三体", other: "活着",
            keep: "把《%1$@》保留%2$@", twoHours: ["2小时", "两小时", "两个小时", "2 小时"],
            others: ["一小时": 60, "30分钟": 30, "一个半小时": 90, "三十分钟": 30],
            not: "不要把《%1$@》保留%2$@", or: "或"
        ),
        .init(
            locale: "zh-Hant", title: "三體", other: "活著",
            keep: "把《%1$@》保留%2$@", twoHours: ["2小時", "兩小時", "兩個小時", "2 小時"],
            others: ["一小時": 60, "30 分鐘": 30, "一個半小時": 90, "一週": 10080],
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
        let shown = [30, 120, 3 * 1_440, 7 * 1_440].map { (Titles.shown(.seconds($0 * 60), locale), $0) }
        for (length, minutes) in wording.twoHours.map({ ($0, 120) }) + wording.others.map({ ($0.key, $0.value) }) + shown {
            for (index, name) in [wording.title, wording.other].enumerated() {
                let written = wording.says(length, of: name)
                for request in length == wording.twoHours[0] ? [written, written.lowercased() + ".", written.uppercased()] : [written] {
                    #expect(await Titles.card(request, in: list, locale: locale) == "hold b\(index) for=\(minutes * 60)", "“\(request)”")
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

    /// Words that are near to a length in its place, and another or none.
    @Test(arguments: [
        "about 2 hours", "at least 2 hours", "more than 2 hours", "less than an hour", "up to 2 hours", "another 2 hours", "the last 2 hours", "every 2 hours",
        "every hour", "2-3 hours", "2 to 3 hours", "two or three hours", "2 hours and 3 days", "2 hours 3 days", "2 hours ago", "2 hours from now", "not 2 hours", "2 more hours",
        "2 hours or so", "2 hours max", "1 2 hours", "one 2 hours", "2 hours an hour", "2 half hours", "minus 2 hours", "−2 hours", "0 hours", "2 happy hours", "2.5.1 hours",
        "hours", "hour", "2", "2 h 2", "2 pm", "until 2", "ever", "good", "a while", "2 hours, please", "2 hours — please", "2 hours (really)", "2 hours?", "24 Hours Aside 2 hours", "#2 hours", "2% hours", "a", "half", "half a dozen hours", "an hour and", "and an hour", "2 hours; 3 hours"
    ])
    func whatIsNoLengthIsTheModels(words: String) async {
        let all = Titles.things(["Dune", "24 Hours"])
        let list = AskActionList {
            Titles.action("hold", needs: .all(Titles.book(all), Titles.days)) { "Hold \(Titles.title($0.0, all))" }.titled { "Keep \($0) for \($1) aside" }
            Titles.action("rest", needs: .all(Titles.book(all), Titles.days)) { _ in nil }.titled { "Rest \($0) for \($1)" }
        }
        for request in ["Keep Dune for \(words) aside", "Rest Dune for \(words)", "Rest 24 Hours for \(words)"] {
            #expect(await Titles.card(request, in: list) == nil, "“\(request)”")
        }
    }

    /// The same in each of the other languages: about, every, more than, at
    /// least, in and ago.
    @Test(arguments: [
        ("ar", ["حوالي ساعتين", "كل ساعتين", "أكثر من ساعتين", "أقل من ساعتين", "بعد ساعتين", "ليس ساعتين"]),
        ("cs", ["asi 2 hodiny", "každé 2 hodiny", "víc než 2 hodiny", "aspoň 2 hodiny", "za 2 hodiny", "před 2 hodinami"]),
        ("da", ["cirka 2 timer", "hver 2. time", "mere end 2 timer", "mindst 2 timer", "om 2 timer", "2 timer siden"]),
        ("de", ["etwa 2 Stunden", "alle 2 Stunden", "mehr als 2 Stunden", "mindestens 2 Stunden", "in 2 Stunden", "vor 2 Stunden", "höchstens eine halbe Stunde", "keine 2 Stunden", "jede Stunde"]),
        ("es", ["unas 2 horas", "cada 2 horas", "más de 2 horas", "al menos 2 horas", "dentro de 2 horas", "hace 2 horas", "cada hora"]),
        ("es-MX", ["unas 2 horas", "cada 2 horas", "más de 2 horas", "menos de una hora", "en 2 horas", "hace 2 horas"]),
        ("fr", ["environ 2 heures", "toutes les 2 heures", "plus de 2 heures", "au moins 2 heures", "dans 2 heures", "il y a 2 heures", "chaque heure"]),
        ("he", ["בערך שעתיים", "כל שעתיים", "יותר משעתיים", "לפחות שעתיים", "בעוד שעתיים", "לפני שעתיים"]),
        ("id", ["sekitar 2 jam", "setiap 2 jam", "lebih dari 2 jam", "minimal 2 jam", "2 jam lagi", "2 jam yang lalu"]),
        ("it", ["circa 2 ore", "ogni 2 ore", "più di 2 ore", "almeno 2 ore", "tra 2 ore", "2 ore fa", "ogni ora"]),
        ("ja", ["約2時間", "2時間ごと", "2時間以上", "2時間以内", "2時間後", "2時間前", "2時間おき", "あと2時間", "毎時間", "2時間くらい", "2時間目"]),
        ("ko", ["약 2시간", "2시간마다", "2시간 이상", "2시간 이내", "2시간 후", "2시간 전", "매시간", "2시간쯤"]),
        ("nb", ["omtrent 2 timer", "hver 2. time", "mer enn 2 timer", "minst 2 timer", "om 2 timer", "for 2 timer siden"]),
        ("nl", ["ongeveer 2 uur", "elke 2 uur", "meer dan 2 uur", "minstens 2 uur", "over 2 uur", "2 uur geleden", "elk uur"]),
        ("pl", ["około 2 godzin", "co 2 godziny", "ponad 2 godziny", "co najmniej 2 godziny", "za 2 godziny", "2 godziny temu"]),
        ("pt-BR", ["cerca de 2 horas", "a cada 2 horas", "mais de 2 horas", "pelo menos 2 horas", "daqui a 2 horas", "2 horas atrás"]),
        ("ru", ["около 2 часов", "каждые 2 часа", "больше 2 часов", "минимум 2 часа", "через 2 часа", "2 часа назад"]),
        ("sv", ["ungefär 2 timmar", "varannan timme", "mer än 2 timmar", "minst 2 timmar", "om 2 timmar", "för 2 timmar sedan"]),
        ("th", ["ประมาณ 2 ชั่วโมง", "ทุก 2 ชั่วโมง", "มากกว่า 2 ชั่วโมง", "อย่างน้อย 2 ชั่วโมง", "อีก 2 ชั่วโมง", "2 ชั่วโมงที่แล้ว"]),
        ("tr", ["yaklaşık 2 saat", "her 2 saatte bir", "2 saatten fazla", "en az 2 saat", "2 saat sonra", "2 saat önce"]),
        ("uk", ["близько 2 годин", "кожні 2 години", "більше 2 годин", "щонайменше 2 години", "через 2 години", "2 години тому"]),
        ("vi", ["khoảng 2 giờ", "mỗi 2 giờ", "hơn 2 giờ", "ít nhất 2 giờ", "2 giờ nữa", "2 giờ trước"]),
        ("zh-Hans", ["大约2小时", "每2小时", "2小时以上", "至少2小时", "2小时后", "2小时前", "每小时", "2小时内"]),
        ("zh-Hant", ["大約2小時", "每2小時", "2小時以上", "至少2小時", "2小時後", "2小時前", "每小時", "2小時內"])
    ] as [(String, [String])])
    func whatIsNoLengthIsTheModelsInEachLanguage(locale: String, lengths: [String]) async throws {
        let wording = try #require(Self.wordings.first { $0.locale == locale }), list = Self.list(wording)
        for words in lengths {
            let card = await Titles.card(wording.says(words), in: list, locale: locale)
            #expect(card == nil, "“\(wording.says(words))”")
        }
    }

    /// Turkish ends a name by its last vowel, and an app's text has one ending
    /// for all of them.
    @Test(arguments: [
        ("Dune'u 2 saat ayır", "hold b0 for=7200"), ("dune’yi iki saat ayır.", "hold b0 for=7200"), ("Kürk Mantolu Madonna’yı 2 saat ayır", "hold b1 for=7200"),
        ("Dune'ı 2 saat ayır", "hold b0 for=7200"), ("Dune'da 2 saat ayır", nil), ("Dune'dan 2 saat ayır", nil), ("Dune 2 saat ayır", nil), ("Dune'un 2 saat ayır", nil),
        ("1984'ü 2 saat ayır", "hold b2 for=7200"), ("1984’i 2 saat ayır", "hold b2 for=7200"), ("1984'e 2 saat ayır", nil), ("1984 ü 2 saat ayır", nil),
        ("Nereye?'yi 2 saat ayır", "hold b3 for=7200")
    ] as [(String, String?)])
    func aNamesEndingInTurkish(request: String, card: String?) async {
        let all = Titles.things(["Dune", "Kürk Mantolu Madonna", "1984", "Nereye?"])
        let list = AskActionList {
            // Its lookup finds none, so the next one's is asked too.
            Titles.action("sell", needs: Titles.book([])) { "Sell \($0)" }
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
        #expect(twice.mistakes == ["hold and rest are both titled “Keep \u{FFFC} for \u{FFFD}”, and no request tells them apart by it"])
        // One that doesn't say which thing, or has no place for the value.
        let vague = AskActionList { hold.titled { _, length in "Keep it for \(length)" } }, short = AskActionList { hold.titled { name, _ in "Keep \(name) a while" } }
        #expect(await Titles.card("Keep it for 2 hours", in: vague) == nil)
        #expect(await Titles.card("Keep Dune a while", in: short) == nil)
    }

    /// Each of a few that people type is the same card, with the value where it
    /// has one.
    @Test(arguments: [
        ("Stop watching Dune", "watch b0"), ("remove dune", "watch b0"), ("Take Dune off my list", "watch b0"), ("Dune is mine for 2 weeks", "hold b0 for=1209600"),
        ("Keep Dune aside for 2 weeks", "hold b0 for=1209600"), ("Remove Dune aside", nil), ("Stop Dune", nil),
        ("Show covers", "covers on=true"), ("Hide covers", "covers on=false"), ("covers on", "covers on=true"), ("Covers off.", "covers on=false"), ("Covers", nil)
    ] as [(String, String?)])
    func aFewTitlesAreOneCard(request: String, card: String?) async {
        let all = Titles.things(["Dune", "Blue"])
        let list = AskActionList {
            Titles.action("watch", needs: Titles.book(all)) { _ in nil }
                .titled { "Stop watching \($0)" }.titled { "Remove \($0)" }.titled { "Take \($0) off my list" }
            Titles.action("hold", needs: .all(Titles.book(all), Titles.days)) { _ in nil }
                .titled { "Keep \($0) aside for \($1)" }.titled { "\($0) is mine for \($1)" }
            AskSetting(id: "covers", title: "Covers", isOn: { false }, set: { _ in })
                .titled(on: "Show covers", off: "Hide covers").titled(on: "Covers on", off: "Covers off").action
        }
        #expect(list.mistakes.isEmpty)
        #expect(await Titles.card(request, in: list) == card)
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

    /// A title written only for some values is empty for the rest, and for the mark
    /// that stands for one where a list is checked. An empty one is no title: not
    /// one that two actions share, nor one that a request can be.
    @Test func anEmptyTitleIsNone() async {
        let all = Titles.things(["Dune", "Blue"]), key = AskNeed<Key>.choice("by", Key.allCases) { $0.rawValue.capitalized }
        let sort = Titles.action("sort", needs: key) { _ in nil }.titled { ["Year": "Oldest first", "Title": "From A to Z"][$0] ?? "" }
        let list = AskActionList {
            sort
            Titles.action("group", needs: key) { _ in nil }.titled { $0 == "Year" ? "One shelf a year" : " " }
            Titles.action("file", needs: .all(Titles.book(all), key)) { _ in nil }.titled { $1 == "Title" ? "File \($0) by its name" : "" }
            Titles.action("tidy", needs: .all(Titles.book(all), key)) { _ in nil }.titled { $1 == "Year" ? "Tidy \($0) by its year" : "" }
            Titles.action("open", needs: Titles.book(all)) { _ in nil }.titled { _ in "" }
            Titles.action("close", needs: Titles.book(all)) { _ in nil }.titled { _ in "" }
            Titles.action("rest", needs: Titles.days) { _ in "" }
            Titles.action("covers", needs: .onOff()) { _ in nil }.titled(on: "Show covers", off: "")
            Titles.action("spines", needs: .onOff()) { _ in nil }.titled(on: "Show spines", off: "")
        }
        #expect(list.mistakes.isEmpty, "\(list.mistakes)")
        for (request, card) in [
            ("Oldest first", "sort by=year"), ("from A to Z.", "sort by=title"), ("One shelf a year", "group by=year"), ("File Dune by its name", "file b0 by=title"),
            ("tidy blue by its year", "tidy b1 by=year"), ("File Dune by its year", nil), ("Dune", nil), ("“” 2 hours", nil), ("2 hours", nil), ("“Dune”", nil),
            ("Show covers", "covers on=true"), ("Show spines", "spines on=true")
        ] as [(String, String?)] {
            #expect(await Titles.card(request, in: list) == card, "“\(request)”")
        }
        // What two do have in common is told, though neither writes it for the mark.
        let shared = AskActionList {
            sort
            Titles.action("group", needs: key) { _ in nil }.titled { $0 == "Year" ? "oldest first" : "" }
        }
        #expect(shared.mistakes == ["sort and group are both titled “oldest first”, and no request tells them apart by it"])
    }

    /// Where the lookup of the first finds nothing, an action whose titles are
    /// written out for each choice has its own asked.
    @Test func aTitleForEachChoiceHasItsOwnLookup() async {
        let all = Titles.things(["Dune"]), key = AskNeed<Key>.choice("by", Key.allCases) { $0.rawValue.capitalized }
        let list = AskActionList {
            Titles.action("sell", needs: Titles.book([])) { _ in nil }.titled { "Sell \($0)" }
            Titles.action("file", needs: .all(Titles.book(all), key)) { _ in nil }.titled { $1 == "Title" ? "File \($0) by its name" : "" }
        }
        #expect(await Titles.card("File Dune by its name", in: list) == "file b0 by=title")
    }

    /// One text for two actions is a model's to tell, and more than a few are too
    /// many. Two about different kinds of thing may share one.
    @Test func aTitleIsOneActions() {
        func named(_ id: String, _ kind: String, _ titles: [String]) -> AskAction<String, Never> {
            let action = Titles.action(id, needs: AskNeed<String>.thing(kind).found { _ in [] }) { _ in nil }
            return titles.reduce(action) { action, title in action.titled { "\(title) \($0)" } }
        }
        let list = AskActionList {
            named("unwatch", "book", ["Stop watching", "Remove"])
            named("delete", "book", ["Delete", "remove"])
            named("take", "shelf", ["Remove"])
            named("many", "book", ["One", "Two", "Three", "Four", "Five"])
            Titles.action("list", needs: .nothing) { _ in nil }
            Titles.action("sort", needs: .onOff()) { _ in nil }.titled(on: "List", off: "Sort by title")
            Titles.action("again", needs: .onOff()) { _ in nil }.titled(on: "Sort by author", off: "SORT by title")
        }
        #expect(list.mistakes == [
            "unwatch and delete are both titled “remove \u{FFFC}”, and no request tells them apart by it", "many has 5 titles of one kind, and 4 are the most",
            "list and sort are both titled “List”, and no request tells them apart by it",
            "sort and again are both titled “SORT by title”, and no request tells them apart by it"
        ])
    }
}

#endif
