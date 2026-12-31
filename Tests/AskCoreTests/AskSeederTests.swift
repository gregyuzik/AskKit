#if canImport(FoundationModels) && !os(tvOS)

import Synchronization
import Testing
@testable import AskCore

/// **A seed and a warm, with no turn run**: what of a record a new session
/// takes, what is left to a recap, and which question a warm is for.
@Suite(.hangBackstop) struct AskSeederTests {
    /// "q1" to "q3", newest last, as a thread read back holds them.
    private let thread = (1...3).map {
        AskRecordedExchange(restoring: AskThreadTail(question: "q\($0)", answer: "a\($0)", rowTitles: []), shape: .full)
    }

    /// A session on device whose window is Apple's 8,192 tokens, that seeds.
    private func openSession() -> (AskOpenSession<FakeRow>, FakeSession) {
        let session = FakeSession(FakeSession.Script(contextSize: 8_192))
        session.seeds.withLock { $0 = true }
        let open = AskOpenSession(
            box: AskSessionBox(session: session, tier: .onDevice), answerLanguage: nil,
            collector: AskCollector<FakeRow>(), relay: AskActivityRelay()
        )
        return (open, session)
    }

    /// **The seed is planned from the session's own counts**: what they fit
    /// of the budget its fixed cost leaves is written, newest kept, and the
    /// rest is handed back for the recap. The same record costs the estimate
    /// next to nothing, so only the counts can leave an exchange out.
    ///
    /// On a clock that stands still: a seeder with no engine reads its session
    /// from the main actor, and in a loaded run the two seeds' reads took
    /// longer to get their turns there than the 45 s of a turn's deadline.
    @Test func whatTheCountsDontFitIsLeftToTheRecap() async throws {
        let (open, session) = openSession()
        session.fixedCost.withLock { $0 = 3_000 }
        let clock = AskClock.standing
        let seeder = AskSeeder(replyShape: .full, clock: clock, log: FakeLogSink())
        let deadline = clock.now() + .seconds(45)
        let budget = try #require(AskContinuation.seedBudget(contextSize: 8_192, tier: .onDevice, sessionCost: 3_000))

        session.tokenCounter.withLock { $0.closure = { _ in budget / 2 + 1 } }
        let one = try #require(await seeder.seed(open, with: thread, deadline: deadline))
        #expect(one.exchanges.map(\.tail.question) == ["q3"])
        #expect(one.recapped.map(\.question) == ["q1", "q2"])

        session.tokenCounter.withLock { $0.closure = { _ in budget / 3 } }
        let all = try #require(await seeder.seed(open, with: thread, deadline: deadline))
        #expect(all.exchanges.map(\.tail.question) == ["q1", "q2", "q3"] && all.recapped.isEmpty)
        #expect(session.seededRecords.withLock { $0.map(\.record.count) } == [1, 3])
    }

    /// Nothing seeded reads one way, whatever stood in its way: a session
    /// that refuses, a record with nothing in it, and a deadline already gone,
    /// which writes nothing to the session.
    @Test func aSeedThatCantBeWrittenIsNil() async {
        let clock = TestClock()
        let seeder = AskSeeder(replyShape: .full, clock: AskClock(clock), log: FakeLogSink())
        let (open, session) = openSession()
        #expect(await seeder.seed(open, with: [], deadline: clock.now + .seconds(45)) == nil)
        #expect(await seeder.seed(open, with: thread, deadline: clock.now) == nil)
        #expect(session.seededRecords.withLock { $0 }.isEmpty)
        session.seeds.withLock { $0 = false }
        #expect(await seeder.seed(open, with: thread, deadline: clock.now + .seconds(45)) == nil)
    }

    /// **A warm goes to the one question it was made for**: on its tier, while
    /// it is young, and, seeded, only where a seed may be used. A question it
    /// doesn't fit lets it go all the same, since the record moves on.
    @Test func aWarmIsTakenOnceOrLetGo() {
        let (open, _) = openSession()
        let now = ContinuousClock().now
        func take(_ seed: AskSeed?, for tier: AskTier = .onDevice, seeds: Bool = true, after age: Duration = .zero) -> Bool {
            var warms = AskWarms<FakeRow>()
            warms.keep(AskWarm(startedAt: now, tier: .onDevice, open: open, seed: seed))
            let taken = warms.take(for: tier, seeds: seeds, at: now + age) != nil
            #expect(warms.waiting == nil)
            return taken
        }
        let seed = AskSeed(exchanges: thread, recapped: [])
        #expect(take(nil) && take(seed))
        #expect(!take(nil, for: .privateCloud))
        #expect(!take(nil, after: AskWarm<FakeRow>.maxAge))
        #expect(take(nil, seeds: false) && !take(seed, seeds: false))
    }
}

#endif
