import AskCore
import Foundation
import Testing

#if os(iOS) || os(macOS) || os(visionOS)
import AskUI
import SwiftUI

/// The two routers a host conforms to open rows and editors, conformed here
/// under the posture a host that doesn't share AskKit's compiles under: no
/// `swiftSettings`, so nonisolated by default (`CrossPostureTests` says why
/// the target has none).
///
/// **Neither class spells `@MainActor`.** Each takes the main actor from the
/// protocol it conforms to, and is `Sendable` with it, so the plain shape a
/// host writes compiles. An action built from one is a value the host can
/// hand anywhere, and is compared off the main actor.
@Suite(.timeLimit(.minutes(1))) struct CrossPostureRouterTests {

    /// What a host's tab builds: an opener for its rows and one for its
    /// editor, from its own routing object, handed to the screen's
    /// environment.
    @MainActor
    @Test func aHostsRoutersOpenWhatTheyAreHandedWithoutThePosture() {
        let routes = CrossPostureRoutes()
        let id = UUID()
        let opener = AskItemOpenAction(routes)
        opener(id)
        opener("an id of another type")
        let proposal = AskProposal(kind: .handOff, title: "Add Kind of Blue", actionLabel: "Add")
        let drafts = AskDraftOpenAction(routes)
        drafts(proposal)
        #expect(routes.pushed == [id])
        #expect(routes.drafted == [proposal])

        let titles = CrossPosturePlainRoutes()
        AskItemOpenAction(titles)("Rumours")
        #expect(titles.opened == ["Rumours"])

        let sheets = CrossPostureSheets()
        let reporting = AskDraftOpenAction(sheets)
        reporting(proposal)
        #expect(sheets.adding?.proposal == proposal && drafts != reporting)

        _ = EmptyView()
            .environment(\.askItemOpener, opener)
            .environment(\.askDraftOpener, drafts)
    }

    /// A host's own test of what its sheet says, through the router it wrote
    /// and a report it made, with no store and no card.
    @MainActor
    @Test func aHostsSheetReportsWithoutThePosture() {
        let (sheets, report) = (CrossPostureSheets(), AskHandOffReport())
        let add = AskProposal(kind: .handOff, title: "Add Kind of Blue", actionLabel: "Add")
        #expect(sheets.open(add, reporting: report) == .willReport)
        #expect(report.outcome == nil)
        sheets.adding?.report.failed("The library couldn't be reached.")
        #expect(report.outcome == .failed("The library couldn't be reached."))
        sheets.adding?.report.finished(AskPerformed("Added.", undo: "none"))
        sheets.adding?.report.cancelled()
        #expect(report.outcome == .confirmed("Added."))
        let page = AskProposal(title: "By year", actionLabel: "Show")
        #expect(sheets.open(page, reporting: AskHandOffReport()) == .opened)
    }

    /// Two actions on one router are one opener, compared where no actor is.
    @Test func anOpenerIsComparedOffTheMainActor() async {
        let (opener, again, other) = await MainActor.run {
            let routes = CrossPostureRoutes()
            return (AskItemOpenAction(routes), AskItemOpenAction(routes), AskItemOpenAction(CrossPostureRoutes()))
        }
        #expect(opener == again)
        #expect(opener != other)
        let (drafts, draftsAgain) = await MainActor.run {
            let routes = CrossPostureRoutes()
            return (AskDraftOpenAction(routes), AskDraftOpenAction(routes))
        }
        #expect(drafts == draftsAgain)
    }

    /// A host's screen that opens items each way AskKit gives it, with tiles
    /// and evidence rows of its own words. Built and never drawn: that its
    /// closures read and write the host's main-actor state is the compiler's
    /// to check.
    @MainActor
    @Test func aHostOpensItemsWithoutThePosture() {
        let routes = CrossPostureRoutes()
        _ = CrossPostureItems(routes: routes, rows: [])
        #expect(AskAccessibility.evidenceRows == "ask.evidence.rows")
    }
}

private struct CrossPostureItem: AskRow {
    let id: UUID
    let displayTitle: String
}

private struct CrossPostureItems: View {
    let routes: CrossPostureRoutes
    let rows: [CrossPostureItem]

    @State private var openItem: UUID?
    @State private var path = NavigationPath()

    var body: some View {
        // An id the host no longer has gives no page.
        tiles.askItemDestination(for: UUID.self) { id in
            if let row = rows.first(where: { $0.id == id }) { Text(verbatim: row.displayTitle) }
        }
        // The open item in the host's hands, closed from its own page.
        tiles.askItemDestination(item: $openItem) { id in
            Button(id.uuidString) { openItem = nil }
        }
        // On the path of a stack the host pushes on too.
        tiles.askItemDestination(for: UUID.self, path: $path) { id in
            NavigationLink(value: rows.count) { Text(verbatim: id.uuidString) }
        }
        // A window, from a closure.
        tiles.askItemOpener(for: UUID.self) { routes.open($0) }
        AskEvidenceRows(rows) { row in
            AskEvidenceRow(row, detail: "1959", opens: !routes.pushed.contains(row.id))
        }
    }

    private var tiles: some View {
        AskTileGrid(rows) { row, _ in
            AskItemLink(id: row.id) { Text(verbatim: row.displayTitle) }
            // In a style of the host's own.
            AskItemLink(id: row.id, style: CrossPosturePress()) { Text(verbatim: row.displayTitle) }
        }
    }
}

/// A host's own answer to a press.
private struct CrossPosturePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 1.05 : 1)
    }
}

/// A host's routing object as the demo's is: observable, and both routers.
@Observable
private final class CrossPostureRoutes: AskItemRouter, AskDraftRouter {
    var pushed: [UUID] = []
    var drafted: [AskProposal] = []

    func open(_ id: UUID) {
        pushed.append(id)
    }

    func open(_ proposal: AskProposal) {
        drafted.append(proposal)
    }
}

/// A host's sheets, which say what came of them, and its pages, which don't.
@Observable
private final class CrossPostureSheets: AskHandOffRouter {
    var adding: Adding?

    struct Adding: Identifiable {
        let proposal: AskProposal
        let report: AskHandOffReport
        var id: UUID { proposal.id }
    }

    func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
        guard proposal.kind == .handOff else { return .opened }
        adding = Adding(proposal: proposal, report: report)
        return .willReport
    }
}

/// The plainest router: a class with the one method.
private final class CrossPosturePlainRoutes: AskItemRouter {
    var opened: [String] = []

    func open(_ id: String) {
        opened.append(id)
    }
}
#endif
