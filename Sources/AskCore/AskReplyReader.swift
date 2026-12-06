import Foundation

/// The one reader of a model's reply: what AskKit draws, keeps and saves of
/// the text a model wrote, read once, where it enters.
///
/// `AskEngine` reads each streamed snapshot's prose through `partial(_:)`,
/// and the reply its stream ended on through `reply(_:stoppedBy:)`, and
/// everything after it, the store, the thread on disk, the recap, the stopped
/// exchange put back and the follow-ups request, trusts what it gets.
/// A turn a build before the reader saved is read once as it is decoded
/// (`readBack(_:)`), and one it read is stamped (`version`) and never read
/// again. The cuts are read from the text's shape alone, so they hold in
/// every script (house rule 7): the grammar of what the reply's structure
/// leaves in a field, and the cut a stop on a runaway makes
/// (`AskReplyResidue.decidedCut(in:)`, `AskRunaway`), are `AskReplyResidue`'s, and a chip's
/// cut is `AskAnswer.withoutReplyResidue(_:)`.
nonisolated enum AskReplyReader {
    /// This reader's stamp, which every turn the thread saves carries
    /// (`AskThreadEntry.replyReader`), so a turn it read is never read again.
    /// Raised with a change to what it keeps that a turn an earlier reader
    /// stamped should get too.
    static let version = 1

    // MARK: - The prose

    /// A streaming snapshot as the thread may draw it, and a truncated
    /// answer's prose, which is the last one drawn.
    ///
    /// Snapshots are cumulative, so the prose only ever grows, except where
    /// what it ends with is not yet drawable:
    /// - **What the reply's structure left after the prose.** A model that
    ///   took its prose for finished and lost its place in the reply writes
    ///   the reply's `}`, its next key or its own end-of-turn token into the
    ///   field, as text (`知りたいですか？」}ctrl46`). Cut where that begins,
    ///   and a trailing mark that could still be the start of it, such as a
    ///   `」` or a `,`, held back until what follows decides, as is the space
    ///   at the end, which waits for the word after it
    ///   (`AskReplyResidue.prose(_:finished:)`).
    /// - **An emphasis marker.** In `**bol`, the dangling `**` renders as two
    ///   asterisks that vanish on the next snapshot. So, after that cut, a
    ///   trailing run of `*` or `_` goes, opener or closer, and then the last
    ///   `**` if it is left unpaired. A lone `*` or `_` opener earlier in the
    ///   text stays.
    ///
    /// Both keep the drawn text prefix-monotone, as the reveal renderer's
    /// arrival stamps assume and house rule 5 asks.
    ///
    /// **The two run again until neither changes anything.** The trim can
    /// leave at the end what the cut holds back, or structure after a mark,
    /// that the marker hid from it: `three, **` leaves `three, `, whose comma
    /// and space wait for the words after them, and `」**}ctrl46` leaves a
    /// `」` that closes the field. So the prose drawn is as the cut leaves it,
    /// and a truncated answer, the last partial drawn, reads back as it was
    /// saved, even where the read cuts what an earlier build saved
    /// (`readBack(_:)`). Each pass only takes characters away, so the passes
    /// end.
    static func partial(_ text: String) -> String {
        var out = text
        while true {
            var next = AskReplyResidue.prose(out, finished: false)
            // A trailing run of emphasis markers is either an opener with
            // nothing after it yet, or the first half of a closer. Neither is
            // drawable.
            while let last = next.last, last == "*" || last == "_" { next.removeLast() }
            next = withoutAnOpenBold(next)
            guard next != out else { return out }
            out = next
        }
    }

    /// A finished field's prose: without what the reply's structure left
    /// after it (`AskReplyResidue.prose(_:finished:)`), and, where that cut
    /// more than space, without a `**` the cut left open, as its partials
    /// drew it, since its partner went with the cut
    /// (`You own **Abbey Road」}**`). So the finished prose begins with the
    /// last partial drawn.
    ///
    /// **The two run again until neither changes anything**, as a partial's
    /// do: the `**` can be all that parted a mark from the structure after it
    /// (`」**}`), so the prose kept is as the cut leaves it, and read again it
    /// is as it was.
    static func finished(_ text: String) -> String {
        var out = text
        while true {
            let prose = AskReplyResidue.prose(out, finished: true)
            let cut = out.dropFirst(prose.count)
            let next = cut.allSatisfy(\.isWhitespace) ? prose : withoutAnOpenBold(prose)
            guard next != out else { return out }
            out = next
        }
    }

    /// The answer as a thread shows it: the Markdown headings and bullets a
    /// model reaches for despite being told not to, flattened to prose, since
    /// AskUI renders inline Markdown only.
    static func tidy(_ text: String) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                var trimmed = droppingHeadingMarker(String(line).trimmingCharacters(in: .whitespaces))
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                    trimmed.removeFirst(2)
                }
                return trimmed.trimmingCharacters(in: .whitespaces)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A line without its Markdown heading marker: one to six `#`, then a
    /// space, a tab or the end of the line. Any other leading `#` is the
    /// answer's own, as in "#1 pick" or "#hashtag".
    private static func droppingHeadingMarker(_ line: String) -> String {
        let marker = line.prefix { $0 == "#" }
        let rest = line.dropFirst(marker.count)
        guard (1...6).contains(marker.count) else { return line }
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return line }
        return String(rest)
    }

    /// `text` without its last `**` where an odd number means one is still
    /// open, so the words after it draw as plain text, not after two
    /// asterisks, until its partner arrives.
    private static func withoutAnOpenBold(_ text: String) -> String {
        var out = text
        if out.components(separatedBy: "**").count % 2 == 0, let range = out.range(of: "**", options: .backwards) {
            out.removeSubrange(range)
        }
        return out
    }

    // MARK: - The reply

    #if canImport(FoundationModels) && !os(tvOS)
    /// What a reply its stream ended on gives the answer.
    nonisolated struct Reading: Equatable, Sendable {
        /// The prose the answer keeps. Blank where the field held none, and
        /// the reply fails as an empty one.
        let text: String
        /// Whether the reply was cut in its prose part-way, by the cap or a
        /// stall, with nothing to say the model ended it: an answer truncated
        /// by the deadline's rule, with no follow-ups.
        let isTruncated: Bool
        /// Whether the model went on past its prose to the reply's kind and
        /// tiles. Not where the reply ended in its prose, at the cap or a
        /// stop, which the model then never began.
        let choseTheRest: Bool
        /// The follow-ups the model finished, as a chip shows them.
        let followUps: [String]
        /// Whether the reply ended before the model finished it: at the cap,
        /// or where the engine stopped a runaway (`AskRunaway.Stop`). Its
        /// session holds the runaway, or, stopped, no longer the turn, so it
        /// gets no refine pass, asks for follow-ups it was left without
        /// (`AskFollowUpsRequest`), and the next question starts afresh.
        let endedShort: Bool
    }

    /// The reply `snapshot`, the last its stream gave, as the answer keeps
    /// it, where `stop` says how the engine stopped its generation, or nil
    /// where it ran until it ended, by itself or at the cap.
    ///
    /// **Where the cap or a stop ended the reply.** In its follow-ups, after
    /// its prose, kind and tiles were finished, it is a finished answer with
    /// the follow-ups the model finished (`chipsFinishedBeforeTheCap(_:)`).
    /// Before them, it is finished too where the model closed the answer's
    /// field and wrote the reply's structure after it
    /// (`AskReplyResidue.showsTheFieldEnded(_:)`), as a runaway does (#145),
    /// and where the engine stopped it for that structure
    /// (`AskReplyResidue.decidedCut(in:)`), with no kind, tiles or
    /// follow-ups, which it never began: only prose the cap or a stall cut
    /// with nothing to say so is truncated, cut as its partials drew it
    /// (`partial(_:)`). A finished answer's prose is cut where the model
    /// wrote out that structure, a reply that ended short after its prose
    /// among them, since its prose was finished: tidied first, then cut
    /// (`finished(_:)`), so a key the model wrote behind a bullet is a key
    /// line when the cut reads it, not one the tidy makes after it (#155).
    static func reply(_ snapshot: AskReplySnapshot, stoppedBy stop: AskRunaway.Stop? = nil) -> Reading {
        let raw = snapshot.answer ?? ""
        let endedShort = snapshot.reachedTokenCap || stop != nil
        let inItsProse = endedShort && snapshot.followUps == nil
        let stoppedForItsStructure = if case .structure = stop { true } else { false }
        let cutInItsProse = inItsProse && !stoppedForItsStructure && !AskReplyResidue.showsTheFieldEnded(raw)
        let prose = cutInItsProse ? partial(raw) : finished(tidy(raw))
        if cutInItsProse || prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Reading(
                text: prose, isTruncated: cutInItsProse, choseTheRest: false, followUps: [], endedShort: endedShort
            )
        }
        let followUps = endedShort
            ? chipsFinishedBeforeTheCap(snapshot.followUps ?? [])
            : snapshot.followUps ?? []
        return Reading(
            text: prose, isTruncated: false, choseTheRest: !inItsProse, followUps: chips(followUps),
            endedShort: endedShort
        )
    }

    /// The reply `snapshot` as the reader kept it, `reading` being what
    /// `reply(_:stoppedBy:)` read of it: every field the model finished, in
    /// the reply's order, each as the answer keeps it, and none it hadn't.
    /// What a stopped exchange puts back into its session
    /// (`AskSession.restoreStoppedExchange(reply:)`), so the model's own
    /// reply ahead of the re-ask holds no runaway and no field half-written.
    ///
    /// - **The prose** as the answer keeps it (`Reading.text`): without what
    ///   the reply's structure left after it, and as far as a partial draws
    ///   it where a stall or the cap cut it.
    /// - **The kind** once the model went on past it, since a kind half
    ///   written is no kind (`cou`); **`showsEveryMatch`** once written;
    ///   **the tiles** once the follow-ups began.
    /// - **The follow-ups** the model finished, as chips (`Reading.followUps`),
    ///   once they began: none the model was still writing.
    ///
    /// A reply that ended in its answer keeps the answer alone, since the
    /// model wrote nothing else (#145's trial: a response that holds only an
    /// answer can teach the next reply to write only one; nothing here
    /// invents the rest).
    static func keptReply(_ snapshot: AskReplySnapshot, read reading: Reading) -> AskReplySnapshot {
        let followUpsBegan = snapshot.followUps != nil
        let kindFinished = snapshot.showsEveryMatch != nil || snapshot.tiles != nil || followUpsBegan
        return AskReplySnapshot(
            answer: reading.text,
            questionKind: kindFinished ? snapshot.questionKind : nil,
            showsEveryMatch: snapshot.showsEveryMatch,
            tiles: followUpsBegan ? snapshot.tiles : nil,
            followUps: followUpsBegan ? reading.followUps : nil
        )
    }
    #endif

    // MARK: - A turn an earlier build saved

    /// What a thread on disk holds of a turn that the read can change.
    nonisolated struct SavedTurn<Row: AskRow>: Sendable {
        var text: String
        var answer: AskAnswer<Row>?
        var failureMessage: String?
        var failure: AskError?
        var failureIsRetryable: Bool
        var stopped: Bool
        var tier: AskTier?
    }

    /// `turn`, which a build before the stamp saved (`AskThreadEntry.replyReader`),
    /// read as this reader would have read it, once, so a restored chat
    /// doesn't show what the reply's structure left in it, and a recap
    /// doesn't send it back to the model. Only a model's turn, which has a
    /// tier: a domain's own answer is the domain's, as it gave it.
    ///
    /// - **A turn that didn't finish**, a truncated answer or one that failed
    ///   under the prose it had drawn, is cut as its last partial was drawn
    ///   (`partial(_:)`).
    /// - **A finished answer** is cut as a finished reply is (`finished(_:)`),
    ///   though not tidied again. Its prose may be a refine pass's, the
    ///   domain's own words: nothing on disk tells them from the model's, so
    ///   that prose is cut too where it holds the reply's structure (#155).
    /// - **An answer the cut leaves with no prose**, the whole of it
    ///   structure, is a turn that failed before its first words, as the
    ///   engine fails an empty reply: a stop where the reader stopped it, and
    ///   otherwise one the app couldn't answer, either of which offers Try
    ///   Again where the answer had no words to show. One that carries a
    ///   proposal reads back as saved, so its card, and what the reader did
    ///   with it, stays; the recap leaves it out
    ///   (`AskContinuation.tail(from:referent:)`).
    /// - **Its follow-ups** are held as a saved chip is (`savedChips(_:)`).
    ///
    /// The turn's `text`, what a restored turn draws, and its answer's are
    /// cut alike, as the store keeps them equal. Read again, a turn is as the
    /// first read left it: each cut runs until it changes nothing, so a turn
    /// this build saves, which these cuts made, reads back as saved even by a
    /// build that dropped its stamp.
    ///
    /// Read back past what the reader of the chat once saw, which house rule
    /// 5 doesn't forbid: it keeps a reader's session from taking back what it
    /// has drawn, and a chat opened again is drawn afresh.
    static func readBack<Row: AskRow>(_ turn: SavedTurn<Row>) -> SavedTurn<Row> {
        guard turn.tier != nil else { return turn }
        var read = turn
        guard let answer = turn.answer else {
            read.text = partial(turn.text)
            return read
        }
        func cut(_ text: String) -> String { answer.isTruncated ? partial(text) : finished(text) }
        let prose = cut(answer.text)
        guard !prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            guard answer.proposal == nil else { return read }
            let failure: AskError = turn.stopped ? .stopped : .couldNotAnswer
            read.text = ""
            read.answer = nil
            read.failure = failure
            read.failureMessage = nil
            read.failureIsRetryable = failure.isRetryable
            return read
        }
        read.text = cut(turn.text)
        read.answer = answer.replacing(text: prose).replacing(followUps: savedChips(answer.followUps))
        return read
    }

    // MARK: - The follow-ups

    /// A model's follow-ups as chips: `AskAnswer.cleanedFollowUps(_:)`,
    /// whose doc says what goes.
    static func chips(_ raw: [String]) -> [String] {
        picking(raw) { candidate in
            // Made visible before the Markdown is read, so a marker behind
            // an invisible still reads as one, and again after: the parse
            // turns an entity into the character it names, and `&#x202E;`
            // names an invisible one. The reply's residue goes at both points
            // too, for the same reason: none of it is Markdown, and
            // `&lt;ctrl46&gt;` reads as a token.
            let written = AskAnswer<AskNoRow>.withoutReplyResidue(AskPrompt.droppingInvisibles(candidate))
            return AskAnswer<AskNoRow>.withoutReplyResidue(
                AskPrompt.droppingInvisibles(AskMarkdown.plainText(tidy(written)))
            )
        }
    }

    /// A model's follow-ups as a build before the stamp saved them, cleaned
    /// as a thread or a filing reads them back (`readBack(_:)`): without what
    /// the reply's structure left after a question, which builds before the
    /// cut saved (`AskAnswer.withoutReplyResidue(_:)`), and held to the same
    /// guard.
    ///
    /// **Cleaning again changes nothing.** Every build since 0.1.0 saved them
    /// plain (`chips(_:)`), so their Markdown isn't read again: a chip whose
    /// code span, backslash escape or entity the first clean took apart reads
    /// as Markdown a second time, and nothing on disk says which build saved
    /// a chip, so a read would change such a chip from what the reader was
    /// shown, and the next save would keep the change. The cut, the
    /// invisibles and the guard leave a chip they kept as it was.
    static func savedChips(_ saved: [String]) -> [String] {
        picking(saved) { AskAnswer<AskNoRow>.withoutReplyResidue(AskPrompt.droppingInvisibles($0)) }
    }

    /// The follow-ups of a reply its token cap cut once they had begun
    /// (`AskReplySnapshot.reachedTokenCap`), or the engine stopped there
    /// (`AskRunaway.Stop`), as far as the model finished them, before
    /// `chips(_:)` cleans them: every one before the last, since
    /// the model went on past it, and the last only where the model closed it
    /// and wrote the reply's structure after it
    /// (`AskAnswer.withoutReplyResidue(_:)` cuts it), as an on-device runaway
    /// does (`どれが一番古いですか？」]}```json{`, #145). A last one with
    /// nothing after it is the one the cap cut part-way, or one nothing shows
    /// was finished, and goes.
    ///
    /// Read from the text's shape alone, as the cut is, so it holds in every
    /// script (house rule 7).
    static func chipsFinishedBeforeTheCap(_ raw: [String]) -> [String] {
        guard let last = raw.last else { return [] }
        let written = AskPrompt.droppingInvisibles(last)
        return AskAnswer<AskNoRow>.withoutReplyResidue(written) == written ? Array(raw.dropLast()) : raw
    }

    /// `raw`, each `clean`ed and then trimmed, kept only as a chip with a word
    /// in it on one line of at most `AskAnswer.maxFollowUpLength`, without
    /// repeats, and `AskAnswer.maxFollowUps` at most.
    private static func picking(_ raw: [String], cleaningEach clean: (String) -> String) -> [String] {
        var seen = Set<String>()
        var picked: [String] = []
        for candidate in raw {
            let plain = clean(candidate).trimmingCharacters(in: .whitespacesAndNewlines)
            // Without a letter or a digit it asks nothing: what is left of a
            // chip that was only markup, or only punctuation.
            guard plain.contains(where: { $0.isLetter || $0.isNumber }),
                  plain.count <= AskAnswer<AskNoRow>.maxFollowUpLength else { continue }
            // A chip is one line: anything with a newline in it is the model
            // writing a paragraph into a field meant for a question.
            guard !plain.contains(where: \.isNewline) else { continue }
            guard seen.insert(plain.lowercased()).inserted else { continue }
            picked.append(plain)
            if picked.count == AskAnswer<AskNoRow>.maxFollowUps { break }
        }
        return picked
    }
}
