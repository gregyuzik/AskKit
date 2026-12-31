#if os(iOS) || os(macOS) || os(visionOS)

import Observation
import SwiftUI

/// Something AskKit puts over the screen when the reader asks for it: a list,
/// an alert or a dialog. It comes up once nothing is on its way in or out over
/// the screen.
///
/// **UIKit refuses a presentation while another is coming up, and SwiftUI
/// doesn't ask again.** With a popover of the host's still on its way in, a
/// binding turned true got "Attempt to present … which is already presenting …"
/// in UIKit's log and nothing on screen. The binding stayed true, so true again
/// changed nothing, and the list didn't open until the app was started again
/// (iOS 27.3 simulator). What is up and at rest SwiftUI takes down itself, and
/// puts its own in its place. Apple's page on
/// `sheet(isPresented:onDismiss:content:)` says nothing of either.
///
/// So the binding turns true once what is moving has come to rest. Where
/// something else comes up in that very moment and it is refused all the same,
/// asking again starts it over (`ask()`).
@Observable
final class AskPresentation {
    /// Whether it is up. Its own modifier turns it false as it goes
    /// (`isPresented`).
    var isUp = false
    /// Whether it has been asked for, and waits for what is moving over the
    /// screen.
    private(set) var isWaiting = false
    /// What the screen it comes over says of the way, set as that screen
    /// appears (`askTakesItsTurn(_:)`). Nil on the Mac, where AppKit refuses
    /// nothing: a sheet asked for over another is queued
    /// (`NSWindow.beginSheet(_:completionHandler:)`).
    @ObservationIgnored var way: (() -> Way)?
    /// How long until the way is looked at again, or a test's own.
    @ObservationIgnored private let wait: @MainActor () async -> Void

    enum Way {
        /// Nothing is over the screen.
        case clear
        /// Something is, and at rest.
        case covered
        /// Something is on its way in or out.
        case changing
        /// The screen has gone, and whoever asked with it.
        case gone
    }

    init(wait: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .milliseconds(50)) }) {
        self.wait = wait
    }

    /// Whether the reader has asked for it and hasn't closed it, up yet or not.
    var isWanted: Bool { isUp || isWaiting }

    /// What `sheet(isPresented:)`, `alert(_:isPresented:)` and
    /// `confirmationDialog(_:isPresented:)` take.
    var isPresented: Binding<Bool> {
        @Bindable var presentation = self
        return $presentation.isUp
    }

    /// Bring it up: at once, or as soon as what is moving over the screen has
    /// come to rest.
    func ask() {
        guard !isWaiting else { return }
        let way = way?()
        if isUp {
            // Up, with nothing over the screen: it was refused. False has to
            // reach SwiftUI before true is a change.
            guard way == .clear else { return }
            isUp = false
        } else if way != .changing {
            isUp = true
            return
        }
        isWaiting = true
        Task { await bringUp() }
    }

    private func bringUp() async {
        repeat { await wait() } while way?() == .changing
        isUp = way?() != .gone
        isWaiting = false
    }
}

extension View {
    /// Has `presentation`, whose own modifier this view carries, wait for what
    /// is moving over the screen or the sheet the view is in
    /// (`askScreenWindow`).
    func askTakesItsTurn(_ presentation: AskPresentation) -> some View {
        #if os(macOS)
        self
        #else
        modifier(AskTakesItsTurn(presentation: presentation))
        #endif
    }

    /// A sheet of AskKit's, up while `presentation` is. What its content puts
    /// up in turn comes over the sheet, and waits for what is moving over that.
    func askSheet(
        _ presentation: AskPresentation, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        sheet(isPresented: presentation.isPresented, onDismiss: onDismiss) {
            #if os(macOS)
            content()
            #else
            content().modifier(AskFindsItsWindow())
            #endif
        }
        .askTakesItsTurn(presentation)
    }
}

#if !os(macOS)
private struct AskTakesItsTurn: ViewModifier {
    let presentation: AskPresentation
    @Environment(\.askScreenWindow) private var window

    func body(content: Content) -> some View {
        content.onChange(of: window.map { ObjectIdentifier($0) }, initial: true) {
            presentation.way = window.map { window in { [weak window] in window?.way ?? .gone } }
        }
    }
}

/// A sheet's own window, for what its content puts up, in place of the
/// screen's under it.
private struct AskFindsItsWindow: ViewModifier {
    @State private var window = AskScreenWindow()

    func body(content: Content) -> some View {
        content
            .background { AskWindowHeightReader(window: window) { _ in } }
            .environment(\.askScreenWindow, window)
    }
}
#endif

#endif
