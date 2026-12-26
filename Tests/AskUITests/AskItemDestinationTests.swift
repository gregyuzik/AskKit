#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// What the modifiers hand the views inside them, noted as each is drawn.
@MainActor private final class Seen {
    /// The opener of every pass that drew a tile.
    var openers: [AskItemOpenAction?] = []
    /// Whether the screen was told a page is over it, at every pass that drew
    /// it.
    var pushed: [Bool] = []

    /// A tap on a tile, or on a line of text with no `tile`.
    func tap(_ id: some Hashable, from tile: Namespace.ID? = nil) {
        openers.last??.open(id, from: tile)
    }
}

/// A tile as AskKit and a host draw one: it reads the opener and nothing else.
private struct Tile: View {
    let seen: Seen
    @Environment(\.askItemOpener) private var opener

    var body: some View {
        seen.openers.append(opener)
        return Color.clear
    }
}

/// The screen's part: whether a page is over it, with a tile inside.
private struct Screen: View {
    let seen: Seen
    @Environment(\.askItemDestinationIsPushed) private var isPushed

    var body: some View {
        seen.pushed.append(isPushed)
        return Tile(seen: seen)
    }
}

/// One view drawn over and over, its state living on between passes, as a
/// screen's does.
@MainActor private final class Drawing<Content: View> {
    private let renderer: ImageRenderer<Content>
    private let content: () -> Content

    init(@ViewBuilder _ content: @escaping () -> Content) {
        self.content = content
        renderer = ImageRenderer(content: content())
        _ = renderer.cgImage
    }

    /// Another pass of the host's body, with closures of its own.
    func drawAgain() {
        renderer.content = content()
        _ = renderer.cgImage
    }
}

/// The host's state, as a view of its own would keep it.
@MainActor @Observable private final class Host {
    var item: String?
    /// A page that stands for no item, such as a chart of a year.
    var year: Int?
    var path = NavigationPath()
    /// The items the host still has.
    var items: Set<String> = ["Rumours", "Blue"]
}

/// `askItemDestination`: what a tap pushes, and what the screen hears of it.
///
/// No page is drawn here, since a `NavigationStack` needs a window. The demo's
/// UI tests open them.
@Suite("An item's page", .hangBackstop) @MainActor struct AskItemDestinationTests {

    private func drawing(_ host: Host, _ seen: Seen) -> Drawing<some View> {
        Drawing {
            Screen(seen: seen).askItemDestination(item: Binding { host.item } set: { host.item = $0 }) { id in
                if host.items.contains(id) { Text(verbatim: id) }
            }
        }
    }

    /// A chat saved before can name an item deleted since. Pushed, it would be
    /// an empty page.
    @Test func anItemTheHostNoLongerHasOpensNothing() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        seen.tap("Gone")
        drawing.drawAgain()
        #expect(host.item == nil)
        #expect(seen.pushed.allSatisfy { !$0 })
    }

    /// Asked at the tap, not when the screen was last drawn.
    @Test func anItemDeletedSinceTheLastPassOpensNothing() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        host.items = []
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(host.item == nil)
        #expect(seen.pushed.allSatisfy { !$0 })
    }

    /// A tap asks the closure of the newest pass. A host's closure can hold a
    /// value it read in its body, and the first pass's would be out of date.
    @Test func aTapAsksTheNewestPassForThePage() {
        let host = Host()
        host.items = []
        let seen = Seen()
        let drawing = Drawing {
            let items = host.items
            Screen(seen: seen).askItemDestination(item: Binding { host.item } set: { host.item = $0 }) { id in
                if items.contains(id) { Text(verbatim: id) }
            }
        }
        host.items = ["Rumours"]
        drawing.drawAgain()
        seen.tap("Rumours")
        #expect(host.item == "Rumours")
    }

    /// The hang: a long page under a large title never finishes its first
    /// layout when it's pushed while the navigation bar is minimized, so the
    /// screen has to hear of every push.
    @Test func theScreenHearsOfAPageAndOfItsGoing() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        #expect(seen.pushed == [false])
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(host.item == "Rumours")
        #expect(seen.pushed.last == true)
        host.item = nil
        drawing.drawAgain()
        drawing.drawAgain()
        #expect(seen.pushed.last == false, "the host took the reader back to the thread")
    }

    @Test func theHostOpensAnItemItself() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        host.item = "Blue"
        drawing.drawAgain()
        drawing.drawAgain()
        #expect(host.item == "Blue")
        #expect(seen.pushed.last == true)
    }

    /// The host's own opening is checked as a tap is, and its value says what
    /// came of it.
    @Test func anItemTheHostOpensAndNoLongerHasIsRefused() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        host.item = "Gone"
        drawing.drawAgain()
        drawing.drawAgain()
        #expect(host.item == nil)
        #expect(seen.pushed.allSatisfy { !$0 })
    }

    @Test func anIdOfAnotherTypeOpensNothing() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        seen.tap(UUID())
        drawing.drawAgain()
        #expect(host.item == nil)
        #expect(seen.pushed.allSatisfy { !$0 })
    }

    /// The host keeps nothing in the plain form, and hears nothing.
    @Test func theOpenItemCanBeAskKitsToKeep() {
        let seen = Seen()
        let drawing = Drawing {
            Screen(seen: seen).askItemDestination(for: String.self) { id in
                if id == "Rumours" { Text(verbatim: id) }
            }
        }
        seen.tap("Gone")
        drawing.drawAgain()
        #expect(seen.pushed.last == false)
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(seen.pushed.last == true)
    }

    /// **A tap draws no tile again.** Each pass of the host's body brings a
    /// new closure, and an opener holding one would never equal the last, so
    /// every bank in the thread would be drawn on every pass.
    @Test func theOpenerIsTheSameOnEveryPassAndATapDrawsNoTile() throws {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        let opener = try #require(seen.openers.first)
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(seen.pushed == [false, true], "the screen heard of the push")
        #expect(seen.openers == [opener], "and its tile was not drawn for it")
    }

    /// A page of the host's own goes through the same modifier, outside the
    /// items'. The screen hears of either page, and its tiles still open
    /// items.
    @Test func aPageThatIsNoItemCoversTheScreenToo() {
        let host = Host()
        let seen = Seen()
        let drawing = Drawing {
            Screen(seen: seen)
                .askItemDestination(item: Binding { host.item } set: { host.item = $0 }) { id in
                    if host.items.contains(id) { Text(verbatim: id) }
                }
                .askItemDestination(item: Binding { host.year } set: { host.year = $0 }) { Text(verbatim: "\($0)") }
        }
        host.year = 1977
        drawing.drawAgain()
        drawing.drawAgain()
        #expect(seen.pushed.last == true)
        host.year = nil
        drawing.drawAgain()
        drawing.drawAgain()
        #expect(seen.pushed.last == false)
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(host.item == "Rumours")
        #expect(seen.pushed.last == true)
    }
}

