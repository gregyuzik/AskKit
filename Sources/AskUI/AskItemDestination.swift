#if os(iOS) || os(macOS) || os(visionOS)

public import SwiftUI

// MARK: - Opening an item from an answer
//
// An answer opens an item in three places: a tile, a row of the list behind
// the evidence line, and a name in the prose. All three go through
// `askItemOpener`, and these modifiers are what sets it. `askItemDestination`
// pushes the item's page. `askItemOpener(for:perform:)` hands the id to the
// host, for a window or a sheet.

extension View {
    /// Pushes an item's page when the reader opens it from an answer, whether
    /// from a tile, from the list behind the evidence line or from a name in
    /// the prose.
    ///
    /// Put it on the `AskScreen`, or on a view around it, inside the
    /// `NavigationStack`:
    ///
    /// ```swift
    /// NavigationStack {
    ///     AskScreen(store: store)
    ///         .askItemDestination(for: Book.ID.self) { id in
    ///             if let book = library.book(id) { BookPage(book: book) }
    ///         }
    /// }
    /// ```
    ///
    /// **Give no page for an item the app no longer has**, as the `if let`
    /// does, and nothing is pushed. A chat saved last month can name an item
    /// deleted since. `destination` is asked at the tap, and again whenever
    /// SwiftUI draws the page, so a page follows an edit to its item, and the
    /// closure has to be quick. An item
    /// deleted while its page is open keeps the page it had until the reader
    /// goes back.
    ///
    /// **A page opened from a tile grows out of that tile**, where the tile is
    /// an `AskItemLink`, as AskKit's own are. A page opened from a line of
    /// text has no picture to grow out of, and is pushed plainly. So is every
    /// page on the Mac, which has no zoom.
    ///
    /// **The screen's navigation bar stays open while the page is up.** A page
    /// with a large title can hang the app when it's pushed under a minimized
    /// bar (`AskNavigationBarMinimization`), and a host that pushes for itself
    /// has to say so each time (`askItemIsPushed`). Here AskKit does the push,
    /// so there is nothing to remember.
    ///
    /// To close the page from code, or to know which item is open, hold the
    /// item yourself (`askItemDestination(item:destination:)`). Where the page
    /// pushes values of its own, give the stack's path too
    /// (`askItemDestination(for:path:destination:)`).
    ///
    /// - Parameters:
    ///   - type: The type of the rows' ids: the `ID` of the domain's `AskRow`.
    ///   - destination: The page for an item's id, or nothing for an item the
    ///     app no longer has.
    public func askItemDestination<ID: Hashable & Sendable, Destination: View>(
        for type: ID.Type,
        @ViewBuilder destination: @escaping (ID) -> Destination?
    ) -> some View {
        modifier(AskItemOwnDestination(destination: destination))
    }

    /// Pushes an item's page as `askItemDestination(for:destination:)` does,
    /// with the open item's id in the host's hands.
    ///
    /// `item` is the open item's id, and nil while the thread is in front. Set
    /// it to nil to take the reader back to the thread, or to an id to open
    /// that item, which is pushed plainly. An id that `destination` gives no
    /// page pushes nothing, and `item` is nil again.
    ///
    /// ```swift
    /// AskScreen(store: store)
    ///     .askItemDestination(item: $openBook) { id in
    ///         if let book = library.book(id) {
    ///             BookPage(book: book, onAsk: { question in
    ///                 openBook = nil
    ///                 store.ask(question)
    ///             })
    ///         }
    ///     }
    /// ```
    ///
    /// **A page that stands for no item can go the same way**, such as one a
    /// chart under an answer opens: a second modifier, after the items' own,
    /// with the host's value for that page. After, because the tiles open
    /// through the one nearest the screen. The screen's bar stays open for
    /// either page. The value is `Hashable` and `Sendable`, as an id is, so a
    /// module that defaults to the main actor declares its type `nonisolated`.
    ///
    /// - Parameters:
    ///   - item: The id of the item whose page is open, or nil for none.
    ///   - destination: The page for an item's id, or nothing for an item the
    ///     app no longer has.
    public func askItemDestination<ID: Hashable & Sendable, Destination: View>(
        item: Binding<ID?>,
        @ViewBuilder destination: @escaping (ID) -> Destination?
    ) -> some View {
        modifier(AskItemDestination(item: item, destination: destination))
    }

