/// A closure as a lock keeps it: `Mutex<AskLockedClosure<…>>`, never a
/// `Mutex` of the closure itself, or of an optional or a tuple with one in it.
///
/// **There, reading the closure changes it.** `withLock` hands its body the
/// value `inout`, as a generic `Value`, and Swift calls a closure one way
/// where its type is known and another where it is generic. So it converts the
/// closure on the way in and back on the way out, a wrapper each time, and
/// writes the result back even where the body only read it. Each read leaves
/// two more frames to every later call, 80 bytes of stack in an optimized
/// build and 96 in a debug one, until a call overflows: after between 5,000
/// and 8,000 reads on a 512 KB thread. An `OSAllocatedUnfairLock` does the
/// same. A struct crosses as it is, its closure untouched.
///
/// Swift's issue is swiftlang/swift#54724, and swiftlang/swift#91770 would
/// mend the read. To see whether this is still needed, put a closure straight
/// in its `Mutex` again, as in `AskInferenceHold`: while it is,
/// `AskLockedClosureTests` fails.
nonisolated struct AskLockedClosure<Closure: Sendable>: Sendable {
    var closure: Closure

    init(_ closure: Closure) {
        self.closure = closure
    }
}