/// The same over the path of a stack the host pushes on too.
@Suite("An item's page on the host's path", .hangBackstop) @MainActor struct AskItemPathDestinationTests {

    private func drawing(_ host: Host, _ seen: Seen) -> Drawing<some View> {
        Drawing {
            Screen(seen: seen).askItemDestination(
                for: String.self, path: Binding { host.path } set: { host.path = $0 }
            ) { id in
                if host.items.contains(id) { Text(verbatim: id) }
            }
        }
    }

    @Test func anItemTheHostNoLongerHasAddsNothingToThePath() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        seen.tap("Gone")
        drawing.drawAgain()
        #expect(host.path.isEmpty)
        #expect(seen.pushed.allSatisfy { !$0 })
    }

    /// **Two taps before the page covers the tile push it once.** A path takes
    /// the same item twice, so Back would lead to the page it had just left.
    /// Once the reader is back, the tile opens it again.
    @Test func aTileTappedTwiceBeforeItsPageCoversItPushesOnePage() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        seen.tap("Rumours")
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(host.path.count == 1)
        host.path.removeLast()
        drawing.drawAgain()
        seen.tap("Rumours")
        #expect(host.path.count == 1, "the reader went back, and taps it again")
        seen.tap("Blue")
        #expect(host.path.count == 2, "another item is another page")
    }

    /// The item's page stays under what it pushes, and the screen stays
    /// covered until both have gone.
    @Test func theHostsOwnPagesGoOverTheItems() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(host.path.count == 1)
        #expect(seen.pushed.last == true)

        host.path.append(1977)
        drawing.drawAgain()
        #expect(host.path.count == 2)
        host.path.removeLast()
        drawing.drawAgain()
        #expect(seen.pushed.last == true, "the item's page is still over the thread")
        host.path.removeLast()
        drawing.drawAgain()
        #expect(seen.pushed.last == false)
    }

    /// A page the host pushes straight from the thread is over the screen as
    /// an item's is, and under a minimized bar it can hang the app as one can.
    @Test func theScreenHearsOfTheHostsOwnPagesToo() {
        let host = Host()
        let seen = Seen()
        let drawing = drawing(host, seen)
        host.path.append(1977)
        drawing.drawAgain()
        #expect(seen.pushed.last == true)
        host.path.removeLast()
        drawing.drawAgain()
        #expect(seen.pushed.last == false)
    }

    /// A path with pages on it isn't a page over the screen: the screen can be
    /// one of them.
    @Test func aScreenTheHostPushedIsNotCoveredByItself() {
        let host = Host()
        host.path.append(1977)
        let seen = Seen()
        let drawing = drawing(host, seen)
        #expect(seen.pushed.last == false)
        seen.tap("Rumours")
        drawing.drawAgain()
        #expect(seen.pushed.last == true)
        host.path.removeLast()
        drawing.drawAgain()
        #expect(seen.pushed.last == false)
        #expect(host.path.count == 1)
    }

    /// A host can bring its stack back with pages on it, and the path can't
    /// say the screen is under them. Once the reader has gone back to the
    /// thread, the screen hears of the next page.
    @Test func aScreenThatCameUpUnderAPageHearsOfTheNextOne() {
        let host = Host()
        host.path.append(1977)
        let seen = Seen()
        let drawing = drawing(host, seen)
        host.path.removeLast()
        drawing.drawAgain()
        #expect(seen.pushed.last == false)
        host.path.append(1959)
        drawing.drawAgain()
        #expect(seen.pushed.last == true)
    }
}

