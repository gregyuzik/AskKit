#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Testing
@testable import AskCore

/// **An answer to a value the app asked for is read by code where all of it is
/// one** (`AskAnswerReader`), in each language. What comes near to one, and a new
/// request in its place, is a model's to read.
@Suite(.hangBackstop) struct AskAnswerReaderTests {
    /// How one language answers each question, and what is near to an answer. It is
    /// Wednesday, January 6, 2027.
    nonisolated struct Wording: Sendable, CustomTestStringConvertible {
        let locale: String
        /// Two hours, as an answer to how long, and what is another length, a time or
        /// none.
        let twoHours: [String], notTwoHours: [String]
        /// The Saturday after, and what is another day or none.
        let saturday: [String], notSaturday: [String]
        let tomorrow: String, march3: String
        /// Nine in the evening, and from ten to seven.
        let nine: [String], night: String
        let four: String
        let on: [String], off: [String]
        /// A request of its own.
        let request: String
        var testDescription: String { locale }
    }

    nonisolated private static let wordings: [Wording] = [
        .init(
            locale: "en", twoHours: ["2 hours", "two hours", "for 2 hours", "For two hours.", "2h"],
            notTwoHours: ["in 2 hours", "2 hours ago", "not 2 hours", "about 2 hours", "2 or 3 hours", "2"],
            saturday: ["Saturday", "on Saturday", "this Saturday", "Saturday, January 9"], notSaturday: ["every Saturday", "before Saturday", "not Saturday", "Saturday or Sunday"],
            tomorrow: "tomorrow", march3: "March 3, 2031", nine: ["9 pm", "at 9 pm", "21:00"], night: "from 10 pm to 7 am", four: "four",
            on: ["yes", "On"], off: ["no", "off"], request: "Mute Emma"
        ),
        .init(
            locale: "ar", twoHours: ["ساعتين", "لمدة ساعتين", "لساعتين"], notTwoHours: ["بعد ساعتين", "ليس ساعتين"],
            saturday: ["السبت", "يوم السبت", "في يوم السبت"], notSaturday: ["كل يوم سبت", "قبل السبت"],
            tomorrow: "غدا", march3: "3 مارس 2031", nine: ["9 مساء", "الساعة 9 مساء", "21:00"], night: "من 22:00 إلى 7:00", four: "أربعة",
            on: ["نعم", "تشغيل"], off: ["لا", "إيقاف"], request: "اكتم إيما"
        ),
        .init(
            locale: "cs", twoHours: ["2 hodiny", "dvě hodiny", "na 2 hodiny", "na dvě hodiny"], notTwoHours: ["za 2 hodiny", "ne 2 hodiny"],
            saturday: ["sobota", "v sobotu", "sobotu"], notSaturday: ["každou sobotu", "do soboty"],
            tomorrow: "zítra", march3: "3. března 2031", nine: ["21:00", "ve 21:00", "9 večer"], night: "od 22:00 do 7:00", four: "čtyři",
            on: ["ano", "zapnout"], off: ["ne", "vypnout"], request: "Ztlum Emmu"
        ),
        .init(
            locale: "da", twoHours: ["2 timer", "to timer", "i 2 timer", "i to timer"], notTwoHours: ["om 2 timer", "ikke 2 timer"],
            saturday: ["lørdag", "på lørdag"], notSaturday: ["hver lørdag", "før lørdag"],
            tomorrow: "i morgen", march3: "3. marts 2031", nine: ["kl. 21", "21.00", "9 om aftenen"], night: "fra 22 til 7", four: "fire",
            on: ["ja", "til"], off: ["nej", "fra"], request: "Gør Emma lydløs"
        ),
        .init(
            locale: "de", twoHours: ["2 Stunden", "zwei Stunden", "für 2 Stunden", "zwei Stunden lang"], notTwoHours: ["in 2 Stunden", "vor 2 Stunden", "nicht 2 Stunden"],
            saturday: ["Samstag", "am Samstag", "diesen Samstag", "Samstag, den 9. Januar"], notSaturday: ["jeden Samstag", "bis Samstag"],
            tomorrow: "morgen", march3: "am 3. März 2031", nine: ["21 Uhr", "um 21 Uhr", "9 Uhr abends"], night: "von 22 bis 7 Uhr", four: "vier",
            on: ["Ja", "an"], off: ["Nein", "aus"], request: "Stell Emma stumm"
        ),
        .init(
            locale: "es", twoHours: ["2 horas", "dos horas", "durante 2 horas", "por dos horas"], notTwoHours: ["en 2 horas", "dentro de 2 horas", "hace 2 horas"],
            saturday: ["sábado", "el sábado", "este sábado"], notSaturday: ["cada sábado", "antes del sábado"],
            tomorrow: "mañana", march3: "el 3 de marzo de 2031", nine: ["21:00", "a las 21:00", "las 9 de la noche"], night: "de 22:00 a 7:00", four: "cuatro",
            on: ["Sí", "activar"], off: ["No", "desactivar"], request: "Silencia Emma"
        ),
        .init(
            locale: "es-MX", twoHours: ["2 horas", "dos horas", "por 2 horas"], notTwoHours: ["en 2 horas", "cada 2 horas"],
            saturday: ["sábado", "el sábado"], notSaturday: ["cada sábado", "hasta el sábado"],
            tomorrow: "mañana", march3: "3 de marzo de 2031", nine: ["9 p.m.", "a las 9 p.m."], night: "de 10 p.m. a 7 a.m.", four: "cuatro",
            on: ["si", "activar"], off: ["no", "desactivar"], request: "Silencia Emma"
        ),
        .init(
            locale: "fr", twoHours: ["2 heures", "deux heures", "pendant 2 heures", "pour deux heures"], notTwoHours: ["dans 2 heures", "il y a 2 heures", "pas 2 heures"],
            saturday: ["samedi", "ce samedi"], notSaturday: ["chaque samedi", "avant samedi"],
            tomorrow: "demain", march3: "le 3 mars 2031", nine: ["21h", "à 21h", "9 heures du soir"], night: "de 22h à 7h", four: "quatre",
            on: ["oui", "activer"], off: ["non", "désactiver"], request: "Mets Emma en sourdine"
        ),
        .init(
            locale: "he", twoHours: ["שעתיים", "2 שעות", "למשך שעתיים", "לשעתיים", "ל-2 שעות"], notTwoHours: ["בעוד שעתיים", "לא שעתיים"],
            saturday: ["שבת", "בשבת", "ביום שבת"], notSaturday: ["כל שבת", "לפני שבת"],
            tomorrow: "מחר", march3: "3 במרץ 2031", nine: ["21:00", "בשעה 21:00", "9 בערב"], night: "מ-22:00 עד 7:00", four: "ארבע",
            on: ["כן"], off: ["לא"], request: "השתק את אמה"
        ),
        .init(
            locale: "id", twoHours: ["2 jam", "dua jam", "selama 2 jam"], notTwoHours: ["dalam 2 jam", "bukan 2 jam"],
            saturday: ["Sabtu", "hari Sabtu", "pada hari Sabtu"], notSaturday: ["setiap Sabtu", "sebelum Sabtu"],
            tomorrow: "besok", march3: "3 Maret 2031", nine: ["pukul 21.00", "jam 9 malam"], night: "dari pukul 22.00 sampai 07.00", four: "empat",
            on: ["ya", "aktifkan"], off: ["tidak", "nonaktifkan"], request: "Senyapkan Emma"
        ),
        .init(
            locale: "it", twoHours: ["2 ore", "due ore", "per 2 ore", "per due ore"], notTwoHours: ["tra 2 ore", "fra 2 ore", "non 2 ore"],
            saturday: ["sabato", "questo sabato"], notSaturday: ["ogni sabato", "prima di sabato"],
            tomorrow: "domani", march3: "il 3 marzo 2031", nine: ["alle 21", "le 9 di sera", "21:00"], night: "dalle 22 alle 7", four: "quattro",
            on: ["Sì", "attiva"], off: ["No", "disattiva"], request: "Silenzia Emma"
        ),
        .init(
            locale: "ja", twoHours: ["2時間", "２時間", "二時間"], notTwoHours: ["2時間後", "2時間前", "2時間ごと"],
            saturday: ["土曜日", "土曜", "土曜日に"], notSaturday: ["毎週土曜日", "土曜日まで"],
            tomorrow: "明日", march3: "2031年3月3日", nine: ["21時", "午後9時", "夜9時"], night: "22時から7時まで", four: "四",
            on: ["はい", "オン"], off: ["いいえ", "オフ"], request: "エマをミュート"
        ),
        .init(
            locale: "ko", twoHours: ["2시간", "두 시간", "2시간 동안", "두 시간 동안"], notTwoHours: ["2시간 후", "2시간 전", "2시간마다"],
            saturday: ["토요일", "토요일에", "이번 주 토요일"], notSaturday: ["매주 토요일", "토요일까지"],
            tomorrow: "내일", march3: "2031년 3월 3일", nine: ["21시", "오후 9시", "밤 9시"], night: "22시부터 7시까지", four: "사",
            on: ["네", "켜기"], off: ["아니요", "끄기"], request: "엠마 음소거"
        ),
        .init(
            locale: "nb", twoHours: ["2 timer", "to timer", "i 2 timer"], notTwoHours: ["om 2 timer", "ikke 2 timer"],
            saturday: ["lørdag", "på lørdag"], notSaturday: ["hver lørdag", "før lørdag"],
            tomorrow: "i morgen", march3: "3. mars 2031", nine: ["kl. 21", "21:00", "9 om kvelden"], night: "fra 22 til 7", four: "fire",
            on: ["ja", "på"], off: ["nei", "av"], request: "Demp Emma"
        ),
        .init(
            locale: "nl", twoHours: ["2 uur", "twee uur", "voor 2 uur", "twee uur lang", "gedurende 2 uur"], notTwoHours: ["over 2 uur", "niet 2 uur"],
            saturday: ["zaterdag", "op zaterdag", "deze zaterdag"], notSaturday: ["elke zaterdag", "voor zaterdag"],
            tomorrow: "morgen", march3: "3 maart 2031", nine: ["21.00 uur", "om 21:00", "9 uur 's avonds"], night: "van 22:00 tot 7:00", four: "vier",
            on: ["ja", "aan"], off: ["nee", "uit"], request: "Demp Emma"
        ),
        .init(
            locale: "pl", twoHours: ["2 godziny", "dwie godziny", "na 2 godziny", "przez dwie godziny"], notTwoHours: ["za 2 godziny", "nie 2 godziny"],
            saturday: ["sobota", "w sobotę"], notSaturday: ["co sobotę", "przed sobotą"],
            tomorrow: "jutro", march3: "3 marca 2031", nine: ["21:00", "o 21:00", "9 wieczorem"], night: "od 22:00 do 7:00", four: "cztery",
            on: ["tak", "włącz"], off: ["nie", "wyłącz"], request: "Wycisz Emmę"
        ),
        .init(
            locale: "pt-BR", twoHours: ["2 horas", "duas horas", "por 2 horas", "durante duas horas"], notTwoHours: ["em 2 horas", "daqui a 2 horas", "há 2 horas"],
            saturday: ["sábado", "no sábado", "este sábado"], notSaturday: ["todo sábado", "antes de sábado"],
            tomorrow: "amanhã", march3: "3 de março de 2031", nine: ["21h", "às 21h", "9 da noite"], night: "das 22h às 7h", four: "quatro",
            on: ["Sim", "ativar"], off: ["Não", "desativar"], request: "Silencie Emma"
        ),
        .init(
            locale: "ru", twoHours: ["2 часа", "два часа", "на 2 часа", "на два часа"], notTwoHours: ["через 2 часа", "не 2 часа", "2 часа назад"],
            saturday: ["суббота", "в субботу"], notSaturday: ["каждую субботу", "до субботы"],
            tomorrow: "завтра", march3: "3 марта 2031", nine: ["21:00", "в 21:00", "9 вечера"], night: "с 22:00 до 7:00", four: "четыре",
            on: ["да", "включить"], off: ["нет", "выключить"], request: "Заглуши Эмму"
        ),
        .init(
            locale: "sv", twoHours: ["2 timmar", "två timmar", "i 2 timmar"], notTwoHours: ["om 2 timmar", "inte 2 timmar"],
            saturday: ["lördag", "på lördag"], notSaturday: ["varje lördag", "före lördag"],
            tomorrow: "i morgon", march3: "den 3 mars 2031", nine: ["kl. 21", "21:00", "9 på kvällen"], night: "från 22 till 7", four: "fyra",
            on: ["ja", "på"], off: ["nej", "av"], request: "Tysta Emma"
        ),
        .init(
            locale: "th", twoHours: ["2 ชั่วโมง", "สองชั่วโมง", "เป็นเวลา 2 ชั่วโมง"], notTwoHours: ["ในอีก 2 ชั่วโมง", "2 ชั่วโมงที่แล้ว"],
            saturday: ["วันเสาร์", "เสาร์นี้"], notSaturday: ["ทุกวันเสาร์", "ก่อนวันเสาร์"],
            tomorrow: "พรุ่งนี้", march3: "3 มีนาคม 2031", nine: ["21:00", "3 ทุ่ม", "21 นาฬิกา"], night: "22:00 ถึง 7:00", four: "สี่",
            on: ["ใช่", "เปิด"], off: ["ไม่", "ปิด"], request: "ปิดเสียง Emma"
        ),
        .init(
            locale: "tr", twoHours: ["2 saat", "iki saat", "2 saat boyunca", "iki saat için"], notTwoHours: ["2 saat sonra", "2 saat önce", "2 saatte bir"],
            saturday: ["cumartesi", "cumartesi günü", "bu cumartesi"], notSaturday: ["her cumartesi", "cumartesiden önce"],
            tomorrow: "yarın", march3: "3 Mart 2031", nine: ["21:00", "saat 21:00", "akşam 9"], night: "22:00 ile 7:00 arası", four: "dört",
            on: ["evet", "aç"], off: ["hayır", "kapat"], request: "Emma'yı sessize al"
        ),
        .init(
            locale: "uk", twoHours: ["2 години", "дві години", "на 2 години", "протягом 2 годин"], notTwoHours: ["через 2 години", "не 2 години", "2 години тому"],
            saturday: ["субота", "у суботу", "в суботу"], notSaturday: ["щосуботи", "до суботи"],
            tomorrow: "завтра", march3: "3 березня 2031", nine: ["21:00", "о 21:00", "9 вечора"], night: "з 22:00 до 7:00", four: "чотири",
            on: ["так", "увімкнути"], off: ["ні", "вимкнути"], request: "Заглуши Емму"
        ),
        .init(
            locale: "vi", twoHours: ["2 giờ", "hai giờ", "trong 2 giờ", "2 tiếng", "trong hai tiếng"], notTwoHours: ["sau 2 giờ", "2 giờ trước", "không phải 2 giờ"],
            saturday: ["thứ bảy", "vào thứ bảy", "thứ 7"], notSaturday: ["mỗi thứ bảy", "trước thứ bảy"],
            tomorrow: "ngày mai", march3: "3 tháng 3, 2031", nine: ["21:00", "lúc 21:00", "9 giờ tối"], night: "từ 22:00 đến 7:00", four: "bốn",
            on: ["có", "bật"], off: ["không", "tắt"], request: "Tắt tiếng Emma"
        ),
        .init(
            locale: "zh-Hans", twoHours: ["2小时", "两小时", "两个小时", "2 小时"], notTwoHours: ["2小时后", "2小时前", "每2小时"],
            saturday: ["星期六", "周六", "这周六"], notSaturday: ["每周六", "周六之前"],
            tomorrow: "明天", march3: "2031年3月3日", nine: ["21点", "晚上9点", "21:00"], night: "22点到7点", four: "四",
            on: ["是", "打开"], off: ["不", "关闭"], request: "把艾玛静音"
        ),
        .init(
            locale: "zh-Hant", twoHours: ["2小時", "兩小時", "兩個小時", "2 小時"], notTwoHours: ["2小時後", "2小時前", "每2小時"],
            saturday: ["星期六", "週六", "這週六"], notSaturday: ["每週六", "週六之前"],
            tomorrow: "明天", march3: "2031年3月3日", nine: ["21點", "晚上9點", "21:00"], night: "22點到7點", four: "四",
            on: ["是", "打開"], off: ["不", "關閉"], request: "把艾瑪靜音"
        )
    ]

