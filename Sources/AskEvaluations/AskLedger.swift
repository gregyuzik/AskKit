#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import Foundation
import Synchronization

/// What one evaluation has found so far, written down as each question
/// finishes.
///
/// Apple's framework saves a result once every question is in, so a run that
/// is stopped, or that crashes, saves nothing. This keeps a line of JSON for
/// each one that finished (`AskRecord`).
nonisolated final class AskLedger: Sendable {
    /// When the run began.
    let started = Date.now

    /// What is said once in a run.
    enum Notice { case begins, waits }

    private struct State {
        var said: Set<Notice> = []
        var kept = 0
        var file: URL?
        /// Why nothing more is asked.
        var stopped: String?
    }

    private let state = Mutex(State())

    /// True the first time it is asked of `notice`, and never again.
    func isFirst(_ notice: Notice) -> Bool {
        state.withLock { $0.said.insert(notice).inserted }
    }

    /// How many records it has kept.
    var kept: Int { state.withLock { $0.kept } }

    /// Why nothing more is asked, or nil while the run goes on.
    var stopped: String? { state.withLock { $0.stopped } }

    /// Asks nothing more, for `reason`. The first reason stays.
    func stop(_ reason: String) {
        state.withLock { if $0.stopped == nil { $0.stopped = reason } }
    }

    /// Writes `record` at the end of the run's file in `folder`.
    @concurrent func keep(_ record: AskRecord, in folder: URL) async throws {
        var line = try Self.encoder.encode(record)
        line.append(UInt8(ascii: "\n"))
        try state.withLock { state in
            let file = try state.file ?? Self.makeFile(for: record, in: folder)
            state.file = file
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            state.kept += 1
        }
    }

    /// The name of the file a run keeps, without its extension: the
    /// evaluation, the label and when the run began.
    static func fileName(evaluation: String, label: String, started: Date) -> String {
        let time = started.formatted(
            .verbatim(
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)
            )
        )
        return "\(evaluation), \(label), \(time)"
            .components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines)).joined(separator: "-")
    }

    static let fileExtension = "jsonl"

    /// The run's file, and `folder` where it isn't there: both for their owner
    /// alone, since a record holds the prompts and what the app's tools
    /// returned. A folder that is there already keeps its permissions.
    private static func makeFile(for record: AskRecord, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let name = fileName(evaluation: record.evaluation, label: record.label, started: record.started)
        var copy = 1
        while true {
            let file = folder.appending(path: copy == 1 ? "\(name).\(fileExtension)" : "\(name) \(copy).\(fileExtension)")
            do {
                try Data().write(to: file, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path(percentEncoded: false))
                return file
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // Two runs of one label can begin in the same second.
                copy += 1
            }
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    /// What a folder of runs holds, and what of it couldn't be read.
    struct Kept {
        /// In the order their runs began and, within a run, in the order they
        /// finished.
        var records: [AskRecord] = []
        /// The lines that hold no record.
        var unreadLines = 0
        /// The folder or the files that couldn't be read, each with why.
        var unreadFiles: [String] = []
    }

    /// What `folder` holds. One that isn't there holds nothing.
    ///
    /// A line that can't be read is left out and counted: the last line of a
    /// run that was killed can stop half-way through. A file that can't be is
    /// left out and named.
    static func records(in folder: URL) -> Kept {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var kept = Kept()
        func couldNotRead(_ url: URL, _ error: any Error) {
            kept.unreadFiles.append("“\(url.lastPathComponent)” couldn't be read: \(error.localizedDescription)")
        }

        var files: [URL] = []
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return kept
        } catch {
            couldNotRead(folder, error)
        }
        var records: [AskRecord] = []
        for file in files.filter({ $0.pathExtension == fileExtension }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            do {
                for line in try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")) {
                    if let record = try? decoder.decode(AskRecord.self, from: line) {
                        records.append(record)
                    } else {
                        kept.unreadLines += 1
                    }
                }
            } catch {
                couldNotRead(file, error)
            }
        }
        kept.records = records.enumerated().sorted { ($0.element.started, $0.offset) < ($1.element.started, $1.offset) }.map(\.element)
        return kept
    }
}

#endif