/// Which tile a page grows out of, and that a line of text has none.
@Suite("What an item's page grows out of", .hangBackstop) @MainActor struct AskItemPushesTests {

    /// Namespaces, which only a view can make.
    private struct Tiles: View {
        let made: (Namespace.ID, Namespace.ID) -> Void
        @Namespace private var first
        @Namespace private var second

        var body: some View {
            made(first, second)
            return Color.clear
        }
    }

    private func tiles() throws -> (Namespace.ID, Namespace.ID) {
        var made: (Namespace.ID, Namespace.ID)?
        _ = ImageRenderer(content: Tiles { made = ($0, $1) }).cgImage
        return try #require(made)
    }

    /// One item under two answers has two tiles, and the page grows out of
    /// the one that was tapped.
    @Test func aPageGrowsOutOfTheTileThatWasTapped() throws {
        let (first, second) = try tiles()
        #expect(first != second)
        var pushed: [AskPushedItem<String>] = []
        let opener = AskItemOpenAction(AskItemPushes<String>().handing { pushed.append($0) })
        opener.open("Rumours", from: second)
        opener.open("Rumours", from: first)
        #expect(pushed.map(\.id) == ["Rumours", "Rumours"])
        #expect(pushed.map(\.tile) == [second, first])
    }

    /// An evidence row and a name in the prose open right after a tile, and
    /// neither may grow out of it.
    @Test func aPageOpenedFromTextGrowsOutOfNothing() throws {
        let (tile, _) = try tiles()
        var pushed: [AskPushedItem<String>] = []
        let opener = AskItemOpenAction(AskItemPushes<String>().handing { pushed.append($0) })
        opener.open("Rumours", from: tile)
        opener.open("Blue")
        opener("Blue")
        #expect(pushed.map(\.tile) == [tile, nil, nil])
    }

    /// A host's own router is handed the id alone, and its tiles are marked as
    /// no zoom's source: AskKit can't make a page it doesn't push grow.
    @Test func aHostsOwnRouterZoomsNothing() throws {
        let (tile, _) = try tiles()
        var opened: [String] = []
        let opener = AskItemOpenAction(AskItemCalls<String>().handing { opened.append($0) })
        opener.open("Rumours", from: tile)
        #expect(opened == ["Rumours"])
        #expect(!opener.zooms)
        #expect(AskItemOpenAction(AskItemPushes<String>()).zooms)
    }

    /// An id of another type opens nothing, tile or no tile.
    @Test func anIdOfAnotherTypeIsNotPushed() throws {
        let (tile, _) = try tiles()
        var pushed: [AskPushedItem<String>] = []
        let opener = AskItemOpenAction(AskItemPushes<String>().handing { pushed.append($0) })
        opener.open(7, from: tile)
        opener.open(7)
        #expect(pushed.isEmpty)
    }

    /// Deleted from its own page, an item's page keeps its last words for the
    /// length of the pop, and follows every edit until then.
    @Test func aPageOutlivesItsItem() {
        let page = AskDrawnPage<String>()
        #expect(page.latest(nil) == nil)
        #expect(page.latest("Rumours") == "Rumours")
        #expect(page.latest("Rumours (1977)") == "Rumours (1977)")
        #expect(page.latest(nil) == "Rumours (1977)")
    }
}

/// `askItemOpener(for:perform:)`: a host's closure behind the opener, for a
/// window on the Mac.
@Suite("A closure that opens items", .hangBackstop) @MainActor struct AskItemClosureOpenerTests {

    /// The opener never changes, and a tap runs the closure the host's newest
    /// pass made, not the first.
    @Test func theNewestClosureRunsAndTheOpenerStaysTheSame() throws {
        let host = Host()
        let seen = Seen()
        var opened: [String] = []
        let drawing = Drawing {
            let shelf = host.items.count
            Screen(seen: seen).askItemOpener(for: String.self) { opened.append("\($0) of \(shelf)") }
        }
        let opener = try #require(seen.openers.first)
        seen.tap("Rumours")
        host.items = ["Rumours"]
        drawing.drawAgain()
        seen.tap("Rumours")
        #expect(opened == ["Rumours of 2", "Rumours of 1"])
        #expect(seen.openers.allSatisfy { $0 == opener })
        #expect(seen.pushed.allSatisfy { !$0 }, "a window covers nothing")
    }
}

#endif
