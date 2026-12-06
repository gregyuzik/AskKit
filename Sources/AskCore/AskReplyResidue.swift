import Foundation
import os
#if canImport(FoundationModels) && !os(tvOS)
import FoundationModels
#endif

/// What the reply's structure leaves in a field once a model loses its place
/// in the reply, read from the text's shape alone, so it holds in every script
/// (house rule 7): the grammar AskKit's two cleaners share, a chip's
/// (`AskAnswer.cleanedFollowUps(_:)`) and the answer's prose's
/// (`prose(_:finished:)`), and the prose's own cut.
///
/// Each piece of the grammar reads from the start of a run of text, and says
/// whether the run opens with it (`Match.whole`), ends part-way into it
/// (`Match.partial`, the text's end still inside what could be one), or
/// doesn't (`Match.none`). A chip is finished, so it counts only a whole one;
/// a partial answer holds back what could still turn out to be one.
nonisolated enum AskReplyResidue {
    /// How a run of text opens with a piece of the reply's structure.
    nonisolated enum Match: Equatable {
        /// It doesn't, whatever follows.
        case none
        /// The text ends inside what could still be one.
        case partial
        /// It does, up to this index.
        case whole(String.Index)
    }

    // MARK: - The reply's keys

    /// The reply schema's fields after the answer, as the model writes their
    /// keys into the reply: read from `AskReply`'s schema, the one the model
    /// is held to, so they are the type's own names and follow it when it
    /// changes. The schema orders the answer first, so the prose can stream
    /// (`AskReplyShapeTests`), and the keys after it are the ones a model
    /// that took its prose for finished writes next. The prose reply's two
    /// fields are among them. None where Foundation Models doesn't compile,
    /// which has no reply to leave a key behind.
    #if canImport(FoundationModels) && !os(tvOS)
    static let keys: [String] = {
        guard let data = try? JSONEncoder().encode(AskReply.generationSchema),
              let schema = try? JSONDecoder().decode(OrderedFields.self, from: data),
              schema.order.count > 1 else {
            // Without them a key left in the prose stays there, so say so:
            // the SDK has written its schema in a shape this build can't read.
            Logger(subsystem: AskBrand.subsystem(nil), category: "reply").fault("""
                The reply schema's field order couldn't be read, so a key the model writes into an \
                answer's prose isn't cut from it
                """)
            return []
        }
        return Array(schema.order.dropFirst())
    }()

    /// The order the schema keeps its fields in, under the key its JSON
    /// writes it to.
    private nonisolated struct OrderedFields: Decodable {
        let order: [String]

        enum CodingKeys: String, CodingKey {
            case order = "x-order"
        }
    }
    #else
    static let keys: [String] = []
    #endif

    // MARK: - The answer's prose

    /// `text`, an answer's prose, without what the reply's structure left
    /// after it once the model took the prose for finished and lost its place
    /// in the reply (#150). The on-device model closes the field with `」` or
    /// `,` where JSON closes it with a `"`, then writes on, as text, the
    /// object's `}`, the next key or its own end-of-turn token:
    /// `知りたいですか？」}ctrl46```json`, `ですか？」, `,
    /// `あります。\n\nquestionKind: `, `ひとつです。,`.
    ///
    /// **Cut where the structure shows the field ended**, at the first of:
    /// - a `」` or `』` that closes nothing the prose opened, a `"` it left
    ///   unpaired straight after a word, as the field's own closing quote
    ///   comes (`ですか？"}`), or a `}` or `]` that closes no `{` or `[` of
    ///   its own, with the reply's structure after it, past the separators
    ///   and quotes between its fields (`,`, `"`, `」`, `』`, space): a `}`
    ///   or `]`, a `{` that opens a key, or one at a finished field's end, a
    ///   control token in either form (`<ctrl46>`, `<|end|>`, `ctrl46`
    ///   written bare), any other run in angle brackets, three or more
    ///   backticks whatever their line holds (`}```jsonctrl46````, #160), or
    ///   a key of the reply's (`questionKind:`, `"tiles":`, `tiles=`);
    /// - a `,` with only those separators after it, or a control token or a
    ///   key;
    /// - after a sentence's end, past space (#160): a `{` or `[` with a quote
    ///   or a key after it, or with nothing, at the field's end (`です。{`);
    ///   a key (`です。tiles=[`); and, at a finished field's end, a `}` or `]`
    ///   that closes nothing (`ありますか？}`);
    /// - a line, the first included, that opens with a key, quoted or not,
    ///   past a heading marker or a bullet (`- questionKind:`, #155);
    /// - a control token in angle brackets anywhere: nothing an answer says is
    ///   spelled so.
    ///
    /// Then trimmed of the space at its end, cut or not. Inside a code span
    /// the prose closes, nothing is structure, as Markdown reads it as text.
    /// A paired `「…」` or `"…"`, a quote the prose opens after space or a
    /// bracket, whatever it quotes (`mention "<div>"`), other scripts'
    /// quotes (`«…»`, whose closing marks open a quote somewhere, so pairing
    /// can't tell them apart), a `{` or `[` mid-sentence or with words after
    /// it (`Done. {name} is…`), a `]` or `}` at the end after a word, and a
    /// key's name as a word ("the tiles are…", with no colon after it) are
    /// the prose's.
    ///
    /// **`finished` says whether the text's end is the field's.** A finished
    /// reply's is, so only structure the model wrote counts, and a `,` before
    /// the end, the separator before a field that never came: an unpaired
    /// mark at the very end is the prose's (`It's a 7"`, `ですか？」`). A
    /// partial's end is only as far as the stream got, so what could still
    /// turn out to be structure is held back until what follows decides it:
    /// a trailing `」`, `"`, `,`, `}` or `]`, a key half-written at the start
    /// of a line or after a sentence's end, a line that is only a marker, a
    /// `{` or `[` after a sentence's end, `<ct`, a code span's closing
    /// backticks, which could still grow into a run that closes nothing, and
    /// the space before any of them. It draws
    /// once prose follows, so the partials only ever grow, and the reader is
    /// never shown what is then taken back (house rule 5). A truncated answer
    /// is its last partial, so it ends before such a mark too; a finished one
    /// begins with its last partial, and adds what was held back.
    ///
    /// Cleaned again, the text is as it was: the cut runs until nothing more
    /// goes.
    static func prose(_ text: String, finished: Bool) -> String {
        let reading: Reading = finished ? .finished : .partial
        var kept = Substring(text)
        while true {
            var shorter = kept[..<(firstCut(in: kept, reading) ?? kept.endIndex)]
            while let last = shorter.last, last.isWhitespace { shorter.removeLast() }
            guard shorter.endIndex < kept.endIndex else { break }
            kept = shorter
        }
        return kept.endIndex == text.endIndex ? text : String(kept)
    }

    /// The names among `toolNames` that `prose` writes as a call, each
    /// followed by `{` or `(`, spaces between allowed: a tool call the model
    /// wrote into its answer as text (`search_my_things{"query":…}`), which a
    /// follow-up on the thread's rows can do after a transcript whose
    /// earlier turns called that tool ("Optimizing key-value caching in
    /// language model sessions", *Consider model accuracy from transcript
    /// modification*: "The model follows patterns established in earlier
    /// turns"). Read from the session's own tool names, never from words
    /// (house rule 7). The engine logs it and cuts nothing.
    static func toolCallsWritten(in prose: String, toolNames: [String]) -> [String] {
        toolNames.filter { name in
            guard !name.isEmpty else { return false }
            var rest = prose[...]
            while let found = rest.range(of: name) {
                let after = rest[found.upperBound...].drop { $0 == " " || $0 == "\t" }
                if let next = after.first, next == "{" || next == "(" { return true }
                rest = rest[found.upperBound...]
            }
            return false
        }
    }

    /// Where a partial answer's prose shows the reply's structure past all
    /// doubt, or nil where it doesn't: a cut `prose(_:finished:)` makes in
    /// it, decided by structure the text holds whole and only a runaway
    /// writes (a `}` or `]` that closes nothing, a control token, a fence
    /// whose line has ended), so that whatever the stream writes next, the
    /// finished answer is cut there too. What a partial holds back (a
    /// trailing `」`, `"` or `,`, a key half-written, a code span still open)
    /// decides nothing yet, and nor does a key, which the model has written
    /// into prose it then went on from (`decidesTheRunaway(_:)`).
    /// The reply reader's cut for a stop: `AskRunaway` stops a generation on
    /// it, since the model has lost its place in the reply, and the reply
    /// keeps the prose it would have kept had it run on.
    static func decidedCut(in text: String) -> String.Index? {
        firstCut(in: Substring(text), .decided)
    }

    /// Whether `text`, an answer's field the token cap ended, holds the
    /// reply's structure after its prose: the model took the prose for
    /// finished and closed the field, as a runaway does (#145), so what comes
    /// before the cut is the whole of it (`prose(_:finished:)` cuts there).
    /// A comma with nothing after it says so only straight after the end of
    /// a sentence, past any quote it closes (`です。,`, `ですか？」, `): after
    /// a word it is the prose's own, cut mid-sentence (`The oldest record you
    /// own, `). An abbreviation's period before one (`e.g., `) reads as a
    /// sentence's end, which only a cap falling on exactly that comma meets.
    static func showsTheFieldEnded(_ text: String) -> Bool {
        let field = Substring(text)
        guard let cut = firstCut(in: field, .finished) else { return false }
        guard field[cut] == ",", field[field.index(after: cut)...].allSatisfy(\.isWhitespace) else { return true }
        let before = field[..<cut].last { !$0.isWhitespace && !closers.contains($0) }
        return before.map(sentenceEnds.contains) ?? false
    }

    /// The marks that end a sentence, in the scripts the answers are written
    /// in, and the quotes and brackets that close after one.
    private static let sentenceEnds: Set<Character> = [".", "!", "?", "。", "！", "？", "…", "؟", "։", "।"]
    private static let closers: Set<Character> = ["」", "』", "\"", "”", "’", "'", ")", "）", "]", "»", "«"]

    /// How far a text's end is the field's.
    private nonisolated enum Reading {
        /// A partial's: what could still be structure waits for what
        /// follows, and is cut until then.
        case partial
        /// A finished field's: its end is the prose's.
        case finished
        /// A partial's, for a cut that nothing after it can undo, made only
        /// by structure a runaway writes (`decidesTheRunaway(_:)`): what
        /// could still be structure isn't cut, and nothing after a code span
        /// still open is read.
        case decided
    }

    /// Where `prose(_:finished:)` cuts `text` first, or nil where it doesn't.
    private static func firstCut(in text: Substring, _ reading: Reading) -> String.Index? {
        var corners = AskOpenCorners()
        var quotes = 0
        var braces = 0
        var squares = 0
        // Whether the last mark read, past space, ends a sentence, and
        // whether space came after it: what opens the reply follows a Latin
        // script's `.` only past space (`v1.tiles=` is a word), and `。`
        // with none.
        var afterASentence = false
        var needsSpace = false
        var spaced = false
        var startsALine = true
        var index = text.startIndex
        while true {
            if startsALine, opensWithAKey(text[index...], reading) { return index }
            guard index < text.endIndex else { return nil }
            let character = text[index]
            let next = text.index(after: index)
            startsALine = character.isNewline
            // After a sentence's end, a brace or a bracket that opens the
            // reply, or a key, is the reply's (#160). It decides no runaway:
            // prose may yet follow either.
            let followsASentence = afterASentence
            if followsASentence, spaced || !needsSpace, reading != .decided,
               opensTheReply(text[index...], reading) { return index }
            if character.isWhitespace {
                spaced = true
            } else {
                afterASentence = sentenceEnds.contains(character)
                needsSpace = character.isASCII
                spaced = false
            }
            switch character {
            case "`":
                // A code span the prose closes is its text; a run that closes
                // nothing is text too.
                // A closing run at a partial's end may still grow into a
                // longer one, which closes nothing, so it closes nothing yet.
                // Read for a decided cut, a span still open may yet close,
                // and what it holds would be text, so nothing after it is
                // read.
                let run = text[index...].prefix { $0 == "`" }
                let end = endOfCodeSpan(openedBy: run, in: text).flatMap { reading == .finished || $0 < text.endIndex ? $0 : nil }
                if end == nil, reading == .decided { return nil }
                index = end ?? run.endIndex
                continue
            case "<":
                if decides(bracketedToken(text[index...]), reading) { return index }
            case "\"":
                quotes += 1
                if quotes % 2 == 1, closesAWord(before: index, in: text),
                   endsTheField(text[next...], reading) { return index }
            case "{":
                braces += 1
            case "[":
                squares += 1
            case "}" where braces > 0:
                braces -= 1
            case "]" where squares > 0:
                squares -= 1
            case "}", "]":
                if endsTheField(text[next...], reading) { return index }
                // At a finished field's end, one straight after a sentence's
                // end is the reply's own (`ありますか？}`, #160). A partial
                // holds it back, as `endsTheField(_:_:)` says.
                if reading == .finished, followsASentence, text[next...].allSatisfy(\.isWhitespace) { return index }
            case ",":
                if separatesTheField(text[next...], reading) { return index }
            default:
                if corners.closesNothing(character), endsTheField(text[next...], reading) { return index }
            }
            index = next
        }
    }

    /// Whether the mark at `index` in `text` comes straight after a word, as
    /// the quote that closes the reply's field comes straight after the
    /// prose's last character (`ですか？"}`): not at the text's start, after
    /// space or after an opening bracket or quote, where a `"` opens a quote
    /// of the prose's own (`mention "<div>"`, `Press "]"`).
    private static func closesAWord(before index: String.Index, in text: Substring) -> Bool {
        guard index > text.startIndex else { return false }
        let previous = text[text.index(before: index)]
        guard !previous.isWhitespace, let scalar = previous.unicodeScalars.first else { return false }
        return scalar.properties.generalCategory != .openPunctuation
            && scalar.properties.generalCategory != .initialPunctuation
    }

    /// Whether a match ends the field: a whole one always, and one the text
    /// ends inside only in a partial, while the stream may still finish it.
    private static func decides(_ match: Match, _ reading: Reading) -> Bool {
        switch match {
        case .whole: true
        case .partial: reading == .partial
        case .none: false
        }
    }

    /// Whether `rest`, after a mark that closes nothing of the prose, is the
    /// reply's structure: past its separators, the end of the text (a
    /// partial's, or a finished field's after a `,`), or a piece of the
    /// grammar.
    private static func endsTheField(_ rest: Substring, _ reading: Reading) -> Bool {
        let (after, separated) = pastTheSeparators(rest)
        guard !after.isEmpty else {
            switch reading {
            case .partial: return true
            case .finished: return separated
            case .decided: return false
            }
        }
        if after.first == "}" || after.first == "]" { return true }
        guard reading != .decided else { return decidesTheRunaway(after) }
        if after.first == "{" {
            // With nothing after it at a finished field's end, it is the
            // reply's next object, never begun (`？} {`, #160).
            let inside = after.dropFirst()
            if reading == .finished, inside.allSatisfy(\.isWhitespace) { return true }
            return decides(opensAKey(inside), reading)
        }
        for match in [bracketedToken(after), bareToken(after), angleRun(after), fenceAfterAMark(after), key(after)]
        where match != .none {
            return decides(match, reading)
        }
        return false
    }

    /// A fence straight after a mark that closes nothing of the prose: three
    /// or more backticks are the reply's there whatever the rest of their
    /// line holds, as a chip's cut reads them, so `}```jsonctrl46```` is no
    /// code span (#160). Fewer are one as `fence(_:)` reads them. Not for a
    /// decided cut, which waits for the fence's line to end
    /// (`decidesTheRunaway(_:)`).
    private static func fenceAfterAMark(_ text: Substring) -> Match {
        let run = text.prefix { $0 == "`" }
        return run.count >= 3 ? .whole(run.endIndex) : fence(text)
    }

    /// Whether `rest`, from the first mark after a sentence's end, opens the
    /// reply's structure (#160): a `{` or a `[` with a quote or a key after
    /// it, or with nothing, at a finished field's end or a partial's, which
    /// waits for what follows; or a key of the reply's, written with `:` or
    /// `=` (`。tiles=[`). A brace or a bracket with words after it is the
    /// prose's (`Done. {name} is…`), as is a key's name as a word.
    private static func opensTheReply(_ rest: Substring, _ reading: Reading) -> Bool {
        guard let first = rest.first else { return false }
        guard first == "{" || first == "[" else { return decides(key(rest), reading) }
        let inside = rest.dropFirst().drop(while: \.isWhitespace)
        guard let next = inside.first else { return true }
        return next == "\"" || decides(key(inside), reading)
    }

    /// Whether `after`, past a mark that closes nothing of the prose, is
    /// structure only a runaway writes there, whatever follows it: a control
    /// token, or a fence whose line has ended. A fence is its backticks and
    /// the rest of their line with no backtick in it, so one whose line runs
    /// to a partial's end may yet take one and be text.
    ///
    /// Not a key, a `{` or a run in angle brackets: on device the model
    /// wrote `\n\nquestionKind:` into a finished answer's prose and then the
    /// reply's real kind, tiles and follow-ups (#145's pilot, 2 of 962
    /// finished Japanese replies), so one decides nothing while the stream
    /// may go on.
    private static func decidesTheRunaway(_ after: Substring) -> Bool {
        if case .whole = bracketedToken(after) { return true }
        if case .whole = bareToken(after) { return true }
        if case .whole(let end) = fence(after) { return end < after.endIndex }
        return false
    }

    /// Whether `rest`, after a `,`, is the reply's: nothing past the
    /// separators, which makes the comma the reply's own, or a control token
    /// or a key. A `{` or a `}` after a comma is the prose's, as in
    /// `the template, {name}, …`.
    private static func separatesTheField(_ rest: Substring, _ reading: Reading) -> Bool {
        let after = pastTheSeparators(rest).rest
        guard !after.isEmpty else { return reading != .decided }
        let matches = reading == .decided ? [bracketedToken(after), bareToken(after)] : [bracketedToken(after), bareToken(after), key(after)]
        for match in matches where match != .none {
            return decides(match, reading)
        }
        return false
    }

    /// Whether the line `line` starts opens with a key of the reply's, quoted
    /// or not, or, in a partial, holds nothing yet, so a line break is drawn
    /// only with the words after it. Read past a heading marker and a bullet,
    /// as `AskReplyReader.tidy(_:)` strips them: a key behind one is a key
    /// line once tidied (`- questionKind: other`, #155), and a partial holds
    /// back a line that is only a marker until its words decide.
    private static func opensWithAKey(_ line: Substring, _ reading: Reading) -> Bool {
        let after = pastTheMarkers(line.drop { $0.isWhitespace || $0 == "\"" })
            .drop { $0.isWhitespace || $0 == "\"" }
        // A key decides no runaway (`decidesTheRunaway(_:)`).
        guard !after.isEmpty, reading != .decided else { return reading == .partial }
        return decides(key(after), reading)
    }

    /// `line` past the Markdown heading marker (one to six `#`) and the
    /// bullet (`-`, `*`, `•`) that open it, each followed by space or by the
    /// text's end, which may still bring one.
    private static func pastTheMarkers(_ line: Substring) -> Substring {
        var rest = line
        let hashes = rest.prefix { $0 == "#" }
        let afterHashes = rest[hashes.endIndex...]
        if (1...6).contains(hashes.count), afterHashes.first.map(\.isWhitespace) ?? true {
            rest = afterHashes.drop(while: \.isWhitespace)
        }
        if let first = rest.first, first == "-" || first == "*" || first == "•",
           rest.dropFirst().first.map(\.isWhitespace) ?? true {
            rest = rest.dropFirst()
        }
        return rest
    }

    /// `rest` past the separators and quotes the reply writes between its
    /// fields, and whether a `,` was among them.
    private static func pastTheSeparators(_ rest: Substring) -> (rest: Substring, separated: Bool) {
        let after = rest.drop { $0.isWhitespace || $0 == "," || $0 == "\"" || $0 == "」" || $0 == "』" }
        return (after, rest[..<after.startIndex].contains(","))
    }

    /// What follows a `{`: a quote, or a key, as the reply's next object
    /// opens.
    private static func opensAKey(_ rest: Substring) -> Match {
        let inside = rest.drop(while: \.isWhitespace)
        guard let first = inside.first else { return .partial }
        return first == "\"" ? .whole(inside.index(after: inside.startIndex)) : key(inside)
    }

    // MARK: - The grammar

    /// A key of the reply's (`keys`) and the colon after it: `questionKind:`,
    /// or `tiles":` once its opening quote is behind it, or an `=` in the
    /// colon's place, as the model writes one too (`tiles=[`, #160). A key's
    /// name with neither after it is a word.
    static func key(_ text: Substring) -> Match {
        for name in keys {
            if text.hasPrefix(name) {
                var after = text.dropFirst(name.count)
                if after.first == "\"" { after = after.dropFirst() }
                after = after.drop(while: \.isWhitespace)
                guard let colon = after.first else { return .partial }
                if colon == ":" || colon == "=" { return .whole(after.index(after: after.startIndex)) }
            } else if name.hasPrefix(text) {
                return .partial
            }
        }
        return .none
    }

    /// A control token in angle brackets, either form a model's vocabulary
    /// writes one in: `<ctrl46>`, `<|end|>`.
    static func bracketedToken(_ text: Substring) -> Match {
        guard text.first == "<" else { return .none }
        let inner = text.dropFirst()
        if inner.first == "|" {
            let name = inner.dropFirst().prefix { !($0 == "|" || $0 == "<" || $0 == ">" || $0.isWhitespace) }
            let rest = inner[name.endIndex...]
            guard let bar = rest.first else { return .partial }
            guard bar == "|" else { return .none }
            let close = rest.dropFirst()
            guard let last = close.first else { return .partial }
            return last == ">" ? .whole(close.index(after: close.startIndex)) : .none
        }
        guard case .whole(let end) = bareToken(inner) else { return bareToken(inner) }
        guard let last = inner[end...].first else { return .partial }
        return last == ">" ? .whole(inner.index(after: end)) : .none
    }

    /// A control token written bare, `ctrl` and its number, as the on-device
    /// model writes one without its angle brackets.
    static func bareToken(_ text: Substring) -> Match {
        guard text.hasPrefix("ctrl") else { return "ctrl".hasPrefix(text) ? .partial : .none }
        let number = text.dropFirst(4)
        if let digits = number.prefixMatch(of: /\d+/) { return .whole(digits.range.upperBound) }
        return number.isEmpty ? .partial : .none
    }

    /// A run in angle brackets, a token in a form `bracketedToken(_:)`
    /// doesn't know included (`<end_of_turn>`).
    static func angleRun(_ text: Substring) -> Match {
        guard text.first == "<" else { return .none }
        let body = text.dropFirst().prefix { !($0 == "<" || $0 == ">" || $0.isWhitespace) }
        guard body.endIndex < text.endIndex else { return .partial }
        return text[body.endIndex] == ">" ? .whole(text.index(after: body.endIndex)) : .none
    }

    /// A Markdown code fence, as a model writes one round the reply it took
    /// for a code block: a run of three or more backticks and the rest of its
    /// line, which holds no backtick, such as a language tag (```` ```json ````)
    /// or what the model wrote on after it (```` ```」 ````). A shorter run,
    /// or a backtick further along the line, is text: Markdown reads neither
    /// as a fence.
    static func fence(_ text: Substring) -> Match {
        let run = text.prefix { $0 == "`" }
        guard run.count >= 3 else { return !run.isEmpty && run.endIndex == text.endIndex ? .partial : .none }
        let line = text[run.endIndex...].prefix { !$0.isNewline }
        return line.contains("`") ? .none : .whole(line.endIndex)
    }

    /// Where the code span that `run`, a run of backticks in `text`, opens
    /// ends: just past the next run of as many, as Markdown closes one, or
    /// nil where none follows and the run is text.
    static func endOfCodeSpan(openedBy run: Substring, in text: Substring) -> String.Index? {
        var index = run.endIndex
        while let start = text[index...].firstIndex(of: "`") {
            let next = text[start...].prefix { $0 == "`" }
            if next.count == run.count { return next.endIndex }
            index = next.endIndex
        }
        return nil
    }
}

/// The corner brackets a text has opened and not yet closed, read a character
/// at a time: a `」` or `』` with no `「` or `『` still open for it closes
/// nothing the text opened, as a model writes one where the reply's `"`
/// belongs (`ですか？」]}`). One that closes a quote the text opened is the
/// text's, an inner `『…』` included.
///
/// Only the corner brackets, whose openers are marks of their own: other
/// quotes' closing marks open a quote too, somewhere (German's `»…«` opens
/// with `»`, its `„…“` closes with English's opening `“`), so pairing can't
/// tell a closing one from an opening one.
nonisolated struct AskOpenCorners {
    private var open: [Character: Int] = [:]

    /// Reads `character`: whether it is a corner bracket that closes nothing
    /// read before it.
    mutating func closesNothing(_ character: Character) -> Bool {
        switch character {
        case "「", "『":
            open[character, default: 0] += 1
        case "」", "』":
            let opener: Character = character == "」" ? "「" : "『"
            guard open[opener, default: 0] > 0 else { return true }
            open[opener, default: 0] -= 1
        default:
            break
        }
        return false
    }
}
