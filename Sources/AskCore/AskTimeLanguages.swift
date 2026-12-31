/// Each language's words for days and hours, in the order of their codes after
/// English. `AskTimeLanguage` says what the signs before a phrase mean.
///
/// `AskTimeWordsAppleTests` reads back what Apple's formatters write in every
/// one of them: the weekdays, yesterday to the day after tomorrow, the parts of
/// the day at each hour, times, spans and lengths. Apple's data has no words for
/// the rest (half past, "until", a weekday's or a number's other cases), which
/// is each language's ordinary grammar, checked by nothing but
/// `AskTimeWordsPhrases`.
///
/// A weekday's name is also read where more is written onto it. The words that
/// only start with one ("Montage", assembly, in German) are under `.nothing`,
/// found with `NSSpellChecker`'s `completions(forPartialWordRange:…)`.
nonisolated extension AskTimeLanguage {
    static let english = AskTimeLanguage(
        days: [
            -2: "day before yesterday",
            -1: "yesterday, last night",
            0: "today, tonight, this morning, this afternoon, this evening",
            1: "tomorrow",
            2: "day after tomorrow"
        ],
        dayWords: [
            .weekend: "weekend, weekends",
            .this: "this, coming, this coming", .next: "next", .last: "last, past, this past",
            .thisWeek: "this week", .nextWeek: "next week", .lastWeek: "last week",
            .link: "on, of, the, in", .unread: "after next, week from, ago"
        ],
        weakShortNames: "sat, sun, wed",
        weekdayLeads: "on, every",
        parts: [
            .morning: "~morning, ~mornings, in the morning, this morning",
            .afternoon: "~afternoon, ~afternoons, in the afternoon, this afternoon",
            .evening: "~evening, ~evenings, in the evening, this evening",
            .night: "~night, ~nights, at night, tonight, last night"
        ],
        notAPart: "good morning, good afternoon, good evening, good night, goodnight",
        hourWords: [
            .at: "at, around", .from: "from, starting, starting at, starting from", .between: "between",
            .to: "to, through, until, till, til", .and: "and", .or: "or",
            .after: "after, past, no earlier than, from, starting, starting at, starting from, not until, not till, not til, later than", .until: "until, till, til, up to, before, by, no later than, earlier than",
            .lasting: "for, in, within, over", .afterPost: "onward, onwards",
            .clock: "o'clock, oclock, h", .am: "am, a.m.", .pm: "pm, p.m.",
            .minutes: "minute, minutes, min, mins", .hours: "hour, hours, hr, hrs, h", .days: "day, days",
            .weeks: "week, weeks", .months: "month, months",
            .noon: "noon, midday", .midnight: "midnight",
            .half: "half", .halfAfter: "and a half, ?and half", .quarter: "quarter, a quarter, quarters",
            .minutesPast: "past, after", .minutesTo: "to, before, till",
            .whole: "whole, full, entire, solid", .coming: "next, coming, upcoming, following",
            .halfHour: "half hour, half an hour, a half hour",
            .quarterHour: "quarter hour, a quarter hour, quarter of an hour, a quarter of an hour, quarters of an hour",
            .nothing: "midnight blue, midnight black, and a half dozen, once a, once an, twice a, twice an, times a, times an, don't forget, dont forget, do not forget, why not",
            .not: "not, no, never, none, nothing, nobody, without, except, unless, don't, dont, doesn't, didn't, won't, can't, cannot, shouldn't, isn't",
            .notHour: "not, never, except, unless"
        ],
        offsets: [30: "half past"],
        lengths: [
            // "At a" has no one in it, so "a" is only ever read with its unit.
            .minutes: [1: "a minute, a whole minute, a full minute"],
            .hours: [1: "an hour, a whole hour, a full hour, a solid hour, an entire hour"],
            .days: [1: "a day, a whole day, a full day, a solid day, an entire day, ^the next day"],
            .weeks: [1: "a week, a whole week, a full week, a solid week, an entire week, ^the next week"],
            .months: [1: "a month, a whole month, a full month, a solid month, an entire month, ^the next month"]
        ]
    )

    static let arabic = AskTimeLanguage(
        days: [
            -2: "أول أمس, أول من أمس",
            -1: "أمس, البارحة",
            // "النهاردة" is Egyptian.
            0: "اليوم, واليوم, لليوم, النهاردة, النهارده, الليلة, والليلة, لليلة, بالليلة, هذا الصباح, هذا المساء",
            // "بكرة" and "باجر" are colloquial, Levantine and Gulf.
            1: "غدا, وغدا, غد, الغد, للغد, بالغد, بكرة, بكره, بكرا, باجر",
            2: "بعد غد, بعد الغد, بعد بكرة, بعد بكره, بعد بكرا"
        ],
        dayWordSide: .either,
        dayWords: [
            // With and without the article and the prefixes, and with "ه" typed for "ة".
            .weekend: """
                عطلة نهاية الأسبوع, عطلة نهايه الأسبوع, لعطلة نهاية الأسبوع, نهاية الأسبوع, لنهاية الأسبوع, عطلة الأسبوع, \
                العطلة الأسبوعية, الويكند, ويكند
                """,
            .this: "هذا, هذه", .next: "القادم, القادمة, المقبل, المقبلة, الجاي, الجاية", .last: "الماضي, الماضية, الفائت",
            .thisWeek: "هذا الأسبوع", .nextWeek: "الأسبوع القادم, الأسبوع المقبل", .lastWeek: "الأسبوع الماضي",
            .link: "من, في",
            // "The newest" and "the events" start with the calendar's Sunday, "الأحد".
            .nothing: "الأحدث, الأحداث"
        ],
        // The name follows "يوم" (day), and "ب" (on) and "ل" (for) are written onto that.
        weekdays: [
            1: "يوم الأحد, بيوم الأحد, ليوم الأحد", 2: "يوم الاثنين, يوم الإثنين, بيوم الاثنين, ليوم الاثنين, الإثنين",
            3: "يوم الثلاثاء, بيوم الثلاثاء, ليوم الثلاثاء", 4: "يوم الأربعاء, بيوم الأربعاء, ليوم الأربعاء",
            5: "يوم الخميس, بيوم الخميس, ليوم الخميس",
            6: "يوم الجمعة, يوم الجمعه, بيوم الجمعة, ليوم الجمعة, الجمعه", 7: "يوم السبت, بيوم السبت, ليوم السبت"
        ],
        unreadShortNames: "أحد, اثنين",
        parts: [
            .morning: "الصباح, صباح, الصبح, صباحا, بالصباح, بالصبح, في الصباح, فجرا, الفجر",
            .midday: "الظهر, ظهرا",
            .afternoon: "بعد الظهر, عصرا, العصر",
            .evening: "المساء, مساء, مساءا, بالمساء, في المساء",
            .night: "الليل, بالليل, ليلا, ليلة, الليلة, بالليلة"
        ],
        notAPart: "صباح الخير, صباح النور, مساء الخير, ليلة سعيدة, تصبح على خير",
        hourWords: [
            .article: "ال, الـ, لل, للـ", .at: "الساعة, الساعه, في الساعة, عند الساعة, عند", .from: "من, من الساعة", .between: "بين",
            .to: "إلى, حتى, لغاية, إلى الساعة, حتى الساعة", .and: "و, والساعة", .or: "أو", .after: "بعد, بعد الساعة, من, من الساعة, منذ",
            .until: "حتى, قبل, إلى, لغاية, حتى الساعة, قبل الساعة, في موعد أقصاه, في موعد لا يتجاوز", .lasting: "لمدة, خلال, بعد, ل",
            .am: "ص", .pm: "م",
            .minutes: "دقيقة, دقيقه, دقائق, دقايق", .hours: "ساعة, ساعه, ساعات", .days: "يوم, يوما, أيام",
            .weeks: "أسبوع, أسبوعا, أسابيع", .months: "شهر, شهرا, أشهر, شهور",
            .noon: "^الظهر, ^ظهرا, منتصف النهار", .midnight: "منتصف الليل",
            .minutesTo: "قبل, قبل الساعة", .half: "نصف, لنصف, نص, لنص", .halfAfter: "ونصف, والنصف, ونص", .halfHour: "النصف ساعة, للنصف ساعة", .quarter: "ربع, ربعا, وربع, والربع", .minutesLess: "إلا", .minutesAnd: "و",
            .quarterHour: "ربع ساعة, لربع ساعة", .whole: "كامل, كاملة, كامله, كاملا, كاملين, كاملتين, كاملات",
            .nothing: "لا تنس, لا تنسى, لم لا, ما هي, ما هو, ما بين, ما قبل, ما بعد, بعد ما, قبل ما",
            .not: "لا, ولا, فلا, ليس, وليس, ليست, لن, لم, ما, بدون, دون, عدم, ممنوع",
            .notHour: "لا, ليس, ليست"
        ],
        // The hour is said as an ordinal, "الساعة العاشرة", and hours and minutes
        // are counted in the feminine, "عشر دقائق". "The next four" has the article
        // on the number: "الأربع ساعات". The tens' other case is after "for".
        numbers: [
            1: "الواحدة", 2: "الثانية", 3: "الثالثة, ثلاث, الثلاث, الثلاثة, للثلاث, للثلاثة", 4: "الرابعة, أربع, الأربع, الأربعة, للأربع, للأربعة",
            5: "الخامسة, خمس, الخمس, الخمسة, للخمس, للخمسة", 6: "السادسة, ست, الست, الستة, للست, للستة", 7: "السابعة, سبع, السبع, السبعة, للسبع, للسبعة",
            8: "الثامنة, ثمان, ثماني, الثماني, الثمانية, الثمان, للثماني, للثمانية", 9: "التاسعة, تسع, التسع, التسعة, للتسع, للتسعة",
            10: "العاشرة, عشر, العشر, العشرة, للعشر, للعشرة", 11: "الحادية عشرة", 12: "الثانية عشرة, اثنتي عشرة, اثنتا عشرة, الاثنتي عشرة",
            15: "خمس عشرة, الخمس عشرة", 20: "عشرين, العشرين", 24: "أربع وعشرين, أربع وعشرون, أربعة وعشرين, الأربع والعشرين",
            25: "خمس وعشرين, خمس وعشرون", 30: "ثلاثين, الثلاثين", 35: "خمس وثلاثين, خمس وثلاثون", 40: "أربعين, الأربعين",
            45: "خمس وأربعين, خمس وأربعون, خمسة وأربعين", 48: "ثمان وأربعين, ثمان وأربعون, ثماني وأربعين, الثماني والأربعين",
            50: "خمسين", 60: "ستين", 72: "اثنتين وسبعين", 90: "تسعين"
        ],
        numberPrefixes: ["و", "ب", "ل"],
        // "For" is written onto them. "ليوم" is a day's too: "ليوم السبت", for
        // Saturday, and "لشهر" a month's.
        lengths: [
            .minutes: [
                1: "دقيقة واحدة, لدقيقة", 2: "دقيقتان, دقيقتين, لدقيقتين",
                // Thirds of an hour are said too, and an hour "but" a quarter or a third.
                20: "ثلث ساعة, لثلث ساعة, ثلث الساعة, تلت ساعة, لتلت ساعة", 40: "ساعة إلا ثلث, ساعة إلا ثلثا, لساعة إلا ثلث",
                45: """
                    ثلاثة أرباع الساعة, ثلاثة أرباع ساعة, ثلاث أرباع الساعة, ثلاث أرباع ساعة, لثلاثة أرباع الساعة, لثلاثة أرباع ساعة, \
                    ساعة إلا ربع, ساعة إلا ربعا, لساعة إلا ربع
                    """,
                80: "ساعة وثلث, لساعة وثلث",
                90: "^الساعة والنصف القادمة, ^الساعة والنصف المقبلة, للساعة والنصف القادمة, للساعة والنصف المقبلة"
            ],
            // The number can follow its unit: "خلال الساعات الأربع القادمة".
            .hours: [
                1: "ساعة واحدة, لساعة, لساعه, ^الساعة القادمة, ^الساعة المقبلة, ^الساعة الجاية, ^الساعة التالية, للساعة القادمة, للساعة المقبلة, للساعة الجاية",
                2: "ساعتان, ساعتين, لساعتين, الساعتين", 3: "^الساعات الثلاث", 4: "^الساعات الأربع",
                5: "^الساعات الخمس", 6: "^الساعات الست", 7: "^الساعات السبع", 8: "^الساعات الثماني",
                9: "^الساعات التسع", 10: "^الساعات العشر", 12: "^الساعات الاثنتي عشرة", 24: "^الساعات الأربع والعشرين"
            ],
            .days: [
                1: "يوم واحد, ليوم واحد, ليوم كامل, $ليوم", 2: "يومان, يومين, ليومين, اليومين", 3: "^الأيام الثلاثة",
                4: "^الأيام الأربعة", 5: "^الأيام الخمسة", 6: "^الأيام الستة", 7: "^الأيام السبعة",
                10: "^الأيام العشرة"
            ],
            .weeks: [1: "أسبوع واحد, لأسبوع", 2: "أسبوعان, أسبوعين, لأسبوعين"],
            .months: [1: "شهر واحد, لشهر واحد, لشهر كامل, $لشهر", 2: "شهران, شهرين, لشهرين"]
        ],
        unitAloneIsOne: true
    )

    static let czech = AskTimeLanguage(
        days: [
            -2: "předevčírem",
            -1: "včera",
            0: "dnes, dneska, dnešní, dnešního, dnešek",
            1: "zítra, zejtra, zítřek, zítřejší, zítřejšího",
            2: "pozítří, pozejtří"
        ],
        dayWords: [
            .weekend: "víkend, víkendu, víkendem, víkendy",
            .this: "tento, tuto, toto, tuhle, nejbližší", .next: "příští, příštím, příštího, následující",
            .last: "minulý, minulou, minulé, minulém, minulého",
            .thisWeek: "tento týden", .nextWeek: "příští týden", .lastWeek: "minulý týden", .link: "v, ve, o, na",
            // "Don't", "undivided" and "through the middle" start with Sunday's and Wednesday's names.
            .nothing: "nedělej, nedělen, nedeleg, nedělit, nedělil, nedělíc, středem, středech, středěn, do středu, ke středu, od středu"
        ],
        weekdays: [
            1: "neděli, nedělí", 2: "pondělka, pondělku", 3: "=úterka, =úterku", 4: "středu, středy, středě", 5: "čtvrtku, čtvrtka",
            6: "pátku", 7: "sobotu, soboty, sobotě"
        ],
        weakShortNames: "st, pá",
        unreadShortNames: "ne, po, led, dub, srp, lis, pro",
        weekdayLeads: "v, ve",
        parts: [
            .morning: "ráno, ranní, rána, dopoledne", .afternoon: "odpoledne", .evening: "večer, večerní, večera",
            .night: "noc, ~noci, noční, v noci"
        ],
        notAPart: "dobré ráno, dobré jitro, dobré dopoledne, dobré odpoledne, dobrý večer, dobrou noc",
        andAHalf: [1: "půldruhé"],
        hourWords: [
            .at: "v, ve, okolo, kolem", .from: "od", .between: "mezi", .to: "do, až do, až", .and: "a", .or: "nebo", .after: "po, od, později než, později než v, nejdříve, nejdříve v, nejdřív, nejdřív v",
            .until: "do, až do, před, dříve než, dříve než v, nejpozději, nejpozději v, nejpozději do", .lasting: "na, po, po dobu, na dobu, během, za, každé, každou",
            .clock: "h, hod, hodin, hodiny, hodině, hodina, hodinu, hodinou",
            .minutes: "minuta, minuty, minut, minutu, minutka, minutku, minutky, min", .hours: "hodina, hodiny, hodin, hodinu, hodinka, hodinku, hodinky, hod, h",
            .days: "den, dne, dny, dnů, dní", .weeks: "týden, týdne, týdny, týdnů", .months: "měsíc, měsíce, měsíců",
            .noon: "poledne, poledni, polednem, v poledne", .midnight: "půlnoc, půlnoci, půlnocí, o půlnoci",
            .minutesTo: "před", .half: "půl", .halfAfter: "a půl", .quarter: "a čtvrt", .halfHour: "půlhodina, půlhodinu, půlhodiny",
            .minutesToLead: "za", .whole: "celý, celou, celá, celé, celých, celého, plný, plnou, plná, plné, plných, plného", .coming: "příští, příštích, příštím, následující, následujících, nejbližší, nejbližších, další, dalších", .quarterHour: "čtvrthodina, čtvrthodinu, čtvrthodiny, čtvrt hodiny",
            .nothing: "jednou za hodinu, jednou za den, jednou za týden, jednou za měsíc, během dne, ve dne, za dne, nezapomeň, nezapomeňte, proč ne",
            .not: "ne, nikdy, nic, žádný, žádná, žádné, žádnou, žádných, bez",
            .notHour: "ne, nikdy"
        ],
        offsets: [-15: "tři čtvrtě na, třičtvrtě na", -30: "půl", -45: "čtvrt na"],
        numbers: [
            1: "jeden, jednu, jedné, jednoho", 2: "dvě, dvou", 3: "tří", 4: "čtyř", 5: "pěti", 6: "šesti", 7: "sedmi", 8: "osmi",
            9: "devíti", 10: "deseti", 11: "jedenácti", 12: "dvanácti"
        ],
        offsetNumbers: [
            1: "jedné", 2: "druhé", 3: "třetí", 4: "čtvrté", 5: "páté", 6: "šesté", 7: "sedmé", 8: "osmé", 9: "deváté", 10: "desáté",
            11: "jedenácté", 12: "dvanácté"
        ],
        lengths: [.minutes: [45: "tři čtvrtě hodiny, tři čtvrtě hodinky, třičtvrtě hodiny, třičtvrtěhodina, třičtvrtěhodinu, třičtvrtěhodinku"]],
        unitAloneIsOne: true,
        notPrefix: "ne",
        notEnglish: "by, to, no"
    )

    static let danish = AskTimeLanguage(
        days: [
            -2: "i forgårs, forgårs",
            -1: "i går, igår, i aftes",
            0: "i dag, idag, i aften, i nat, i morges, i formiddag, i eftermiddag",
            1: "i morgen, imorgen",
            2: "i overmorgen, overmorgen"
        ],
        dayWords: [
            .weekend: "weekenden", .this: "denne, kommende, førstkommende", .next: "næste", .last: "sidste, forrige",
            .thisWeek: "denne uge", .nextWeek: "næste uge", .lastWeek: "sidste uge, forrige uge", .link: "i, på"
        ],
        weakShortNames: "man, søn",
        weekdayLeads: "på, hver",
        lastWeekday: ("i ", "s"),
        parts: [
            .morning: """
                morgen, morgenen, i morges, om morgenen, formiddag, formiddagen, i formiddag, om formiddagen, ~tidlig
                """,
            .afternoon: "eftermiddag, eftermiddagen, i eftermiddag, om eftermiddagen",
            .evening: "aften, aftenen, i aften, i aftes, om aftenen",
            .night: "nat, natten, i nat, om natten"
        ],
        notAPart: "i morgen, imorgen, god morgen, godmorgen, god eftermiddag, god aften, godaften, god nat, godnat",
        compoundParts: [.morning: "morgen, formiddag", .afternoon: "eftermiddag", .evening: "aften", .night: "nat"],
        andAHalf: [1: "halvanden, halvandet"],
        hourWords: [
            .at: "kl, klokken", .from: "fra", .between: "mellem", .to: "til, indtil", .and: "og", .or: "eller", .after: "efter, fra, tidligst, senere end, ikke tidligere end",
            .until: "til, indtil, før, inden, senest, tidligere end, ikke senere end", .lasting: "i, om, inden for",
            .minutes: "minut, minutter, min", .hours: "time, timer, times, timers, t", .days: "dag, dage, døgn", .weeks: "uge, uger",
            .months: "måned, måneder",
            .noon: "?middag, midt på dagen", .midnight: "midnat",
            .half: "halv, halvt, halve", .halfAfter: "og en halv, og et halvt", .halfHour: "halvtime", .quarter: "kvart",
            .minutesPast: "over", .minutesTo: "i, før",
            .whole: "hel, helt, hele, fuld, fuldt, fulde", .coming: "næste, kommende", .quarterHour: "kvarter", .one: "en, et",
            .nothing: "glem ikke",
            .not: "ikke, ej, ingen, intet, aldrig, uden, undtagen, nej",
            .notHourAlone: "ikke, aldrig"
        ],
        offsets: [-30: "halv"],
        writesTimesWithDot: true,
        notEnglish: "at, by, to"
    )

    static let german = AskTimeLanguage(
        days: [
            -2: "vorgestern",
            -1: "gestern, gestern morgen",
            0: "heute, heute morgen, heute früh, heute abend, heute nacht",
            1: "morgen",
            2: "übermorgen"
        ],
        dayWords: [
            .weekend: "wochenende, wochenenden",
            .this: "diesen, dieser, dieses, diesem, kommenden, kommender, kommendes",
            .next: "nächsten, nächster, nächstes, nächste, nächstem",
            .last: "letzten, letzter, letztes, letzte, vergangenen, vergangenes, vorigen",
            .thisWeek: "diese woche, dieser woche", .nextWeek: "nächste woche, nächster woche, nächsten woche, kommende woche, kommender woche",
            .lastWeek: "letzte woche, letzter woche, letzten woche, vergangene woche, vorige woche", .link: "am, in, der, im",
            .unread: "übernächsten, übernächster, übernächstes, übernächste",
            .nothing: "montage, am morgen, guten morgen, jeden morgen, diesen morgen, nächsten morgen, zum morgen, vom morgen"
        ],
        weekdays: [7: "sonnabend"],
        weakShortNames: "so, do, di, mi",
        weekdayLeads: "am, jeden",
        parts: [
            .morning: "am morgen, heute morgen, morgen früh, morgens, früh, vormittag, vormittags, am vormittag, vorm.",
            .midday: "mittag, mittags",
            .afternoon: "nachmittag, nachmittags, am nachmittag, nachm.", .evening: "abend, abends, am abend",
            .night: "nacht, nachts, in der nacht"
        ],
        notAPart: "morgen, guten morgen, guten abend, gute nacht",
        compoundParts: [.morning: "morgen, vormittag", .midday: "mittag", .afternoon: "nachmittag", .evening: "abend", .night: "nacht"],
        morningAfterWeekday: "morgen",
        andAHalf: [1: "anderthalb, anderthalbe, eineinhalb", 2: "zweieinhalb", 3: "dreieinhalb", 4: "viereinhalb", 5: "fünfeinhalb", 6: "sechseinhalb", 7: "siebeneinhalb", 8: "achteinhalb",
                  9: "neuneinhalb", 10: "zehneinhalb", 11: "elfeinhalb", 12: "zwölfeinhalb"],
        hourWords: [
            .at: "um, gegen", .from: "von, ab", .between: "zwischen", .to: "bis", .and: "und", .or: "oder", .after: "nach, ab, später als, frühestens, frühestens ab, erst ab, erst um, erst nach, nicht früher als, nicht eher als",
            .until: "bis, vor, spätestens, früher als, eher als, spätestens bis, bis spätestens, nicht später als", .lasting: "für, in, während, innerhalb, binnen",
            .clock: "uhr, h", .minutes: "minute, minuten, minütchen, min", .hours: "stunde, stunden, stündchen, std, h", .days: "tag, tage, tagen",
            .weeks: "woche, wochen", .months: "monat, monate, monaten",
            .noon: "^mittag", .midnight: "mitternacht",
            .half: "halbe, halben, halb",
            .halfAfter: "und eine halbe, und einen halben, und ein halb, einhalb", .whole: "ganze, ganzen, ganzer, ganzes, ganz, volle, vollen, voller, volles", .coming: "nächste, nächsten, nächster, nächstes, nächstem, kommende, kommenden, kommender, folgende, folgenden, folgender",
            .minutesPast: "nach", .minutesTo: "vor", .quarter: "viertel, ein viertel", .quarterHour: "viertelstunde, viertelstunden", .one: "ein, eine, einen, einer, einem, ne, nen",
            .nothing: "vergiss nicht, nicht vergessen, vergesst nicht",
            .not: "nicht, kein, keine, keinen, keinem, keiner, keines, nie, niemals, nichts, niemand, ohne, außer, nein",
            .notHourAlone: "nicht, nie, niemals"
        ],
        // The quarters are said so in the east and the south.
        offsets: [-15: "dreiviertel", -30: "halb", -45: "viertel"],
        lengths: [.minutes: [
            45: "dreiviertelstunde, dreiviertel stunde, eine dreiviertel stunde", 75: "eineinviertel stunden", 105: "eindreiviertel stunden",
            135: "zweieinviertel stunden"
        ]],
        amIsOn: true
    )

    static let spanish = AskTimeLanguage(
        days: [
            -2: "anteayer, antier, antes de ayer",
            -1: "ayer, anoche",
            0: "hoy, esta noche, esta mañana, esta tarde",
            1: "mañana, mañana por la mañana",
            2: "pasado mañana"
        ],
        dayWordSide: .either,
        dayWords: [
            .weekend: "fin de semana, finde", .this: "este, esta, que llega",
            .next: "próximo, próxima, que viene", .last: "pasado, pasada, último",
            .thisWeek: "esta semana", .nextWeek: "semana que viene, próxima semana, semana próxima", .lastWeek: "semana pasada",
            .link: "de, la, el",
            // "Mañana" is also the morning.
            .nothing: "la mañana, cada mañana, una mañana"
        ],
        weakShortNames: "dom, mar",
        parts: [
            .morning: "por la mañana, de la mañana, en la mañana, esta mañana, temprano, madrugada, de la madrugada, de madrugada",
            .midday: "del mediodía",
            // "Tarde" alone is also late.
            .afternoon: "por la tarde, de la tarde, en la tarde, esta tarde",
            .night: "noche, por la noche, de la noche, en la noche, esta noche, anoche"
        ],
        notAPart: "mañana, buenos días, buenas tardes, buenas noches, más temprano",
        hourWords: [
            .at: "a las, a la, a eso de las, sobre las, hacia las", .article: "las, la, los",
            .from: "de, desde, a partir de, del", .between: "entre", .to: "a, a las, a la, al, hasta", .and: "y", .or: "o, u",
            .after: "después de, después del, tras, pasadas, desde, a partir de, más tarde de, como pronto, como muy pronto", .until: "hasta, antes de, antes del, más temprano de, a más tardar, como máximo, como muy tarde",
            .lasting: "durante, por, en, dentro de, cada",
            .clock: "h, hs, hora, horas", .minutes: "minuto, minutos, minutito, minutitos, min", .hours: "hora, horas, horita, horitas, h, hs", .days: "día, días",
            .weeks: "semana, semanas", .months: "mes, meses",
            .noon: "mediodía, el mediodía", .midnight: "medianoche",
            .half: "media, medio", .halfAfter: "y media, y medio", .quarter: "cuarto, y cuarto, cuartos",
            .whole: "entero, enteros, entera, enteras, completo, completos, completa, completas", .coming: "próxima, próximas, próximo, próximos, siguiente, siguientes",
            .quarterHour: "cuarto de hora, cuartos de hora", .minutesTo: "para, antes de, antes del", .minutesLess: "menos", .minutesAnd: "y", .one: "un, una",
            .nothing: "y media docena, y medio kilo, y medio litro, no olvides, no te olvides, no olvide, no se olvide, por qué no",
            .not: "no, nunca, jamás, sin, ningún, ninguna, ninguno, nada, nadie, ni, tampoco, excepto, salvo",
            .notHour: "no, nunca"
        ],
        numbers: [1: "una"]
    )

    static let french = AskTimeLanguage(
        days: [
            -2: "avant-hier",
            -1: "hier",
            0: "aujourd'hui, ce soir, ce matin, cette nuit, cet après-midi",
            1: "demain",
            2: "après-demain"
        ],
        dayWordSide: .either,
        dayWords: [
            .weekend: "week-end, week-ends", .this: "ce, cette, qui vient", .next: "prochain, prochaine", .last: "dernier, dernière, passé",
            .thisWeek: "cette semaine", .nextWeek: "semaine prochaine", .lastWeek: "semaine dernière", .link: "de, la, le",
            .unread: "en huit, en quinze"
        ],
        weakShortNames: "sam, mar",
        unreadShortNames: "jeu, mer",
        weekdayLeads: "ce, chaque",
        parts: [
            .morning: "matin, matinée, du matin, ce matin, au matin",
            .afternoon: "après-midi, de l'après-midi, cet après-midi", .evening: "soir, soirée, du soir, ce soir",
            .night: "nuit, de nuit, de la nuit, cette nuit"
        ],
        notAPart: "bonne nuit, bonne soirée, bonne matinée, bon après-midi",
        hourWords: [
            .at: "=à, vers", .from: "de, du, dès, depuis, à partir de, à partir du", .between: "entre", .to: "à, au, jusqu'à, jusqu'au",
            .and: "et", .or: "ou", .after: "après, dès, depuis, à partir de, à partir du, plus tard que, au plus tôt, pas plus tôt que, pas plus tôt qu'à", .until: "jusqu'à, jusqu'au, avant, plus tôt que, au plus tard, pas plus tard que, pas plus tard qu'à",
            .lasting: "pendant, durant, pour, dans, en, au cours de, toutes les",
            .clock: "h, heure, heures", .minutes: "minute, minutes, min, mn", .hours: "heure, heures, h", .days: "jour, jours, journée, journées",
            .weeks: "semaine, semaines", .months: "mois",
            .noon: "midi", .midnight: "minuit",
            .minutesTo: "avant", .half: "demi, demie", .halfAfter: "et demie, et demi", .quarter: "quart, et quart, le quart, quarts",
            .quarterHour: "quart d'heure, quarts d'heure", .whole: "entier, entiers, entière, entières, complet, complets, complète, complètes, plein, pleins, pleine, pleines, petite, petites", .coming: "prochaine, prochaines, prochain, prochains", .minutesLess: "moins", .one: "un, une",
            .nothing: "il y a, n'oublie pas, n'oubliez pas, ne pas oublier",
            .not: "ne, n', pas, jamais, aucun, aucune, rien, sans, sauf, non",
            .notHourAlone: "pas, jamais"
        ],
        notEnglish: "no"
    )

    static let hebrew = AskTimeLanguage(
        days: [
            -2: "שלשום",
            -1: "אתמול, אמש",
            0: "היום, הערב, הלילה, הבוקר",
            1: "מחר, למחר",
            2: "מחרתיים"
        ],
        dayWordSide: .either,
        dayWords: [
            .weekend: "סוף השבוע, בסוף השבוע, סוף שבוע, סופ״ש, בסופ״ש",
            .this: "הקרוב, הקרובה, הזה, הזאת", .next: "הבא, הבאה", .last: "שעבר, שעברה, האחרון, האחרונה",
            .thisWeek: "השבוע", .nextWeek: "השבוע הבא, בשבוע הבא, שבוע הבא", .lastWeek: "השבוע שעבר, בשבוע שעבר, שבוע שעבר",
            .link: "ב, של"
        ],
        // The calendar's names are "יום שבת"; the day is said with its
        // preposition, or as the Sabbath alone, whose eve is Friday.
        weekdays: [
            1: "ביום ראשון, ליום ראשון, מיום ראשון, ויום ראשון", 2: "ביום שני, ליום שני, מיום שני, ויום שני", 3: "ביום שלישי, ליום שלישי, מיום שלישי, ויום שלישי", 4: "ביום רביעי, ליום רביעי, מיום רביעי, ויום רביעי",
            5: "ביום חמישי, ליום חמישי, מיום חמישי, ויום חמישי", 6: "ביום שישי, ליום שישי, מיום שישי, ויום שישי, ערב שבת, בערב שבת", 7: "ביום שבת, ליום שבת, מיום שבת, ויום שבת, שבת, בשבת"
        ],
        parts: [
            .morning: "בוקר, בבוקר, הבוקר, לפנות בוקר, לפני הצהריים",
            .midday: "צהריים, בצהריים, הצהריים, צוהריים, בצוהריים",
            .afternoon: "אחר הצהריים, אחרי הצהריים, אחר הצוהריים, אחה״צ", .evening: "ערב, בערב, הערב",
            .night: "לילה, בלילה, הלילה"
        ],
        notAPart: """
                בוקר טוב, צהריים טובים, ערב טוב, לילה טוב, ערב שבת, בערב שבת, ארוחת בוקר, ארוחת הבוקר, ארוחת צהריים, ארוחת הצהריים, \
                ארוחת ערב, ארוחת הערב
                """,
        hourWords: [
            .at: "בשעה, השעה, שעה, ב, בסביבות", .from: "מ, משעה, מהשעה, החל מ", .between: "בין, בין השעות",
            .to: "עד, ל, לשעה, עד השעה, עד שעה", .and: "ו, ל, לבין", .or: "או", .after: "אחרי, לאחר, מ, החל מ, לכל המוקדם, מאוחר מ",
            .until: "עד, לפני, עד השעה, עד שעה, לכל המאוחר, מוקדם מ", .lasting: "למשך, במשך, בעוד, עוד, תוך, ל",
            .minutes: "דקה, דקות, הדקות", .hours: "שעה, שעות, השעות", .days: "יום, ימים, הימים, ימ׳", .weeks: "שבוע, שבועות, השבועות",
            .months: "חודש, חודשים",
            .noon: "^צהריים, ^הצהריים, ^צוהריים, ^הצוהריים", .midnight: "חצות, בחצות",
            .half: "חצי", .halfAfter: "וחצי", .halfHour: "חצי שעה, לחצי שעה, חצי השעה, לחצי השעה, בחצי השעה", .whole: "שלם, שלמה, שלמים, שלמות, מלא, מלאה, מלאים, מלאות", .quarter: "רבע, ורבע", .quarterHour: "רבע שעה, לרבע שעה",
            .minutesTo: "ל, לפני", .minutesAnd: "ו",
            .nothing: "אל תשכח, אל תשכחי, לא לשכוח, למה לא",
            .not: "לא, ולא, שלא, אל, ואל, בלי, ללא, אין, אסור, חוץ",
            .notHour: "לא"
        ],
        // Days and weeks are counted in the masculine.
        numbers: [
            1: "אחד", 2: "שני, שתי, שניים, שתיים", 3: "שלושה, שלושת", 4: "ארבעה, ארבעת", 5: "חמישה, חמשת", 6: "שישה, ששת", 7: "שבעה, שבעת",
            8: "שמונה, שמונת", 9: "תשעה, תשעת", 10: "עשרה, עשרת"
        ],
        numberPrefixes: ["ו", "ב", "ל", "מ"],
        // "ליום" is a day's too: "ליום שישי", for Friday.
        lengths: [
            .minutes: [
                1: "לדקה, דקה אחת", 2: "שתי דקות",
                45: "שלושת רבעי שעה, שלושת רבעי השעה, שלושה רבעי שעה, לשלושת רבעי שעה, לשלושת רבעי השעה"
            ],
            .hours: [1: "לשעה, לשעה הקרובה, בשעה הקרובה, השעה הקרובה, לשעה הבאה, בשעה הבאה, שעה אחת", 2: "שעתיים, לשעתיים, בשעתיים, השעתיים"],
            .days: [1: "יום אחד, ליום אחד, ליום שלם, $ליום", 2: "יומיים, ליומיים, ביומיים, היומיים"], .weeks: [1: "לשבוע, שבוע אחד", 2: "שבועיים, לשבועיים"],
            .months: [1: "לחודש, חודש אחד", 2: "חודשיים, לחודשיים"]
        ],
        unitAloneIsOne: true
    )

    static let indonesian = AskTimeLanguage(
        days: [
            -2: "kemarin lusa",
            -1: "kemarin, tadi malam, semalam",
            0: """
                hari ini, malam ini, pagi ini, siang ini, sore ini, petang ini, nanti malam, nanti sore, nanti siang, \
                tadi pagi, tadi siang
                """,
            1: "besok, esok",
            2: "lusa"
        ],
        dayWordSide: .either,
        dayWords: [
            .weekend: "akhir pekan, akhir minggu", .this: "ini", .next: "depan, yang akan datang, mendatang", .last: "lalu, yang lalu",
            // "Minggu" is Sunday, and a week.
            .thisWeek: "minggu ini, pekan ini", .nextWeek: "minggu depan, pekan depan", .lastWeek: "minggu lalu, pekan lalu",
            .link: "di, pada, hari",
            .nothing: "selasar, kamisol, setiap minggu, tiap minggu, per minggu, mingguan, beberapa minggu"
        ],
        // "Malam Minggu", Sunday's eve, is Saturday night.
        weekdays: [1: "hari minggu", 6: "jum'at", 7: "malam minggu"],
        weakShortNames: "sen, sel, kam",
        unreadShortNames: "min",
        parts: [
            .morning: "pagi, dini hari, subuh", .midday: "siang, tengah hari", .afternoon: "sore, petang", .night: "~malam, semalam"
        ],
        notAPart: "selamat pagi, selamat siang, selamat sore, selamat petang, selamat malam, makan pagi, sarapan pagi, makan siang, makan malam",
        hourWords: [
            .at: "pukul, jam, pkl", .from: "dari, mulai, sejak", .between: "antara", .to: "sampai, hingga, sampai dengan, s.d.",
            .and: "dan", .or: "atau", .after: "setelah, sesudah, lewat, mulai, dari, sejak, lebih dari jam, lebih dari pukul, lebih dari pkl, lewat dari, paling cepat, paling awal", .until: "sampai, hingga, sebelum, lebih awal dari, paling lambat, selambat-lambatnya",
            .lasting: "selama, dalam, untuk",
            .minutes: "menit, mnt", .hours: "jam", .days: "hari", .weeks: "minggu, pekan", .months: "bulan",
            .noon: "tengah hari", .midnight: "tengah malam",
            .minutesTo: "sebelum", .half: "setengah", .halfAfter: "setengah", .quarter: "seperempat",
            .minutesPast: "lewat", .minutesLess: "kurang", .minutesAnd: "lewat", .quarterHour: "seperempat jam", .whole: "penuh", .times: "kali",
            .nothing: "sehari sekali, seminggu sekali, sebulan sekali, sejam sekali, sekali sehari, sekali seminggu, sekali sebulan, kali sehari, kali seminggu, kali sebulan, jangan lupa, kenapa tidak",
            .not: "tidak, tak, jangan, bukan, tanpa, belum, nggak, enggak, gak, kecuali",
            .notHour: "jangan, tidak, tak, bukan"
        ],
        offsets: [-30: "setengah"],
        lengths: [.minutes: [1: "semenit", 45: "tiga perempat jam", 75: "satu seperempat jam"], .hours: [1: "sejam, sejaman"], .days: [1: "sehari, seharian penuh"], .weeks: [1: "seminggu, sepekan"], .months: [1: "sebulan"]],
        weekdaysHoldWeek: true,
        writesTimesWithDot: true,
        notEnglish: "no"
    )

    static let italian = AskTimeLanguage(
        days: [
            -2: "l'altro ieri, altro ieri, ieri l'altro, avantieri",
            -1: "ieri",
            0: "oggi, stasera, stamattina, stamani, stanotte, questa mattina, questa sera, questo pomeriggio",
            1: "domani, domattina",
            2: "dopodomani"
        ],
        dayWordSide: .either,
        dayWords: [
            .weekend: "fine settimana", .this: "questo, questa", .next: "prossimo, prossima, che viene", .last: "scorso, scorsa, passato, ultimo",
            .thisWeek: "questa settimana", .nextWeek: "prossima settimana, settimana prossima", .lastWeek: "scorsa settimana, settimana scorsa",
            .link: "della, di, la, nel",
            // Dominican starts with Sunday's name.
            .nothing: "domenicano, domenicana, domenicani, domenicane"
        ],
        weakShortNames: "dom, mar, gio",
        unreadShortNames: "set",
        parts: [
            .morning: "mattina, mattino, stamattina, stamani, domattina, di mattina, del mattino, della mattina",
            .afternoon: "pomeriggio, di pomeriggio, del pomeriggio", .evening: "sera, serata, stasera, di sera, della sera",
            .night: "notte, stanotte, di notte, della notte"
        ],
        notAPart: "buona sera, buonasera, buona serata, buona notte, buonanotte, buon pomeriggio",
        hourWords: [
            .at: "alle, all', alle ore, ore, verso le", .article: "le, l'", .from: "da, dalle, dall', dal, a partire da, a partire dalle",
            .between: "tra, fra", .to: "a, alle, all', al, fino a, fino alle, fino all', fino al", .and: "e", .or: "o, oppure",
            .after: "dopo, da, dalle, dall', a partire da, a partire dalle, più tardi di, più tardi delle, oltre le, oltre l', al più presto", .until: "fino a, fino alle, fino all', fino al, prima di, prima delle, prima dell', entro, più presto di, più presto delle, al più tardi",
            .lasting: "per, tra, fra, entro, in, durante",
            .clock: "h", .minutes: "minuto, minuti, minutino, minutini, min", .hours: "ora, ore, oretta, orette, h", .days: "giorno, giorni, giornata, giornate", .weeks: "settimana, settimane",
            .months: "mese, mesi",
            .noon: "mezzogiorno", .midnight: "mezzanotte",
            .minutesTo: "prima di, prima delle, prima dell', prima del", .half: "mezza, mezzo, mezz'", .halfAfter: "e mezza, e mezzo", .quarter: "quarto, un quarto, e un quarto, quarti",
            .quarterHour: "quarto d'ora, un quarto d'ora, quarti d'ora", .whole: "intero, interi, intera, intere, completo, completi, completa, complete, pieno, pieni, piena, piene", .coming: "prossima, prossime, prossimo, prossimi",
            .minutesLess: "meno", .minutesAnd: "e", .one: "un, uno, una",
            .nothing: "e mezza dozzina, e mezzo chilo, e mezzo litro, non dimenticare, non dimenticarti, non scordare, perché non",
            .not: "non, mai, nessun, nessuna, nessuno, niente, nulla, senza, tranne, eccetto",
            .notHour: "non, mai"
        ],
        numbers: [1: "una"],
        lengths: [.hours: [1: "nella prossima ora"]]
    )

    static let japanese = AskTimeLanguage(
        days: [
            -2: "一昨日, おととい",
            -1: "昨日, きのう, 昨夜, 昨晩, ゆうべ",
            0: "今日, きょう, 本日, 今夜, 今晩, 今朝",
            1: "明日, あした, 明朝, 明晩",
            2: "明後日, あさって",
            3: "明々後日, しあさって"
        ],
        dayWordSide: .before,
        dayWords: [
            .weekend: "週末, 土日", .this: "この, 今度の", .next: "次の", .last: "前の",
            .thisWeek: "今週", .nextWeek: "来週", .lastWeek: "先週", .link: "の, は, に"
        ],
        weekends: [.coming: "今週末", .next: "次の週末", .ofNextWeek: "来週末", .ofLastWeek: "先週末"],
        // The calendar's names end in 日; the day is often said without it.
        weekdays: [1: "日曜", 2: "月曜", 3: "火曜", 4: "水曜", 5: "木曜", 6: "金曜", 7: "土曜"],
        parts: [
            .morning: "朝, 午前, 今朝, 明朝, 早朝", .midday: "昼, お昼, 昼間", .afternoon: "午後", .evening: "夕方",
            .night: "夜, 晩, 今夜, 今晩, 明晩, 昨夜, 昨晩, 夜中, 真夜中, 深夜"
        ],
        // Meals, and Korea and a newspaper.
        notAPart: "朝鮮, 朝日, 朝食, 朝ごはん, 朝ご飯, 昼食, 昼ごはん, 昼ご飯, 晩ごはん, 晩ご飯, 夜食",
        hourWords: [
            .am: "午前", .pm: "午後", .clock: "時", .fromPost: "から, より", .untilPost: "まで, までに, より前",
            .beforePost: "前",
            .afterPost: "以降, 以後, 過ぎ, すぎ, 後, より後", .and: "と", .or: "か, または", .betweenPost: "の間, 間",
            .article: "の", .lasting: "あと",
            .minutes: "分, 分間", .hours: "時間", .days: "?日, 日間, 日の間, 日だけ, 日ほど, 日くらい, 日ぐらい", .weeks: "週間, 週", .months: "か月, ヶ月, カ月, ヵ月, ケ月, か月間",
            .noon: "正午", .half: "半", .halfAfter: "半", .whole: "丸, まる", .times: "回",
            // For a while, and enough, which is ten minutes with a word more. On
            // the third, the third day and every three days.
            .nothing: "日に, 日目, 日おき, 日ごと, 日毎, 一時的, 一時停止, 十分, 半額, 半分, 半端, 忘れない, 間違いない",
            .after: "早くとも, 早くても",
            .until: "遅くとも, 遅くても",
            .not: "ない, ではない, じゃない, ではありません, ではなく, ません, なし, 無し, 不可, 禁止, 以外, やめて"
        ],
        numbers: [0: "零"],
        lengths: [.minutes: [10: "十分間"]],
        hoursNeedClock: true,
        partsLead: true,
        notFollows: true
    )

    static let korean = AskTimeLanguage(
        days: [
            -2: "그저께, 그제",
            -1: "어제, 어젯밤",
            0: "오늘",
            1: "내일",
            2: "모레, 내일모레",
            3: "글피"
        ],
        dayWordSide: .before,
        dayWords: [
            .weekend: "주말", .this: "이번, 돌아오는, 오는", .next: "다음", .last: "지난",
            .thisWeek: "이번 주, 금주", .nextWeek: "다음 주, 내주", .lastWeek: "지난주, 저번 주", .link: "의, 에"
        ],
        weekends: [.coming: "이번 주말", .next: "다음 주말", .last: "지난 주말"],
        parts: [
            .morning: "아침, 오전, 새벽", .midday: "낮, 한낮", .afternoon: "오후", .evening: "저녁", .night: "밤, 한밤, 어젯밤, 심야"
        ],
        // Chestnut brown, and what is eaten.
        notAPart: "밤색, 아침밥, 아침 식사, 저녁밥, 저녁 식사",
        hourWords: [
            .am: "오전", .pm: "오후", .clock: "시", .fromPost: "부터, 에서", .untilPost: "까지, 이전, 전까지", .beforePost: "전",
            .afterPost: "이후, 후, 이후로, 넘어서", .and: "와, 과", .or: "또는, 이나, 나", .betweenPost: "사이",
            .minutes: "분", .hours: "시간", .days: "?일, 일간, 일 동안", .weeks: "주, 주간, 주일", .months: "개월, 달",
            .noon: "정오", .midnight: "자정", .half: "반", .halfAfter: "반", .whole: "꼬박", .times: "번, 회",
            // A series and a season start with the word for an hour. In a day, on
            // the third and the third day.
            .nothing: "반값, 반반, 반납, 반복, 하루에, 일에, 일째, 시리즈, 시즌, 잊지 마, 잊지 말",
            .after: "빨라도, 일러도",
            .until: "늦어도",
            .not: "이 아니, 가 아니, 이 아닌, 가 아닌, 아닌, 지 마, 지 말, 지 않, 없, 아니, 말고, 못, 금지, 안 돼, 안 되, 안 됨, 안 됩, 안 해, 안 하, 안 받, 안 보, 안 울"
        ],
        // The hour is said in native numbers, and its minutes in the others.
        numbers: [
            1: "한", 2: "두", 3: "세", 4: "네", 5: "다섯", 6: "여섯", 7: "일곱", 8: "여덟", 9: "아홉", 10: "열", 11: "열한", 12: "열두",
            13: "열세", 14: "열네", 15: "열다섯", 16: "열여섯", 17: "열일곱", 18: "열여덟", 19: "열아홉", 20: "스무", 21: "스물한", 22: "스물두",
            23: "스물세", 24: "스물네"
        ],
        lengths: [.days: [1: "하루", 2: "이틀", 3: "사흘", 4: "나흘"], .weeks: [1: "일주일"]],
        hoursNeedClock: true,
        partsLead: true,
        notFollows: true
    )

    static let norwegian = AskTimeLanguage(
        days: [
            -2: "i forgårs, forgårs",
            -1: "i går, igår",
            0: "i dag, idag, i kveld, i natt, i morges, i formiddag, i ettermiddag",
            1: "i morgen, imorgen",
            2: "i overmorgen, overmorgen"
        ],
        dayWords: [
            .weekend: "helg, helgen, helga", .this: "denne, kommende, førstkommende", .next: "neste", .last: "forrige, sist, siste",
            .thisWeek: "denne uken, denne uka, denne uke", .nextWeek: "neste uke", .lastWeek: "forrige uke, sist uke", .link: "i, på"
        ],
        weakShortNames: "man, tor",
        weekdayLeads: "på, hver",
        parts: [
            .morning: """
                morgen, morgenen, i morges, om morgenen, på morgenen, formiddag, formiddagen, i formiddag, \
                om formiddagen, på formiddagen, ~tidlig
                """,
            .afternoon: "ettermiddag, ettermiddagen, i ettermiddag, om ettermiddagen, på ettermiddagen",
            .evening: "kveld, kvelden, i kveld, om kvelden, på kvelden",
            .night: "natt, natten, natta, i natt, om natten, på natten"
        ],
        notAPart: "i morgen, imorgen, god morgen, god ettermiddag, god kveld, god natt",
        compoundParts: [.morning: "morgen, formiddag", .afternoon: "ettermiddag", .evening: "kveld", .night: "natt"],
        andAHalf: [1: "halvannen, halvannet"],
        hourWords: [
            .at: "kl, klokken, klokka", .from: "fra", .between: "mellom", .to: "til, fram til, frem til", .and: "og", .or: "eller", .after: "etter, fra, tidligst, senere enn, ikke tidligere enn",
            .until: "til, fram til, frem til, før, innen, senest, tidligere enn, ikke senere enn", .lasting: "i, om, innen", .clock: "t",
            .minutes: "minutt, minutter, minuttene, min", .hours: "time, timer, timen, timene, times, timers, t", .days: "dag, dager, dagene, døgn", .weeks: "uke, uker",
            .months: "måned, måneder",
            .noon: "midt på dagen", .midnight: "midnatt",
            .half: "halv, halvt, halve", .halfAfter: "og en halv, og et halvt", .halfHour: "halvtime, halvtimen",
            .minutesPast: "over", .minutesTo: "på, før", .quarter: "kvart", .whole: "hel, helt, hele, full, fullt, fulle", .coming: "neste, kommende",
            .quarterHour: "kvarter", .one: "en, ett, et, ei",
            .nothing: "glem ikke, ikke glem",
            .not: "ikke, ikkje, ingen, ingenting, aldri, uten, unntatt, nei",
            .notHourAlone: "ikke, aldri"
        ],
        offsets: [-30: "halv"],
        numbers: [7: "syv", 20: "tyve"],
        notEnglish: "at, by, to, no"
    )

    static let dutch = AskTimeLanguage(
        days: [
            -2: "eergisteren",
            -1: "gisteren, gisteravond, gisterochtend, gistermiddag",
            0: "vandaag, vanavond, vanochtend, vanmorgen, vanmiddag, vannacht",
            1: "morgen, morgenochtend, morgenvroeg, morgenmiddag, morgenavond",
            2: "overmorgen"
        ],
        dayWords: [
            .weekend: "weekend, weekeinde", .this: "dit, deze, komend, komende, aanstaande", .next: "volgend, volgende",
            .last: "vorig, vorige, afgelopen", .thisWeek: "deze week", .nextWeek: "volgende week, komende week",
            .lastWeek: "vorige week, afgelopen week", .link: "in, van, op, de",
            .nothing: "goede morgen, in de morgen, elke morgen, iedere morgen, deze morgen"
        ],
        weakShortNames: "zo, ma, do, wo",
        parts: [
            .morning: """
                ochtend, ochtends, 's ochtends, in de ochtend, morgens, 's morgens, morgenochtend, morgenvroeg, vanochtend, \
                vanmorgen, gisterochtend
                """,
            .afternoon: "middag, middags, 's middags, in de middag, namiddag, vanmiddag, morgenmiddag, gistermiddag",
            .evening: "avond, avonds, 's avonds, in de avond, vanavond, morgenavond, gisteravond",
            .night: "nacht, nachts, 's nachts, in de nacht, vannacht"
        ],
        notAPart: "morgen, goedemorgen, goedemiddag, goedenavond, goedenacht",
        compoundParts: [.morning: "ochtend, morgen", .afternoon: "middag", .evening: "avond", .night: "nacht"],
        morningAfterWeekday: "morgen",
        andAHalf: [1: "anderhalf, anderhalve", 2: "tweeënhalf", 3: "drieënhalf", 4: "vierenhalf", 5: "vijfenhalf", 6: "zesenhalf", 7: "zevenenhalf", 8: "achtenhalf",
                  9: "negenenhalf", 10: "tienenhalf", 11: "elfenhalf", 12: "twaalfenhalf"],
        hourWords: [
            .at: "om, rond, tegen", .from: "van, vanaf", .between: "tussen", .to: "tot, tot en met", .and: "en", .or: "of", .after: "na, vanaf, later dan, op zijn vroegst, ten vroegste, pas na, pas vanaf, pas om, niet eerder dan, niet vroeger dan",
            .until: "tot, voor, uiterlijk, eerder dan, vroeger dan, ten laatste, op zijn laatst, niet later dan", .lasting: "voor, gedurende, over, binnen, in, elke, iedere",
            .clock: "uur, u, h", .minutes: "minuut, minuten, minuutje, minuutjes, min", .hours: "uur, uren, uurtje, uurtjes",
            .days: "dag, dagen, dagje, dagjes, etmaal, etmalen", .weeks: "week, weken, weekje, weekjes",
            .months: "maand, maanden, maandje",
            .midnight: "middernacht",
            .half: "half, halve", .halfHour: "halfuur, half uur, halfuurtje, half uurtje", .whole: "hele, heel, gehele, volle, vol", .coming: "volgende, komende, eerstvolgende, aankomende",
            .halfAfter: "en een half, en een halve", .minutesPast: "over", .minutesTo: "voor", .quarter: "kwart, een kwart", .quarterHour: "kwartier, kwartiertje", .one: "een",
            .nothing: "vergeet niet, niet vergeten",
            .not: "niet, geen, nooit, niets, niemand, zonder, behalve, nee",
            .notHourAlone: "niet, nooit"
        ],
        offsets: [-30: "half"],
        lengths: [.minutes: [45: "driekwartier"]],
        notEnglish: "half"
    )

    static let polish = AskTimeLanguage(
        days: [
            -2: "przedwczoraj",
            -1: "wczoraj",
            0: "dziś, dzisiaj, dzisiejszy, dzisiejsza, dzisiejsze, dzisiejszego, dzisiejszej, dzisiejszym",
            1: "jutro, jutra, jutrzejszy, jutrzejsza, jutrzejsze, jutrzejszego, jutrzejszej, jutrzejszym",
            2: "pojutrze"
        ],
        dayWords: [
            // Saturday and Sunday together are the weekend too.
            .weekend: "weekendu, weekendzie, weekendem, weekendy, sobotę i niedzielę",
            .this: "ten, tę, ta, najbliższy, najbliższą, najbliższa, najbliższym",
            .next: "przyszły, przyszłą, przyszła, przyszłym, przyszłego, następny, następną, następna, następnym",
            .last: "zeszły, zeszłą, zeszła, zeszłym, ubiegły, ubiegłą, ostatni, ostatnią, miniony, minioną",
            .thisWeek: "w tym tygodniu, tego tygodnia",
            .nextWeek: "w przyszłym tygodniu, przyszłego tygodnia, w następnym tygodniu",
            .lastWeek: "w zeszłym tygodniu, zeszłego tygodnia, w ubiegłym tygodniu", .link: "w, we, na",
            // "The middle" and "Mediterranean" start with Wednesday's name.
            .nothing: "środek, środecz, śródziem, sobótek"
        ],
        weekdays: [3: "wtorku", 4: "środę, środy, środzie", 5: "czwartku", 6: "piątku", 7: "sobotę, soboty, sobocie"],
        weekdayStems: [1: "niedziel", 2: "poniedział"],
        weakShortNames: "pt",
        unreadShortNames: "mar, lip, sie, lis",
        weekdayLeads: "w, we",
        parts: [
            .morning: "rano, rankiem, ranem, poranek, poranku, przed południem, przedpołudnie, przedpołudniem",
            .afternoon: "po południu, popołudnie, popołudniu, popołudniem",
            .evening: "wieczór, wieczorem, wieczora, wieczoru, wieczorze, wieczorny, wieczorna, wieczorne",
            .night: "noc, nocy, nocą, w nocy, nocny, nocna, nocne"
        ],
        notAPart: "dobry poranek, dobry wieczór, dobranoc, dobrej nocy",
        andAHalf: [1: "półtorej, półtora"],
        hourWords: [
            .at: "o, godz, godzina, o godzinie, około", .article: "godziny, godziną, godzinie", .from: "od", .between: "między, pomiędzy",
            .to: "do", .and: "a, i", .or: "lub, albo", .after: "po, od, później niż, najwcześniej", .until: "do, przed, wcześniej niż, najpóźniej, najpóźniej do", .lasting: "przez, na, za, w ciągu",
            .clock: "h, godz", .minutes: "minuta, minuty, minut, minutę, minutka, minutkę, minutki, min", .hours: "godzina, godziny, godzin, godzinę, godzinka, godzinkę, godzinki, godz, h",
            .days: "dzień, dnia, dni, doba, dobę, doby", .weeks: "tydzień, tygodnia, tygodnie, tygodni", .months: "miesiąc, miesiąca, miesiące, miesięcy",
            .noon: "w południe, ^południa, ^południem", .midnight: "o północy, ^północy, ^północą",
            .half: "pół", .halfAfter: "i pół", .halfHour: "półgodziny", .whole: "cały, całą, cała, całe, całych, całego, całej, pełny, pełną, pełna, pełne, pełnych, pełnej", .coming: "najbliższe, najbliższych, najbliższą, najbliższa, najbliższej, następne, następnych, następną, następna, następnej, kolejne, kolejnych, kolejną, kolejnej",
            .minutesPast: "po", .minutesTo: "przed", .minutesToLead: "za", .quarter: "kwadrans", .quarterHour: "kwadrans, kwadranse, kwadransów",
            .nothing: "raz na godzinę, raz na dzień, raz na dobę, w ciągu dnia, za dnia, raz na tydzień, raz na miesiąc, nie zapomnij, nie zapominaj, dlaczego nie",
            .not: "nie, bez, żaden, żadna, żadne, żadnych, żadnego, nigdy, nic, nikt, zakaz, oprócz",
            .notHour: "nie, nigdy"
        ],
        // The hour is said as an ordinal: "o dziesiątej".
        offsets: [-30: "wpół do, pół do"],
        numbers: [
            1: "jedna, jedną, jednego, jednej, pierwszej, pierwszą", 2: "dwie, dwóch, drugiej, drugą", 3: "trzech, trzeciej, trzecią",
            4: "czterech, czwartej, czwartą", 5: "pięciu, piątej, piątą", 6: "sześciu, szóstej, szóstą", 7: "siedmiu, siódmej, siódmą",
            8: "ośmiu, ósmej, ósmą", 9: "dziewięciu, dziewiątej, dziewiątą", 10: "dziesięciu, dziesiątej, dziesiątą",
            11: "jedenastu, jedenastej, jedenastą", 12: "dwunastu, dwunastej, dwunastą", 13: "trzynastej", 14: "czternastej",
            15: "piętnastej", 16: "szesnastej", 17: "siedemnastej", 18: "osiemnastej", 19: "dziewiętnastej", 20: "dwudziestej",
            21: "dwudziestej pierwszej", 22: "dwudziestej drugiej", 23: "dwudziestej trzeciej"
        ],
        lengths: [.hours: [1: "w najbliższej godzinie"], .days: [1: "^najbliższą dobę, ^najbliższej doby"]],
        unitAloneIsOne: true,
        notEnglish: "by, to, no"
    )

    static let portuguese = AskTimeLanguage(
        days: [
            -2: "anteontem",
            -1: "ontem",
            0: "hoje, esta noite, esta manhã, esta tarde",
            1: "amanhã",
            2: "depois de amanhã"
        ],
        dayWordSide: .either,
        dayWords: [
            .weekend: "fim de semana, final de semana", .this: "este, esta, neste, nesta, esse, essa, nesse, nessa",
            .next: "próximo, próxima, que vem", .last: "passado, passada, último, última",
            .thisWeek: "esta semana, nesta semana", .nextWeek: "próxima semana, semana que vem", .lastWeek: "semana passada",
            .link: "da, de, na, no, a"
        ],
        // The calendar says "segunda-feira", and people often leave "-feira" out.
        weakWeekdays: [2: "segunda", 3: "terça", 4: "quarta", 5: "quinta", 6: "sexta"],
        weakShortNames: "dom, seg, qui, sex",
        unreadShortNames: "ter, set",
        weekdayLeads: "na, =à, até",
        parts: [
            .morning: "manhã, de manhã, pela manhã, da manhã, madrugada, de madrugada, da madrugada",
            .midday: "do meio-dia",
            // "Tarde" alone is also late.
            .afternoon: "à tarde, de tarde, da tarde, esta tarde", .night: "noite, à noite, de noite, da noite, esta noite"
        ],
        notAPart: "bom dia, boa tarde, boa noite, café da manhã",
        hourWords: [
            .at: "=às, =à, pelas", .article: "as, a", .from: "de, das, da, desde, a partir de, a partir das", .between: "entre",
            .to: "a, as, ao, até", .and: "e", .or: "ou", .after: "depois de, depois das, depois da, após, desde, a partir de, a partir das, mais tarde que, mais tarde do que", .until: "até, antes de, antes das, antes da, antes do, mais cedo que, mais cedo do que, no máximo, no máximo até, o mais tardar",
            .lasting: "por, durante, em, dentro de, daqui a, cada, a cada",
            .clock: "h, hora, horas", .minutes: "minuto, minutos, minutinho, minutinhos, min", .hours: "hora, horas, horinha, horinhas, h", .days: "dia, dias",
            .weeks: "semana, semanas", .months: "mês, meses",
            .noon: "meio-dia, o meio-dia", .midnight: "meia-noite",
            .half: "meia, meio", .halfAfter: "e meia, e meio", .quarter: "quarto, um quarto, e um quarto, quartos", .minutesTo: "para, antes de, antes das, antes da, antes do", .minutesLess: "menos", .minutesAnd: "e",
            .whole: "inteiro, inteiros, inteira, inteiras, completo, completos, completa, completas, cheio, cheios, cheia, cheias", .coming: "próxima, próximas, próximo, próximos",
            .quarterHour: "quarto de hora, um quarto de hora, quartos de hora", .one: "um, uma",
            .nothing: "e meia dúzia, e meio quilo, e meio litro, não esqueça, não se esqueça, não esquece, não te esqueças, por que não",
            .not: "não, nunca, jamais, sem, nenhum, nenhuma, nada, nem, ninguém, exceto, salvo",
            .notHour: "não, nunca"
        ],
        numbers: [1: "uma", 2: "duas", 14: "quatorze"],
        lengths: [.hours: [1: "na próxima hora, pela próxima hora"]],
        notEnglish: "no"
    )

    static let russian = AskTimeLanguage(
        days: [
            -2: "позавчера",
            -1: "вчера",
            0: "сегодня, сегодняшний, сегодняшнего",
            1: "завтра, завтрашний, завтрашнего, завтрашнее",
            2: "послезавтра"
        ],
        dayWords: [
            .weekend: "выходные, выходных, выходным, выходными",
            .this: "этот, эту, это, этой, этого, эти, этих, ближайший, ближайшую, ближайшее, ближайшие, ближайших",
            .next: "следующий, следующую, следующее, следующей, следующего, следующие, следующих",
            .last: "прошлый, прошлую, прошлое, прошлой, прошлого, прошлые, прошлых",
            .thisWeek: "этой неделе, этой недели", .nextWeek: "следующей неделе, следующей недели",
            .lastWeek: "прошлой неделе, прошлой недели", .link: "в, во, на",
            // A day of volunteer work, and the environment.
            .nothing: "субботник, окружающая среда, окружающей среды, окружающую среду, окружающей среде, окружающей средой"
        ],
        weekdays: [4: "среду, среды, среде"],
        weekdayStems: [1: "воскресень", 6: "пятниц", 7: "суббот"],
        weakShortNames: "ср",
        parts: [
            .morning: "утро, утром, утра",
            // "2 дня" is two in the afternoon, and two days.
            .midday: "днём, ^~дня", .afternoon: "после обеда", .evening: "вечер, вечером, ~вечера", .night: "ночь, ночью, ~ночи"
        ],
        notAPart: "доброе утро, добрый вечер, спокойной ночи, доброй ночи",
        andAHalf: [1: "полтора, полутора"],
        hourWords: [
            .at: "в, во, около", .from: "с, со, от", .between: "между", .to: "до", .and: "и", .or: "или", .after: "после, с, позже, позднее, позже чем, позднее чем", .until: "до, к, раньше, ранее, раньше чем, ранее чем",
            .lasting: "на, через, в течение, за, каждые, каждый",
            .clock: "час, часа, часов, часам, ч", .minutes: "минута, минуты, минут, минуту, минутка, минутку, минутки, минуточку, мин", .hours: "час, часа, часов, часок, часик, часика, часиков, ч",
            .days: "день, дня, дней, денёк, сутки, суток", .weeks: "неделя, недели, недель, неделю, недельку", .months: "месяц, месяца, месяцев",
            .noon: "полдень, полудня", .midnight: "полночь, полуночи, полночи",
            .whole: "целый, целую, целая, целое, целые, целых, целого, полный, полную, полная, полные, полных, полного", .coming: "ближайшие, ближайших, ближайший, ближайшего, ближайшую, ближайшей, следующие, следующих, следующий, следующего, следующую, следующей",
            .halfHour: "полчаса, получаса, полчасика", .halfAfter: "с половиной",
            .minutesTo: "до", .minutesToLead: "без", .quarter: "четверти, с четвертью",
            // "В час ночи" is one at night: the hour's word alone is its first.
            .quarterHour: "четверть часа", .one: "час, часа", .nothing: "раз в час, раза в час, раз в сутки, раза в сутки, км в час, километров в час, в течение дня, не забудь, не забудьте, не забыть, почему не",
            .not: "не, ни, нет, без, никогда, никаких, никакой, ничего, никто, нельзя, кроме",
            .notHour: "не, никогда"
        ],
        offsets: [-30: "половина, половине", -45: "четверть"],
        // "From ten to seven" takes the genitive: "с десяти до семи".
        numbers: [
            1: "одна, одну, одного, одной, одни, одних", 2: "две, двух, двое", 3: "трёх, трое", 4: "четырёх", 5: "пяти", 6: "шести", 7: "семи", 8: "восьми", 9: "девяти",
            10: "десяти", 11: "одиннадцати", 12: "двенадцати"
        ],
        offsetNumbers: [
            1: "первого", 2: "второго", 3: "третьего", 4: "четвёртого", 5: "пятого", 6: "шестого", 7: "седьмого", 8: "восьмого",
            9: "девятого", 10: "десятого", 11: "одиннадцатого", 12: "двенадцатого"
        ],
        halfPrefix: "пол",
        lengths: [.minutes: [45: "три четверти часа"], .hours: [1: "в ближайший час, в следующий час"], .days: [1: "^ближайшие сутки, в ближайшие сутки"]],
        unitAloneIsOne: true
    )

    static let swedish = AskTimeLanguage(
        days: [
            -2: "i förrgår, förrgår",
            -1: "igår, i går",
            0: "idag, i dag, ikväll, i kväll, inatt, i natt, i morse, i förmiddag, i eftermiddag",
            1: "imorgon, i morgon, i morn, imorn",
            2: "i övermorgon, övermorgon"
        ],
        dayWords: [
            .weekend: "helg, helgen", .this: "denna, den här, kommande", .next: "nästa", .last: "förra, senaste",
            .thisWeek: "denna vecka, den här veckan", .nextWeek: "nästa vecka", .lastWeek: "förra veckan", .link: "i, på"
        ],
        weakShortNames: "tis",
        weekdayLeads: "på, varje",
        lastWeekday: ("i ", "s"),
        parts: [
            .morning: "morgon, morgonen, på morgonen, i morse, förmiddag, förmiddagen, i förmiddag, på förmiddagen, bitti",
            .afternoon: "eftermiddag, eftermiddagen, i eftermiddag, på eftermiddagen",
            .evening: "kväll, kvällen, ikväll, i kväll, på kvällen", .night: "natt, natten, inatt, i natt, på natten"
        ],
        notAPart: "i morgon, imorgon, i morn, imorn, god morgon, god eftermiddag, god kväll, god natt",
        compoundParts: [.morning: "morgon, förmiddag", .afternoon: "eftermiddag", .evening: "kväll", .night: "natt"],
        andAHalf: [1: "halvannan, halvannat"],
        hourWords: [
            .at: "kl, klockan", .from: "från, från och med", .between: "mellan", .to: "till, tills, fram till, till och med", .and: "och", .or: "eller", .after: "efter, från, tidigast, senare än, inte förrän, inte tidigare än, först efter, först klockan, först kl",
            .until: "till, tills, fram till, före, innan, senast, tidigare än, inte senare än", .lasting: "i, om, under, inom",
            .minutes: "minut, minuter, minuterna, minuters, min", .hours: "timme, timmar, timmen, timmarna, timmes, timmars, tim, h", .days: "dag, dagar, dagarna, dagars, dygn", .weeks: "vecka, veckor, veckorna, veckors",
            .months: "månad, månader",
            .noon: "?middag, mitt på dagen", .midnight: "midnatt",
            .half: "halv, halvt", .halfHour: "halvtimme, halvtimmen", .halfAfter: "och en halv, och ett halvt",
            .minutesPast: "över", .minutesTo: "i, före, innan", .quarter: "kvart", .whole: "hel, helt, hela, full, fullt, fulla", .coming: "nästa, kommande, närmaste, närmsta", .quarterHour: "kvart", .one: "en, ett",
            .nothing: "glöm inte",
            .not: "inte, ej, icke, ingen, inga, inget, ingenting, aldrig, utan, förutom, nej",
            .notHourAlone: "inte, aldrig"
        ],
        offsets: [-30: "halv"],
        notEnglish: "by"
    )

    static let thai = AskTimeLanguage(
        days: [
            -2: "เมื่อวานซืน",
            -1: "เมื่อวาน, เมื่อวานนี้, เมื่อคืน",
            0: "วันนี้, คืนนี้, เช้านี้, เย็นนี้, บ่ายนี้",
            1: "พรุ่งนี้, วันพรุ่งนี้",
            2: "มะรืนนี้, มะรืน"
        ],
        dayWordSide: .either,
        dayWords: [
            // "เสาร์อาทิตย์" is Saturday and Sunday.
            .weekend: "สุดสัปดาห์, วันหยุดสุดสัปดาห์, วีคเอนด์, เสาร์อาทิตย์",
            .this: "นี้", .next: "หน้า, ถัดไป", .last: "ที่แล้ว, ที่ผ่านมา",
            .thisWeek: "สัปดาห์นี้, อาทิตย์นี้", .nextWeek: "สัปดาห์หน้า, อาทิตย์หน้า", .lastWeek: "สัปดาห์ที่แล้ว, อาทิตย์ที่แล้ว", .link: "ใน, ของ",
            .nothing: "พระจันทร์, ดวงจันทร์, ดาวอังคาร"
        ],
        // The calendar's names start with "วัน" (day).
        weekdays: [4: "พุธ", 5: "พฤหัส, วันพฤหัส", 6: "ศุกร์", 7: "เสาร์"],
        // Without it, the moon, Mars, and a week.
        weakWeekdays: [1: "อาทิตย์", 2: "จันทร์", 3: "อังคาร"],
        unreadShortNames: "อาทิตย์, จันทร์, อังคาร, พ.ย.",
        parts: [
            .morning: "เช้า, ตอนเช้า, ในตอนเช้า, เช้านี้", .midday: "กลางวัน, ตอนกลางวัน", .afternoon: "บ่าย, ตอนบ่าย, บ่ายนี้",
            // "เย็น" alone is also cool, and "คืน" to return.
            .evening: "ตอนเย็น, ในตอนเย็น, ช่วงเย็น, เย็นนี้, ทุกเย็น, ^เย็น, ค่ำ, ตอนค่ำ",
            .night: "กลางคืน, ตอนกลางคืน, คืนนี้, ทุกคืน, เมื่อคืน"
        ],
        notAPart: """
                สวัสดีตอนเช้า, อรุณสวัสดิ์, สวัสดีตอนบ่าย, สวัสดีตอนเย็น, ราตรีสวัสดิ์, อาหารเช้า, มื้อเช้า, ข้าวเช้า, อาหารกลางวัน, \
                มื้อกลางวัน, ข้าวกลางวัน, อาหารเย็น, มื้อเย็น, ข้าวเย็น, อาหารค่ำ, มื้อค่ำ
                """,
        hourWords: [
            .at: "เวลา, ตอน", .from: "ตั้งแต่, จาก", .between: "ระหว่าง", .to: "ถึง, จนถึง, ไปจนถึง", .and: "และ", .or: "หรือ",
            .after: "หลัง, หลังจาก, ตั้งแต่, อย่างเร็ว", .until: "จนถึง, จนกระทั่ง, ถึง, ก่อน, ไม่เกิน, อย่างช้า", .lasting: "เป็นเวลา, ภายใน, ในอีก, อีก",
            // The day in four sixes, which is how hours are said, and in 24,
            // which is how they are announced.
            .clock: "โมง", .clock24: "นาฬิกา, น.", .eveningClock: "ทุ่ม", .smallHours: "ตี",
            .minutes: "นาที", .hours: "ชั่วโมง, ชม", .days: "วัน", .weeks: "สัปดาห์, อาทิตย์", .months: "เดือน",
            .noon: "เที่ยง, เที่ยงวัน, ตอนเที่ยง", .midnight: "เที่ยงคืน", .minutesTo: "ก่อน", .half: "ครึ่ง", .halfAfter: "ครึ่ง", .whole: "เต็ม",
            .nothing: "ชมพู, ชมรม, อย่าง, อย่าลืม, หรือไม่, ครึ่งราคา, ครึ่งหนึ่ง, สักวัน, สักวันนึง, สักวันหนึ่ง",
            .not: "ไม่, ไม่ใช่, อย่า, ห้าม, งด, ยกเว้น",
            .notHour: "ไม่"
        ],
        // "One" follows its unit too, "สัก" is about, and "นึง" is how "หนึ่ง" is
        // said. A day of it is also some day.
        lengths: [
            .minutes: [1: "นาทีเดียว, นาทีนึง, สักนาที, สักนาทีนึง"],
            .hours: [1: "ชั่วโมงเดียว, ชั่วโมงนึง, ชั่วโมงหนึ่ง, สักชั่วโมง, สักชั่วโมงนึง, สักชั่วโมงหนึ่ง"],
            .days: [1: "วันเดียว, ?วันนึง"],
            .weeks: [1: "สัปดาห์เดียว, สัปดาห์นึง, สัปดาห์หนึ่ง, อาทิตย์เดียว, อาทิตย์นึง, อาทิตย์หนึ่ง"],
            .months: [1: "เดือนเดียว, เดือนนึง, เดือนหนึ่ง"]
        ],
        writesTimesWithDot: true
    )

    static let turkish = AskTimeLanguage(
        days: [
            -2: "evvelsi gün, önceki gün",
            -1: "dün",
            0: "bugün, bu akşam, bu gece, bu sabah",
            1: "yarın, yarınki",
            2: "yarından sonra, yarından sonraki gün, öbür gün"
        ],
        dayWords: [
            .weekend: "hafta sonu, hafta sonunda, hafta sonuna, haftasonu, hafta sonları",
            .this: "bu, önümüzdeki", .next: "gelecek", .last: "geçen, geçtiğimiz",
            .thisWeek: "bu hafta", .nextWeek: "gelecek hafta, önümüzdeki hafta, haftaya", .lastWeek: "geçen hafta",
            // Marketing and a bargain start with Sunday's name.
            .nothing: "pazarlama, pazarlık, pazarlığ, pazarcı, pazaryeri"
        ],
        // "Cuma" and "salı" are too short to run on into their cases ("cumaya",
        // for Friday) without running into other words.
        weekdays: [
            3: "salıya, salıdan, salıları, salısı", 6: "cumaya, cumadan, cumaları, cuması"
        ],
        weakShortNames: "sal, çar, per",
        unreadShortNames: "kas, ara",
        parts: [
            .morning: "~sabah, sabahı, sabahleyin, sabahları, sabaha, öğleden önce", .midday: "öğle, öğlen, öğleyin",
            .afternoon: "öğleden sonra, ikindi", .evening: "~akşam, akşamı, akşamleyin, akşamları, akşama, akşamüstü",
            .night: "=~gece, gecesi, geceleyin"
        ],
        notAPart: "günaydın, iyi akşamlar, iyi geceler, öğle yemeği, akşam yemeği",
        hourWords: [
            .at: "saat", .article: "+de, +da, +te, +ta, +i, +ı, +u, +ü, +yi, +yı, +yu, +yü", .fromPost: "+den, +dan, +ten, +tan, +den itibaren, +dan itibaren, +ten itibaren, +tan itibaren",
            .to: "+e, +a, +ye, +ya", .untilPost: """
                kadar, +e kadar, +a kadar, +ye kadar, +ya kadar, +den önce, +dan önce, +ten önce, +tan önce
                """,
            .beforePost: "önce, kala, var", .afterPost: "sonra, geçe, +den sonra, +dan sonra, +ten sonra, +tan sonra", .and: "ve, ile, ila", .or: "veya, ya da", .betweenPost: "arası, arasında, arasındaki",
            .lasting: "boyunca",
            // "For" is an ending: "bir saatliğine". Without it "bir günlük" is a
            // day long, and a diary, and "bir haftalık" weekly too.
            .minutes: "dakika, dk, dakikalık, dakikalığına", .hours: "saat, saatçik, saatlik, saatliğine",
            .days: "gün, ?günlük, günlüğüne", .weeks: "hafta, ?haftalık, haftalığına", .months: "ay, ?aylık, aylığına",
            .noon: "^öğle, ^öğlen, ^öğleye, ^öğleden", .midnight: "gece yarısı, gece yarısına, gece yarısından, gece yarısında",
            .half: "yarım, buçuk", .halfAfter: "buçuk, buçuğ", .quarter: "çeyrek", .quarterHour: "çeyrek saat, çeyrek saatlik, çeyrek saatliğine", .whole: "tam, koca, bütün", .coming: "önümüzdeki",
            .after: "en erken",
            .until: "en geç",
            .nothing: "unutma, unutmayın, neden olmasın",
            .not: "değil, yok, asla, hiç, hiçbir, sakın, olmaz, olmadan, hariç, hayır"
        ],
        numbers: [4: "dörd"],
        numberSuffixes: [
            "de", "da", "te", "ta", "den", "dan", "ten", "tan", "ye", "ya", "e", "a", "yi", "yı", "yu", "yü", "i", "ı", "u", "ü"
        ],
        partsLead: true,
        notFollows: true,
        notSuffixes: ["ma", "me", "mayin", "meyin", "masin", "mesin", "maz", "mez", "miyor", "muyor"],
        notEnglish: "at, no"
    )

    static let ukrainian = AskTimeLanguage(
        days: [
            -2: "позавчора",
            -1: "учора, вчора",
            0: "сьогодні, сьогоднішній, сьогоднішня, сьогоднішнього",
            1: "завтра, завтрашній, завтрашня, завтрашнього",
            2: "післязавтра, післязавтрашній"
        ],
        dayWords: [
            .weekend: "вихідні, вихідних, вихідними, суботу і неділю",
            .this: "цей, цю, ця, це, цього, цієї, ці, цих, найближчий, найближчу, найближчі, найближчих",
            .next: "наступний, наступну, наступна, наступної, наступного, наступні, наступних, наступними",
            .last: "минулий, минулу, минула, минулої, минулого, минулі, минулих",
            .thisWeek: "цього тижня", .nextWeek: "наступного тижня", .lastWeek: "минулого тижня", .link: "у, в, на",
            // Fourth, whose forms start with Thursday's name, "четвер".
            .nothing: "четверт, четверо, середин"
        ],
        weekdays: [
            1: "неділю, неділі", 2: "понеділка, понеділку", 3: "вівторка", 4: "середу, середи, середі", 5: "четверга",
            6: "п'ятницю, п'ятниці", 7: "суботу, суботи, суботі"
        ],
        unreadShortNames: "лист",
        parts: [
            .morning: "ранок, ранку, ранком, вранці, зранку, ранковий, ранкова, ранкове",
            // "2 дня" is two in the afternoon, and two days.
            .midday: "вдень, ^~дня", .afternoon: "пополудні, після обіду",
            .evening: "вечір, вечора, вечором, ввечері, увечері, вечірній, вечірня, вечірнє",
            .night: "ніч, ~ночі, вночі, уночі, ніччю"
        ],
        notAPart: "добрий ранок, доброго ранку, добрий вечір, доброго вечора, добраніч, доброї ночі",
        andAHalf: [1: "півтори, півтора"],
        hourWords: [
            .at: "о, об, близько", .from: "з, із, від", .between: "між", .to: "до", .and: "і, та, й", .or: "або, чи", .after: "після, з, із, пізніше, пізніше ніж, найраніше", .until: "до, перед, раніше, раніше ніж, найпізніше",
            .lasting: "на, через, протягом, упродовж, впродовж, за, кожні, кожну",
            .clock: "год, година, години, годині, годину, годин", .minutes: "хвилина, хвилини, хвилин, хвилину, хвилинку, хв",
            .hours: "година, години, годин, годину, годинка, годинку, годинки, годиночку, год",
            .days: "день, дні, днів, дня, деньок, доба, доби, добу, діб", .weeks: "тиждень, тижні, тижнів, тижня",
            .months: "місяць, місяці, місяців, місяця",
            .noon: "полудень, полудня, опівдні", .midnight: "опівночі, ^півночі",
            .half: "пів", .halfHour: "півгодини, півгодинки", .whole: "цілий, цілу, ціла, ціле, цілі, цілих, цілого, цілої, повний, повну, повна, повні, повних, повного, повної", .coming: "найближчі, найближчих, найближчу, найближча, найближчої, наступні, наступних, наступну, наступна, наступної", .halfAfter: "з половиною",
            .minutesPast: "по", .minutesTo: "до, перед", .minutesToLead: "за, без", .quarter: "чверть, чверті, з чвертю, із чвертю",
            .quarterHour: "чверть години",
            .nothing: "раз на годину, раз на день, раз на добу, протягом дня, раз на тиждень, раз на місяць, не забудь, не забудьте, чому не",
            .not: "не, ні, немає, без, ніколи, ніяких, жодних, жодного, нічого, ніхто, крім",
            .notHour: "не, ніколи"
        ],
        offsets: [-30: "пів на", -45: "чверть на"],
        // The hour is said as an ordinal: "о десятій", "з десятої до сьомої".
        numbers: [
            1: "одна, одну, одного, однієї, перша, першу, першій, першої", 2: "дві, двох, двоє, друга, другій, другої", 3: "трьох, троє, третя, третій, третьої",
            4: "чотирьох, четверта, четвертій, четвертої", 5: "п'яти, п'ята, п'ятій, п'ятої", 6: "шести, шоста, шостій, шостої",
            7: "семи, сьома, сьомій, сьомої", 8: "восьми, восьма, восьмій, восьмої", 9: "дев'яти, дев'ята, дев'ятій, дев'ятої",
            10: "десяти, десята, десятій, десятої", 11: "одинадцяти, одинадцята, одинадцятій, одинадцятої",
            12: "дванадцяти, дванадцята, дванадцятій, дванадцятої"
        ],
        offsetNumbers: [
            2: "другу", 3: "третю", 4: "четверту", 5: "п'яту", 6: "шосту", 7: "сьому", 8: "восьму", 9: "дев'яту", 10: "десяту",
            11: "одинадцяту", 12: "дванадцяту"
        ],
        lengths: [.minutes: [45: "три чверті години"], .hours: [1: "у найближчу годину, в найближчу годину, у наступну годину"], .days: [1: "^найближчу добу"]],
        unitAloneIsOne: true
    )

    static let vietnamese = AskTimeLanguage(
        days: [
            -2: "hôm kia",
            -1: "hôm qua, tối qua, đêm qua",
            0: "hôm nay, tối nay, sáng nay, trưa nay, chiều nay, đêm nay",
            1: "ngày mai, sáng mai, trưa mai, chiều mai, tối mai",
            2: "ngày kia, ngày mốt"
        ],
        dayWordSide: .either,
        dayWords: [
            .weekend: "cuối tuần", .this: "này", .next: "tới, sau", .last: "trước, vừa rồi, qua",
            .thisWeek: "tuần này", .nextWeek: "tuần sau, tuần tới", .lastWeek: "tuần trước", .link: "vào, của"
        ],
        // The names are numbers, Monday the second, and are typed so too.
        weekdays: [2: "thứ 2", 3: "thứ 3", 4: "thứ 4", 5: "thứ 5", 6: "thứ 6", 7: "thứ 7"],
        parts: [
            // Alone, "sáng" is also bright and "tối" dark.
            .morning: "buổi sáng, sáng mai, sáng nay, sáng sớm, ^sáng",
            .midday: "buổi trưa, trưa mai, trưa nay, giữa trưa, ^trưa",
            .afternoon: "buổi chiều, chiều mai, chiều nay, ^chiều",
            .evening: "buổi tối, tối mai, tối nay, tối qua, ^tối", .night: "ban đêm, đêm, đêm nay, đêm qua"
        ],
        hourWords: [
            .at: "lúc, vào lúc, khoảng", .from: "từ", .between: "giữa, trong khoảng", .to: "đến, tới, cho đến", .and: "và", .or: "hoặc, hay", .after: "sau, từ, muộn hơn, trễ hơn, sớm nhất",
            .until: "đến, tới, cho đến, trước, sớm hơn, muộn nhất, trễ nhất, chậm nhất, không quá", .lasting: "trong, trong vòng, sau, mỗi",
            .clock: "giờ, g, h", .minutes: "phút", .hours: "giờ, tiếng, tiếng đồng hồ, h", .days: "ngày", .weeks: "tuần", .months: "tháng",
            .noon: "giữa trưa, ^trưa", .midnight: "nửa đêm", .minutesTo: "trước", .half: "nửa", .halfAfter: "rưỡi", .halfHour: "nửa tiếng, nửa giờ", .times: "lần",
            .minutesLess: "kém",
            .nothing: "đừng quên, được không, phải không, có không, đúng không, hay không, tại sao không",
            .not: "không, đừng, chớ, chẳng, cấm, trừ",
            .notHour: "không, đừng"
        ],
        lengths: [.hours: [1: "trong giờ tới, trong tiếng tới, trong vòng giờ tới"]],
        hoursNeedClock: true,
        notEnglish: "no"
    )

    /// Both scripts, since either can be read whichever the calendar's is.
    static let chinese = AskTimeLanguage(
        days: [
            -3: "大前天",
            -2: "前天",
            -1: "昨天, 昨日, 昨晚, 昨夜",
            0: "今天, 今日, 今晚, 今夜, 今早",
            1: "明天, 明日, 明早, 明晚",
            2: "后天, 後天",
            3: "大后天, 大後天"
        ],
        dayWordSide: .before,
        dayWords: [
            .weekend: "周末, 週末", .this: "这个, 這個", .next: "下个, 下個", .last: "上个, 上個",
            .thisWeek: "本, 这, 這", .nextWeek: "下", .lastWeek: "上", .link: "的",
            .nothing: """
                然后, 然後, 以后, 以後, 之后, 之後, 早上, 晚上, 上午, 下午, \
                一周, 两周, 二周, 三周, 几周, 半周, 一週, 兩週, 二週, 三週, 幾週, 半週, \
                周一次, 週一次, 星期一次, 礼拜一次, 禮拜一次
                """
        ],
        weekends: [.ofThisWeek: "本周末, 这周末, 本週末, 這週末", .ofNextWeek: "下周末, 下週末", .ofLastWeek: "上周末, 上週末"],
        weekdays: [
            1: "周日, 周天, 週日, 週天, 星期天, 礼拜天, 礼拜日, 禮拜天, 禮拜日", 2: "周一, 週一, 星期一, 礼拜一, 禮拜一",
            3: "周二, 週二, 星期二, 礼拜二, 禮拜二", 4: "周三, 週三, 星期三, 礼拜三, 禮拜三", 5: "周四, 週四, 星期四, 礼拜四, 禮拜四",
            6: "周五, 週五, 星期五, 礼拜五, 禮拜五", 7: "周六, 週六, 星期六, 礼拜六, 禮拜六"
        ],
        parts: [
            .morning: "早上, 上午, 早晨, 清晨, 今早, 明早, 凌晨", .midday: "中午", .afternoon: "下午",
            .evening: "晚上, 傍晚, 夜晚, 今晚, 明晚, 昨晚, 晚间, 晚間", .night: "夜里, 夜裡, 半夜, 深夜, 今夜, 昨夜"
        ],
        notAPart: "早上好, 上午好, 中午好, 下午好, 晚上好",
        hourWords: [
            .am: "上午", .pm: "下午", .from: "从, 從, 自", .between: "介于, 介於", .to: "到, 至, 直到, 直至",
            .after: "从, 從, 自, 不早于, 不早於, 晚于, 晚於, 最早",
            .and: "和, 与, 與", .or: "或, 或者, 还是, 還是", .until: "到, 至, 直到, 直至, 不晚于, 不晚於, 不迟于, 不遲於, 早于, 早於, 最晚, 最迟, 最遲", .untilPost: "以前, 之前, 为止, 為止", .beforePost: "前",
            .afterPost: "以后, 以後, 之后, 之後, 后, 後, 起, 开始, 開始", .betweenPost: "之间, 之間, 间, 間", .article: "的",
            .clock: "点, 點, 点钟, 點鐘, 时, 時", .minutes: "分, 分钟, 分鐘", .hours: "小时, 小時, 个小时, 個小時, 个钟头, 個鐘頭, 钟头, 鐘頭",
            .days: "天, ?日", .weeks: "周, 週, 星期, 个星期, 個星期, 礼拜, 個禮拜, 个礼拜", .months: "个月, 個月",
            .noon: "正午, ^中午", .midnight: "午夜", .half: "半", .halfAfter: "半, 个半, 個半", .whole: "整, 整整, 足足", .times: "次, 回", .minutesToLead: "差", .minutesLess: "差", .quarter: "刻",
            .quarterHour: "刻钟, 刻鐘",
            // Very, and enough, which is ten minutes with a word more.
            .nothing: "十分, 半价, 半價, 不过, 不過, 不错, 不錯, 不久, 差不多, 对不起, 對不起, 不好意思, 特别, 特別, 别的, 別的, 别人, 別人, 别忘, 別忘, 不要忘, 勿忘, 没问题, 沒問題, 是不是, 能不能, 可不可以, 要不要, 好不好",
            .not: "不, 不是, 不在, 不要, 别, 別, 勿, 没, 沒, 无, 無, 免, 禁止, 除了"
        ],
        numbers: [
            0: "零", 1: "零一", 2: "两, 兩, 零二", 3: "零三", 4: "零四", 5: "零五", 6: "零六", 7: "零七", 8: "零八", 9: "零九"
        ],
        lengths: [.minutes: [10: "十分钟, 十分鐘"]],
        weekdaysHoldWeek: true,
        hoursNeedClock: true,
        partsLead: true
    )
}
