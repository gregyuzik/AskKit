#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import Foundation
import Synchronization
import Testing

@testable import AskEvaluations

/// One holder at a time, whichever process it is in.
@Suite(.timeLimit(.minutes(1))) struct AskEvaluationLockTests {
    private let folder = TestFolder()
    private var lock: AskEvaluationLock { AskEvaluationLock(file: folder.url.appending(path: "locks/one.lock")) }

    /// A second caller in this process waits for the first, and goes in once
    /// it is done.
    @Test func oneCallerAtATime() async throws {
        let order = Mutex<[String]>([])
        let (waits, waiting) = AsyncStream<Void>.makeStream()
        let lock = lock
        let second = try await lock.withLock {
            let second = Task.detached {
                try await lock.withLock(onWait: { waiting.yield() }, { order.withLock { $0.append("second") } })
            }
            // The second has found the file locked.
            for await _ in waits { break }
            order.withLock { $0.append("first") }
            return second
        }
        try await second.value
        #expect(order.withLock { $0 } == ["first", "second"])
    }

    /// What a holder throws comes back, and the lock is free again.
    @Test func aHolderThatThrowsGivesItBack() async throws {
        let lock = lock
        await #expect(throws: ScriptError.self) { try await lock.withLock { throw ScriptError(what: "stopped") } }
        var waited = false
        try await lock.withLock(onWait: { waited = true }, {})
        #expect(!waited)
    }

    /// Cancelling a caller ends its wait, and the lock it gave up on goes to
    /// the next.
    @Test func aCancelledWaitEnds() async throws {
        let lock = lock
        let (waits, waiting) = AsyncStream<Void>.makeStream()
        try await lock.withLock {
            let second = Task.detached { try await lock.withLock(onWait: { waiting.yield() }, { true }) }
            for await _ in waits { break }
            second.cancel()
            await #expect(throws: CancellationError.self) { try await second.value }
        }
        try await lock.withLock {}
    }

    /// The file every evaluation shares, in the caches folder the apps'
    /// scripts lock it in.
    @Test func theSharedFileIsTheOneTheScriptsLock() {
        let path = AskEvaluationLock.shared.file.path(percentEncoded: false)
        #expect(path.hasSuffix("/Library/Caches/ask-live-eval.lock"))
        if let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] {
            #expect(path == "\(home)/Library/Caches/ask-live-eval.lock")
        }
    }

    /// An evaluation asks nothing while somebody else has the lock, and says
    /// that it waits.
    @Test func aSampleWaitsForTheLock() async throws {
        let lock = lock
        let sample = AskSample("How many books do I own?", expecting: AskExpectation(says: ["4"]))
        var scripted = try await Scripted([sample]) { _ in .reading("You own 4 books.") }
        let (lines, said) = AsyncStream<String>.makeStream()
        scripted.evaluation.lock = lock
        scripted.evaluation.output = { said.yield($0) }
        let asking = try await lock.withLock { [scripted] in
            let asking = Task { try await scripted.record(of: sample) }
            for await line in lines where line.contains("waiting, since another evaluation has the on-device model") { break }
            #expect(scripted.seam.requests.isEmpty)
            return asking
        }
        #expect(try await asking.value.turns.first?.isRight == true)
        #expect(scripted.seam.requests.count == 1)
    }

    #if os(macOS)
    /// `lockf(1)` holding the file keeps this process out until it ends.
    @Test(arguments: [["-k"], []]) func lockfKeepsUsOut(options: [String]) async throws {
        let lock = lock
        try await lock.withLock {}
        // It says when it has the lock, and holds it until it is told to end.
        let holder = try Command("/usr/bin/lockf", options + [lock.file.path(percentEncoded: false), "/bin/sh", "-c", "echo held; read done; true"])
        #expect(try holder.line() == "held")

        var order: [String] = []
        try await lock.withLock(onWait: {
            order.append("waited")
            holder.finish()
        }, {
            order.append("in")
        })
        #expect(order == ["waited", "in"])
        #expect(holder.status() == 0)
        // Without `-k` it deletes the file as it ends. The lock is then on the
        // file that took its place, the one the next process locks.
        #expect(FileManager.default.fileExists(atPath: lock.file.path(percentEncoded: false)))
    }

    /// And this process holding it keeps `lockf(1)` out: asked not to wait, it
    /// gives up with its own status for that, 75.
    @Test func weKeepLockfOut() async throws {
        let lock = lock
        func lockf() throws -> Int32 {
            try Command("/usr/bin/lockf", ["-k", "-s", "-t", "0", lock.file.path(percentEncoded: false), "/usr/bin/true"]).status()
        }
        let whileHeld = try await lock.withLock { try lockf() }
        #expect(whileHeld == 75)
        #expect(try lockf() == 0)
    }

    /// A program a test runs, talks to and waits for.
    private final class Command: Sendable {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()

        init(_ path: String, _ arguments: [String]) throws {
            process.executableURL = URL(filePath: path)
            process.arguments = arguments
            process.standardInput = input
            process.standardOutput = output
            try process.run()
        }

        /// The first thing it writes.
        func line() throws -> String {
            try String(data: output.fileHandleForReading.availableData, encoding: .utf8).orThrow("not text")
                .trimmingCharacters(in: .newlines)
        }

        /// Lets it end.
        func finish() { try? input.fileHandleForWriting.close() }

        func status() -> Int32 {
            process.waitUntilExit()
            return process.terminationStatus
        }
    }
    #endif
}

#endif
