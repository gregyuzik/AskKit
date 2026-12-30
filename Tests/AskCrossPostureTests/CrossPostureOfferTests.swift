#if canImport(FoundationModels) && !os(tvOS)

import AskCore
import Foundation
import FoundationModels
import Testing

// MARK: - The guide's sample

// docs/ADOPTING.md's "Actions and settings" shows this code, so the two change
// together. Built here with none of the package's settings, as a host's target
// may be.

/// A book on the shelf, as the app keeps it.
nonisolated struct AddedBook: Codable, Equatable {
    var id = UUID()
    var title: String
}

/// The app's own state, where its switch and its Add button write.
@MainActor
final class Shelf {
    static let shared = Shelf()

    private(set) var dailyPick = false
    private(set) var added: [AddedBook] = []

    func setDailyPick(_ on: Bool) {
        dailyPick = on
    }

    func add(_ title: String) -> AddedBook {
        let book = AddedBook(title: title)
        added.append(book)
        return book
    }

    func rename(_ id: UUID, to title: String) {
        guard let index = added.firstIndex(where: { $0.id == id }) else { return }
        added[index].title = title
    }

    /// Takes a book away, unless it isn't there as it is given.
    func remove(_ book: AddedBook) -> Bool {
        guard let index = added.firstIndex(of: book) else { return false }
        added.remove(at: index)
        return true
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
            let said = await context.offer {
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

    func performWithUndo(_ proposal: AskProposal) async throws -> AskPerformed {
        if let change = proposal.payload(as: AskSettingRequest.self) {
            return try await change.applyWithUndo(to: ShelfSettings.all)
        }
        guard let book = proposal.payload(as: NewBook.self) else { throw AskProposalFailure() }
        return AskPerformed("Added", undo: await Shelf.shared.add(book.bookTitle))
    }

    func undo(_ performed: AskPerformed, of proposal: AskProposal) async throws -> String? {
        if let change = proposal.payload(as: AskSettingRequest.self) {
            return try await change.undo(performed, in: ShelfSettings.all)
        }
        guard let added = performed.undo(as: AddedBook.self), await Shelf.shared.remove(added) else {
            throw AskProposalFailure(line: "This was edited since, so it was left as it is.")
        }
        return nil
    }

    // What the guide leaves out.
    typealias SearchArguments = BookQuery

    func overview() async -> AskOverview { .empty }
    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String { "Answer questions about books." }
    func search(_ arguments: BookQuery, context: AskToolContext<Book>) async throws -> String { "" }
}

private struct LineOnlyDomain: AskDomain {
    typealias Row = Book
    typealias SearchArguments = BookQuery

    let brand = LibraryDomain().brand

    func makeTools(_ context: AskToolContext<Book>) -> [any Tool] { [SearchBooks(context: context)] }
    func perform(_ proposal: AskProposal) async throws -> String? { "Added" }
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
        #expect(said == AskProposal.modelReceipt)
        let setting = try #require(await context.collector.turnProposal)
        // One card to an answer: the second tool's is dropped, and it says so.
        #expect(try await add.call(arguments: NewBook(bookTitle: "Gilead")).hasPrefix("This answer already"))
        // A tool that has to know whose card is up reads it here.
        #expect(await context.collector.turnProposal?.id == setting.id)

        #expect(await !Shelf.shared.dailyPick)
        let turnedOn = try await perform(setting, by: domain)
        #expect(turnedOn.hasUndo && turnedOn.line?.isEmpty == false)
        #expect(await Shelf.shared.dailyPick)
        #expect(try await undo(turnedOn, of: setting, by: domain) == nil)
        #expect(await !Shelf.shared.dailyPick)
        // Changed since, it is left as it is.
        await #expect(throws: AskProposalFailure.self) { try await undo(turnedOn, of: setting, by: domain) }
        #expect(await !Shelf.shared.dailyPick)

        let next = self.context()
        let addNext = AddBook(context: next)
        #expect(try await addNext.call(arguments: NewBook(bookTitle: "Gilead")) == AskProposal.modelReceipt)
        let offer = try #require(await next.collector.turnProposal)
        let added = try await perform(offer, by: domain)
        #expect(added.line == "Added")
        #expect(await Shelf.shared.added.map(\.title) == ["Gilead"])
        #expect(try await undo(added, of: offer, by: domain) == nil)
        #expect(await Shelf.shared.added.isEmpty)
        let again = try await perform(offer, by: domain)
        await Shelf.shared.rename(try #require(again.undo(as: AddedBook.self)).id, to: "Home")
        await #expect(throws: AskProposalFailure(line: "This was edited since, so it was left as it is.")) {
            try await undo(again, of: offer, by: domain)
        }
        #expect(await Shelf.shared.added.map(\.title) == ["Home"])
    }

    /// Through the protocol, as AskKit calls them: a method the compiler
    /// doesn't take for the requirement would leave AskKit the default, which
    /// throws.
    @concurrent private func perform(_ proposal: AskProposal, by domain: some AskDomain) async throws -> AskPerformed {
        try await domain.performWithUndo(proposal)
    }

    @concurrent private func undo(_ performed: AskPerformed, of proposal: AskProposal, by domain: some AskDomain) async throws -> String? {
        try await domain.undo(performed, of: proposal)
    }

    /// A domain that writes only `perform(_:)`, as one did before there was
    /// an undo: its line reaches the card, and nothing offers to undo it.
    @Test func aDomainWithNoUndoIsPerformedAsItWas() async throws {
        let proposal = AskProposal(title: "Add Gilead", actionLabel: "Add")
        let performed = try await perform(proposal, by: LineOnlyDomain())
        #expect(performed.line == "Added" && !performed.hasUndo && performed.undo(as: AddedBook.self) == nil)
        await #expect(throws: AskProposalFailure()) { try await undo(performed, of: proposal, by: LineOnlyDomain()) }
    }

    /// The value a change hands back, built and read off any actor.
    @Test func whatAChangeHandsBackIsReadOffAnyActor() {
        let book = AddedBook(title: "Gilead")
        #expect(AskPerformed("Added", undo: book).undo(as: AddedBook.self) == book)
        #expect(AskPerformed(nil).line == nil && !AskPerformed(nil).hasUndo)
    }

    /// Every value of it read, built, encoded and compared synchronously and
    /// off any actor, which a conformance isolated to the main actor refuses.
    @Test func aSettingAndItsRequestAreUsedOffAnyActor() throws {
        let plain = AskSetting(
            id: "sounds", title: "Sounds",
            isOn: { true }, set: { _ in }
        )
        #expect(plain.id == "sounds" && plain.title == "Sounds" && plain.guide == nil && plain.systemImage == "gearshape")
        #expect(plain.refusal == nil)
        let card = try plain.proposal(on: false)
        #expect(card.title == "Sounds" && card.payload(as: AskSettingRequest.self) == AskSettingRequest(setting: "sounds", on: false))

        let request = AskSettingRequest(setting: plain.id, on: false)
        let read = try JSONDecoder().decode(AskSettingRequest.self, from: JSONEncoder().encode(request))
        #expect(read == request && read.setting == "sounds" && !read.on)
    }

    /// Every option given, with closures that suspend and throw, and the
    /// change made by a nonisolated caller.
    @Test func aSettingsClosuresMaySuspendAndThrow() async throws {
        let blocked = AskSetting(
            id: "sync", title: "Sync", guide: "copies between devices", systemImage: "arrow.triangle.2.circlepath",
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
        #expect(try await tool.call(arguments: .init(setting: "sync", on: true)) == AskProposal.modelReceipt)
        // Its own state and check, asked without the tool.
        #expect(await !blocked.isOn())
        #expect(await blocked.refusal?(false) == "Sync can't be turned off here.")
        await #expect(throws: AskProposalFailure(line: "Couldn't turn on.")) {
            try await AskSettingRequest(setting: "sync", on: true).apply(to: [blocked])
        }
    }
}

#endif
