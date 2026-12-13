#if canImport(FoundationModels) && !os(tvOS)

public import AppIntents
public import AskCore
import os

extension AskEngine {
    /// One standalone answer to an App Intent's question, asked from its
    /// `perform()`:
    ///
    ///     let answer = try await engine.answerOnce(question, for: self)
    ///
    /// It shares nothing with the chat, as `answerOnce(_:)` shares nothing.
    ///
    /// **It outlasts the system's 30 seconds.** AppIntents' `LongRunningIntent`
    /// page gives an intent 30 seconds to run in the background, and longer
    /// only inside `performBackgroundTask` and while it goes on reporting
    /// progress. An answer can take longer than that, so this runs there and
    /// moves the intent's `progress` at least once a second. The intent does
    /// neither itself.
    ///
    /// - Parameters:
    ///   - question: The question. One with nothing in it fails at once, with
    ///     no model asked and `prepare` not run.
    ///   - intent: The intent itself, `self` in its `perform()`. Its
    ///     `progress` can be read nowhere else.
    ///   - limit: How long to wait, for an app that would rather give up than
    ///     keep someone waiting. Past it this throws
    ///     `AskError.couldNotAnswer` at once. With none, the answer has
    ///     `AskDomain.turnDeadline`.
    ///   - prepare: Run before the question is asked, such as a read of the
    ///     weather the domain's tools tell the model about.
    /// - Throws: `AskError`, which Siri and Shortcuts say in the reader's
    ///   language, so let it go on out of `perform()`; or `CancellationError`
    ///   when the person or the system stopped the intent.
    @concurrent
    nonisolated public func answerOnce(
        _ question: String,
        for intent: some LongRunningIntent & CancellableIntent,
        within limit: Duration? = nil,
        after prepare: @escaping @Sendable () async -> Void = {}
    ) async throws -> AskAnswer<Domain.Row> {
        let progress = intent.progress
        let log = Logger(subsystem: domain.brand.logSubsystem, category: "intent")
        do {
            return try await intent.performBackgroundTask {
                try await self.answerOnce(question, reporting: progress, within: limit, after: prepare)
            } onCancel: { reason in
                log.notice("An intent's question was stopped: \(String(describing: reason), privacy: .public)")
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            log.error("An intent's question failed: \(AskTriage.tag(for: error), privacy: .public)")
            throw error as? AskError ?? .couldNotAnswer
        }
    }
}

#endif
