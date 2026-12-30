# Concurrency posture

- **A host needn't share AskKit's posture** (`Package.swift`'s `approachable` and `memorySafe`;
  ARCHITECTURE.md's "Concurrency posture"): its package may keep nonisolated default isolation, or
  leave `NonisolatedNonsendingByDefault` off. So AskCore's public API, and AskActions', states its isolation: actors,
  `nonisolated`, `@Sendable` closures and `Sendable` values.
- **`nonisolated` everywhere public.** Every public enum, struct, protocol and extension in AskCore is
  `nonisolated`, the `AskDomain` defaults extension included, and so is anything internal that runs off
  the main actor: statics read there, and types used there, such as `AskNetworkReachability`. Without it a public type's conformances are the main actor's
  (`InferIsolatedConformances`), and an off-main decode can't use its `Codable`. The exceptions are the
  actors, and `AskModelStatus`, which is `@MainActor @Observable` on purpose.
- **Only one target can catch it.** The other test targets share the posture. `AskCrossPostureTests` has
  no `swiftSettings`, on purpose: it fails to compile when API it calls has lost its `nonisolated`. Add
  each new public type or conformance there, and never give that target settings. SPI
  (`@_spi(AskKitInternal)`) keeps its `nonisolated` spelling too, and `CrossPostureSPITests.swift`
  calls it.
- **A protocol requirement spells its closure's isolation.** `AskModelSeam.withGeneration` takes a
  `nonisolated(nonsending) @Sendable` body, not a plain `@Sendable` one: under
  `NonisolatedNonsendingByDefault` the two are the same type, and for a host without the feature they
  are two. Such a body runs on its caller's actor, so `AppleModelSeam.withGeneration` hands it to a
  `@concurrent` static function, off the seam's own.
- **`@concurrent`.** Under the same feature a `nonisolated async` function runs on its caller's actor,
  not the global executor, so tool bodies and file I/O need `@concurrent`.
- **A closure in a lock goes in an `AskLockedClosure`**, never straight in the `Mutex`: there each read
  wraps it once more, until calling it overflows the stack. The type's comment says how to check whether
  the compiler still does it.