    /// Pushes an item's page as `askItemDestination(for:destination:)` does,
    /// onto the path of a stack the host pushes pages of its own on.
    ///
    /// **For a page that pushes values**, with `NavigationLink(value:)` or by
    /// adding to the path. SwiftUI takes a page pushed without the path off
    /// the stack as a value is pushed ("Understanding the navigation stack"),
    /// and the item is still open: on an iPhone its page came straight back on
    /// top of the value's. On the path, the next page goes over the item's and
    /// Back comes back to it.
    ///
    /// ```swift
    /// NavigationStack(path: $path) {
    ///     AskScreen(store: store)
    ///         .askItemDestination(for: Book.ID.self, path: $path) { id in
    ///             if let book = library.book(id) { BookPage(book: book) }
    ///         }
    ///         .navigationDestination(for: Shelf.self) { ShelfPage(shelf: $0) }
    /// }
    /// ```
    ///
    /// To take the reader back to the thread, take its pages off the path.
    ///
    /// **Every page on the path holds the screen's navigation bar open**, the
    /// host's own as well as an item's, so none of them needs
    /// `askItemIsPushed`.
    ///
    /// - Parameters:
    ///   - type: The type of the rows' ids: the `ID` of the domain's `AskRow`.
    ///   - path: The path of the `NavigationStack` the screen is in.
    ///   - destination: The page for an item's id, or nothing for an item the
    ///     app no longer has.
    public func askItemDestination<ID: Hashable & Sendable, Destination: View>(
        for type: ID.Type,
        path: Binding<NavigationPath>,
        @ViewBuilder destination: @escaping (ID) -> Destination?
    ) -> some View {
        modifier(AskItemPathDestination(path: path, destination: destination))
    }

    /// Opens an item some other way than a push, such as in a window on the
    /// Mac: `open` is called with the id of the item the reader opens from an
    /// answer.
    ///
    /// ```swift
    /// AskScreen(store: store)
    ///     .askItemOpener(for: Book.ID.self) { id in openWindow(value: id) }
    /// ```
    ///
    /// The id can be one the app has since deleted, named by a chat saved
    /// before: open nothing for it. To push a page, use
    /// `askItemDestination(for:destination:)` and not this, which can't hold
    /// the screen's navigation bar open for the push.
    ///
    /// **A closure here costs the thread nothing.** In the environment, one
    /// never equals the last, and every pass of the host's body would draw
    /// each answer's tiles again. This keeps it in an object that stays the
    /// same, and a tap runs the newest one.
    ///
    /// - Parameters:
    ///   - type: The type of the rows' ids: the `ID` of the domain's `AskRow`.
    ///   - open: Opens the item with the id it is handed.
    public func askItemOpener<ID: Hashable & Sendable>(
        for type: ID.Type,
        perform open: @escaping (ID) -> Void
    ) -> some View {
        modifier(AskItemClosureOpener(perform: open))
    }
}

extension EnvironmentValues {
    /// Whether `askItemDestination` knows of a page over the screen: one it
    /// pushed, or any on the path it was given.
    ///
    /// Apart from `askItemIsPushed`, the host's own, so neither can hide the
    /// other: the host's value set inside the modifier would win over one
    /// written outside it, and say nothing is pushed while a page is. The
    /// screen's bar stays open while either is true.
    @Entry var askItemDestinationIsPushed = false
}

// MARK: - What is pushed

/// An item's page on the stack: which item, and the tile it grew out of.
///
/// The tile goes with the item, not beside it. SwiftUI keeps the value it
/// pushed until the page has gone, so the page shrinks back into the tile it
/// came from whatever the reader or the host opens next.
nonisolated struct AskPushedItem<ID: Hashable & Sendable>: Hashable, Sendable {
    let id: ID
    /// The tapped tile's namespace (`AskItemLink`), or nil for a page opened
    /// from text or by the host, which is pushed plainly.
    var tile: Namespace.ID?
}

