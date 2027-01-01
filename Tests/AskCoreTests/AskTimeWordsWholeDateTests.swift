import AskActions
import Foundation
import Testing
@testable import AskCore

/// **A day taken from a request is the request's own**: "May 12" out of "May 12
/// 2024" is that year's, whichever part of the date was copied, and a year or a
/// date beside it that isn't the day's changes nothing.
struct AskTimeWordsWholeDateTests {
    /// Noon on June 1, 2026, a Monday: May 12 has passed, and comes again.
    private static let now = AskTimeWordsTests.date("2026-06-01T16:00:00Z")

    /// The days `words` can be, out of `text`, as dates: "2024-05-12".
    private static func days(_ words: String, of text: String, _ locale: String) throws -> [String] {
        let reader = try #require(AskTimeWordsTests.readers[locale]), now = try #require(Self.now)
        return reader.date(in: words, of: text, now: now).readings.map { AskDay($0.start, in: reader.calendar.timeZone).description }
    }

    /// As Apple's formatters write a date in each language, in words and in
    /// numbers, with the same without its year as what was copied.
    @Test(arguments: AskTimeWordsAppleTests.locales) func theYearIsTheRequests(locale: String) throws {
        let calendar = try #require(AskTimeWordsTests.readers[locale]).calendar
        let date = try #require(calendar.date(from: DateComponents(year: 2024, month: 5, day: 28, hour: 12)))
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        style.locale = try #require(calendar.locale)
        for (day, whole) in [
            (style.month(.wide).day(), style.month(.wide).day().year()),
            (style.month(.abbreviated).day(), style.month(.abbreviated).day().year()),
            (style.month(.defaultDigits).day(), style.month(.defaultDigits).day().year()),
            (style.month(.wide).day(), style.weekday(.wide).month(.wide).day().year()),
            (style.weekday(.wide), style.weekday(.wide).month(.wide).day().year())
        ] {
            let (day, whole) = (date.formatted(day), date.formatted(whole))
            #expect(try Self.days(day, of: "Dune, \(whole)", locale) == ["2024-05-28"], "\(day) of \(whole)")
        }
    }

    /// The day ahead of the month and after it, by the month's own name in each
    /// language and by English's, which is read beside them all.
    @Test(arguments: AskTimeWordsAppleTests.locales) func theYearIsTheRequestsInEitherOrder(locale: String) throws {
        let calendar = try #require(AskTimeWordsTests.readers[locale]).calendar
        // These write the year first, and their months are numbers.
        let isYearFirst = ["ja_JP", "ko_KR", "zh_Hans_CN", "zh_Hant_TW"].contains(locale)
        for month in isYearFirst ? ["May"] : Set([calendar.monthSymbols[4], "May"]) {
            for (day, whole) in [
                ("12 \(month)", "12 \(month) 2024"), ("12 \(month)", "12 \(month), 2024"), ("\(month) 12", "\(month) 12 2024"), ("\(month) 12", "\(month) 12, 2024")
            ] {
                #expect(try Self.days(day, of: "Dune \(whole)", locale) == ["2024-05-12"], "\(day) of \(whole)")
                #expect(try Self.days(whole, of: whole, locale) == ["2024-05-12"], "\(whole)")
                #expect(try Self.days(day, of: day, locale) == ["2026-05-12", "2027-05-12"], "\(day)")
            }
        }
    }

    /// One that only a year makes a day of leaves no doubt with it, and can't be
    /// told without.
    @Test func aDayAfterItsMonthIsOneWithAYear() throws {
        let reader = try #require(AskTimeWordsTests.readers["es_MX"]), now = try #require(Self.now)
        #expect(reader.date(in: "mayo 12", of: "lo compré mayo 12 de 2024", now: now).readings.count == 1)
        guard case .said = reader.date(in: "mayo 12", of: "lo compré mayo 12 de 2024", now: now) else { Issue.record("not said"); return }
        #expect(reader.day(in: "mayo 12") == .unclear([.date(DateComponents(month: 5, day: 12))]))
        #expect(reader.day(in: "en mayo, 12 libros") == .notSaid)
        #expect(reader.hours(in: "mayo 12") == .notSaid)
    }

