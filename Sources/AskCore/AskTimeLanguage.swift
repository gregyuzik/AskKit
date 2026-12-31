import Foundation

/// A length's unit, the shortest first.
nonisolated enum AskTimeUnit: Int, Comparable {
    case minutes, hours, days, weeks, months

    static func < (one: Self, other: Self) -> Bool { one.rawValue < other.rawValue }
}

/// What a word says about the day.
nonisolated enum AskDayWord: Hashable {
    case weekend
    // Around a weekday or the weekend: "this Saturday", "samedi prochain".
    case this, next, last
    case thisWeek, nextWeek, lastWeek
    /// A small word that can stand between a day and the words above: "Samstag
    /// in der nächsten Woche".
    case link
    /// Asks for a day this doesn't work out: "the Saturday after next".
    case unread
    /// Holds a day's word and names no day: German's "am Morgen" (in the
    /// morning), or Chinese's "然后" (then), whose "后天" is the day after
    /// tomorrow.
    case nothing
}

/// What a word does in the hours a text names, or in a length.
nonisolated enum AskHourWord: Hashable {
    // Before a time.
    /// "At": makes the number after it an hour.
    case at
    /// Can stand before an hour and makes nothing one: Spanish's "las".
    case article
    case from, between, after, until
    /// Only a length follows: "for", "in".
    case lasting

    // Between two times.
    case to, and, or

    // After a time: Japanese's から, まで, 以降 and の間, and Turkish's suffixes.
    case fromPost, afterPost, untilPost, betweenPost
    /// "Before", which after a time with minutes takes them off the hour: 9時5分前
    /// is 8:55.
    case beforePost

    // After a number.
    /// "O'clock".
    case clock
    /// Counts from 0 to 24, as Thai's "นาฬิกา" does.
    case clock24
    /// Counts from 6 p.m., as Thai's "ทุ่ม" does.
    case eveningClock
    /// Before a number, the small hours: Thai's "ตี".
    case smallHours
    case am, pm
    case minutes, hours, days, weeks, months

    // Times.
    case noon, midnight

    // Parts of an hour.
    /// Between minutes and the hour they are after: "ten past nine".
    case minutesPast
    /// Between minutes and the hour they are before: "ten to nine".
    case minutesTo
    /// Before both: Polish's "za dziesięć dziewiąta" is 8:50.
    case minutesToLead
    /// After an hour, before the minutes taken off it: "menos diez".
    case minutesLess
    /// After an hour, before minutes that aren't a new hour: "y diez".
    case minutesAnd
    /// "Half", of a length.
    case half
    /// After an hour or a unit, half an hour more: "et demie", "半".
    case halfAfter
    case halfHour, quarterHour
    case quarter
    /// "Whole", on either side of a length's unit: "einen ganzen Tag", "un día
    /// entero".
    case whole
    /// "Next", before a length's unit: "the next hour", "les 8 prochaines
    /// heures". Alone with a longer unit it is a date: "next week".
    case coming
    /// "Times", after how many: a length before it is how often, and none:
    /// Japanese's "1日3回".
    case times

    /// "Not", "no", "without".
    case not
    /// One of those that is about the hour right after it: "not before 9".
    case notHour
    /// One that is only where nothing else is said. German's stands after its
    /// verb, and "weck mich nicht vor 9" could be either.
    case notHourAlone

    // Numbers.
    /// An article that is also the number one: "an hour", "une heure".
    case one

    /// Holds one of these words and says none of them: "midnight blue".
    case nothing

    /// Whether it says something only beside a length, and anywhere else is a
    /// word like those no list has: "at 9 full price".
    var isOfLengthsOnly: Bool { [.whole, .coming, .times].contains(self) }
}

/// Where the words that say which Saturday stand.
nonisolated enum AskDayWordSide {
    /// "Samedi prochain", and "le prochain samedi".
    case either
    /// Before the day, and a week's on either side: "next Saturday", "Saturday
    /// next week". "Saturday last call" isn't last Saturday.
    case beforeOrWeek
    /// Before the day only. "周六上班" is work on Saturday, not last week's.
    case before
}

