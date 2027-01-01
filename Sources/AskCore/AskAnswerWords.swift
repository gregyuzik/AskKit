import Foundation

/// The few words of one language that an answer has beside its value, or that are
/// the whole of one: "for" in "for two hours", and "yes".
///
/// **Held only against the answer to a question the app asked** (`AskAnswerReader`),
/// for a value of the kind it asked for, and only where all of the answer is that.
/// So they say which value was given and never what a request is for, which is a
/// model's to tell (docs/ARCHITECTURE.md's house rule 7).
///
/// A list is phrases with a comma between them, as in `AskTimeLanguage`. A word that
/// can mean something else there is left out: "in two hours" is when and not how
/// long, where Swedish's "i två timmar" is how long.
nonisolated struct AskAnswerWords: Sendable {
    var beforeLength = ""
    var afterLength = ""
    /// Beside a day, where `AskTimeLanguage`'s own small words lack it.
    var besideDay = ""
    /// That a switch is to be on, yes among them, and that it is to be off.
    let on: String
    let off: String

    /// The words of `locale`'s language, or English's where AskKit has none of it.
    static func of(_ locale: Locale) -> AskAnswerWords {
        switch locale.language.languageCode?.identifier {
        case "ar": arabic
        case "cs": czech
        case "da": danish
        case "de": german
        case "es": spanish
        case "fr": french
        case "he", "iw": hebrew
        case "id": indonesian
        case "it": italian
        case "ja": japanese
        case "ko": korean
        case "nb", "no", "nn": norwegian
        case "nl": dutch
        case "pl": polish
        case "pt": portuguese
        case "ru": russian
        case "sv": swedish
        case "th": thai
        case "tr": turkish
        case "uk": ukrainian
        case "vi": vietnamese
        case "zh": chinese
        default: english
        }
    }

    /// Which way `reply` turns a switch where all of it says one, or nil. In this
    /// language alone: "no" is a yes in Polish, and "on" is ten in Turkish.
    func isOn(_ reply: String) -> Bool? {
        let reply = AskPlainTitle.of(reply)
        func has(_ list: String) -> Bool { list.split(separator: ",").contains { AskPlainTitle.of(String($0)) == reply } }
        return has(on) == has(off) ? nil : has(on)
    }

    static let english = AskAnswerWords(beforeLength: "for", on: "yes, yeah, yep, on, turn it on", off: "no, nope, off, turn it off")
    private static let arabic = AskAnswerWords(beforeLength: "لمدة", on: "نعم, أجل, تشغيل, تفعيل, مفعل", off: "لا, كلا, إيقاف, تعطيل, معطل")
    private static let czech = AskAnswerWords(
        beforeLength: "na, po dobu, na dobu", besideDay: "dne", on: "ano, jo, zapnout, zapnuto", off: "ne, vypnout, vypnuto"
    )
    private static let danish = AskAnswerWords(beforeLength: "i", besideDay: "den", on: "ja, til, slå til", off: "nej, fra, slå fra")
    private static let german = AskAnswerWords(
        beforeLength: "für", afterLength: "lang", besideDay: "den, diesen", on: "ja, an, ein, anschalten, einschalten", off: "nein, aus, ausschalten"
    )
    private static let spanish = AskAnswerWords(
        beforeLength: "durante, por", besideDay: "este", on: "sí, activar, activado, encendido", off: "no, desactivar, desactivado, apagado"
    )
    private static let french = AskAnswerWords(
        beforeLength: "pendant, durant, pour", besideDay: "ce", on: "oui, activer, activé", off: "non, désactiver, désactivé"
    )
    private static let hebrew = AskAnswerWords(beforeLength: "למשך, במשך, ל", on: "כן, להפעיל, פועל, דלוק", off: "לא, לכבות, כבוי")
    private static let indonesian = AskAnswerWords(beforeLength: "selama, untuk", on: "ya, iya, aktif, aktifkan, nyalakan", off: "tidak, nonaktif, nonaktifkan, matikan")
    private static let italian = AskAnswerWords(
        beforeLength: "per", besideDay: "il, questo, questa", on: "sì, attiva, attivare, attivo", off: "no, disattiva, disattivare, disattivato"
    )
    private static let japanese = AskAnswerWords(afterLength: "の間", on: "はい, うん, オン, オンにする, オンにして", off: "いいえ, いや, オフ, オフにする, オフにして")
    private static let korean = AskAnswerWords(afterLength: "동안", on: "네, 예, 응, 켜기, 켜 줘, 켜짐", off: "아니요, 아니오, 아니, 끄기, 꺼 줘, 꺼짐")
    private static let norwegian = AskAnswerWords(beforeLength: "i", besideDay: "den", on: "ja, på, slå på", off: "nei, av, slå av")
    private static let dutch = AskAnswerWords(
        beforeLength: "voor, gedurende", afterLength: "lang", besideDay: "deze", on: "ja, aan, aanzetten, inschakelen", off: "nee, uit, uitzetten, uitschakelen"
    )
    private static let polish = AskAnswerWords(
        beforeLength: "na, przez", besideDay: "dnia", on: "tak, włącz, włączyć, włączone", off: "nie, wyłącz, wyłączyć, wyłączone"
    )
    private static let portuguese = AskAnswerWords(
        beforeLength: "por, durante", besideDay: "em, dia, este, neste", on: "sim, ativar, ativado, ligar, ligado", off: "não, desativar, desativado, desligar, desligado"
    )
    private static let russian = AskAnswerWords(beforeLength: "на, в течение", on: "да, включить, включи, включено", off: "нет, выключить, выключи, выключено")
    private static let swedish = AskAnswerWords(beforeLength: "i", besideDay: "den", on: "ja, på, slå på", off: "nej, av, slå av")
    private static let thai = AskAnswerWords(beforeLength: "เป็นเวลา, นาน", on: "ใช่, เปิด", off: "ไม่, ไม่ใช่, ปิด")
    private static let turkish = AskAnswerWords(
        afterLength: "boyunca, için, süreyle", besideDay: "günü", on: "evet, aç, açık", off: "hayır, kapat, kapalı"
    )
    private static let ukrainian = AskAnswerWords(
        beforeLength: "на, протягом, упродовж, впродовж", on: "так, увімкнути, увімкни, увімкнено", off: "ні, вимкнути, вимкни, вимкнено"
    )
    private static let vietnamese = AskAnswerWords(beforeLength: "trong", on: "có, bật", off: "không, tắt")
    private static let chinese = AskAnswerWords(on: "是, 是的, 好, 开, 開, 打开, 打開, 开启, 開啟", off: "否, 不, 不是, 关, 關, 关闭, 關閉")
}