/// AskKit's own router, which hands a tap to the modifier that holds it.
///
/// **One object for the modifier's life**, handed the modifier's closure as
/// each pass of its body builds it. SwiftUI compares openers by their router
/// (`AskItemOpenAction`), so the opener stays the same on every pass and the
/// thread's tiles aren't drawn again, and a tap runs the newest closure. Not
/// observable: what it holds changing redraws nothing.
final class AskItemPushes<ID: Hashable & Sendable>: AskZoomingItemRouter {
    private var push: (AskPushedItem<ID>) -> Void = { _ in }

    /// This, handing taps to `push` from here on.
    func handing(to push: @escaping (AskPushedItem<ID>) -> Void) -> AskItemPushes {
        self.push = push
        return self
    }

    func open(_ id: ID) {
        push(AskPushedItem(id: id))
    }

    func open(_ id: ID, from tile: Namespace.ID) {
        push(AskPushedItem(id: id, tile: tile))
    }
}

// MARK: - The modifiers

/// `askItemDestination(for:destination:)`: the open item is AskKit's to keep.
private struct AskItemOwnDestination<ID: Hashable & Sendable, Destination: View>: ViewModifier {
    let destination: (ID) -> Destination?

    @State private var item: ID?

    func body(content: Content) -> some View {
        content.modifier(AskItemDestination(item: $item, destination: destination))
    }
}

/// `askItemDestination(item:destination:)`: the host holds the open item's id.
///
/// `navigationDestination(item:destination:)`, SwiftUI's own way to push a
/// page from state a view keeps. `opened` is what is on the stack, with the
/// tile it came from, and the host's `item` is kept to it.
///
/// **SwiftUI is handed `$opened` itself.** Through a binding made of two
/// closures, which wrote `opened` and the host's `item` together, Back took the
/// page off in one frame. Through this one it shrinks into its tile, as a page
/// on a path does: recorded on an iPhone 18 Pro and an open iPhone Duo, on
/// simulators with iOS 27.3.
private struct AskItemDestination<ID: Hashable & Sendable, Destination: View>: ViewModifier {
    @Binding var item: ID?
    let destination: (ID) -> Destination?

    @State private var opened: AskPushedItem<ID>?
    @State private var hasAppeared = false

    func body(content: Content) -> some View {
        content
            .navigationDestination(item: $opened) { AskItemPage(item: $0, destination: destination) }
            .modifier(AskItemOpening(isPushed: opened != nil, destination: destination) { pushed in
                opened = pushed
                item = pushed.id
            })
            // The reader went back. Not where the host has moved on to another
            // item, or to none, in the same update.
            .onChange(of: opened) { was, now in
                if item == was?.id { item = now?.id }
            }
            // The host's own change: an item it opened, or the page it closed.
            .onChange(of: item) { followTheHost() }
            // And an item it had open before the screen came up. Once, and not
            // as the change's `initial`, which runs each time the thread comes
            // back into view with the id it last had: under a pop, the one just
            // closed, whose page it opened again for 40 ms.
            .onAppear {
                guard !hasAppeared else { return }
                hasAppeared = true
                followTheHost()
            }
    }

    private func followTheHost() {
        guard item != opened?.id else { return }
        if let item, destination(item) == nil {
            self.item = opened?.id
        } else {
            opened = item.map { AskPushedItem(id: $0) }
        }
    }
}

/// `askItemDestination(for:path:destination:)`: the item goes on the path of
/// the host's stack, as a value, beside the host's own.
private struct AskItemPathDestination<ID: Hashable & Sendable, Destination: View>: ViewModifier {
    @Binding var path: NavigationPath
    let destination: (ID) -> Destination?

