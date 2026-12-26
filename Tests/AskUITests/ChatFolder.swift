#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation

@testable import AskUI

// A chat's files in a folder of a test's own, and what the tests of the store
// and its keeper do to them. A folder or a file whose mode refuses a write, or
// a read, stands in for a locked device or a full disk.

/// A private folder holding the thread, with the archive in it, as an
/// app's are: a thread set aside lands beside the thread.
func privateFolder() throws -> (folder: URL, thread: URL, archive: URL) {
    let folder = temporaryLocation("askkit-store-folder")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return (folder, folder.appending(path: "ask-thread.json"), folder.appending(path: "threads", directoryHint: .isDirectory))
}

func setAsideFiles(in folder: URL) -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
    return names.filter { $0.hasPrefix("ask-thread-unreadable-") && $0.hasSuffix(".json") }
        .sorted()
        .map { folder.appending(path: $0) }
}

func earlierEntry(_ question: String, at seconds: TimeInterval = 1_000_000) -> AskThreadEntry<UIRow> {
    AskThreadEntry(
        question: question, text: "Rumours.", answer: .of("Rumours.", tiles: [UIRow("Rumours")]),
        tier: .privateCloud, askedAt: Date(timeIntervalSince1970: seconds)
    )
}

func setMode(_ mode: Int, _ url: URL) throws {
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path(percentEncoded: false))
}

/// Every folder and file under `folder` writable again, so the scratch
/// folder can be removed.
func makeWritable(_ urls: URL...) {
    for url in urls {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false))) ?? []
        for name in names {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: url.appending(path: name).path(percentEncoded: false)
            )
        }
    }
}

func entriesOnDisk(_ url: URL) async -> [String] {
    await AskThreadStore<UIRow>(appDirectory: "unused", url: url).load().entries.map(\.question)
}

func answeringAsker() -> ScriptedAsker {
    ScriptedAsker(.init(events: [.tier(.privateCloud), .answer(.of("Answer."))]))
}

#endif
