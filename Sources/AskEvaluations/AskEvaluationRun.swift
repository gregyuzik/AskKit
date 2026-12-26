#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import Foundation

/// How one run of an evaluation goes: its label, how often it asks, which
/// questions, and where it keeps what it finds.
///
/// An evaluation reads it from the environment unless you give it one, so a
/// command says what to run and the tests stay as they are:
///
///     ASK_EVAL=main ASK_EVAL_RUNS=5 swift test --filter LibraryAnswers
///
/// | Variable | What it does |
/// |---|---|
/// | `ASK_EVAL` | The label. Without it nothing is asked. |
/// | `ASK_EVAL_RUNS` | How many times each question is asked. 1 without it. |
/// | `ASK_EVAL_ONLY` | The ids or groups to ask, with commas between them. One with a comma of its own is written as it is. |
/// | `ASK_EVAL_HELD_OUT` | `1` asks the held-out questions, and no others. |
/// | `ASK_EVAL_OUT` | The folder the results are kept in. |
///
/// In Xcode, set them in the test plan.
nonisolated public struct AskEvaluationRun: Sendable {
    /// What a report calls the run, such as "main" or "short guide". It names
    /// the wording being measured, so give a changed wording a new one. Nil
    /// when no run was asked for.
    public var label: String?
    /// How many times each question is asked. The model doesn't answer the
    /// same way twice, so one asking says little: a question it gets right
    /// four times in five looks right, or wrong, by luck. Never fewer than 1.
    public var runs: Int { didSet { runs = max(1, runs) } }
    /// The ids or groups of the only samples to ask, or empty for all.
    public var only: [String]
    /// Whether the held-out samples are asked, in place of the rest
    /// (`AskSample.isHeldOut`).
    public var asksHeldOut: Bool
    /// Where each question's record is kept as it finishes, in a file of the
    /// run's own.
    public var folder: URL

    /// A run with each part as given. `folder` is `AskEvaluations` in the
    /// caches folder unless you name one.
    public init(
        label: String?, runs: Int = 1, only: [String] = [], asksHeldOut: Bool = false, folder: URL? = nil
    ) {
        self.label = label
        self.runs = max(1, runs)
        self.only = only
        self.asksHeldOut = asksHeldOut
        self.folder = folder ?? .cachesDirectory.appending(path: "AskEvaluations", directoryHint: .isDirectory)
    }

    /// The run `environment` asks for.
    public init(environment: [String: String]) {
        func value(_ name: String) -> String? {
            let value = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.flatMap { $0.isEmpty || $0 == "0" ? nil : $0 }
        }
        self.init(
            label: value("ASK_EVAL"),
            runs: value("ASK_EVAL_RUNS").flatMap(Int.init) ?? 1,
            only: value("ASK_EVAL_ONLY").map(Self.names) ?? [],
            asksHeldOut: value("ASK_EVAL_HELD_OUT") != nil,
            folder: value("ASK_EVAL_OUT").map { URL(filePath: ($0 as NSString).expandingTildeInPath, directoryHint: .isDirectory) }
        )
    }

    /// The names in a list with commas between them.
    private static func names(in list: String) -> [String] {
        list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Whether the run asks `sample`: held out or not as `asksHeldOut` says,
    /// and named in `only`, by its id or its group, where that names any.
    ///
    /// An id is the sample's question unless the test gives another, so it can
    /// hold a comma, which the environment's list was split on. It is named
    /// there when all its parts are, one after another.
    func asks(_ sample: AskSample) -> Bool {
        guard sample.isHeldOut == asksHeldOut else { return false }
        return only.isEmpty || [sample.id, sample.group].compactMap(\.self).contains { name in
            let parts = Self.names(in: name)
            return only.contains(name) || (!parts.isEmpty && only.contains(parts))
        }
    }

    /// The run this process's environment asks for.
    public static let current = AskEvaluationRun(environment: ProcessInfo.processInfo.environment)

    /// The label, or a name for a run that was started without one.
    var name: String { label ?? "no label" }
}

#endif