/// One language's words for days and hours.
///
/// A list is phrases with a comma between them, written as people type them;
/// `AskTimeText` folds them as it folds the text. One of these signs can stand
/// before a phrase:
///
/// - `~`, a part of the day that doesn't make the number beside it an hour:
///   "10 evening walks".
/// - `^`, a part of the day read only beside an hour, or a noon or midnight
///   read only after a word such as "until": Vietnamese's "tối" is evening
///   after "10 giờ", and dark elsewhere. A length read only after a word such
///   as "for": Arabic's "الساعة القادمة", the next hour, is a time of day after
///   others.
/// - `?`, a word that can mean something else, so what it says is unclear:
///   Swedish's "middag", noon and dinner.
/// - `+`, a suffix, written straight onto what is before it.
/// - `=`, a phrase whose accents have to be there: Portuguese's "às", at, is
///   otherwise "as", the.
/// - `$`, a length read only where its sentence ends: Hebrew's "ליום" is for a
///   day, and with more after it for the day that names.
///
/// The weekdays' names aren't here: the calendar has them, in its locale and
/// in English. Only the forms it lacks are, such as Russian's "субботу".
nonisolated struct AskTimeLanguage: Sendable {
    /// By how many days from today. "Tomorrow" is 1.
    var days: [Int: String]
    var dayWordSide = AskDayWordSide.beforeOrWeek
    var dayWords: [AskDayWord: String] = [:]
    /// Phrases that say a weekend and which one, where the two are run
    /// together: Chinese's "下周末".
    var weekends: [AskNamedDay.Which: String] = [:]
    /// More forms of the weekdays' names, by `Calendar`'s number: 1 is Sunday.
    var weekdays: [Int: String] = [:]
    /// The start of a weekday's forms, where no other word starts so.
    var weekdayStems: [Int: String] = [:]
    /// Names that are other words too, so they name a day only beside a word
    /// that asks for one: Portuguese's "segunda" is Monday, and second.
    var weakWeekdays: [Int: String] = [:]
    /// Weekdays' abbreviations, as the calendar has them, that are other words
    /// too: English's "sat" and "sun".
    var weakShortNames = ""
    /// Weekdays' and months' abbreviations that aren't read, since the other
    /// word is said too often: Czech's "ne" is no, and "po" after.
    var unreadShortNames = ""
    /// Words before a weekday that make a weak one a day: "na segunda".
    var weekdayLeads = ""
    /// Written around a weekday's name for the last one: Swedish's "i lördags".
    var lastWeekday: (before: String, after: String)?
    var parts: [AskPartOfDay: String] = [:]
    /// Holds a part of the day's word and names none: a greeting, or German's
    /// "morgen" (tomorrow).
    var notAPart = ""
    /// Parts a weekday's name is run together with: "Samstagabend".
    var compoundParts: [AskPartOfDay: String] = [:]
    /// A word that is tomorrow, and after a weekday its morning: "Samstag
    /// Morgen".
    var morningAfterWeekday = ""
    /// A number and a half in one word: "anderthalb" is one and a half.
    var andAHalf: [Int: String] = [:]
    var hourWords: [AskHourWord: String] = [:]
    /// Minutes said before the hour they are counted from: "half past" is 30,
    /// and German's "halb", half an hour before it, -30.
    var offsets: [Int: String] = [:]
    /// Numbers Apple's spelled-out ones lack: an hour's other forms.
    var numbers: [Int: String] = [:]
    /// An hour's form after one of `offsets`: Russian's "половина десятого".
    /// Elsewhere it is another word, so it is read only there: "с десятого" is
    /// from the tenth.
    var offsetNumbers: [Int: String] = [:]
    /// Half an hour before, written straight onto `offsetNumbers`: "полдесятого".
    var halfPrefix = ""
    /// Letters written straight onto a number's word: Hebrew's "בתשע", at nine.
    var numberPrefixes: Set<Character> = []
    /// Endings written straight onto a number's word: Turkish's "onda", at ten.
    var numberSuffixes: [String] = []
    /// Phrases that say a length by themselves: Arabic's "ساعتان", two hours.
    var lengths: [AskTimeUnit: [Int: String]] = [:]
    /// Whether a unit alone is one of it: Russian's "на час", for an hour.
    var unitAloneIsOne = false
    /// Whether a weekday's name starts with the word for a week, or is it, so
    /// that a number before it counts weeks: Indonesian's "2 minggu".
    var weekdaysHoldWeek = false
    /// Whether an hour needs the language's word for one, a part of the day or a
    /// number's word not being enough: Vietnamese's "3 đêm" is three nights,
    /// and Korean's "일" is one, and the end of every weekday's name.
    var hoursNeedClock = false
    /// Whether the part and the half of the day stand before the hour, as in
    /// "午後9時". Only there is the half read so: "I am 9" has no morning.
    var partsLead = false
    /// Whether "22.30" is how the language writes a time.
    var writesTimesWithDot = false
    /// Whether "am" is also the word for "on", and then no morning: German's
    /// "10 am Samstag".
    var amIsOn = false
    /// Whether "not" stands after what it is about: "土曜日ではない".
    var notFollows = false
    /// "Not" written onto its verb: Czech's "neposílej", don't send.
    var notPrefix = ""
    /// The same, at the verb's end. Turkish's "arama" is don't call, and a call.
    var notSuffixes: [String] = []
    /// English words that mean something else here, so English's reading of
    /// them is left out: Danish's "at" is that.
    var notEnglish = ""

    /// The languages read in `locale`: English and its own.
    static func languages(of locale: Locale) -> [AskTimeLanguage] {
        switch locale.language.languageCode?.identifier {
        case "ar": [arabic, english]
        case "cs": [czech, english]
        case "da": [danish, english]
        case "de": [german, english]
        case "es": [spanish, english]
        case "fr": [french, english]
        case "he", "iw": [hebrew, english]
        case "id": [indonesian, english]
        case "it": [italian, english]
        case "ja": [japanese, english]
        case "ko": [korean, english]
        case "nb", "no", "nn": [norwegian, english]
        case "nl": [dutch, english]
        case "pl": [polish, english]
        case "pt": [portuguese, english]
        case "ru": [russian, english]
        case "sv": [swedish, english]
        case "th": [thai, english]
        case "tr": [turkish, english]
        case "uk": [ukrainian, english]
        case "vi": [vietnamese, english]
        case "zh": [chinese, english]
        default: [english]
        }
    }

    /// Whether `locale`'s language keeps its accents when read
    /// (`AskTimeText`).
    static func keepsMarks(_ locale: Locale) -> Bool {
        ["vi", "th"].contains(locale.language.languageCode?.identifier)
    }
}