    // MARK: Asking

    nonisolated private enum Shade: String, CaseIterable { case light, dark, automatic, sepia, gray, paper }

    nonisolated private static let length = AskNeed<Duration>.length("for", in: .seconds(60) ... .seconds(90 * 86_400))
    nonisolated private static let stars = AskNeed<Double>.number("stars", in: 0...100)
    nonisolated private static let shade = AskNeed<Shade>.choice("shade", Shade.allCases) { $0.rawValue.capitalized }

    /// The value that code reads `reply` as, in answer to a question for `need`.
    private static func value<Input: Sendable>(_ reply: String, for need: AskNeed<Input>, _ locale: String = "en") async -> AskActionValue? {
        await reader(reply, for: need, locale)?.choice()?.value
    }

    private static func reader<Input: Sendable>(
        _ reply: String, for need: AskNeed<Input>, _ locale: String = "en", known: [String: AskActionValue] = [:]
    ) -> AskAnswerReader? {
        let list = AskActionList { AskTitleReaderTests.action("ask", needs: need) { _ in "Ask" } }
        let clock = TestClock(), seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        let desk = AskOrderDesk(
            actions: AskChatActions(list), filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: locale), deadline: clock.now + .seconds(45)
        )
        let action = list.actions[0]
        guard let asked = action.needs.last else { return nil }
        let order = AskOrder(action: action, request: "Ask", isFirstOfSeveral: false, values: known)
        let question = AskOrderQuestion(subject: .value(asked, of: order), text: "?", choices: Array(AskValueReader.choices(for: asked).prefix(5)))
        let now = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 10))
        return AskAnswerReader(desk: desk, question: question, reply: reply, now: now ?? .now)
    }

    // MARK: Each language

    @Test func everyLanguageOfTheAppsIsHere() { #expect(Set(Self.wordings.map(\.locale)).count == 25) }

    @Test(arguments: wordings) func aLengthIsRead(_ wording: Wording) async {
        for reply in wording.twoHours { #expect(await Self.value(reply, for: Self.length, wording.locale) == .length(.seconds(7_200)), "“\(reply)”") }
        for reply in wording.notTwoHours + [wording.twoHours[0] + "?", "-" + wording.twoHours[0], wording.twoHours[0] + " xyz", wording.tomorrow, wording.request] {
            #expect(await Self.value(reply, for: Self.length, wording.locale) == nil, "“\(reply)”")
        }
    }

    @Test(arguments: wordings) func aDayIsRead(_ wording: Wording) async {
        let days = wording.saturday.map { ($0, "2027-01-09") } + [(wording.tomorrow, "2027-01-07"), (wording.march3, "2031-03-03")]
        for (reply, day) in days { #expect(await Self.value(reply, for: .day("on"), wording.locale) == .text(day), "“\(reply)”") }
        for reply in wording.notSaturday + [wording.tomorrow + "?", wording.tomorrow + " xyz", wording.twoHours[0], wording.request] {
            #expect(await Self.value(reply, for: .day("on"), wording.locale) == nil, "“\(reply)”")
        }
    }

    @Test(arguments: wordings) func aTimeAndHoursAreRead(_ wording: Wording) async {
        for reply in wording.nine { #expect(await Self.value(reply, for: .time("at"), wording.locale) == .text("21:00"), "“\(reply)”") }
        #expect(await Self.value(wording.night, for: .hours("hours"), wording.locale) == .text("22:00-07:00"), "“\(wording.night)”")
        for reply in [wording.nine[0] + " xyz", "xyz " + wording.nine[0], wording.night, wording.saturday[0], wording.request] {
            #expect(await Self.value(reply, for: .time("at"), wording.locale) == nil, "“\(reply)”")
        }
        #expect(await Self.value(wording.nine[0], for: .hours("hours"), wording.locale) == nil)
    }

    @Test(arguments: wordings) func aNumberIsRead(_ wording: Wording) async {
        for reply in ["4", "4.", wording.four] { #expect(await Self.value(reply, for: Self.stars, wording.locale) == .number(4), "“\(reply)”") }
        for reply in ["-4", "4?", "4 xyz", "4 5", "4th", "400", "4:30", "4-5", wording.twoHours[0], wording.request] {
            #expect(await Self.value(reply, for: Self.stars, wording.locale) == nil, "“\(reply)”")
        }
    }

    @Test(arguments: wordings) func aSwitchIsReadByYesAndNo(_ wording: Wording) async {
        for reply in wording.on { #expect(await Self.value(reply, for: .onOff("on"), wording.locale) == .flag(true), "“\(reply)”") }
        for reply in wording.off { #expect(await Self.value(reply, for: .onOff("on"), wording.locale) == .flag(false), "“\(reply)”") }
        for reply in wording.on.map({ $0 + "?" }) + ["\(wording.on[0]) \(wording.off[0])", "\(wording.on[0]) xyz", "4", wording.request] {
            #expect(await Self.value(reply, for: .onOff("on"), wording.locale) == nil, "“\(reply)”")
        }
    }

    // MARK: The rest

    /// By its title, whole, one of those there was no room for under the question too.
    @Test func aChoiceIsReadByItsTitle() async {
        for reply in ["Dark", "dark.", "“Dark”"] { #expect(await Self.value(reply, for: Self.shade) == .text("dark")) }
        #expect(await Self.value("paper", for: Self.shade) == .text("paper"))
        for reply in ["the dark one", "not dark", "dark mode on", "Dark?", "light or dark", ""] { #expect(await Self.value(reply, for: Self.shade) == nil, "“\(reply)”") }
    }

    @Test func aThingIsReadByItsWholeTitleAlone() async {
        let book = AskTitleReaderTests.book(AskTitleReaderTests.things(["Dune", "Dune Messiah", "Emma", "Emma", "1984"]))
        #expect(await Self.value("dune", for: book) == .text("b0"))
        #expect(await Self.value("Dune Messiah.", for: book) == .text("b1"))
        #expect(await Self.value("1984", for: book) == .text("b4"))
        for reply in ["Messiah", "Emma", "the book Dune", "Lend Dune", "Dune?", "Ulysses"] { #expect(await Self.value(reply, for: book) == nil, "“\(reply)”") }
    }

    /// What the action wouldn't take, what can be two, and any words at all.
    @Test func whatIsNoneOfItsValuesIsLeftAlone() async {
        #expect(await Self.value("200 days", for: Self.length) == nil)
        #expect(await Self.value("3 hours", for: .length("for", oneOf: [.seconds(3_600), .seconds(7_200)])) == nil)
        #expect(await Self.value("2 hours", for: .length("for", oneOf: [.seconds(3_600), .seconds(7_200)])) == .length(.seconds(7_200)))
        for reply in ["next Saturday", "March 3", "Saturday Sunday"] { #expect(await Self.value(reply, for: .day("on")) == nil, "“\(reply)”") }
        #expect(await Self.value("9", for: .time("at")) == nil)
        #expect(await Self.value("1,500", for: .number("pages", in: 0...5_000)) == nil)
        #expect(await Self.value("a", for: Self.stars) == nil)
        let offset = AskNeed<Double>.number("offset", in: -10...10)
        #expect(await Self.value("-5", for: offset) == .number(-5))
        #expect(await Self.value("5", for: offset) == .number(5))
        for reply in ["minus 5", "--5", "-11", "-"] { #expect(await Self.value(reply, for: offset) == nil, "“\(reply)”") }
        #expect(await Self.value("2 hours", for: .text("note", upTo: 20)) == nil)
    }

    // MARK: A card of the chat's own model

    @Test func aCardHasToSayWhatTheAnswerDoes() async throws {
        func allows<Input: Sendable>(
            _ values: [String: AskActionValue], after reply: String, for need: AskNeed<Input>, action: String = "ask", known: [String: AskActionValue] = [:]
        ) async throws -> Bool {
            let card = try AskProposal(title: "Ask", actionLabel: "Ask", payload: AskActionRequest(action: action, values: values))
            let reader = try #require(Self.reader(reply, for: need, known: known))
            return await reader.allows(card)
        }
        let two = AskActionValue.length(.seconds(7_200)), eight = AskActionValue.length(.seconds(28_800))
        #expect(try await allows(["for": two], after: "make it 2 hours please", for: Self.length))
        #expect(try await !allows(["for": eight], after: "make it 2 hours please", for: Self.length))
        #expect(try await !allows(["for": eight], after: "a good while", for: Self.length))
        #expect(try await !allows([:], after: "2 hours or so", for: Self.length))
        #expect(try await allows(["for": eight], after: "2 hours or so", for: Self.length, action: "other"))
        #expect(try await allows(["stars": .number(4)], after: "4 stars", for: Self.stars))
        #expect(try await !allows(["stars": .number(5)], after: "4 stars", for: Self.stars))
        let offset = AskNeed<Double>.number("offset", in: -10...10)
        #expect(try await allows(["offset": .number(-5)], after: "-5", for: offset))
        for number in [5.0, -5] { #expect(try await !allows(["offset": .number(number)], after: "minus 5", for: offset)) }
        #expect(try await allows(["shade": .text("dark")], after: "the dark one", for: Self.shade))
        #expect(try await !allows(["shade": .text("light")], after: "the dark one", for: Self.shade))
        #expect(try await !allows(["on": .flag(true)], after: "don’t turn it on", for: .onOff("on")))
        // What was known stays, unless the answer names another.
        let both = AskNeed<(String, Duration)>.all(AskTitleReaderTests.book(AskTitleReaderTests.things(["Dune", "Emma"])), Self.length)
        let dune = ["book": AskActionValue.text("b0")]
        #expect(try await allows(["book": .text("b0"), "for": two], after: "say 2 hours", for: both, known: dune))
        #expect(try await !allows(["book": .text("b1"), "for": two], after: "say 2 hours", for: both, known: dune))
        #expect(try await allows(["book": .text("b1"), "for": two], after: "Keep Emma 2 hours", for: both, known: dune))
    }
}

#endif
