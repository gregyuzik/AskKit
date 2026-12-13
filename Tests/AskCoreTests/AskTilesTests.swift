#if canImport(FoundationModels) && !os(tvOS)

import Testing

@testable import AskCore

/// Which rows get a tile under an answer
/// (`AskAnswer.tiles(named:for:showsEveryMatch:text:matches:turnMatches:)`).
/// How a title finds its row, and where prose names one, are
/// `AskAnswerTests`'.
@Suite(.hangBackstop) struct AskTilesTests {
    typealias Answer = AskAnswer<FakeRow>

    /// The titles of the tiles `prose` gets over the rows `read`, with `names`
    /// as the model's list.
    private func shown(
        _ prose: String, listing names: [String], for kind: AskQuestionKind? = nil, showsEveryMatch: Bool = false,
        read rows: [FakeRow] = FakeRow.six
    ) -> [String] {
        Answer.tiles(named: names, for: kind, showsEveryMatch: showsEveryMatch, text: prose, matches: rows)
            .map(\.displayTitle)
    }

    // MARK: - A number, and the whole set

    /// The number is the answer, so nothing the model listed, named or asked
    /// to show whole stands under it.
    @Test(arguments: [AskQuestionKind.count, .totalValue])
    func aNumberShowsNoTiles(kind: AskQuestionKind) {
        let prose = "Two of them, **Rumours** and **Go**."
        #expect(shown(prose, listing: ["Rumours", "Go"], for: kind).isEmpty)
        #expect(shown(prose, listing: [], for: kind).isEmpty)
        #expect(shown(prose, listing: ["Rumours"], for: kind, showsEveryMatch: true).isEmpty)
    }

