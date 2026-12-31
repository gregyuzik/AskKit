public import Foundation
import os

/// What an action did: the line to say, and what takes it back.
nonisolated public struct AskActionDone: Sendable, Equatable {
    /// What was done, in the reader's language.
    public let line: String
    /// What takes it back (`AskActionList.undo(_:)`), or nil where nothing was
    /// changed.
    public let undo: AskActionUndo?

    /// What a sheet did that there is nothing to undo of. One with something
    /// to undo says `AskAction.done(_:undo:)`.
    public init(_ line: String) {
        self.line = line
        undo = nil
    }

    init(_ line: String, undo: some Encodable, of action: String) {
        self.line = line
        self.undo = AskActionUndo(undo, of: action)
    }
}

/// What takes a change back: the app's own value, and the id of the action
/// that made it.
///
/// It can be saved, and used weeks later, in a newer version of the app
/// (`AskActionList.undo(_:)`).
nonisolated public struct AskActionUndo: Codable, Sendable, Hashable {
    /// The most the app's value may weigh as JSON, 8 MiB: every thing a change
    /// to a whole library made, or what a deleted thing held. An undo manager
    /// keeps it in memory, and AskKit's chats keep a heavy one in a file of its
    /// own, away from the card.
    public static var maxBytes: Int { 8 << 20 }

    /// The id of the action that made the change.
    public let action: String
    /// The app's value, as JSON.
    public let value: Data

    /// An undo kept in two parts, put together again.
    public init(action: String, value: Data) {
        self.action = action
        self.value = value
    }

    /// Nil where the value can't be kept. The change is made by now, and an
    /// error would say that it wasn't, so it is left without its undo and
    /// logged as a fault: it is a mistake in the app's type.
    init?(_ undo: some Encodable, of action: String) {
        do {
            let value = try JSONEncoder().encode(undo)
            guard value.count <= Self.maxBytes else {
                Logger.actions.fault("\(action, privacy: .public) can't be undone: \(value.count) bytes to keep, over \(Self.maxBytes)")
                return nil
            }
            self.init(action: action, value: value)
        } catch {
            Logger.actions.fault("\(action, privacy: .public) can't be undone: its undo value doesn't encode")
            return nil
        }
    }

    func value<Value: Decodable>(as type: Value.Type) -> Value? { try? JSONDecoder().decode(type, from: value) }
}

nonisolated extension Logger {
    static let actions = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AskKit", category: "actions")
}

/// Why an action wasn't done, with the line to say.
///
/// Thrown by `AskActionList.run(_:)`, and by an action's own work for a line of
/// the app's: `throw AskActionFailure("There's no room on that shelf.")`.
///
/// Siri and Shortcuts say the line where an App Intent lets it go on out of
/// `perform()`.
nonisolated public struct AskActionFailure: LocalizedError, CustomLocalizedStringResourceConvertible, Sendable, Equatable {
    /// What kept an action from being done.
    ///
    /// **Open** (`@nonexhaustive`): a later version may add a case, so a
    /// `switch` over it takes `@unknown default`.
    @nonexhaustive
    nonisolated public enum Reason: Sendable, Equatable {
        /// The action's own check says it can't be done now.
        case refused
        /// The work went wrong.
        case failed
        /// The list has no action with the request's id, as for one saved
        /// before the app dropped it.
        case unknown
        /// The action can't be run with what the request holds.
        case unreadable
        /// The action opens a sheet or a page, which only a screen can do
        /// (`AskAnyAction.opens`).
        case opens
    }

    public let reason: Reason
    /// What to say, in the reader's language.
    public let line: String

    /// A failure of the app's own, saying `line`.
    public init(_ line: String) {
        self.init(.failed, line: line)
    }

    /// A failure the app has nothing to say about: "That didn't work".
    public init() {
        self.init(.failed)
    }

    init(_ reason: Reason, line: String? = nil) {
        self.reason = reason
        self.line = line ?? (reason == .unknown || reason == .unreadable ? AskActionWords.unknown : AskActionWords.failed)
    }

    /// `error`, thrown by the work of `action`. Only an error made to be read
    /// is said: any other's description is written for a log, and can quote the
    /// reader's own data, so the log has its domain and code alone.
    init(_ error: any Error, from action: String) {
        if let error = error as? AskActionFailure {
            self = error
        } else {
            let error = error as NSError
            Logger.actions.error("\(action, privacy: .public) failed: \(error.domain, privacy: .public)#\(error.code)")
            self.init(.failed)
        }
    }

    public var errorDescription: String? { line }

    /// The line as App Intents takes it: said as it is, and never looked up.
    public var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: line) }
}

/// The library's own few lines, for what has no words of the app's.
package nonisolated enum AskActionWords {
    package static var ok: String {
        String(localized: "OK", bundle: #bundle,
               comment: "The one button of an alert that says why an Undo put nothing back. The system's own word for it.")
    }

    package static var cancel: String {
        String(localized: "Cancel", bundle: #bundle,
               comment: "The button that says no, when Siri or Shortcuts asks whether to do what a shortcut was set up to do, such as moving things to the trash. The system's own word for it.")
    }

    static var failed: String {
        String(localized: "That didn't work", bundle: #bundle,
               comment: "Said when the app could not do something the reader asked it to do, and nothing more is known. Shown on a card or a message, or said by Siri.")
    }

    static var unknown: String {
        String(localized: "This app can no longer do that.", bundle: #bundle,
               comment: "Said when the reader asks for something an older version of the app offered, or to undo it, and this version no longer has it. Shown on a card or a message, or said by Siri.")
    }

    static var changedSince: String {
        String(localized: "This was changed since, so it was left as it is.", bundle: #bundle,
               comment: "Said when the reader chose Undo on a change the app made, and what it changed has been changed again since then, so Undo did nothing. “This” is whatever was changed: a book, a setting, a note.")
    }

    static var gone: String {
        String(localized: "This is no longer here, so nothing was put back.", bundle: #bundle,
               comment: "Said when the reader chose Undo on a change the app made, and the thing it changed has since been deleted for good, so Undo did nothing. “This” is whatever was changed: a book, a note.")
    }

    static var notSaved: String {
        String(localized: "This couldn't be saved, so nothing was put back.", bundle: #bundle,
               comment: "Said when the reader chose Undo on a change the app made, and putting it back could not be saved, so Undo did nothing and can be tried again.")
    }
}
