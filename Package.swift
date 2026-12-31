// swift-tools-version: 6.4.2
import PackageDescription

// The posture every target here builds under except `AskCrossPostureTests`:
// the Swift 6 language mode with main-actor default isolation, plus all six
// upcoming features this compiler has from Swift 7. Two are what Approachable
// Concurrency adds to Swift 6 (`NonisolatedNonsendingByDefault` and
// `InferIsolatedConformances`); the other four are `MemberImportVisibility`,
// `ExistentialAny`, `InternalImportsByDefault` (an `import` is internal, so a
// file writes `public import` only for a module a public or `@inlinable`
// signature names, and `package import` for one only a `package` signature
// does) and `ImmutableWeakCaptures` (a `weak` capture is a `let`).
// Consumers need not share the posture: AskCore's public API states its
// isolation explicitly (actors, `nonisolated`, `@Sendable` closures, `Sendable`
// values), so a package that leaves `NonisolatedNonsendingByDefault` off still
// compiles against it. A "call to main actor-isolated … in a synchronous
// nonisolated context" in a consumer is an AskCore API bug, not a consumer bug.
let approachable: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("ImmutableWeakCaptures")
]

// AskKit's own code, the libraries and their tests, also builds with strict
// memory safety: each unsafe use is marked `unsafe`, with why it is sound, and
// an unmarked one is a warning the push gate fails on. Not the docs' samples in
// `AskReadmeApproachableTests`: they are a host's code, Xcode's app template
// doesn't turn it on, and their `String(format:)` would take an `unsafe` no
// adopter needs.
let memorySafe: [SwiftSetting] = approachable + [.strictMemorySafety()]

