#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskCore
import Darwin
import Evaluations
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

    /// Where the shared file is: on the Mac itself from a simulator, in the
    /// account's own home from any other process that can reach it, and in the
    /// container from a sandboxed one.
    @Test func theSharedFileIsWhereEveryProcessFindsIt() {
        let simulator = AskEvaluationLock.sharedFolder(in: ["SIMULATOR_HOST_HOME": "/Users/reader"])
        #expect(simulator.path(percentEncoded: false).hasPrefix("/Users/reader/Library/Caches"))
        #expect(AskEvaluationLock.sharedFolder(in: ["APP_SANDBOX_CONTAINER_ID": "dev.askkit.demo"]) == .cachesDirectory)
        #if os(macOS)
        // Not from `CFFIXED_USER_HOME` or `HOME`, which a script can set.
        let home = unsafe String(cString: getpwuid(getuid()).pointee.pw_dir)
        #expect(AskEvaluationLock.sharedFolder(in: [:]).path(percentEncoded: false).hasPrefix("\(home)/Library/Caches"))
        #endif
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

    /// The domain is made once the lock is the sample's, and not while it
    /// waits: an app's domains can share a library that isn't safe to open
    /// twice at once, and the process it waits for can have it open.
    @Test func theDomainIsMadeUnderTheLock() async throws {
        let lock = lock
        let sample = AskSample("How many books do I own?", expecting: AskExpectation(says: ["4"]))
        let seam = ScriptedSeam(status: AskModelStatus()) { _ in .reading("You own 4 books.") }
        let made = Mutex(0)
        var evaluation = AskEvaluation("Shelf", samples: [sample], run: AskEvaluationRun(label: "test", folder: folder.url)) { _ in
            made.withLock { $0 += 1 }
            return ShelfDomain()
        }
        let (lines, said) = AsyncStream<String>.makeStream()
        evaluation.seam = { seam }
        evaluation.lock = lock
        evaluation.output = { said.yield($0) }
        let asking = try await lock.withLock { [evaluation] in
            let asking = Task { try await evaluation.subject(from: sample).value }
            for await line in lines where line.contains("waiting") { break }
            #expect(made.withLock { $0 } == 0)
            return asking
        }
        #expect(try await asking.value.turns.first?.isRight == true)
        #expect(made.withLock { $0 } == 1)
    }

    /// A sample that waited while another stopped the run asks nothing.
    @Test func aSampleThatWaitedIsntAskedOnceTheRunHasStopped() async throws {
        let lock = lock
        let sample = AskSample("How many books do I own?", mode: .standalone, expecting: AskExpectation())
        // Its instructions name a tool it doesn't have, which stops the run.
        var scripted = try await Scripted([sample], domain: ShelfDomain(namesAMissingTool: true)) { _ in .reading("You own 4 books.") }
        scripted.evaluation.lock = lock
        let (starts, started) = AsyncStream<Void>.makeStream()
        scripted.evaluation.around = { _, ask in
            started.yield()
            try await ask()
        }
        let evaluation = scripted.evaluation
        try await withKnownIssue {
            let both = try await lock.withLock {
                let both = (1...2).map { _ in Task { _ = try await evaluation.subject(from: sample) } }
                // Each has started, and finds the file locked.
                for await _ in starts.prefix(2) {}
                return both
            }
            for asking in both {
                await #expect(throws: AskEvaluationStopped.self) { try await asking.value }
            }
        } matching: { $0.comments.contains { $0.rawValue.contains("lend_book") } }
        #expect(scripted.seam.requests.count == 1)
    }

    /// A run keeps the lock from one sample to the next, and gives it back at
    /// its end.
    @Test func aRunKeepsItBetweenSamples() async throws {
        let turns = AskLockTurns(length: .seconds(600))
        turns.begin()
        for _ in 1...2 {
            try await turns.withLock(lock, onWait: { Issue.record("a run waited for itself") }, {})
            #expect(!isFree())
        }
        turns.end()
        #expect(isFree())
    }

    /// Once its time is up it lets others in, between two samples.
    @Test func aRunLetsOthersIn() async throws {
        let turns = AskLockTurns(length: .zero)
        turns.begin()
        try await turns.withLock(lock, onWait: {}, {})
        #expect(isFree())
        turns.end()
    }

    /// With no run to end, nothing would give the lock back, so it isn't kept.
    @Test func aSampleOnItsOwnGivesItBack() async throws {
        let turns = AskLockTurns(length: .seconds(600))
        try await turns.withLock(lock, onWait: {}, {})
        #expect(isFree())
    }

    /// Two samples asked at once still go one after the other, and the first
    /// doesn't keep the lock the second waits for: nothing else would give it
    /// back before the run ends, and the run waits for the second.
    @Test func aKeptLockIsUsedOnceAtATime() async throws {
        let turns = AskLockTurns(length: .seconds(600))
        let lock = lock
        let (waits, waiting) = AsyncStream<Void>.makeStream()
        let order = Mutex<[String]>([])
        turns.begin()
        try await turns.withLock(lock, onWait: {}, {})
        let second = try await turns.withLock(lock, onWait: {}, {
            let second = Task.detached {
                try await turns.withLock(lock, onWait: { waiting.yield() }, { order.withLock { $0.append("second") } })
            }
            for await _ in waits { break }
            order.withLock { $0.append("first") }
            return second
        })
        // Cancelled with the test, so a lock that is never given back fails
        // at the time limit and doesn't hang the run.
        try await withTaskCancellationHandler { try await second.value } onCancel: { second.cancel() }
        #expect(order.withLock { $0 } == ["first", "second"])
        turns.end()
        #expect(isFree())
    }

    /// Whether somebody else could have the lock now. It asks without waiting,
    /// so no wait is left behind to take the lock later.
    private func isFree() -> Bool {
        // `unsafe`: the path is read as a C string, which lives as long as the
        // call.
        let file = unsafe open(lock.file.path(percentEncoded: false), O_RDWR | O_CLOEXEC)
        defer { close(file) }
        return flock(file, LOCK_EX | LOCK_NB) == 0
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