    /// In sentences, with the year at either end and words of its own around it.
    @Test(arguments: [
        ("en_US", "may 12", "I bought it on May 12 2024"), ("en_US", "May 12th", "bought May 12th, 2024 at the market"), ("en_US", "12 May", "got it 12 May 2024"),
        ("en_GB", "12/05", "I got it on 12/05/2024"), ("de_DE", "12. Mai", "am 12. Mai 2024 gekauft"), ("de_DE", "12.5.", "gekauft am 12.5.2024"),
        ("de_DE", "Sonntag", "am Sonntag, dem 12. Mai 2024"), ("fr_FR", "12 mai", "acheté le 12 mai 2024 à Lyon"), ("es_ES", "12 de mayo", "lo compré el 12 de mayo de 2024"),
        ("pt_BR", "12 de maio", "comprei em 12 de maio de 2024"), ("it_IT", "12 maggio", "comprato il 12 maggio 2024"), ("nl_NL", "12 mei", "gekocht op 12 mei 2024"),
        ("ru_RU", "12 мая", "купил 12 мая 2024 года"), ("uk_UA", "12 травня", "купив 12 травня 2024 року"), ("pl_PL", "12 maja", "kupione 12 maja 2024 roku"),
        ("tr_TR", "12 Mayıs", "12 Mayıs 2024'te aldım"), ("ar_SA", "١٢ مايو", "اشتريته في ١٢ مايو ٢٠٢٤"), ("he_IL", "12 במאי", "קניתי ב-12 במאי 2024"),
        ("vi_VN", "ngày 12 tháng 5", "mua ngày 12 tháng 5 năm 2024"), ("vi_VN", "Chủ Nhật", "mua Chủ Nhật, ngày 12 tháng 5 năm 2024"), ("th_TH", "12 พฤษภาคม", "ซื้อเมื่อ 12 พฤษภาคม 2024"), ("id_ID", "12 Mei", "dibeli 12 Mei 2024"),
        ("id_ID", "Minggu", "dibeli Minggu, tanggal 12 Mei tahun 2024"), ("es_MX", "12 de mayo", "lo compré el 12 de mayo del 2024"),
        ("it_IT", "12 maggio", "comprato il 12 maggio del 2024"), ("cs_CZ", "12. května", "koupeno 12. května roku 2024"), ("th_TH", "12 พฤษภาคม", "ซื้อเมื่อ 12 พฤษภาคม ปี 2024"),
        ("ar_SA", "12 مايو", "اشتريته في 12 مايو عام 2024"),
        ("ja_JP", "5月12日", "2024年5月12日に買った"), ("ko_KR", "5월 12일", "2024년 5월 12일에 샀어"), ("zh_Hans_CN", "5月12日", "2024年5月12日买的"), ("zh_Hant_TW", "5月12日", "2024年5月12日買的")
    ] as [(String, String, String)])
    func aDateInASentenceKeepsItsYear(locale: String, words: String, text: String) throws {
        let reader = AskTimeWordsTests.readers[locale] ?? AskTimeWords(calendar: AskTimeWordsTests.calendar(locale)), now = try #require(Self.now)
        let days = reader.date(in: words, of: text, now: now).readings.map { AskDay($0.start, in: reader.calendar.timeZone).description }
        // "12/05" has both orders in it, each of that year.
        #expect(days == (words == "12/05" ? ["2024-05-12", "2024-12-05"] : ["2024-05-12"]))
    }

    /// A year that is something else's, a date on another day, and the same day
    /// said twice: what was copied stands.
    @Test(arguments: [
        ("en_US", "May 12", "the 2019 pressing, bought May 12", ["2026-05-12", "2027-05-12"]),
        ("en_US", "May 12", "bought May 12, the one from 2019", ["2026-05-12", "2027-05-12"]),
        ("en_US", "May 12", "bought at 9 on May 12 for 2019 yen", ["2026-05-12", "2027-05-12"]),
        // No year: an hour, or a price.
        ("en_US", "May 12", "May 12 2200", ["2026-05-12", "2027-05-12"]),
        ("ja_JP", "5月12日", "2019年の盤を5月12日に買った", ["2026-05-12", "2027-05-12"]),
        ("de_DE", "12. Mai", "die Pressung von 2019, gekauft am 12. Mai", ["2026-05-12", "2027-05-12"]),
        ("en_US", "June 3", "bought May 12 2024, lent June 3", ["2025-06-03", "2026-06-03"]),
        ("en_US", "May 12", "bought May 12 2024, lent June 3", ["2024-05-12"]),
        ("en_US", "May 12", "lent June 3 2025, bought May 12", ["2026-05-12", "2027-05-12"]),
        ("en_US", "May 12", "one on May 12 2023 and one on May 12 2024", ["2023-05-12", "2024-05-12"]),
        ("en_US", "May 12", "bought May 12 2024, due back May 12", ["2026-05-12", "2027-05-12"]),
        // A weekday of its own is no part of the date.
        ("en_US", "Sunday", "the May 12 2024 issue, on Sunday", ["2026-06-07"]),
        ("en_US", "Friday", "on Friday, May 12 2023, and not before", ["2023-05-12"]),
        ("en_US", "tomorrow", "tomorrow, not May 12 2024", ["2026-06-02"]),
        ("en_US", "May 12 2024", "bought May 12 2024", ["2024-05-12"])
    ] as [(String, String, String, [String])])
    func whatIsntTheDaysChangesNothing(locale: String, words: String, text: String, days: [String]) throws {
        #expect(try Self.days(words, of: text, locale) == days)
    }
}
