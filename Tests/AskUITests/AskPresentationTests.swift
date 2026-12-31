#if os(iOS) || os(macOS) || os(visionOS)

import Testing

@testable import AskUI

/// When what the reader asks for comes up over the screen (`AskPresentation`).
@MainActor @Suite(.hangBackstop) struct AskPresentationTests {
    /// The way to the screen, and how many times it has been waited for.
    private final class Screen {
        var way = AskPresentation.Way.changing
        var waits = 0
    }

    private let screen = Screen()

    /// A presentation over `screen`, which runs `waited` after each wait.
    private func presentation(waited: @escaping @MainActor (Screen) -> Void = { _ in }) -> AskPresentation {
        let presentation = AskPresentation { [screen] in
            await Task.yield()
            screen.waits += 1
            waited(screen)
        }
        presentation.way = { [screen] in screen.way }
        return presentation
    }

    /// What is at rest over the screen SwiftUI takes down for it.
    @Test(arguments: [AskPresentation.Way.clear, .covered])
    func comesUpAtOnceWithNothingMoving(way: AskPresentation.Way) {
        screen.way = way
        let list = presentation()
        list.ask()
        #expect(list.isUp)
        #expect(!list.isWaiting)
    }

    /// Asked for as a popover of the host's comes up, it comes up once that is
    /// at rest, however many times it was asked for meanwhile.
    @Test func waitsForWhatIsMovingOverTheScreen() async {
        let list = presentation { if $0.waits == 3 { $0.way = .covered } }
        list.ask()
        #expect(!list.isUp, "UIKit would refuse it.")
        #expect(list.isWanted, "And a tip of AskKit's own goes for it.")
        list.ask()
        await yieldUntil { !list.isWaiting }
        #expect(list.isUp)
        #expect(screen.waits == 3)
    }

    /// Something came up in the same moment, and UIKit refused the list. The
    /// next tap opens it: false first, or true would be no change.
    @Test func askingAgainStartsOverWhatWasRefused() async {
        let list = presentation()
        list.isUp = true
        screen.way = .covered
        list.ask()
        #expect(list.isUp, "Something is up, which may be the list itself.")
        #expect(!list.isWaiting)

        screen.way = .clear
        list.ask()
        #expect(!list.isUp)
        await yieldUntil { !list.isWaiting }
        #expect(list.isUp)
    }

    /// The reader left for another tab or page while it waited.
    @Test func isLetGoWithItsScreen() async {
        let list = presentation { $0.way = .gone }
        list.ask()
        await yieldUntil { !list.isWaiting }
        #expect(!list.isUp)
    }

    /// AppKit queues a sheet behind the one that is up.
    @Test func nothingIsWaitedForWhereNothingIsRefused() {
        let list = AskPresentation()
        list.ask()
        #expect(list.isUp)
        list.ask()
        #expect(list.isUp, "Asked for again from the menu bar, it stays.")
    }
}

#endif