    /// An answer that is the whole set shows it, whatever its prose names.
    @Test(arguments: [nil, AskQuestionKind.everyMatch, .yesNo, .lookup])
    func everyMatchShowsEveryRowWhateverTheProseNames(kind: AskQuestionKind?) {
        #expect(shown("Six, **Rumours** among them.", listing: ["Rumours"], for: kind, showsEveryMatch: true)
                == FakeRow.six.map(\.displayTitle))
    }

    // MARK: - What the list and the prose agree on

    @Test func aContrastTheListLeavesOutGetsNoTile() {
        #expect(shown("Play **Abbey Road**, which is warmer than **Rumours**.", listing: ["Abbey Road"]) == ["Abbey Road"])
    }

    /// The model lists rows it read and never mentions, and a picture of one
    /// contradicts the answer over it.
    @Test func aListedRowTheProseNeverNamesGetsNoTile() {
        #expect(shown("Play **Abbey Road** tonight.", listing: ["Rumours", "Abbey Road", "Go"], for: .pick) == ["Abbey Road"])
    }

    @Test func rowsInBothKeepTheListsOrder() {
        #expect(shown("**Abbey Road** and **Rumours** both fit.", listing: ["Rumours", "Go", "Abbey Road"])
                == ["Rumours", "Abbey Road"])
    }

    /// Prose in another language can translate a title, and the list is asked
    /// for the exact one.
    @Test func aListTheProseNamesNoneOfIsShown() {
        #expect(shown("おすすめは**『狂気』**です。", listing: ["The Dark Side of the Moon"]) == ["The Dark Side of the Moon"])
    }

    @Test func aListThatResolvesToNothingLeavesTheProse() {
        #expect(shown("Try **Abbey Road**, then **Rumours**.", listing: ["Something Invented"]) == ["Abbey Road", "Rumours"])
    }

    // MARK: - A yes or no

    @Test func aYesOrNoShowsTheRowsItNames() {
        #expect(shown(
            "Yes, three: **Rumours**, **Abbey Road** and **Go**.", listing: ["Abbey Road", "Rumours", "Go"], for: .yesNo
        ) == ["Abbey Road", "Rumours", "Go"])
        #expect(shown("Yes, **Rumours** is on the shelf.", listing: [], for: .yesNo) == ["Rumours"])
    }

    @Test func aPlainNoShowsNoTiles() {
        #expect(shown("No, nothing by them.", listing: [], for: .yesNo).isEmpty)
    }

    // MARK: - A superlative

    private static let shelf = [
        "Kind of Blue", "Blue Train", "Rumours", "...And Justice For All", "Dr. No", "Goldfinger", "Alien", "E.T.",
        "Blues Vol. 2", "Help!", "Rubber Soul", "よつばと！", "けいおん！"
    ].map { FakeRow($0) }

    /// Superlatives' prose, and the titles whose tiles each shows: the ones
    /// named by the end of the sentence that names the first, so a tie stays
    /// whole and a runner-up in a later sentence gets none.
    nonisolated private static let superlatives: [(prose: String, shown: [String])] = [
        ("Your oldest is **Kind of Blue**, from 1959. The runner-up is **Rumours**.", ["Kind of Blue"]),
        ("**Kind of Blue** and **Blue Train** tie at 1959. **Rumours** is next.", ["Kind of Blue", "Blue Train"]),
        ("You own three of them. The oldest is **Kind of Blue**! **Rumours** is next.", ["Kind of Blue"]),
        ("The oldest is **Kind of Blue.** **Rumours** is next.", ["Kind of Blue"]),
        ("The oldest is **Kind of Blue**\n**Rumours** is next", ["Kind of Blue"]),
        ("Am ältesten ist **Kind of Blue** von 1959. Danach kommt **Rumours**.", ["Kind of Blue"]),
        ("Am ältesten sind „Kind of Blue“ und „Blue Train“. Danach kommt „Rumours“.", ["Kind of Blue", "Blue Train"]),
        ("一番古いのは**Kind of Blue**です。次は**Rumours**です。", ["Kind of Blue"]),
        ("一番古いのは「Kind of Blue」と「Blue Train」です。次は「Rumours」です。", ["Kind of Blue", "Blue Train"])
    ]

    @Test(arguments: superlatives)
    func aSuperlativeShowsWhatTheSentenceNamingItsAnswerNames(prose: String, shown titles: [String]) {
        // Every row read is listed, as the on-device model lists them, so
        // only the prose can tell the answer from the runner-up.
        let listed = Self.shelf.map(\.displayTitle)
        #expect(shown(prose, listing: listed, for: .superlative, read: Self.shelf) == titles)
        #expect(shown(prose, listing: [], for: .superlative, read: Self.shelf) == titles)
    }

    /// A mark inside a title is the title's and ends no sentence, so a tie
    /// named after one is kept. The last mark of a title that ends in one
    /// ends the sentence only where the next one starts.
    nonisolated private static let markedTitles: [(prose: String, shown: [String])] = [
        ("The oldest is **Dr. No**. Next is **Goldfinger**.", ["Dr. No"]),
        ("The oldest are Dr. No and Goldfinger. Next is Alien.", ["Dr. No", "Goldfinger"]),
        ("The oldest are **Goldfinger**, **Dr. No** and **Alien**. Next is **Rumours**.", ["Goldfinger", "Dr. No", "Alien"]),
        ("The oldest are **Rumours**, **Blues Vol. 2**, **Alien** and **Dr. No**. Next is **Goldfinger**.",
         ["Rumours", "Blues Vol. 2", "Alien", "Dr. No"]),
        ("**Kind of Blue** and **…And Justice For All** tie. **Rumours** is next.", ["Kind of Blue", "...And Justice For All"]),
        ("The oldest are **E.T.**, **Alien** and **Dr. No**. Next is **Goldfinger**.", ["E.T.", "Alien", "Dr. No"]),
        ("The oldest is E.T. Next is Alien.", ["E.T."]),
        ("The oldest is **E.T.** **Alien** is next.", ["E.T."]),
        ("The oldest are **Help!** and **Rubber Soul**. Next is **Rumours**.", ["Help!", "Rubber Soul"]),
        ("The oldest are **Rubber Soul**, “Help!” (1965) and **Alien**. Next is **Rumours**.", ["Rubber Soul", "Help!", "Alien"]),
        ("一番古いのは**よつばと！**と**けいおん！**です。次は**Rumours**です。", ["よつばと！", "けいおん！"])
    ]

    @Test(arguments: markedTitles)
    func aTitlesOwnMarksEndNoSentence(prose: String, shown titles: [String]) {
        #expect(shown(prose, listing: Self.shelf.map(\.displayTitle), for: .superlative, read: Self.shelf) == titles)
    }

    /// The prose decides a superlative even where the list left its answer
    /// out; with nothing named, the list does.
    @Test func aSuperlativeNamingNothingShowsItsList() {
        #expect(shown("**Kind of Blue** is the oldest.", listing: ["Rumours"], for: .superlative) == ["Kind of Blue"])
        #expect(shown("It's the one from 1959.", listing: ["Kind of Blue"], for: .superlative) == ["Kind of Blue"])
        #expect(shown("It's the one from 1959.", listing: [], for: .superlative).isEmpty)
    }

    /// A model that ranked three rows can ask for all three to show under the
    /// one that came first. Where the prose names it, it stands alone; where
    /// the prose names none, the set is all there is to go by.
    @Test func aSuperlativeShowsItsAnswerEvenWithTheSetAskedFor() {
        #expect(shown("Among the six, **Kind of Blue** is the oldest.", listing: [], for: .superlative, showsEveryMatch: true)
                == ["Kind of Blue"])
        #expect(shown("They are all from 1959.", listing: [], for: .superlative, showsEveryMatch: true)
                == FakeRow.six.map(\.displayTitle))
    }

    /// Two rows of one title are one answer, the first one read, as a listed
    /// title is: the oldest of two pressings isn't both.
    @Test func aSuperlativeShowsOneOfTwoRowsWithItsTitle() {
        let pressings = [FakeRow(id: "1977", displayTitle: "Rumours"), FakeRow(id: "2011", displayTitle: "Rumours")]
        for names in [["Rumours"], []] {
            let tiles = Answer.tiles(named: names, for: .superlative, text: "**Rumours**, from 1977.", matches: pressings)
            #expect(tiles.map(\.id) == ["1977"], "\(names)")
        }
    }

    /// Any other kind, and a call that names none, shows what the list and
    /// the prose agree on, the later sentences' rows included.
    @Test(arguments: [nil, AskQuestionKind.pick, .lookup])
    func onlyASuperlativeStopsAtItsSentence(kind: AskQuestionKind?) {
        #expect(shown("Start with **Rumours**. Then **Go**.", listing: ["Rumours", "Go"], for: kind) == ["Rumours", "Go"])
    }

    // MARK: - This turn's rows and the thread's

    /// A title inside a longer one the prose names is the longer one's,
    /// whichever of the two rows an earlier turn read.
    @Test func aTitleInsideALongerOneIsNotNamedWhicheverTurnReadIt() {
        let dune = FakeRow("Dune")
        let messiah = FakeRow("Dune Messiah")
        let prose = "**Dune Messiah** is the newest."
        for turn in [[dune], [messiah], [dune, messiah]] {
            for kind in [AskQuestionKind.superlative, .lookup] {
                for names in [["Dune", "Dune Messiah"], []] {
                    let tiles = Answer.tiles(named: names, for: kind, text: prose, matches: [dune, messiah], turnMatches: turn)
                    #expect(tiles == [messiah], "\(kind), \(names), read \(turn.map(\.id))")
                }
            }
        }
        // Named on its own as well, the shorter one counts, in the order the
        // prose names them where nothing is listed.
        #expect(Answer.tiles(named: [], text: "**Dune Messiah** follows **Dune**.", matches: [dune, messiah], turnMatches: [dune])
                == [messiah, dune])
    }

    /// The same words name this turn's row, never also the one an earlier
    /// turn read.
    @Test func theSameWordsNameThisTurnsRow() {
        let old = FakeRow(id: "old", displayTitle: "Rumours")
        let new = FakeRow(id: "new", displayTitle: "Rumours")
        for kind in [AskQuestionKind.superlative, .lookup, .yesNo] {
            for names in [[], ["Rumours"], ["Rumours", "Rumours"]] {
                let tiles = Answer.tiles(named: names, for: kind, text: "**Rumours**.", matches: [old, new], turnMatches: [new])
                #expect(tiles.map(\.id) == ["new"], "\(kind), \(names)")
            }
        }
    }

    /// A row only an earlier turn read keeps its tile beside one this turn
    /// read: the prose names both.
    @Test func aRowAnEarlierTurnReadIsNamedToo() {
        let tiles = Answer.tiles(
            named: ["Rumours", "Go", "Abbey Road"], text: "**Abbey Road** goes with **Rumours**.",
            matches: FakeRow.six, turnMatches: [FakeRow("Abbey Road"), FakeRow("Go")]
        )
        #expect(tiles.map(\.displayTitle) == ["Rumours", "Abbey Road"])
    }
}

#endif
