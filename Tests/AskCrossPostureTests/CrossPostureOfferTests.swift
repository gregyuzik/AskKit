#if canImport(FoundationModels) && !os(tvOS)

import AskCore
import Foundation
import FoundationModels
import Testing

// MARK: - The guide's sample

// docs/ADOPTING.md's "Actions and settings" shows this code, so the two change
// together. Built here with none of the package's settings, as a host's target
// may be.

/// The app's own state, where its switch and its Add button write.
@MainActor
final class Shelf {
    static let shared = Shelf()

    private(set) var dailyPick = false
    private(set) var added: [String] = []

    func setDailyPick(_ on: Bool) {
        dailyPick = on
    }

    func add(_ title: String) -> String {
        added.append(title)
        return "Added"
    }
}

@Generable
nonisolated struct NewBook: Codable {
    var bookTitle: String
}

/// `add_book`: offers to put a book on the reader's shelf.
nonisolated struct AddBook: Tool {
    let name = "add_book"
    let description = "Offers to add a book the user names to their shelf."

    let context: AskToolContext<Book>

    @concurrent func call(arguments: NewBook) async throws -> String {
        await context.withToolCall { _ in
            let title = AskPrompt.clamp(arguments.bookTitle, AskPrompt.shortClamp)
            let said = await context.offer(notYet: "\(title) is not on your shelf yet.") {
                try AskProposal(title: "Add \(title)", actionLabel: "Add", payload: NewBook(bookTitle: title))
            }
            return (said, report: nil)
        }
    }
}

nonisolated enum ShelfSettings {
    static let all = [
        AskSetting(
            id: "dailyPick",
            title: String(localized: "Daily Pick"),
            stillOn: "The daily pick is still on.",
            stillOff: "The daily pick is still off.",
            isOn: { Shelf.shared.dailyPick },
            set: { Shelf.shared.setDailyPick($0) }
        )
    ]
}

private struct ShelfDomain: AskDomain {
    let brand = LibraryDomain().brand

    func toolGroups(_ context: AskToolContext<Book>) -> [AskToolGroup] {
        [
            AskToolGroup(tools: [SearchBooks(context: context)]),
            AskToolGroup(conversationOnly: true, tools: [
                AddBook(context: context),
                AskSettingTool(ShelfSettings.all, context: context)
            ])
        ]
    }

    func perform(_ proposal: AskProposal) async throws -> String {
        if let change = proposal.payload(as: AskSettingRequest.self) {
            return try await change.apply(to: ShelfSettings.all)
        }
        guard let book = proposal.payload(as: NewBook.self) else { throw AskProposalFailure() }
        return await Shelf.shared.add(book.bookTitle)
    }

    // What the guide leaves out.
    typealias SearchArguments = BookQuery

    func overview() async -> AskOverview { .empty }
    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String { "Answer questions about books." }
    func search(_ arguments: BookQuery, context: AskToolContext<Book>) async throws -> String { "" }
}

// MARK: - The tests

/// A proposing tool and a settings list as a host without the posture writes
/// them, from the model's call to the reader's yes.
@Suite(.timeLimit(.minutes(1))) struct CrossPostureOfferTests {
    private func context() -> AskToolContext<Book> {
        AskToolContext(collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true)
    }

    /// The one test that writes `Shelf.shared`.
    @Test func theGuidesToolsOfferAndItsDomainPerforms() async throws {
        let domain = ShelfDomain()
        let context = context()
        let tools = domain.toolGroups(context).flatMap(\.tools)
        let change = try #require(tools.compactMap { $0 as? AskSettingTool<Book> }.first)
        let add = try #require(tools.compactMap { $0 as? AddBook }.first)

        let said = try await change.call(arguments: .init(setting: "dailyPick", on: true))
        #expect(said.hasPrefix("The daily pick is still off. Nothing changes until"))
        let setting = try #require(await context.collector.turnProposal)
        // One card to an answer: the second tool's is dropped, and it says so.
        #expect(try await add.call(arguments: NewBook(bookTitle: "Gilead")).hasPrefix("Gilead is not on your shelf yet. This answer already"))
        #expect(await context.collector.turnProposal == setting)

        #expect(await !Shelf.shared.dailyPick)
        #expect(try await !domain.perform(setting).isEmpty)
        #expect(await Shelf.shared.dailyPick)

        let next = self.context()
        let addNext = AddBook(context: next)
        #expect(try await addNext.call(arguments: NewBook(bookTitle: "Gilead")).hasPrefix("Gilead is not on your shelf yet. Nothing changes"))
        #expect(try await domain.perform(#require(await next.collector.turnProposal)) == "Added")
        #expect(await Shelf.shared.added == ["Gilead"])
    }

    /// Every value of it read, built, encoded and compared synchronously and
    /// off any actor, which a conformance isolated to the main actor refuses.
    @Test func aSettingAndItsRequestAreUsedOffAnyActor() throws {
        let plain = AskSetting(
            id: "sounds", title: "Sounds", stillOn: "Sounds are still on.", stillOff: "Sounds are still off.",
            isOn: { true }, set: { _ in }
        )
        #expect(plain.id == "sounds" && plain.title == "Sounds" && plain.guide == nil && plain.systemImage == "gearshape")
        #expect(plain.stillOn == "Sounds are still on." && plain.stillOff == "Sounds are still off.")

        let request = AskSettingRequest(setting: plain.id, on: false)
        let read = try JSONDecoder().decode(AskSettingRequest.self, from: JSONEncoder().encode(request))
        #expect(read == request && read.setting == "sounds" && !read.on)
    }

    /// Every option given, with closures that suspend and throw, and the
    /// change made by a nonisolated caller.
    @Test func aSettingsClosuresMaySuspendAndThrow() async throws {
        let blocked = AskSetting(
            id: "sync", title: "Sync", guide: "copies between devices", systemImage: "arrow.triangle.2.circlepath",
            stillOn: "Sync is still on.", stillOff: "Sync is still off.",
            isOn: { await Task.yield(); return false },
            set: { on in
                await Task.yield()
                throw AskProposalFailure(line: on ? "Couldn't turn on." : nil)
            },
            refusal: { on in
                await Task.yield()
                return on ? nil : "Sync can't be turned off here."
            }
        )
        let tool = AskSettingTool([blocked], context: context(), description: "Offers to turn sync on or off.")
        #expect(tool.name == "change_setting" && tool.description == "Offers to turn sync on or off.")
        #expect(try await tool.call(arguments: .init(setting: "sync", on: false)) == "Sync can't be turned off here.")
        #expect(try await tool.call(arguments: .init(setting: "sync", on: true)).hasPrefix("Sync is still off."))
        await #expect(throws: AskProposalFailure(line: "Couldn't turn on.")) {
            try await AskSettingRequest(setting: "sync", on: true).apply(to: [blocked])
        }
    }
}

#endif
