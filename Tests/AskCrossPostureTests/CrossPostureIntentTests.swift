#if canImport(FoundationModels) && !os(tvOS)

import AppIntents
import AskCore
import AskIntents
import Foundation
import FoundationModels
import Synchronization
import Testing

/// A question asked from an App Intent, as a host that doesn't share the
/// package's posture writes one. `perform()` is called here directly, so the
/// system's part, its time limit and the progress it draws, isn't: the
/// progress is AskCoreTests' (`AskPacedAnswerTests`).
@Suite(.timeLimit(.minutes(1))) struct CrossPostureIntentTests {

    @Test func anIntentReturnsTheEnginesAnswer() async throws {
        let result = try await AskShelfIntent(question: "What should I read?").perform()
        #expect(result.value == "Try Arrival.")
    }

    @Test func anIntentCanHaveAStepRunBeforeItsQuestion() async throws {
        let engine = await AskShelfIntent.engine
        let intent = AskShelfIntent(question: "What should I read?")
        let prepared = Mutex(0)
        let answer = try await engine.answerOnce(intent.question, for: intent, after: { prepared.withLock { $0 += 1 } })
        #expect(answer.plainText == "Try Arrival.")
        #expect(prepared.withLock { $0 } == 1)
    }

    /// The question is never answered, so the limit has only to pass.
    @Test func anIntentCanGiveUpSooner() async {
        let engine = await AskShelfIntent.engine
        let intent = AskShelfIntent(question: "hold")
        await #expect(throws: AskError.couldNotAnswer) {
            try await engine.answerOnce(intent.question, for: intent, within: .milliseconds(50))
        }
    }

    /// Thrown as it is: the type Apple's `AppIntentError` page has an intent
    /// throw.
    @Test func aFailureGoesOnOutOfTheIntentWithItsWords() async throws {
        let error = await #expect(throws: AskError.self) { try await AskShelfIntent(question: " ").perform() }
        let said: any CustomLocalizedStringResourceConvertible = try #require(error)
        #expect(String(localized: said.localizedStringResource) == AskError.couldNotAnswer.errorDescription)
    }

    @Test func aStoppedIntentSaysItWasStopped() async {
        let siri = Task { try await AskShelfIntent(question: "hold").perform().value }
        siri.cancel()
        await #expect(throws: CancellationError.self) { try await siri.value }
    }
}

/// An Ask intent as docs/ADOPTING.md's Siri section writes one, with its
/// engine where a test can reach it: only the system fills in a `@Dependency`.
private struct AskShelfIntent: LongRunningIntent, CancellableIntent {
    static let title: LocalizedStringResource = "Ask Shelf"
    static let supportedModes: IntentModes = .background
    @MainActor static let engine = AskEngine(domain: ShelfIntentDomain(), seam: NoModelSeam(status: AskModelStatus()))

    @Parameter(title: "Question")
    var question: String

    init() {}
    init(question: String) { self.question = question }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let engine = await Self.engine
        let answer = try await engine.answerOnce(question, for: self)
        return .result(value: answer.plainText)
    }
}

/// Answers on its own, with no model, and never answers "hold".
private struct ShelfIntentDomain: AskDomain {
    var brand: AskBrand {
        AskBrand(
            title: "Ask Shelf", appDirectory: "AskKitTests", logSubsystem: "AskKit.tests", help: "help",
            firstScreenHeadline: "headline", firstScreenSentence: "sentence", nothingToAskCopy: "nothing",
            disclosureSentence: "disclosure", scopeCaveat: "caveat"
        )
    }

    func deterministicAnswer(for question: String) async throws -> AskAnswer<AskNoRow>? {
        if question == "hold" { try await Task.sleep(for: .seconds(3600)) }
        return AskAnswer(text: "Try **Arrival**.")
    }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String { "" }
}

private struct NoModelSeam: AskModelSeam {
    let status: AskModelStatus

    func tierStates() async -> [AskTierState] { [] }
    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? { nil }
    func noteTransportFailure(on tier: AskTier) async {}
    func withGeneration<T: Sendable>(
        onDevice: Bool, _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await body()
    }
    func refreshStatus() async {}
}

#endif
