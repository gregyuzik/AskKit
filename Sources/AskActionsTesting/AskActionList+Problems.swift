public import AskActions
import Foundation

nonisolated extension AskActionList {
    /// Tries every action on a store a test has filled, and returns what is
    /// wrong with them: nothing, for a list to ship.
    ///
    ///     @Test func everyActionCanBeTakenBack() async {
    ///         let library = Library(books: .samples)
    ///         let problems = await library.actions.problems(
    ///             with: [
    ///                 AskActionSample(library.lend.request("dune", "Ana")) { @MainActor in library.takeBack("dune") }
    ///             ],
    ///             reading: { library.books }
    ///         )
    ///         #expect(problems.isEmpty, "\(problems)")
    ///     }
    ///
    /// Each sample's action is run and undone, and what the test reads has to
    /// be as it was. It is undone again, which has to do nothing. Then it is
    /// run once more, the thing is changed as the sample says, and the undo has
    /// to leave that alone. One whose sample says that it changes nothing is run
    /// once, and what the test reads has to be as it was. An action no sample
    /// runs is named, and so is one that says it can't be done before everything
    /// it needs is known, and then can be.
    ///
    /// - Parameter reading: everything the actions can change, by value. What
    ///   it leaves out isn't checked.
    nonisolated(nonsending) public func problems<State: Equatable>(
        with samples: [AskActionSample], reading state: () async throws -> State
    ) async -> [AskActionProblem] {
        var problems = mistakes.map { AskActionProblem(action: nil, kind: .list, description: $0) }
        let sampled = Set(samples.map(\.request.action))
        for action in actions where !sampled.contains(action.id) {
            problems.append(AskActionProblem(action: action.id, kind: .noSample, description: "\(action.id): no sample runs it"))
        }
        for sample in samples {
            do {
                try await check(sample, reading: state)
            } catch let problem as Found {
                problems.append(AskActionProblem(
                    action: sample.request.action, kind: problem.kind, description: "\(sample.request.action): \(problem.what)"))
            } catch {
                problems.append(AskActionProblem(
                    action: sample.request.action, kind: .sample, description: "\(sample.request.action): \(error)"))
            }
        }
        return problems
    }

    /// The first thing wrong with a sample's action. What comes after it would
    /// only follow from it.
    private nonisolated struct Found: Error {
        let kind: AskActionProblem.Kind
        let what: String
    }

    nonisolated(nonsending) private func check<State: Equatable>(_ sample: AskActionSample, reading state: () async throws -> State) async throws {
        // As a chat or a shortcut keeps it.
        let request = try JSONDecoder().decode(AskActionRequest.self, from: JSONEncoder().encode(sample.request))
        if let refusal = await refusal(of: request) { throw Found(kind: .sample, what: "it is refused, saying “\(refusal.line)”") }
        // As a menu asks, with nothing chosen, and with one thing.
        for known in [[:]] + request.values.sorted(by: { $0.key < $1.key }).map({ [$0.key: $0.value] }) {
            guard let refusal = await refusal(knowing: AskActionRequest(action: request.action, values: known)) else { continue }
            throw Found(kind: .refusedEarly, what: "it can be done, and with \(known.keys.first.map { "only \($0)" } ?? "nothing") known it is refused, saying “\(refusal.line)”")
        }
        let opens = self[request.action]?.needsApp == true
        if sample.changesNothing {
            guard !opens else {
                throw Found(kind: .sample, what: "it opens something in the app, so its sample is AskActionSample(opening:)")
            }
            let before = try await state()
            let done = try await run(request)
            let after = try await state()
            guard after == before, done.undo == nil else {
                throw Found(
                    kind: .changedSomething,
                    what: "it said “\(done.line)”, and \(after == before ? "kept an undo" : "left \(after) and not \(before)")")
            }
            return
        }
        guard let changeSince = sample.changeSince else {
            guard opens else {
                throw Found(kind: .sample, what: """
                    it runs, so its sample has to say how what it changes could change again, or that it changes \
                    nothing (AskActionSample(changingNothing:))
                    """)
            }
            return
        }

        let before = try await state()
        let undo = try await run(request, finish: sample.finish, from: before, reading: state)
        let outcome = await self.undo(undo)
        let putBack = try await state()
        guard outcome == .undone, putBack == before else {
            throw Found(kind: .notPutBack, what: "undone, which came to \(outcome), it left \(putBack) and not \(before)")
        }
        let again = await self.undo(undo)
        guard again != .undone, try await state() == before else {
            throw Found(kind: .undoneTwice, what: "undone twice, which came to \(again), it left \(try await state())")
        }

        let later = try await run(request, finish: sample.finish, from: before, reading: state)
        let written = try await state()
        try await changeSince()
        let since = try await state()
        guard since != written else { throw Found(kind: .sample, what: "its sample's own change changed nothing the test reads") }
        let late = await self.undo(later)
        guard late != .undone, try await state() == since else {
            throw Found(kind: .overwrote, what: "undone after a later change, which came to \(late), it left \(try await state()) and not \(since)")
        }
    }

    /// Runs the action, or what the sheet it opens does, and returns what takes
    /// it back.
    nonisolated(nonsending) private func run<State: Equatable>(
        _ request: AskActionRequest, finish: (nonisolated(nonsending) @Sendable () async throws -> AskActionDone)?,
        from before: State, reading state: () async throws -> State
    ) async throws -> AskActionUndo {
        let done = if let finish { try await finish() } else { try await run(request) }
        guard try await state() != before else {
            throw Found(kind: .changedNothing, what: "it said “\(done.line)”, and nothing the test reads was changed")
        }
        guard let undo = done.undo else {
            throw Found(kind: .noUndo, what: "it said “\(done.line)”, and kept nothing to undo it with")
        }
        return try JSONDecoder().decode(AskActionUndo.self, from: JSONEncoder().encode(undo))
    }
}