    /// How many pages the path holds with the screen in front: the fewest it
    /// has held while the screen was up.
    ///
    /// Any more are over the screen, whoever pushed them. Counted, since a
    /// path doesn't say what is on it, and not taken for none: a host can push
    /// the Ask screen itself on this path.
    @State private var countInFront = Int.max
    /// The item the last tap pushed, and the path as that left it.
    ///
    /// A path takes the same value twice, so a second tap on a tile, landing
    /// before the page covers it, would put the page over itself, and Back
    /// would lead to it again. The same tap with the path as the first left it
    /// is that second tap. Once the reader or the host has changed the path,
    /// it opens the item again.
    @State private var lastPush: (item: AskPushedItem<ID>, path: NavigationPath)?

    func body(content: Content) -> some View {
        content
            .navigationDestination(for: AskPushedItem<ID>.self) { AskItemPage(item: $0, destination: destination) }
            .modifier(AskItemOpening(isPushed: path.count > countInFront, destination: destination) { push($0) })
            .onChange(of: path.count, initial: true) { countInFront = min(countInFront, $1) }
    }

    private func push(_ item: AskPushedItem<ID>) {
        if let lastPush, lastPush.item == item, lastPush.path == path { return }
        var pushed = path
        pushed.append(item)
        path = pushed
        lastPush = (item, pushed)
    }
}

/// What both ways to push share: the opener, and the word to the screen that
/// something is over it.
private struct AskItemOpening<ID: Hashable & Sendable, Destination: View>: ViewModifier {
    let isPushed: Bool
    let destination: (ID) -> Destination?
    let push: (AskPushedItem<ID>) -> Void

    @State private var pushes = AskItemPushes<ID>()
    /// Whether a modifier outside this one has a page over the screen. Passed
    /// on, since this one's word is the nearer and would hide it.
    @Environment(\.askItemDestinationIsPushed) private var anotherIsPushed

    func body(content: Content) -> some View {
        content
            .environment(\.askItemOpener, AskItemOpenAction(pushes.handing { item in
                // Asked before anything is pushed: an item the app no longer
                // has would be an empty page.
                guard destination(item.id) != nil else { return }
                push(item)
            }))
            // From the state the push reads, so the bar opens in the push's
            // own update (`AskNavigationBarMinimization`).
            .environment(\.askItemDestinationIsPushed, isPushed || anotherIsPushed)
    }
}

/// `askItemOpener(for:perform:)`: the host's closure, in AskKit's router.
private struct AskItemClosureOpener<ID: Hashable & Sendable>: ViewModifier {
    let perform: (ID) -> Void

    @State private var calls = AskItemCalls<ID>()

    func body(content: Content) -> some View {
        content.environment(\.askItemOpener, AskItemOpenAction(calls.handing(to: perform)))
    }
}

/// The router behind `askItemOpener(for:perform:)`, one object for the
/// modifier's life as `AskItemPushes` is. Not that one, because what it opens
/// grows out of nothing, and a tile asks (`AskItemOpenAction.zooms`).
final class AskItemCalls<ID: Hashable & Sendable>: AskItemRouter {
    private var perform: (ID) -> Void = { _ in }

    /// This, handing taps to `perform` from here on.
    func handing(to perform: @escaping (ID) -> Void) -> AskItemCalls {
        self.perform = perform
        return self
    }

    func open(_ id: ID) {
        perform(id)
    }
}

// MARK: - The page

/// The host's page for an item, coming in the way it was opened.
private struct AskItemPage<ID: Hashable & Sendable, Destination: View>: View {
    let item: AskPushedItem<ID>
    let destination: (ID) -> Destination?

    @State private var drawn = AskDrawnPage<Destination>()

    var body: some View {
        drawn.latest(destination(item.id))
            .navigationTransition(transition)
    }

    private var transition: AnyNavigationTransition {
        #if !os(macOS)
        if let tile = item.tile {
            return AnyNavigationTransition(.zoom(sourceID: AskZoomSource.id, in: tile))
        }
        #endif
        return AnyNavigationTransition(.automatic)
    }
}

/// An item's page as it was last drawn, for an item that goes while its page
/// is open. Deleted from its own page, an item would leave that page blank
/// for the length of the pop.
final class AskDrawnPage<Page> {
    private var page: Page?

    /// `page`, kept from here on, or the last one there was.
    func latest(_ page: Page?) -> Page? {
        self.page = page ?? self.page
        return self.page
    }
}

#endif
