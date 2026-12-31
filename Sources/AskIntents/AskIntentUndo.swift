public import AskActions
public import Foundation
public import Observation
import os

/// The undo of what the app's intents did, until a window has it.
///
/// **An intent can run with no window.** The system launches the app to run it,
/// and the undo manager it gives the intent then is one that no window has, or
/// there is none ("undoManager", `UndoableIntent`), so the app's Undo would
/// never have what was done. It waits here, and the first window to come in
/// front takes it (`askUndoesIntents(_:)`), as if it had been done there.
///
/// It goes with the process, as every window's undo does.
@MainActor
@Observable
public final class AskIntentUndo {
    /// The app's: `run(_:of:onUndo:)` puts there what no window has.
    public static let shared = AskIntentUndo()

    /// What waits for a window, in the order it was done.
    @ObservationIgnored private var waiting: [AskActionUndoEntry] = []
    /// How many have come to wait so far. One that comes in the turn the others
    /// go is news to a window all the same, where a flag would read true again.
    private(set) var arrivals = 0
    @ObservationIgnored private let windows = NSMapTable<UndoManager, Window>.weakToStrongObjects()

    /// What a window does with an undo that put nothing back.
    private final class Window {
        let onRefusal: @MainActor (AskUndoOutcome) -> Void

        init(_ onRefusal: @escaping @MainActor (AskUndoOutcome) -> Void) { self.onRefusal = onRefusal }
    }

    init() {}

    /// Whether something waits for a window, for the app's own tests: what an
    /// intent did there has no window to go to.
    public var isWaiting: Bool { !waiting.isEmpty }

    /// Puts all that waits on `window`'s undo manager, the last done on top, but
    /// for what has been undone meanwhile.
    ///
    /// `askUndoesIntents(_:)` calls it for a SwiftUI window. An app whose
    /// windows are UIKit's or AppKit's calls it as one comes in front.
    ///
    /// - Parameter onRefusal: Says why an undo put nothing back
    ///   (`AskUndoOutcome.line`). Nil leaves the window what it has.
    public func handOver(to window: UndoManager, onRefusal: (@MainActor (AskUndoOutcome) -> Void)? = nil) {
        if let onRefusal {
            add(window, onRefusal: onRefusal)
        } else if windows.object(forKey: window) == nil {
            add(window) { _ in }
        }
        let entries = waiting
        waiting = []
        for entry in entries where entry.canUndo { entry.register(on: window) }
    }

    /// Tells of a window that is there, by its undo manager: what an intent puts
    /// on that needs no other.
    func add(_ window: UndoManager, onRefusal: @escaping @MainActor (AskUndoOutcome) -> Void) {
        windows.setObject(Window(onRefusal), forKey: window)
    }

    /// Runs `requests` for an intent whose undo manager is `undoManager`.
    @discardableResult
    func run(
        _ requests: [AskActionRequest], of actions: AskActionList, undoManager: UndoManager?,
        onUndo: (@MainActor (AskUndoOutcome) -> Void)?
    ) async throws(AskActionFailure) -> [AskActionDone] {
        try await actions.run(requests, onUndo: { [weak self] outcome, manager in
            onUndo?(outcome)
            if outcome != .undone { self?.say(outcome, in: manager) }
        }, keeping: { keep($0, on: undoManager) })
    }

    private func keep(_ entry: AskActionUndoEntry, on manager: UndoManager?) {
        if let manager {
            entry.register(on: manager)
            guard windows.object(forKey: manager) == nil else { return }
        }
        waiting.append(entry)
        arrivals += 1
    }

    /// Siri can say nothing once `perform()` has returned, but the app is in
    /// front: the undo was asked for there.
    private func say(_ outcome: AskUndoOutcome, in manager: UndoManager?) {
        Logger(subsystem: Bundle.main.bundleIdentifier ?? "AskKit", category: "intent")
            .notice("What an intent did wasn't undone: \(Self.tag(of: outcome), privacy: .public)")
        if let manager { windows.object(forKey: manager)?.onRefusal(outcome) }
    }

    /// Without the app's own line, which can name what the reader has.
    private static func tag(of outcome: AskUndoOutcome) -> String {
        if case .refused = outcome { "refused" } else { String(describing: outcome) }
    }
}
