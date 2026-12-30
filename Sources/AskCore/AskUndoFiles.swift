package import Foundation
import os

/// Where an undo value too heavy for its card is kept: a file of its own, in
/// `ask-thread-undo/` beside the thread. The turn holds only the file's name
/// (`AskUndoRecord.kept`).
///
/// **Apart, because of what a chat's file is for.** It is written again whole at
/// every turn, thumb and tap, and read whole at every launch, so a value of a few
/// hundred kilobytes would be paid for at each. Here it is written once, and read
/// if the reader chooses Undo. It is as private as the chat: excluded from backup
/// and under complete file protection, except on a Mac (`AskStoredFile`).
///
/// **A file belongs to the chats that name it.** Nothing else says when one can
/// go, since a chat leaves in more ways than one: deleted, the oldest of a full
/// list, cut to its newest turns, saved by a build that knows of no such file. So
/// `removeUnnamed(_:)` looks through the chats as they are on disk, and takes away what
/// none of them names. It looks for the name in their bytes, since a chat this
/// build can't decode may be read by another.
///
/// Behind no platform gate, like the stores: Foundation alone.
package actor AskUndoFiles {
    /// What a value's file came to.
    nonisolated package enum Found: Sendable, Equatable {
        case value(Data)
        /// There is no such file, and never will be again.
        case gone
        /// There is, and it can't be read now, as on a locked device.
        case unreadable
    }

    /// Over this many bytes as JSON, a value goes in a file: what a proposal may
    /// carry (`AskProposal.maxPayloadBytes`).
    package static var maxBytesInAChat: Int { AskProposal.maxPayloadBytes }

    private let thread: URL?
    private let archive: URL?
    private let folder: URL?
    private let logger: Logger

    /// - Parameters:
    ///   - thread: the thread's file (`AskThreadStore.fileURL`), or nil where
    ///     there is none, and no value is kept.
    ///   - archive: the folder of the earlier chats (`AskThreadArchive.folderURL`).
    package init(beside thread: URL?, archive: URL?, logSubsystem: String? = nil) {
        self.thread = thread
        self.archive = archive
        // By the thread's name: a folder can hold two threads, and one's chats
        // say nothing of the other's values.
        folder = thread.map {
            $0.deletingLastPathComponent()
                .appending(path: $0.deletingPathExtension().lastPathComponent + "-undo", directoryHint: .isDirectory)
        }
        logger = Logger(subsystem: AskBrand.subsystem(logSubsystem), category: "undo")
    }

    /// Keep `value` in a file named `id`, and say whether it is on disk.
    package func keep(_ value: Data, as id: UUID) -> Bool {
        guard let file = file(named: id) else { return false }
        do {
            try AskStoredFile.write(value, to: file, ownFolder: true, logger: logger)
            return true
        } catch {
            logger.error("an undo value could not be written: \(AskStoredFile.tag(for: error), privacy: .public)")
            // A refused backup exclusion leaves the file there, named by nobody.
            try? FileManager.default.removeItem(at: file)
            return false
        }
    }

    /// The value kept as `id`.
    package func value(of id: UUID) -> Found {
        guard let file = file(named: id) else { return .gone }
        do {
            return .value(try AskStoredFile.contents(of: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .gone
        } catch {
            logger.error("an undo value could not be read: \(AskStoredFile.tag(for: error), privacy: .public)")
            return .unreadable
        }
    }

    /// The names of the values kept, or nil where the folder won't list.
    package func names() -> Set<UUID>? {
        guard let folder else { return [] }
        return AskStoredFile.names(in: folder).map { names in
            Set(names.compactMap { $0.hasSuffix(".json") ? UUID(uuidString: String($0.dropLast(".json".count))) : nil })
        }
    }

    /// Remove each value that no chat on disk names, and say whether that could
    /// be settled for all of them: false where a chat wouldn't read, which may
    /// be the one that names a value, or a file wouldn't go.
    ///
    /// - Parameter values: the values to look for, each with whatever else in a
    ///   chat stands for it: the turn that is yet to be written with it.
    package func removeUnnamed(_ values: [UUID: Set<UUID>]) -> Bool {
        guard !values.isEmpty else { return true }
        var unnamed = values
        guard let chats = chatFiles() else {
            logger.error("the Ask chats could not be listed, so no undo value was removed")
            return false
        }
        for chat in chats where !unnamed.isEmpty {
            guard let bytes = try? AskStoredFile.contents(of: chat) else {
                // Gone since it was listed, it names nothing.
                if !FileManager.default.fileExists(atPath: chat.path(percentEncoded: false)) { continue }
                logger.error("an Ask chat could not be read, so no undo value was removed")
                return false
            }
            unnamed = unnamed.filter { value in
                !value.value.union([value.key]).contains { bytes.firstRange(of: Data($0.uuidString.utf8)) != nil }
            }
        }
        return remove(Set(unnamed.keys))
    }

    /// Remove the files of `values`, whatever the chats say, and say whether all
    /// are gone.
    package func remove(_ values: Set<UUID>) -> Bool {
        var allWent = true
        for file in values.compactMap(file(named:)) {
            do {
                try FileManager.default.removeItem(at: file)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // Gone already.
            } catch {
                logger.error("an undo value could not be removed: \(AskStoredFile.tag(for: error), privacy: .public)")
                allWent = false
            }
        }
        return allWent
    }

    /// Every file that can hold a chat: the thread, what is set aside beside it
    /// under its name, and each earlier chat. Nil where a folder won't list.
    private func chatFiles() -> [URL]? {
        guard let thread else { return [] }
        let beside = thread.deletingLastPathComponent(), name = thread.deletingPathExtension().lastPathComponent
        guard let threads = AskStoredFile.names(in: beside)?.filter({ $0.hasPrefix(name) && $0.hasSuffix(".json") }),
              let filed = archive.map({ AskStoredFile.names(in: $0)?.filter { $0.hasSuffix(".json") } }) ?? [] else { return nil }
        return [thread] + threads.filter { $0 != thread.lastPathComponent }.map { beside.appending(path: $0) }
            + filed.compactMap { archive?.appending(path: $0) }
    }

    private func file(named id: UUID) -> URL? { folder?.appending(path: "\(id.uuidString).json") }
}
