import Foundation
import Testing

@testable import AskCore

/// The files undo values are kept in, and whose they are: looked for in the
/// chats as they are on disk, whatever build wrote those.
@Suite(.hangBackstop) struct AskUndoFilesTests {
    /// An app's folder, with a thread and earlier chats in it as text.
    private struct Folder {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "askkit-undo-\(UUID().uuidString)", directoryHint: .isDirectory)
        var thread: URL { root.appending(path: "ask-thread.json") }
        var archive: URL { root.appending(path: "threads", directoryHint: .isDirectory) }
        var undo: URL { root.appending(path: "ask-thread-undo", directoryHint: .isDirectory) }
        var files: AskUndoFiles { AskUndoFiles(beside: thread, archive: archive) }

        func write(_ text: String, to name: String) throws {
            let file = root.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }

        func setMode(_ mode: Int, _ url: URL) throws {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path(percentEncoded: false))
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private let value = Data(#"{"was":"office"}"#.utf8)

    @Test func aValueIsReadBackUntilItIsRemoved() async throws {
        let folder = Folder(), files = folder.files, id = UUID()
        defer { folder.remove() }
        #expect(await files.names() == [])
        #expect(await files.value(of: id) == .gone)
        #expect(await files.keep(value, as: id))
        #expect(await files.names() == [id])
        #expect(await files.value(of: id) == .value(value))
        // Another launch finds it, and another file in the folder is none of its.
        try folder.write("", to: "ask-thread-undo/notes.json")
        #expect(await folder.files.names() == [id])
        #expect(await folder.files.value(of: id) == .value(value))
        #expect(await files.remove([id, UUID()]))
        #expect(await files.names() == [])
        #expect(await files.value(of: id) == .gone)
        #expect(FileManager.default.fileExists(atPath: folder.undo.appending(path: "notes.json").path(percentEncoded: false)))
    }

    /// Wherever a chat can be: the thread, one set aside whole or in part, and
    /// each earlier one, in bytes no build here has to decode.
    @Test(arguments: [
        "ask-thread.json", "ask-thread-unreadable-1.json", "ask-thread-original-1.json", "threads/1.json"
    ]) func aValueAChatNamesStays(chat: String) async throws {
        let folder = Folder(), files = folder.files, named = UUID(), unnamed = UUID(), late = UUID(), turn = UUID()
        defer { folder.remove() }
        for id in [named, unnamed, late] { #expect(await files.keep(value, as: id)) }
        try folder.write("[not a chat: \(named.uuidString) and \(turn.uuidString)", to: chat)
        #expect(await files.removeUnnamed([named: [], unnamed: [UUID()], late: [turn]]))
        #expect(await files.names() == [named, late])
        try FileManager.default.removeItem(at: folder.root.appending(path: chat))
        #expect(await files.removeUnnamed([named: [], late: [turn]]))
        #expect(await files.names() == [])
    }

    /// A chat, or a folder of them, that won't read can be the one that names
    /// a value, so nothing goes.
    @Test(arguments: ["ask-thread.json", "threads/1.json", "threads"]) func whatWontReadLosesNothing(place: String) async throws {
        let folder = Folder(), files = folder.files, id = UUID()
        defer { folder.remove() }
        #expect(await files.keep(value, as: id))
        for chat in ["ask-thread.json", "threads/1.json"] { try folder.write("[]", to: chat) }
        let locked = folder.root.appending(path: place)
        try folder.setMode(0o000, locked)
        #expect(await !files.removeUnnamed([id: []]))
        #expect(await files.names() == [id])
        try folder.setMode(0o755, locked)
        #expect(await files.removeUnnamed([id: []]))
        #expect(await files.names() == [])
    }

    @Test func aValueThatWontReadIsNotGone() async throws {
        let folder = Folder(), files = folder.files, id = UUID()
        defer { folder.remove() }
        #expect(await files.keep(value, as: id))
        let file = folder.undo.appending(path: "\(id.uuidString).json")
        try folder.setMode(0o000, file)
        #expect(await files.value(of: id) == .unreadable)
        try folder.setMode(0o500, folder.undo)
        #expect(await !files.remove([id]))
        #expect(await files.names() == [id])
        #expect(await !files.keep(value, as: UUID()))
        try folder.setMode(0o000, folder.undo)
        #expect(await files.names() == nil)
        try folder.setMode(0o755, folder.undo)
    }

    /// Two threads in one folder keep their values apart, since neither's chats
    /// say anything of the other's.
    @Test func eachThreadHasItsOwn() async throws {
        let folder = Folder(), id = UUID()
        defer { folder.remove() }
        #expect(await folder.files.keep(value, as: id))
        let other = AskUndoFiles(beside: folder.root.appending(path: "work.json"), archive: nil)
        #expect(await other.names() == [])
        #expect(await other.value(of: id) == .gone)
    }

    /// A brand whose folder isn't one keeps no chat, and no value.
    @Test func withNowhereToKeepItNothingIsKept() async {
        let files = AskUndoFiles(beside: nil, archive: nil)
        #expect(await !files.keep(value, as: UUID()))
        #expect(await files.names() == [])
        #expect(await files.removeUnnamed([UUID(): []]))
    }
}