// All five platforms, even though only iOS, macOS and visionOS ever show Ask:
// a host's shared package that builds for tvOS or watchOS still depends on
// AskCore. Every FoundationModels file is
// `#if canImport(FoundationModels) && !os(tvOS)`, with `&& !os(watchOS)` around
// `SystemLanguageModel` (the watch has the framework, not the model) and
// `LanguageModelSession.GenerationError` (unavailable there); every AskUI view
// file is `#if os(iOS) || os(macOS) || os(visionOS)`.
let package = Package(
    name: "AskKit",
    defaultLocalization: "en",
    platforms: [.iOS("27.3"), .macOS("27.3"), .visionOS("27.3"), .tvOS("27.3"), .watchOS("27.3")],
    products: [
        .library(name: "AskActions", targets: ["AskActions"]),
        .library(name: "AskActionsTesting", targets: ["AskActionsTesting"]),
        .library(name: "AskCore", targets: ["AskCore"]),
        .library(name: "AskUI", targets: ["AskUI"]),
        .library(name: "AskIntents", targets: ["AskIntents"]),
        .library(name: "AskEvaluations", targets: ["AskEvaluations"])
    ],
    targets: [
        // What an app can do, with no chat in it: it depends on nothing here,
        // and AskCore depends on it for the card an action is offered on.
        .target(
            name: "AskActions",
            path: "Sources/AskActions",
            resources: [.process("Resources")],
            swiftSettings: memorySafe
        ),
        // Only a test target links it. It imports nothing an app can't launch
        // with, and is apart so that no app ships its own test code.
        .target(
            name: "AskActionsTesting",
            dependencies: ["AskActions"],
            path: "Sources/AskActionsTesting",
            swiftSettings: memorySafe
        ),
        .target(
            name: "AskCore",
            dependencies: ["AskActions"],
            path: "Sources/AskCore",
            resources: [.process("Resources")],
            swiftSettings: memorySafe
        ),
        .target(
            name: "AskUI",
            dependencies: ["AskCore"],
            path: "Sources/AskUI",
            resources: [.process("Resources")],
            swiftSettings: memorySafe
        ),
        // A library of its own, because it links AppIntents: in AskCore, every
        // app and extension that links AskCore would load that framework at
        // launch, and Xcode would extract intents from it in every host's
        // build, whether or not the host has an intent that asks.
        .target(
            name: "AskIntents",
            dependencies: ["AskCore"],
            path: "Sources/AskIntents",
            swiftSettings: memorySafe
        ),
        // Only a test target links it. It imports Apple's Evaluations
        // framework and Swift Testing, which ship beside XCTest in Xcode and
        // not in the system, so an app that linked it wouldn't launch.
        .target(
            name: "AskEvaluations",
            dependencies: ["AskActions", "AskCore"],
            path: "Sources/AskEvaluations",
            swiftSettings: memorySafe
        ),
        .testTarget(
            name: "AskActionsTests",
            dependencies: ["AskActions", "AskActionsTesting"],
            path: "Tests/AskActionsTests",
            swiftSettings: memorySafe
        ),
        .testTarget(
            name: "AskCoreTests",
            dependencies: ["AskActions", "AskCore"],
            path: "Tests/AskCoreTests",
            swiftSettings: memorySafe
        ),
        .testTarget(
            name: "AskUITests",
            dependencies: ["AskActions", "AskUI"],
            path: "Tests/AskUITests",
            swiftSettings: memorySafe
        ),
        .testTarget(
            name: "AskIntentsTests",
            dependencies: ["AskActions", "AskIntents"],
            path: "Tests/AskIntentsTests",
            swiftSettings: memorySafe
        ),
        .testTarget(
            name: "AskEvaluationsTests",
            dependencies: ["AskActions", "AskCore", "AskEvaluations"],
            path: "Tests/AskEvaluationsTests",
            swiftSettings: memorySafe
        ),
        // **No `swiftSettings`, deliberately.** Nonisolated default isolation,
        // none of the upcoming features — the posture a consumer that does not
        // share ours compiles under.
        //
        // Every other target carries the identical approachable posture, so
        // this is the only one that fails to compile when public API it calls
        // loses its explicit isolation. Without it an AskCore change could pass
        // here and fail only in a consumer's build. Giving this target settings
        // stops it testing anything.
        .testTarget(
            name: "AskCrossPostureTests",
            dependencies: ["AskActions", "AskActionsTesting", "AskCore", "AskUI", "AskIntents", "AskEvaluations"],
            path: "Tests/AskCrossPostureTests"
        ),
        // README.md's two samples, docs/ADOPTING.md's and docs/ACTIONS.md's,
        // built and run again under the approachable posture, which a host on Xcode's app template
        // has too (main-actor default isolation,
        // `NonisolatedNonsendingByDefault`), and docs/EVALUATING.md's, built
        // there: it asks a real model, so it runs only when it is asked to. So
        // the code an adopter copies is proven in that posture as well as in
        // none.
        //
        // The folder holds five symlinks to `AskCrossPostureTests`'
        // `ReadmeDomain.swift`, `ReadmeAssistantDomain.swift`,
        // `SpotlightLibrary.swift`, `LibraryAnswers.swift` and
        // `LibraryActions.swift`, so the docs' word-for-word check still
        // compares one file each. SwiftPM reads `sources:` only inside a
        // target's own path, and a target at `Tests/` overlaps every other. A
        // link that stops reaching its file is a warning that names the
        // package, which the push gate fails on.
        //
        // It doesn't prove that the samples need their `nonisolated` or
        // `@concurrent`: with either taken off any one type or `call`, this
        // target and `AskCrossPostureTests` still build and pass. Under Swift
        // 6.4 a type conforming to a `nonisolated` protocol such as `AskRow` is
        // `nonisolated` without the keyword, and a `call` that isn't
        // `@concurrent` still satisfies `Tool`.
        .testTarget(
            name: "AskReadmeApproachableTests",
            dependencies: ["AskActions", "AskActionsTesting", "AskCore", "AskUI", "AskIntents", "AskEvaluations"],
            path: "Tests/AskReadmeApproachableTests",
            swiftSettings: approachable
        )
    ]
)
