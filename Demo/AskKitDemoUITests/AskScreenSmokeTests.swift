import AskUI
import FoundationModels
import UIKit
import XCTest

/// The Ask screen, driven the way a reader drives it.
///
/// **Mechanics, never prose.** A model writes a different sentence every time,
/// so an assertion about what an answer *says* measures the seed. These assert
/// what has to be true whatever it says: a chip starts a turn, the send button
/// becomes a stop, a stopped turn keeps its question and offers Try Again, New
/// Chat empties the thread, the tier caption names who answered.
///
/// It is also the only thing in this repo that runs the screen, and some
/// defects live only there, past every unit test and every build: an
/// identifier swallowed by the screen's own root identifier, or a keyboard with
/// no way out. So `ask.send` is asserted by identifier, and each way out of
/// the keyboard a reader takes has a test: the send, a tap on the screen, the
/// composer's chevron and Done.
///
/// **Where a test's assumption fails, it skips and says which.** The suite
/// runs on an iPhone, an iPad and iPhone Duo, and some tests assume a phone: a
/// bottom tab bar whose slot holds the composer's face, `XCUIDevice` turning
/// the device, the bars along the top and the foot. One guard for each
/// (`requireTheFaceInTheSlot()`, `requireXCUIDeviceToTurnTheDevice()` and
/// `turn(_:onItsSide:)`, `requireBarsAlongTheTopAndFoot(_:_:)`) skips with
/// the reason, and none of them skips anything on an iPhone.
///
/// **The isolation is split on purpose.** The class is `nonisolated` because
/// `XCTestCase`'s initialisers and `setUp()` are, and the target is
/// MainActor-by-default like the rest of the project — a MainActor class cannot
/// override them. Every *test* is `@MainActor` because `XCUIApplication` and
/// every query on it is: a nonisolated test body compiles and emits an
/// `[#ActorIsolatedCall]` warning per call, and the push gate fails on those.
nonisolated final class AskScreenSmokeTests: XCTestCase {

    // MARK: Identifiers — the namespace every host's UI tests share

    /// `AskAccessibility` itself, not a second copy of its values.
    ///
    /// A twice-typed literal fails silently, the reason
    /// `Demo/Shared/DemoLaunchArgument.swift` exists: with copies here, a
    /// renamed identifier would leave this suite green against strings nothing
    /// sets any more.
    private typealias Ids = AskAccessibility

    /// Long enough for a cold on-device turn — the first of a launch loads the
    /// model — and short enough that a hang is a failure rather than a
    /// forty-minute wait.
    private let turnTimeout: TimeInterval = 90
    private let uiTimeout: TimeInterval = 10

    /// Skip rather than fail where there is no model: this suite runs on
    /// whatever simulator is to hand, and a device without Apple Intelligence
    /// has nothing wrong with it.
    @MainActor
    private func launch(_ arguments: String...) throws -> XCUIApplication {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("No on-device model on this simulator — nothing to drive.")
        }
        return launch(with: arguments)
    }

    /// Launch on an empty thread with no tips, then `arguments`, and wait for
    /// the screen: `launch(_:)` without its skip, for a screen that draws the
    /// same with a model or without one.
    @MainActor
    private func launch(with arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        // The thread is persisted, so without this the first assertion of the
        // run depends on what the test before it left on disk. And no tips,
        // here and at every launch in this suite: a popover tip lays a
        // dismiss region over the window, which takes the taps meant for the
        // screen (`DemoLaunchArgument.hidesTips`).
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.resetThread] + arguments
        app.launch()
        // **Queried across every element type, not as an `otherElements`.**
        // Which XCUI type `ask.root` lands on is decided by what the thread's
        // container collapses to, and that changes with the layout: it is a
        // scroll view on the first screen and on a thread, and a layout change
        // that breaks nothing can make it another type, failing every query by
        // type at once. An identifier that means "the screen is up" should be
        // asked for by identifier alone.
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))
        return app
    }

    /// Launch with a scripted answer (`DemoLaunchArgument.scriptedAnswer`):
    /// tiles, no follow-ups, no model.
    ///
    /// No `XCTSkip`: these tests are about *mechanics*, such as a tile opening
    /// the row it names, and made conditional on the model's choices they
    /// would report green having checked nothing whenever it chose otherwise.
    /// With no model needed, they run without Apple Intelligence too.
    @MainActor
    private func launchScripted(_ arguments: String...) -> XCUIApplication {
        launch(with: [DemoLaunchArgument.scriptedAnswer] + arguments)
    }

    @MainActor
    private func root(_ app: XCUIApplication) -> XCUIElement {
        element(Ids.root, in: app)
    }

    /// By identifier alone, across every element type.
    ///
    /// The reason `launch(_:)` gives for `ask.root`, and it is not special to
    /// the root: which XCUI type an identifier lands on depends on what the
    /// view collapses to, and that moves with the accessibility modifiers on
    /// it. `ask.answer` is one element with its own label and value rather
    /// than a `staticText`, for VoiceOver's sake, and a change like that
    /// breaks a query by type silently: CI builds this bundle without running
    /// it, and the push gate runs it only when a push changes the screen.
    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// `element`'s frame, or `.null` while XCUI finds no such element: the
    /// read a wait polls with, where `.null` agrees with nothing
    /// (`restingReadings(_:reading:where:)`), so the wait reads again.
    ///
    /// **Through `snapshot()`, never `frame`.** `frame` records a failure
    /// ("Failed to get matching snapshot") when its query matches nothing at
    /// that instant, and with `continueAfterFailure` false that ends the test:
    /// gate 2026-12-13 00:12 lost `testTheSlotRidesBesideTheMinimizedTabBar`
    /// that way, mid-wait, as the tab bar minimizing took its Ask button out
    /// of the tree. `exists` read first is no guard, being a round trip of
    /// its own that the element can go between. `snapshot()` throws instead
    /// (Apple's `XCUIElementSnapshotProviding.snapshot()`).
    @MainActor
    private func frame(of element: XCUIElement) -> CGRect {
        (try? element.snapshot())?.frame ?? .null
    }

    /// Wait for an element's label to become `label`.
    ///
    /// The stop turning back into the arrow is a *transition*, not a state
    /// that is true the instant the answer lands: the answer arrives as an
    /// event and the turn settles when the stream after it finishes. Asserted
    /// without waiting, it can fail, correctly.
    ///
    /// **The arrow has two names.** With a draft to send it is Send; with the
    /// field empty, which is how every turn leaves it, a tap only takes the
    /// reader to the field, and it is Write a question.
    @MainActor
    private func wait(_ element: XCUIElement, label: String) {
        let matched = expectation(
            for: NSPredicate(format: "label == %@", label), evaluatedWith: element
        )
        wait(for: [matched], timeout: uiTimeout)
    }

    /// Wait for an element's value to become `value`, then assert it, so a
    /// failure still says what the field held.
    ///
    /// **`typeText` returns before the text has landed.** It returns once the
    /// app is idle, and the keyboard's last keys can reach the field after
    /// that: under load the gate read "ke" of "kept", while its recording
    /// showed all four letters land in the host's field a moment later, the
    /// caret and the keyboard still there. A value read once races the keys.
    /// Waited for, it still fails when it should: keys sent to a field that
    /// has lost focus never arrive.
    @MainActor
    private func wait(
        _ element: XCUIElement, value: String, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let matched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        _ = XCTWaiter.wait(for: [matched], timeout: uiTimeout)
        XCTAssertEqual(element.value as? String, value, message, file: file, line: line)
    }

    /// Type a question into the composer and wait for it to land before the
    /// test taps Send: a tap that beats the last keys sends a cut-off question,
    /// or none, and the answer the test waits for never comes. Gate #27 lost
    /// two turns this way under load. `wait(_:value:_:)` says why.
    ///
    /// **And for the keyboard to be back, with the composer at rest over it.**
    /// `typeText` types as a hardware keyboard does, so the software one leaves
    /// and slides back in two seconds later, taking the composer up with it.
    /// XCTest reads where Send is, then puts its finger down there, and a tap
    /// the slide comes between finds Send gone: no touch reaches the app. Gate
    /// #88 lost the six sends the keyboard came back 0.12 to 0.18 seconds
    /// after, and none it came back sooner or later than that.
    @MainActor
    private func enter(
        _ text: String, into field: XCUIElement,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        field.typeText(text)
        wait(field, value: text, "The question landed before Send.", file: file, line: line)
        let app = XCUIApplication()
        let keyboard = app.keyboards.firstMatch
        let foot = app.windows.firstMatch.frame.maxY
        _ = restingReadings(
            "The composer over the software keyboard, which `scripts/ci.sh ui-smoke` keeps on screen",
            reading: { [frame(of: keyboard), frame(of: field)] },
            where: { $0[0].maxY <= foot + 1 && $0[1].maxY <= $0[0].minY + 1 },
            file: file, line: line
        )
    }

    // MARK: What a test assumes of the device

    /// Whether the runner is on an iPad, whose tab bar hangs off the top at
    /// regular width.
    @MainActor
    private var runsOnAnIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    /// Whether the runner is on iPhone Duo's simulator, by the model
    /// identifier the simulator hands every process: `iPhone19,4` on the Duo's
    /// iOS 27.2 runtime, where the iPhone 18 Pro is `iPhone19,2`.
    private var runsOnIPhoneDuo: Bool {
        ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4"
    }

    /// Skip a test of the composer's face in the tab bar's slot where the slot
    /// holds none: an iPad at regular width hangs its tab bar off the top, and
    /// there the composer stays in the screen's own bar by design
    /// (`AskComposerSlotPolicy.tabBarRunsAlongBottom`). iPhone Duo's strip
    /// reports a bottom bar, and its slot holds the face.
    @MainActor
    private func requireTheFaceInTheSlot() throws {
        if runsOnAnIPad {
            throw XCTSkip(
                "Needs a phone's bottom tab bar: an iPad's hangs off the top at regular width, "
                + "and by design its slot holds no face."
            )
        }
    }

    /// Why a test that turns the device skips where nothing turns it.
    private static let cannotTurn = "Needs XCUIDevice to turn the device: on iPhone Duo it changes only "
        + "the orientation the device reports, and both displays stay as they were."

    /// Skip a test that turns the device both ways where `XCUIDevice` can't:
    /// on iPhone Duo Device Hub's Rotate does it, from outside the test.
    private func requireXCUIDeviceToTurnTheDevice() throws {
        if runsOnIPhoneDuo { throw XCTSkip(Self.cannotTurn) }
    }

    /// Turn the device onto its side or upright, and wait for the window to
    /// follow. Onto its side, a teardown turns it upright again even when an
    /// assertion stops the test: whatever runs next on this simulator expects
    /// a phone upright.
    ///
    /// **iPhone Duo is taken as it is**, since nothing in a test turns it: the
    /// test goes on where the window is that way already, and skips where it
    /// isn't. It is never turned and then skipped for not turning, which would
    /// hide a phone's failed turn.
    @MainActor
    private func turn(_ app: XCUIApplication, onItsSide: Bool) throws {
        if runsOnIPhoneDuo {
            let window = app.windows.firstMatch.frame
            guard (window.width > window.height) == onItsSide else { throw XCTSkip(Self.cannotTurn) }
            return
        }
        if onItsSide {
            addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        }
        XCUIDevice.shared.orientation = onItsSide ? .landscapeLeft : .portrait
        waitForTurn(of: app, onItsSide: onItsSide)
    }

    /// Skip where the bars are in iPhone Duo's strip at the side rather than
    /// along the top and the foot, `consequence` saying what the strip does
    /// that the test can't allow for.
    ///
    /// Read from the tree, so a pose with its bars along the top runs: in the
    /// strip New Chat is in the strip's toolbar, under no navigation bar. On
    /// the Duo alone, so whatever a phone's tree comes to, a phone never skips.
    @MainActor
    private func requireBarsAlongTheTopAndFoot(_ app: XCUIApplication, _ consequence: String) throws {
        guard runsOnIPhoneDuo else { return }
        XCTAssertTrue(app.buttons[Ids.clear].waitForExistence(timeout: uiTimeout))
        if !app.navigationBars.buttons[Ids.clear].exists {
            throw XCTSkip("Needs a phone's bars along the top and the foot, not iPhone Duo's strip: \(consequence)")
        }
    }

    /// One of the demo's tabs, by its label (`Text(verbatim:)` in the demo).
    ///
    /// Not through the tab bar: an iPad's along the top is no `TabBar`
    /// element, and in iPhone Duo's strip the tab buttons aren't the
    /// `TabBar`'s descendants. The first match, because the iPad lists each
    /// tab's button twice, one inside the other. A minimized tab bar lists
    /// neither tab (`testTheSlotRidesBesideTheMinimizedTabBar()` says why), so
    /// a query for one finds nothing, by label as through the bar.
    @MainActor
    private func tab(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    // MARK: The first screen

    @MainActor
    func testTheFirstScreenOffersThreeStarters() throws {
        let app = try launch()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(questions(in: starters), 3, "The first screen offers exactly three starters.")
        XCTAssertEqual(
            starters.buttons.allElementsBoundByIndex.last?.identifier, Ids.chooseAction,
            "The way to the list of actions comes after the questions."
        )
    }

    /// How many of the bank's chips are questions, which the one that opens the
    /// list of actions isn't.
    @MainActor
    private func questions(in starters: XCUIElement) -> Int {
        starters.buttons.matching(NSPredicate(format: "identifier != %@", Ids.chooseAction)).count
    }

    /// The subtitle is applied even before a tier resolves, so the bar never
    /// changes height mid-turn. With no Private Cloud Compute entitlement, the
    /// demo can only ever answer on the device.
    ///
    /// Matched with `CONTAINS` rather than on the exact string. The caption is
    /// the tier's name alone (`AskTierCaption` says why), but a subtitle is one
    /// node among several the bar composes, so containment is what survives
    /// the bar rearranging itself. "Private Cloud Compute" and "On device" are
    /// the two values, and the first is `shouldTranslate: false`.
    @MainActor
    func testTheTierCaptionNamesTheOnDeviceModel() throws {
        let app = try launch()
        let caption = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS[c] %@", "On device")
        ).firstMatch
        XCTAssertTrue(
            caption.waitForExistence(timeout: uiTimeout),
            "The demo has no Private Cloud Compute entitlement."
        )
    }

    /// A host usually puts Ask in a tab. On an iPad at regular width the tab
    /// bar takes the middle of the navigation bar, where the title and its
    /// subtitle would be, and neither is drawn, so the caption leads the bar
    /// there (`AskTierCaption`). On an iPhone the tab bar is at the bottom and
    /// the caption is the subtitle. Either way it's on screen, and it stays
    /// there with Done in the bar while the composer has focus.
    ///
    /// `scripts/ui-smoke.sh` runs it on an iPhone. The iPad half needs an iPad
    /// such as the iPad Air 11-inch (M4), by UDID: full screen, it is regular
    /// width either way up.
    @MainActor
    func testTheTierCaptionIsInViewWhenAskIsATab() throws {
        let app = try launch(DemoLaunchArgument.tabs)
        let caption = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS[c] %@", "On device")
        ).firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(caption.isHittable, "The caption is on screen, not only in the tree.")

        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        XCTAssertTrue(app.buttons[Ids.done].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(caption.isHittable, "Done joins the bar and leaves the caption in view.")
    }

    // MARK: A turn

    /// Held in flight (`DemoLaunchArgument.holdTurn`), so what is read here
    /// is there however long a model would have taken.
    @MainActor
    func testAStarterStartsATurnAndTheButtonBecomesAStop() {
        let app = launch(with: [DemoLaunchArgument.holdTurn])
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()

        // The wait row, and the question that caused it.
        XCTAssertTrue(element(Ids.thinking, in: app).waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(element(Ids.question, in: app).exists)

        // Same spot, same circle, the other verb. `ask.send` is asserted by
        // identifier on purpose: the screen's root identifier can swallow it,
        // and a query by label alone would not notice.
        let button = app.buttons[Ids.send]
        XCTAssertTrue(button.exists)
        XCTAssertEqual(button.label, "Cancel")
    }

    @MainActor
    func testTypingAndSendingStartsATurn() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter("How many things do I own in total?", into: field)

        // The arrow, not the keyboard's return key. On a vertical-axis field
        // the software return never fires `onSubmit`, so the composer
        // deliberately does not claim it — a hardware return sends, and the
        // arrow is what a phone has.
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.question, in: app).waitForExistence(timeout: uiTimeout))
        // And the turn lands: prose, and the button back to the arrow, over an
        // empty field it takes the reader to.
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))
        wait(app.buttons[Ids.send], label: "Write a question")
    }

    /// Nothing the thread has shown is taken back: a stopped turn keeps its
    /// question, and there is a way onward from it.
    @MainActor
    func testStoppingKeepsTheQuestionAndOffersTryAgain() throws {
        let app = try launch()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element(Ids.thinking, in: app).waitForExistence(timeout: uiTimeout))

        app.buttons[Ids.send].tap()   // reads "Cancel" here
        XCTAssertTrue(element(Ids.question, in: app).exists, "The question stays on the thread.")
        // Either the turn had written nothing and offers Try Again, or it had
        // and keeps its text as the answer. Both are terminal states with
        // something on the thread; neither is an empty thread.
        let tryAgain = app.buttons[Ids.retry]
        let answer = element(Ids.answer, in: app)
        XCTAssertTrue(
            tryAgain.waitForExistence(timeout: uiTimeout) || answer.exists,
            "A stopped turn either offers Try Again or keeps what it had written."
        )
    }

    /// Type and send questions until the thread overflows the window, which
    /// is the first question gone up out of it: three at least, which is what
    /// a phone takes, and four in an iPad mini's taller window.
    @MainActor
    private func askUntilTheThreadOverflows(_ app: XCUIApplication) {
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        // Under a host's slot the face is what the reader taps, and its button
        // is the one in sight once the keyboard has gone.
        let rests = app.launchArguments.contains(DemoLaunchArgument.slot)
        let resting = rests ? element(Ids.slotField, in: app) : field
        let send = app.buttons[Ids.send]
        let restingSend = rests ? element(Ids.slotSend, in: app) : send
        let answers = app.descendants(matching: .any).matching(identifier: Ids.answer)
        let questions = app.descendants(matching: .any).matching(identifier: Ids.question)
        for index in 1...8 {
            resting.tap()
            enter("Question \(index) about my things", into: field)
            send.tap()
            XCTAssertTrue(answers.element(boundBy: index - 1).waitForExistence(timeout: turnTimeout))
            wait(restingSend, label: "Write a question")
            if index >= 3, questions.firstMatch.frame.maxY <= app.windows.firstMatch.frame.minY { return }
        }
        XCTFail("Eight turns and the thread still fits the window.")
    }

    /// A reader at the foot of a thread is still there with the phone on its
    /// side, and upright again.
    ///
    /// The failure it guards: unless `AskScrollFollow` knows a resize, a frame
    /// after the new width the scroll view steps 117pt up the thread, the step
    /// reads as the reader's, and the newest answer comes out of the turn below
    /// the window with "Jump to Latest" offering the way back.
    @MainActor
    func testAThreadAtItsFootStaysThereOnItsSide() throws {
        try requireXCUIDeviceToTurnTheDevice()
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let send = app.buttons[Ids.send]
        let answers = app.descendants(matching: .any).matching(identifier: Ids.answer)
        // Three turns, so the thread overflows upright as well as on its side.
        for index in 1...3 {
            field.tap()
            enter("Question \(index) about my things", into: field)
            send.tap()
            XCTAssertTrue(answers.element(boundBy: index - 1).waitForExistence(timeout: turnTimeout))
            wait(send, label: "Write a question")
        }
        let pill = element(Ids.jumpToLatest, in: app)
        _ = settledNewestAnswer(in: app)

        // Upright again even when an assertion below stops the test, for the
        // reason `testTheFirstScreenFitsAPhoneOnItsSide` gives.
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForTurn(of: app, onItsSide: true)
        XCTAssertLessThanOrEqual(
            settledNewestAnswer(in: app).maxY, send.frame.minY, "On its side, the newest answer is in view."
        )
        XCTAssertFalse(pill.exists, "Nothing offers the way back to where the reader already is.")

        XCUIDevice.shared.orientation = .portrait
        waitForTurn(of: app, onItsSide: false)
        XCTAssertLessThanOrEqual(settledNewestAnswer(in: app).maxY, send.frame.minY, "Upright again, it still is.")
        XCTAssertFalse(pill.exists, "Upright again, nothing offers the way back.")
    }

    /// **The end of the thread comes up with the keyboard, and a reader up the
    /// thread stays where they are.** On the device's side, where the keyboard
    /// takes half the window or more, and upright.
    ///
    /// The failure it guards: a card at the end of the thread, whole until the
    /// reader tapped the field, went under the keyboard and the composer, and a
    /// scroll to see it put the keyboard away.
    @MainActor
    func testTheEndOfTheThreadComesUpWithTheKeyboard() throws {
        try requireXCUIDeviceToTurnTheDevice()
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let send = app.buttons[Ids.send]
        let earlier = ["Which books are from 1967", "What records do I own"]
        // Enough to scroll through on an iPad upright too.
        for question in (runsOnAnIPad ? earlier + earlier : earlier) + ["Can I lend The Peregrine to Sam?"] {
            field.tap()
            enter(question, into: field)
            send.tap()
            wait(send, label: "Write a question")
        }
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: turnTimeout), "A card waits at the end.")

        for onItsSide in [true, false] {
            try turn(app, onItsSide: onItsSide)
            app.swipeUp()
            let way = onItsSide ? "on its side" : "upright"
            // The line under the card, which ends the thread.
            let read = { [self] in [lowestFrame(of: [Ids.evidence], in: app), frame(of: field)] }
            let typing = { [self] (what: String, ends: ([CGRect]) -> Bool) in
                field.tap()
                let keyboard = app.keyboards.firstMatch
                XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout))
                let top = restingReadings("The keyboard, \(way)", reading: { [frame(of: keyboard)] })[0].minY
                return restingReadings("\(what), \(way)", reading: read) { $0[1].maxY <= top + 1 && ends($0) }
            }
            let putAway = { [self] in
                app.buttons[Ids.done].tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout))
            }

            let before = restingReadings("The end of the thread, over the composer \(way)", reading: read) { $0[0].maxY <= $0[1].minY }
            let typed = typing("The end of the thread, over the composer and the keyboard") { $0[0].maxY <= $0[1].minY }
            XCTAssertEqual(
                typed[1].minY - typed[0].maxY, before[1].minY - before[0].maxY, accuracy: 2, "As far over it as it was, \(way)."
            )
            putAway()
            let after = restingReadings("The composer, back at the foot \(way)", reading: read) { abs($0[1].minY - before[1].minY) <= 1 }
            XCTAssertEqual(after[0].maxY, before[0].maxY, accuracy: 2, "And the thread goes back down with it, \(way).")

            // Up the thread by less than a screen, so the line is still listed.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
                withVelocity: .slow, thenHoldForDuration: 0.3
            )
            let up = restingReadings("A reader up the thread, \(way)", reading: read)
            XCTAssertGreaterThan(up[0].maxY, before[0].maxY + 20, "The end went down, \(way).")
            let typedUp = typing("The thread, under the keyboard") { _ in true }
            XCTAssertEqual(typedUp[0].maxY, up[0].maxY, accuracy: 2, "The reader is where they were, \(way).")
            putAway()
        }
    }

    /// A reader who scrolled up to an earlier answer and opened one of its
    /// tiles is where they were when they come back: the thread coming back
    /// into view is no new question. And a reader at the foot is still there.
    ///
    /// The failure it guards: the task that takes a new question to the foot
    /// runs again each time the thread appears, and the thread glided to its
    /// foot under the reader as Back landed, the earlier answer gone.
    @MainActor
    func testBackFromAPushedItemTheReaderIsWhereTheyLeftTheThread() throws {
        let app = launchScripted()
        let place = scrollUpToTheFirstOfFiveTurns(in: app)
        let banks = app.descendants(matching: .any).matching(identifier: Ids.results)
        let bank = banks.allElementsBoundByIndex
            .filter { $0.frame.minY > place.frame.maxY }
            .min { $0.frame.minY < $1.frame.minY }
        let tile = try XCTUnwrap(bank, "The first answer shows its tiles under its question.").buttons.element(boundBy: 0)
        XCTAssertTrue(tile.isHittable, "The first answer's tile is in reach.")

        tile.tap()
        let detailTitle = app.staticTexts[DemoAccessibility.rowDetailTitle]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: uiTimeout), "The tile pushes its row.")
        app.buttons["BackButton"].tap()
        XCTAssertTrue(detailTitle.waitForNonExistence(timeout: uiTimeout))
        assertTheReaderIsAt(place, in: app, "Back from the row")

        // To the foot, and the newest answer's tile: back from its row, the
        // reader is still at the foot.
        element(Ids.jumpToLatest, in: app).tap()
        let send = app.buttons[Ids.send]
        waitForTheFoot("The pill takes the reader to the foot, the newest answer above the composer", in: app) {
            newestAnswerFrame(in: app)
        }
        let newestBank = banks.allElementsBoundByIndex
            .filter { $0.isHittable }
            .max { $0.frame.minY < $1.frame.minY }
        try XCTUnwrap(newestBank, "The newest answer's tiles are in reach at the foot.").buttons.element(boundBy: 0).tap()
        XCTAssertTrue(detailTitle.waitForExistence(timeout: uiTimeout))
        app.buttons["BackButton"].tap()
        XCTAssertTrue(detailTitle.waitForNonExistence(timeout: uiTimeout))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertLessThanOrEqual(settledNewestAnswer(in: app).maxY, send.frame.minY, "Back at the foot, the newest answer is in view,")
        XCTAssertFalse(element(Ids.jumpToLatest, in: app).exists, "and nothing offers the way back to where the reader is.")
    }

    /// The same for a trip to another tab and back, which takes the thread
    /// out of view and brings it back as a push does.
    @MainActor
    func testBackFromAnotherTabTheReaderIsWhereTheyLeftTheThread() throws {
        let app = launchScripted(DemoLaunchArgument.tabs)
        let place = scrollUpToTheFirstOfFiveTurns(in: app)
        tab("Library", in: app).tap()
        XCTAssertTrue(place.question.waitForNonExistence(timeout: uiTimeout), "The thread goes with its tab.")
        tab("Ask", in: app).tap()
        XCTAssertTrue(place.question.waitForExistence(timeout: uiTimeout))
        assertTheReaderIsAt(place, in: app, "Back from the other tab")
    }

    /// A reader the thread was taking down an answer as they went to another
    /// tab comes back to the answer's end, though it landed while they were
    /// away: the other half of a return, which the tests above leave out.
    ///
    /// The failure it guards: the answer grows while the thread is out of
    /// view, where no follow runs, and by the return its stream has long
    /// stopped, so nothing owns that growth and no pill reports it. With
    /// `AskScrollFollow.threadDisappeared()` doing nothing, six runs of six
    /// came back to the question with its answer under the composer.
    ///
    /// **The model's turn, because only the model streams.** A scripted
    /// answer lands in the turn's first update, long before a tap can take
    /// the reader away, and a held turn (`DemoLaunchArgument.holdTurn`) never
    /// grows. The thread above it is scripted
    /// (`launchOnASavedThreadThatScrolls`).
    ///
    /// **The reader goes at once, before the first words.** Gone a moment
    /// after the follow's animated scroll to them, the thread was at its foot
    /// on the return in two runs of two with the follow doing nothing: the
    /// scroll view moved by the growth itself, which hides whether the follow
    /// works. A row pushed from a tile is the same trip, but the reader gets
    /// there after the first words, and with the follow doing nothing two
    /// runs of three passed.
    @MainActor
    func testBackFromAnotherTabMidAnswerTheReaderIsAtItsEnd() throws {
        let app = try launchOnASavedThreadThatScrolls(DemoLaunchArgument.tabs)
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter("What records do I own?", into: field)
        let send = app.buttons[Ids.send]
        send.tap()
        // Read once, not waited for, so the reader is gone before the first words.
        XCTAssertEqual(send.label, "Cancel", "The reader goes while the question is being answered.")
        tab("Library", in: app).tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: uiTimeout), "The thread goes with its tab.")
        // Past the demo's turn deadline (`DemoDomain.turnDeadline`, 45 s), so
        // the turn has ended whichever way it went.
        RunLoop.current.run(until: Date().addingTimeInterval(47))
        tab("Ask", in: app).tap()
        XCTAssertTrue(send.waitForExistence(timeout: uiTimeout))
        // Over before the return, or the run proves nothing: a turn still
        // answering is followed as any stream is.
        XCTAssertEqual(send.label, "Write a question", "The answer was over by the time the reader came back.")

        // Where the glide the return starts lands: the lowest of everything
        // the thread shows, the newest answer among it, above the composer.
        let parts: Set = [Ids.answer, Ids.results, Ids.evidence, Ids.basis, Ids.followUps, Ids.retry]
        waitForTheFoot("Back from the other tab, the newest answer and all of it are above the composer", in: app) {
            lowestFrame(of: parts, in: app)
        }
        XCTAssertFalse(element(Ids.jumpToLatest, in: app).exists, "and nothing offers the way back to where the reader is.")
    }

    /// A saved thread long enough to scroll, launched with `arguments` and
    /// nothing scripted: three scripted turns or more under `freshHistory`,
    /// which keeps them, then a launch that reads them back at their foot.
    /// Skips without a model, as `launch(_:)` does.
    @MainActor
    private func launchOnASavedThreadThatScrolls(_ arguments: String...) throws -> XCUIApplication {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("No on-device model on this simulator — nothing to drive.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))
        askUntilTheThreadOverflows(app)
        // The last turn's save, which is written after the turn ends.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.terminate()

        app.launchArguments = [DemoLaunchArgument.hidesTips] + arguments
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))
        let answers = app.descendants(matching: .any).matching(identifier: Ids.answer)
        XCTAssertTrue(answers.firstMatch.waitForExistence(timeout: uiTimeout), "The thread is read back.")
        return app
    }

    /// **A streamed answer ends with its follow-ups over the composer, and the
    /// chat opens there again.** The answer's tiles and its follow-ups land a
    /// moment apart under a thread already on its way to its end, and a chat
    /// read back is laid out at estimated heights first: left to one scroll,
    /// each was seen to stop hundreds of points short. On the scripted stream
    /// (`DemoLaunchArgument.scriptedStream`), so no model is needed.
    @MainActor
    func testAStreamedAnswerEndsAndOpensAgainWithItsFollowUpsOverTheComposer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedStream]
        app.launch()
        let starter = element(Ids.starters, in: app).buttons.firstMatch
        XCTAssertTrue(starter.waitForExistence(timeout: uiTimeout))
        starter.tap()
        waitForTheFollowUpsOverTheComposer(in: app)

        // A second turn, so the thread is taller than the screen.
        element(Ids.followUps, in: app).buttons.element(boundBy: 1).tap()
        let second = app.descendants(matching: .any).matching(identifier: Ids.answer).element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: turnTimeout))
        waitForTheFollowUpsOverTheComposer(in: app)
        // The turn's save, which is written after the turn ends.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.terminate()

        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.scriptedStream]
        app.launch()
        waitForTheFollowUpsOverTheComposer(in: app)
    }

    /// **An answer that goes on growing as the thread sets off for its end is
    /// all over the composer once the thread rests.** The second answer's cards
    /// are what first runs past a phone's screen, and the last line of one of
    /// them comes when the thread has been asked down to its end and hasn't
    /// drawn a frame of the way there. In tabs, as a host usually has Ask, with
    /// the composer's face in the slot where there is one, and on to a fourth
    /// turn, which runs past an iPad's screen too.
    ///
    /// The failure it guards: `AskThreadGlide`'s, where the first step went from
    /// where the thread had been, undid what the scroll view had done by itself,
    /// and read as the reader's own scroll. The follow-up rested 222 pt too low,
    /// under the tab bar.
    @MainActor
    func testAnAnswerThatGoesOnGrowingRestsOverTheComposer() {
        let app = launch(with: [DemoLaunchArgument.scriptedStream, DemoLaunchArgument.tabs]
            + (runsOnAnIPad ? [] : [DemoLaunchArgument.slot]))
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let resting = runsOnAnIPad ? field : element(Ids.slotField, in: app)
        for turn in 1...4 {
            resting.tap()
            let words = ["Question \(turn)", DemoScriptedWords.inShort] + (turn > 1 ? [DemoScriptedWords.lateLine] : [])
            let asked = words.joined(separator: ", ")
            enter(asked, into: field)
            app.buttons[Ids.send].tap()
            // Under this turn's own question. Answers can't be counted: the
            // thread is lazy, and lets go of the first ones as it grows.
            _ = restingReadings(
                "Turn \(turn), its follow-up over the composer", within: turnTimeout,
                reading: {
                    [frame(of: question(asked, in: app)), lowestFrame(of: [Ids.followUps], in: app), frame(of: resting)]
                },
                where: { $0[1].minY > $0[0].maxY && $0[1].maxY <= $0[2].minY }
            )
        }
    }

    /// Wait for the newest answer's follow-ups to come to rest between the
    /// navigation bar and the composer, all of them in view.
    @MainActor
    private func waitForTheFollowUpsOverTheComposer(in app: XCUIApplication) {
        let followUps = element(Ids.followUps, in: app)
        XCTAssertTrue(followUps.waitForExistence(timeout: turnTimeout))
        let composer = app.buttons[Ids.send]
        _ = restingFrames(
            of: [followUps, composer], "The follow-ups between the bar and the composer, all of them in view"
        ) { $0[0].maxY <= $0[1].minY && $0[0].minY > 100 }
    }

    /// Where a reader up the thread is: the first question, where it settled,
    /// with the newest question out of view.
    private struct ThreadPlace {
        let question: XCUIElement
        let frame: CGRect
        let newest: XCUIElement
    }

    /// Ask five questions, so the thread is several screens long, then scroll
    /// up until the first question is in reach, which leaves the newest one
    /// out of view and offers the pill.
    @MainActor
    private func scrollUpToTheFirstOfFiveTurns(in app: XCUIApplication) -> ThreadPlace {
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let send = app.buttons[Ids.send]
        let answers = app.descendants(matching: .any).matching(identifier: Ids.answer)
        for index in 1...5 {
            field.tap()
            enter("Question \(index) about my things", into: field)
            send.tap()
            XCTAssertTrue(answers.element(boundBy: index - 1).waitForExistence(timeout: turnTimeout))
            wait(send, label: "Write a question")
        }
        let first = question("Question 1 about my things", in: app)
        var swipes = 0
        while !(first.exists && first.isHittable), swipes < 10 {
            root(app).swipeDown()
            swipes += 1
        }
        // A place to come back to, so no place to wait for: once the swipes
        // are over, agreement alone.
        let frame = restingFrame(of: first, "The first question, where the swipes left it")
        XCTAssertTrue(first.isHittable, "The reader has scrolled up to the first question.")
        let newest = question("Question 5 about my things", in: app)
        XCTAssertFalse(newest.exists && newest.isHittable, "The newest question is out of view.")
        XCTAssertTrue(element(Ids.jumpToLatest, in: app).waitForExistence(timeout: uiTimeout), "This far up, the pill offers the way back.")
        return ThreadPlace(question: first, frame: frame, newest: newest)
    }

    /// The reader is still at `place` once any glide the thread's return
    /// could start has had time to land: the first question where it was,
    /// the newest still out of view, and the pill still offered.
    @MainActor
    private func assertTheReaderIsAt(_ place: ThreadPlace, in app: XCUIApplication, _ when: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(place.question.exists && place.question.isHittable, "\(when), the first question is still in reach,")
        XCTAssertEqual(
            restingFrame(of: place.question, "The first question").minY, place.frame.minY, accuracy: 4, "where it was,"
        )
        XCTAssertFalse(place.newest.exists && place.newest.isHittable, "the newest question is still out of view,")
        XCTAssertTrue(element(Ids.jumpToLatest, in: app).exists, "and the pill still offers the way back.")
    }

    /// The navigation bar minimizes for the reader and never for the follow,
    /// the keyboard opens it so Done can be reached, and Done leaves it open.
    /// The host's tab bar minimizes with it, for the reader alone too.
    ///
    /// In tabs, as a host usually has Ask. The bars are read by their items:
    /// XCUI reports a minimized navigation bar at its expanded frame, but with
    /// no buttons, and a minimized tab bar, an iPad's along the top included,
    /// lists no tabs.
    @MainActor
    func testTheNavigationBarMinimizesForTheReaderAndOpensForTheKeyboard() throws {
        let app = launchScripted(DemoLaunchArgument.tabs)
        try requireBarsAlongTheTopAndFoot(
            app, "the strip keeps New Chat and both tabs as the reader scrolls down, so nothing minimizes."
        )
        // So the thread has somewhere to scroll.
        askUntilTheThreadOverflows(app)
        let field = app.textFields[Ids.field]
        let newChat = app.navigationBars.buttons[Ids.clear]
        XCTAssertTrue(newChat.isHittable, "Following the answers to the foot minimizes nothing.")
        // The demo's second tab, which a minimized tab bar leaves out.
        let library = tab("Library", in: app)
        XCTAssertTrue(library.exists, "Not the tab bar either.")

        // Up the thread and back down it, so the scroll down is the reader's.
        root(app).swipeDown()
        root(app).swipeUp()
        XCTAssertTrue(newChat.waitForNonExistence(timeout: uiTimeout), "The reader's scroll down minimizes the bar.")
        XCTAssertTrue(library.waitForNonExistence(timeout: uiTimeout), "It minimizes the tab bar too.")

        field.tap()
        let done = app.buttons[Ids.done]
        XCTAssertTrue(done.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(done.isHittable, "The keyboard opens the navigation bar, so Done is there to put it away.")
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(newChat.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(newChat.isHittable, "Done leaves the bar open.")
    }

    /// Where the newest answer in the tree comes to rest
    /// (`restingReadings(_:reading:where:)`), taken once a wait for the event
    /// its motion follows has ended.
    @MainActor
    private func settledNewestAnswer(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        restingReadings("The newest answer", reading: { [newestAnswerFrame(in: app)] }, file: file, line: line)[0]
    }

    /// The newest answer's frame in the tree, or `.null` with none.
    ///
    /// The lowest `ask.answer` rather than one at an index, because the
    /// thread is lazy: on its side it keeps two answers of five, so an index
    /// taken upright names nothing once the phone has turned.
    ///
    /// **From one snapshot** (`lowestFrame(of:in:)`), not the last of the
    /// query's elements: each of those is found again by its index when its
    /// frame is read, and a lazy thread that dropped an answer between the
    /// two reads leaves that index naming nothing, which fails the test where
    /// a wait should have read again (`frame(of:)`).
    @MainActor
    private func newestAnswerFrame(in app: XCUIApplication) -> CGRect {
        lowestFrame(of: [Ids.answer], in: app)
    }

    /// Where a glide to the thread's foot lands, the pill's or the one a
    /// return starts: `lowest` at rest with its foot above the composer's top
    /// (`restingReadings(_:reading:where:)`).
    ///
    /// **Waited for there, not for a fixed time and then agreement.** Two
    /// readings that agree are also what an app too busy to draw between them
    /// gives, before the glide has started or partway down it. Read two
    /// seconds after the return, with agreement alone, a gate on a Mac at a
    /// load average of 500 to 900 had the newest answer at rest 407 pt under
    /// the composer, and the re-run passed (AskKit #130's gate, 2026-11-29). A
    /// thread that does come to rest short of its foot still fails, once
    /// `uiTimeout` is up.
    @MainActor
    private func waitForTheFoot(
        _ what: String, in app: XCUIApplication, lowest: () -> CGRect,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let send = app.buttons[Ids.send]
        _ = restingReadings(
            what, reading: { [lowest(), frame(of: send)] }, where: { $0[0].maxY <= $0[1].minY }, file: file, line: line
        )
    }

    /// The lowest frame, by its foot, of the elements in `app` whose
    /// identifier is one of `identifiers`, or `.null` with none.
    ///
    /// **From one snapshot of the app**, because each element a query lists
    /// is a round trip of its own when its frame is read, and a wait that
    /// reads a thread's every part again each beat would make one per part,
    /// each as slow as the busy Mac it is waiting out.
    @MainActor
    private func lowestFrame(of identifiers: Set<String>, in app: XCUIApplication) -> CGRect {
        guard let tree = try? app.snapshot() else { return .null }
        var lowest = CGRect.null
        var unread: [any XCUIElementSnapshot] = [tree]
        while let node = unread.popLast() {
            if identifiers.contains(node.identifier), lowest.isNull || node.frame.maxY > lowest.maxY { lowest = node.frame }
            unread.append(contentsOf: node.children)
        }
        return lowest
    }

    // MARK: The composer in a tab bar's slot

    /// The slot holds the composer's face, and a tap on it raises the screen's
    /// own composer over the keyboard: a field in the slot stays under the
    /// keyboard, so the face never takes the typing. The keyboard going takes
    /// the composer back down and leaves the draft on the face, which sends it.
    ///
    /// **Read by hittability, never by existence.** XCUI lists an element
    /// SwiftUI hides from accessibility all the same — the resting composer
    /// and the face under the keyboard both stay in its tree — while
    /// VoiceOver reaches only the one in sight. Walked from inside the demo
    /// the way VoiceOver walks it: at rest the face alone, the composer alone
    /// while it is up, and the face alone again after Done.
    @MainActor
    func testTheSlotRaisesTheComposerOverTheKeyboardAndTakesItBack() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        let face = element(Ids.slotField, in: app)
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(face.isHittable)
        let field = app.textFields[Ids.field]
        XCTAssertFalse(field.isHittable, "At rest the screen's own composer is out of reach.")

        face.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout))
        wait(field, hittable: true, "The tap raises the screen's composer.")
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY, "It sits over the keyboard.")
        wait(face, hittable: false, "The face waits under the keyboard.")

        let question = "What is the oldest thing I have"
        enter(question, into: field)
        app.buttons[Ids.done].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: uiTimeout))
        wait(field, hittable: false, "The composer goes back down with the keyboard.")
        wait(face, hittable: true, "The face is back in reach.")
        wait(face, value: question, "The face carries the draft.")

        element(Ids.slotSend, in: app).tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout), "The face's send asks it.")
    }

    /// With an empty draft there is one thing called "Your question": the
    /// field.
    ///
    /// **By existence, for once.** XCUI lists what SwiftUI hides from
    /// accessibility (the test above has that), so a second element hidden by
    /// name would still fail this.
    @MainActor
    func testOneThingIsCalledYourQuestion() {
        let app = launchScripted()
        XCTAssertTrue(app.textFields[Ids.field].waitForExistence(timeout: uiTimeout))
        let called = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Your question"))
        let found = called.allElementsBoundByIndex.map { "\($0.elementType.rawValue) \($0.frame)" }
        XCTAssertEqual(found.count, 1, "Only the field answers to the field's name: \(found)")
    }

    /// **An empty field shows no words**, in light.
    @MainActor
    func testTheEmptyComposerShowsNoWords() {
        expectNoWordsInTheEmptyComposer(in: .light)
    }

    /// The same, in dark.
    @MainActor
    func testTheEmptyComposerShowsNoWordsInDark() {
        expectNoWordsInTheEmptyComposer(in: .dark)
    }

    /// **The empty face in the slot shows no words either**: only a draft is
    /// drawn on it.
    @MainActor
    func testTheEmptyFaceShowsNoWords() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        let face = element(Ids.slotField, in: app)
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout), "The face is in the slot.")
        // The line is centred in a frame the send circle's height, so the
        // band a line of text would take is its middle half.
        expectNoInk(in: face, inset: CGSize(width: 2, height: face.frame.height / 4), "The empty face")
    }

    /// The composer with nothing in it, in `appearance`: nothing is drawn in
    /// the field. The host's hint (`AskBrand.help`) is the field's VoiceOver
    /// hint and nothing else, and SwiftUI draws no prompt for a field with an
    /// empty title.
    ///
    /// **Read off the pixels.** The hint the composer drew through 0.8.0 had no
    /// element, so XCUI never saw it: only a screenshot does. Unfocused, so
    /// the field holds no caret.
    @MainActor
    private func expectNoWordsInTheEmptyComposer(in appearance: DemoAppearance) {
        let app = launchScripted(DemoLaunchArgument.appearance, appearance.rawValue)
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout), "The composer came up.")
        wait(app.buttons[Ids.send], label: "Write a question")
        XCTAssertEqual(field.value as? String ?? "", "", "Empty at launch, since no draft outlives one.")
        XCTAssertEqual(field.placeholderValue ?? "", "", "No prompt of the system's.")
        expectNoInk(in: field, inset: CGSize(width: 2, height: 2), "The empty field")
    }

    /// Assert that `element`, less `inset` points at each edge, holds no
    /// letter: no step in brightness as sharp as a letter's edge.
    @MainActor
    private func expectNoInk(
        in element: XCUIElement, inset: CGSize, _ what: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let screenshot = element.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = what
        add(attachment)
        guard let step = Self.sharpestStep(in: screenshot.image, inset: inset) else {
            return XCTFail("\(what) couldn't be read.", file: file, line: line)
        }
        XCTAssertLessThan(step, Self.letterStep, "\(what) shows words: a step of \(step):1.", file: file, line: line)
    }

    /// The least contrast between two pixels two apart that marks a letter's
    /// edge. Measured on the iPhone 18 Pro simulator: the hint the composer
    /// drew through 0.8.0 made steps of 7.4:1 to 11:1, in light and dark and
    /// on the face, and the empty field and face 1.02:1 at most.
    private static let letterStep = 2.0

    /// The sharpest step in `image`, less `inset` points at each edge: the
    /// greatest contrast ratio between a pixel and the one two pixels across
    /// or down from it. A letter's edge goes from the ground to the ink in a
    /// pixel or two at a simulator's scale; glass blurs what lies under it, and
    /// makes no such step.
    private static func sharpestStep(in image: UIImage, inset: CGSize) -> Double? {
        guard let pixels = Pixels(image) else { return nil }
        let width = pixels.width, height = pixels.height
        func luminance(_ x: Int, _ y: Int) -> Double {
            func linear(_ byte: UInt8) -> Double {
                let value = Double(byte) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let (red, green, blue) = pixels[x, y]
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        let dx = Int((inset.width * image.scale).rounded(.up)), dy = Int((inset.height * image.scale).rounded(.up))
        let xs = dx..<(width - dx - 2), ys = dy..<(height - dy - 2)
        guard !xs.isEmpty, !ys.isEmpty else { return nil }
        var sharpest = 1.0
        for y in ys {
            for x in xs {
                let here = luminance(x, y)
                for there in [luminance(x + 2, y), luminance(x, y + 2)] {
                    sharpest = max(sharpest, (max(here, there) + 0.05) / (min(here, there) + 0.05))
                }
            }
        }
        return sharpest
    }

    /// A screenshot's pixels, in sRGB.
    private struct Pixels {
        let width: Int, height: Int
        private let data: Data, row: Int

        init?(_ image: UIImage) {
            guard let source = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  )
            else { return nil }
            context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            guard let drawn = context.makeImage(), let data = drawn.dataProvider?.data as Data? else { return nil }
            (width, height) = (source.width, source.height)
            (self.data, row) = (data, drawn.bytesPerRow)
        }

        /// The red, green and blue of the pixel `x` across and `y` down.
        subscript(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
            let offset = y * row + x * 4
            return (data[offset], data[offset + 1], data[offset + 2])
        }
    }

    /// **The first letter typed moves nothing** (house rule 4): the field, the
    /// circle and the accessory button keep their frames from the empty field
    /// to one letter.
    @MainActor
    func testTheFirstLetterTypedMovesNothing() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        let send = app.buttons[Ids.send]
        let accessory = app.buttons[DemoAccessibility.surprise]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        wait(send, label: "Dismiss keyboard")
        let empty = restingFrames(of: [field, send, accessory], "The empty composer, focused, at rest")
        field.typeText("W")
        wait(field, value: "W", "The letter landed.")
        wait(send, label: "Send")
        let typed = restingFrames(of: [field, send, accessory], "The composer with a letter in it, at rest")
        XCTAssertEqual(empty, typed, "The first letter moved the composer.")
    }

    /// The face rides with the tab bar as it minimizes: above the expanded bar,
    /// beside the Ask button on its row once the reader's scroll minimizes the
    /// bar, and back above the bar when it expands.
    ///
    /// **The minimized bar's button is placed, not read.** iOS 27.3 draws it
    /// and takes its taps, but lists nothing for it: while a tab bar is
    /// minimized, UIKit hides the whole `UITabBar` from accessibility
    /// (`accessibilityElementsHidden`), in a plain `TabView` with no slot too.
    /// So its place is taken from the expanded bar: the square at the leading
    /// end of the Ask button, which the minimized one is drawn in the middle
    /// of. A tap there has to expand the bar, so the test fails if the button
    /// is drawn anywhere else or the face covers it. iOS has stopped hiding
    /// the bar once `ask.exists` is true with the bar minimized; `ask.frame`
    /// is the place to read then.
    @MainActor
    func testTheSlotRidesBesideTheMinimizedTabBar() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        try requireBarsAlongTheTopAndFoot(
            app, "the tab bar stays whole in the strip as the reader scrolls down, so there is no row to ride beside."
        )
        let face = element(Ids.slotField, in: app)
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        let field = app.textFields[Ids.field]
        let answers = app.descendants(matching: .any).matching(identifier: Ids.answer)
        // Three turns, typed the way a reader types here, so the thread has
        // somewhere to scroll.
        for index in 1...3 {
            face.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
            enter("Question \(index) about my things", into: field)
            app.buttons[Ids.send].tap()
            XCTAssertTrue(answers.element(boundBy: index - 1).waitForExistence(timeout: turnTimeout))
            wait(element(Ids.slotSend, in: app), label: "Write a question")
        }
        let ask = tab("Ask", in: app)
        let library = tab("Library", in: app)
        XCTAssertTrue(library.exists, "The bar is expanded.")
        let expanded = restingFrames(
            of: [face, ask], "Expanded, the face sits above the bar"
        ) { $0[0].maxY <= $0[1].minY }
        let minimizedAsk = minimizedTabButton(for: expanded[1])
        let isBesideAsk = { (face: CGRect) in
            face.minX > minimizedAsk.maxX && abs(face.midY - minimizedAsk.midY) <= 4
        }

        // Up the thread and back down it, so the scroll down is the reader's.
        root(app).swipeDown()
        root(app).swipeUp()
        XCTAssertTrue(library.waitForNonExistence(timeout: uiTimeout), "The reader's scroll down minimizes the bar.")
        _ = restingFrame(
            of: face, "With the bar minimized, the face is beside the Ask button, on its row", where: isBesideAsk
        )

        root(app).swipeDown()
        XCTAssertTrue(library.waitForExistence(timeout: uiTimeout), "The reader's scroll up expands the bar.")
        _ = restingFrames(of: [face, ask], "The face goes back above it") { $0[0].maxY <= $0[1].minY }

        // Minimized again, for a tap on the button where the test places it.
        root(app).swipeUp()
        XCTAssertTrue(library.waitForNonExistence(timeout: uiTimeout), "The next scroll down minimizes it again.")
        _ = restingFrame(of: face, "The face is beside the Ask button again", where: isBesideAsk)
        tapThePoint(CGPoint(x: minimizedAsk.midX, y: minimizedAsk.midY), in: app)
        XCTAssertTrue(library.waitForExistence(timeout: uiTimeout), "A tap on the minimized Ask button expands the bar.")
    }

    /// Where the Ask button stands once the bar minimizes, from its frame in
    /// the open bar (`testTheSlotRidesBesideTheMinimizedTabBar` says why it is
    /// placed and not read).
    private func minimizedTabButton(for open: CGRect) -> CGRect {
        CGRect(x: open.minX, y: open.minY, width: open.height, height: open.height)
    }

    /// The slot is the Ask tab's: another tab has no composer in it but the
    /// host's own accessory, and coming back brings the face back in its place.
    @MainActor
    func testTheSlotIsTheAskTabsAlone() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        let face = element(Ids.slotField, in: app)
        let glance = element(DemoAccessibility.glance, in: app)
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(glance.exists, "On Ask the slot is the composer's.")
        tab("Library", in: app).tap()
        XCTAssertTrue(face.waitForNonExistence(timeout: uiTimeout), "Another tab has no composer in the slot,")
        XCTAssertTrue(glance.waitForExistence(timeout: uiTimeout), "and the host's own accessory has it.")
        tab("Ask", in: app).tap()
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout), "Back on Ask, the face is back,")
        XCTAssertTrue(face.isHittable)
        XCTAssertTrue(glance.waitForNonExistence(timeout: uiTimeout), "in the accessory's place.")
    }

    /// The keyboard put away stays away across a trip to another tab: back on
    /// Ask, the reader finds the face, not a keyboard over the tab bar.
    /// Through Done here; the send, the chevron, a tap on the screen and a
    /// drag all brought it back the same way.
    ///
    /// **Asserted as never coming back, not as gone.** The keyboard is already
    /// gone the instant Ask returns; it came back as the tab settled, so the
    /// test gives it the time it took.
    @MainActor
    func testTheKeyboardPutAwayStaysAwayAcrossATabSwitch() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        let face = element(Ids.slotField, in: app)
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        face.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout))
        let done = app.buttons[Ids.done]
        XCTAssertTrue(done.waitForExistence(timeout: uiTimeout))
        done.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: uiTimeout))

        tab("Library", in: app).tap()
        XCTAssertTrue(face.waitForNonExistence(timeout: uiTimeout))
        tab("Ask", in: app).tap()
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(keyboard.waitForExistence(timeout: 3), "Back on Ask, the keyboard stays away,")
        wait(face, hittable: true, "and the face is in reach.")
    }

    /// An item pushed over the thread hides the screen, and the face goes
    /// with it: the item has no composer for the face to raise. A trip to
    /// another tab and back finds the item still on top and the face still
    /// away, as it is after a swipe back given up partway, and going back to
    /// the thread, by the button or a swipe, brings the face back. The screen
    /// tells the slot all of this; the demo, like any host, only pushes.
    @MainActor
    func testAnItemPushedOverTheThreadTakesTheFaceWithIt() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        let face = element(Ids.slotField, in: app)
        let glance = element(DemoAccessibility.glance, in: app)
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        let tiles = element(Ids.results, in: app)
        XCTAssertTrue(tiles.waitForExistence(timeout: turnTimeout), "The scripted answer shows tiles.")
        tiles.buttons.element(boundBy: 0).tap()

        let detailTitle = app.staticTexts[DemoAccessibility.rowDetailTitle]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: uiTimeout), "The tile pushes its row,")
        XCTAssertTrue(face.waitForNonExistence(timeout: uiTimeout), "and the face goes with the thread.")

        tab("Library", in: app).tap()
        XCTAssertTrue(glance.waitForExistence(timeout: uiTimeout))
        tab("Ask", in: app).tap()
        XCTAssertTrue(glance.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(detailTitle.exists, "Back on Ask the row is still on top,")
        XCTAssertFalse(face.exists, "and the face is still away.")

        // Swiped a fifth of the way back and let go, which puts the thread in
        // sight and covers it again.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 0.3
        )
        XCTAssertTrue(detailTitle.waitForExistence(timeout: uiTimeout), "A swipe back given up leaves the row,")
        XCTAssertTrue(face.waitForNonExistence(timeout: uiTimeout), "and the face away.")

        // The system's back button, by the identifier UIKit gives it: in
        // iPhone Duo's strip it is under no navigation bar.
        app.buttons["BackButton"].tap()
        XCTAssertTrue(detailTitle.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout), "The thread coming back brings the face.")
        wait(face, hittable: true, "The face is in reach.")

        tiles.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(detailTitle.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(face.waitForNonExistence(timeout: uiTimeout))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        )
        XCTAssertTrue(detailTitle.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout), "So does a swipe all the way,")
        wait(face, hittable: true, "in reach.")
    }

    /// The face carries the screen's accessory button, here the photo button,
    /// with no hand from the host: the photo it attaches waits over the face,
    /// then over the composer the face raises, and goes with the question.
    @MainActor
    func testTheFacesPhotoButtonAttachesAPhotoThatGoesWithTheQuestion() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot, DemoLaunchArgument.photos)
        let face = element(Ids.slotField, in: app)
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        // Two photo buttons: the face's, and the resting composer's, out of reach.
        let attach = app.buttons.matching(identifier: Ids.attach).allElementsBoundByIndex.first { $0.isHittable }
        guard let attach else { return XCTFail("The face offers the photo button.") }
        attach.tap()

        let pending = element(Ids.pendingPhoto, in: app)
        XCTAssertTrue(pending.waitForExistence(timeout: uiTimeout), "The photo waits,")
        XCTAssertTrue(pending.isHittable)
        _ = restingFrames(of: [pending, face], "The photo waits over the face") { $0[0].maxY <= $0[1].minY }

        face.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        let field = app.textFields[Ids.field]
        wait(field, hittable: true, "The tap raises the composer,")
        _ = restingFrames(
            of: [pending, field], "The photo waits over the composer the face raised"
        ) { $0[0].maxY <= $0[1].minY }
        enter("What goes with this?", into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))
        XCTAssertTrue(element(Ids.questionPhoto, in: app).exists, "The photo went with the question.")
    }

    /// Wait for an element to come into reach, or go out of it. The composer
    /// and its face trade places on the keyboard's clock, so a reading taken
    /// the instant the keyboard is up or gone can land mid-trade.
    ///
    /// **Read directly, not through a predicate expectation.** Waited on as
    /// `isHittable == 1`, the face stayed out of reach for the whole ten
    /// seconds after Done, while `isHittable` read in a loop, and a fresh query
    /// for it, had it back in reach a second after the keyboard went.
    @MainActor
    private func wait(_ element: XCUIElement, hittable: Bool, _ message: String) {
        let deadline = Date().addingTimeInterval(uiTimeout)
        while element.isHittable != hittable, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(element.isHittable, hittable, message)
    }

    /// Where `element` comes to rest (`restingReadings(_:reading:where:)`),
    /// with `endsHere` saying where its motion ends.
    @MainActor
    private func restingFrame(
        of element: XCUIElement, _ what: String, where endsHere: (CGRect) -> Bool = { _ in true },
        file: StaticString = #filePath, line: UInt = #line
    ) -> CGRect {
        restingFrames(of: [element], what, where: { endsHere($0[0]) }, file: file, line: line)[0]
    }

    /// Where `elements` come to rest together (`restingReadings(_:reading:where:)`),
    /// with `endsHere` saying where their motion ends.
    @MainActor
    private func restingFrames(
        of elements: [XCUIElement], _ what: String, where endsHere: ([CGRect]) -> Bool = { _ in true },
        file: StaticString = #filePath, line: UInt = #line
    ) -> [CGRect] {
        restingReadings(what, reading: { elements.map(frame(of:)) }, where: endsHere, file: file, line: line)
    }

    /// Frames read a beat apart until they come to rest where the motion ends:
    /// `endsHere` holds of a reading, and every frame in it is where it was a
    /// beat before. For a frame the system is still moving, like the slot's
    /// as the tab bar minimizes. `what` says what that rest is, and names the
    /// failure when it doesn't come within `uiTimeout`, along with the last
    /// reading.
    ///
    /// **Where the motion ends, not stillness alone.** Two readings that agree
    /// are what a frame at rest gives, and also what an app too busy to draw
    /// between them gives, mid-motion. So a caller that knows where its motion
    /// ends says so, as the condition its assertion would check, and a reading
    /// that agrees short of it is read again: the face beside the Ask button,
    /// the first screen back at its place. A caller with no such place, one
    /// taking a place to come back to or checking that something stayed, waits
    /// first for the event the motion follows (the keyboard gone, the window
    /// turned, the chosen chat on screen), and agreement is the rest of it.
    ///
    /// **A wait that never ends fails**, rather than handing back its last
    /// reading as though it were the place.
    @MainActor
    private func restingReadings(
        _ what: String, within timeout: TimeInterval? = nil,
        reading read: () -> [CGRect], where endsHere: ([CGRect]) -> Bool = { _ in true },
        file: StaticString = #filePath, line: UInt = #line
    ) -> [CGRect] {
        let timeout = timeout ?? uiTimeout
        let deadline = Date().addingTimeInterval(timeout)
        var last = read()
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let now = read()
            if endsHere(now), Self.agree(now, last) { return now }
            last = now
        }
        XCTFail("\(what): not at rest there within \(Int(timeout)) s. Last read \(last).", file: file, line: line)
        return last
    }

    /// Whether two readings of the same frames agree, every edge within half
    /// a point. A frame XCUI can't place (`.null`) agrees with nothing.
    private static func agree(_ these: [CGRect], _ those: [CGRect]) -> Bool {
        these.count == those.count && zip(these, those).allSatisfy { this, that in
            abs(this.minX - that.minX) < 0.5 && abs(this.minY - that.minY) < 0.5
                && abs(this.maxX - that.maxX) < 0.5 && abs(this.maxY - that.maxY) < 0.5
        }
    }

    // MARK: The chrome

    @MainActor
    func testNewChatEmptiesTheThreadAndTakesTheKeyboard() {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        let newChat = app.buttons[Ids.clear]
        XCTAssertTrue(newChat.isEnabled, "New Chat is live once there is a thread to end.")
        newChat.tap()

        XCTAssertTrue(element(Ids.starters, in: app).waitForExistence(timeout: uiTimeout),
                      "The first screen comes back.")
        XCTAssertFalse(element(Ids.question, in: app).exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout),
                      "The field takes focus, so the keyboard comes up.")
    }

    // MARK: The keyboard

    /// A turn starting takes the keyboard with it, so no answer is read behind
    /// a keyboard. Asserted through the send button; a starter, a follow-up
    /// chip and Try Again all go through the same `isThinking` flip.
    @MainActor
    func testSendingPutsTheKeyboardAway() throws {
        let app = try launch()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        enter("How many things do I own in total?", into: field)

        app.buttons[Ids.send].tap()
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout),
            "Sending puts the keyboard away."
        )
        XCTAssertTrue(element(Ids.question, in: app).waitForExistence(timeout: uiTimeout))
    }

    /// A tap on the screen puts the keyboard away — for the reader who tapped
    /// the field and changed their mind.
    ///
    /// By coordinate, low on the left of the column, where there is prose and
    /// no chip: the starters sit centred, and a chip would take the tap as a
    /// send. Not near the root's top — with the keyboard up the column is
    /// bottom-anchored and the navigation bar sits over the scroll view's
    /// first hundred points, where a tap never reaches the gesture.
    @MainActor
    func testTappingTheScreenPutsTheKeyboardAway() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))

        root(app).coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.35)).tap()
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout),
            "A tap on the screen dismisses the keyboard."
        )
        XCTAssertFalse(element(Ids.question, in: app).exists, "The tap asked nothing.")
    }

    /// The send circle is a dismiss while the field is focused and empty — the
    /// one visible target for putting the keyboard away, in the one state
    /// where an arrow means nothing. Read through its label, the way the stop
    /// state is.
    @MainActor
    func testTheComposerButtonPutsTheKeyboardAway() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let button = app.buttons[Ids.send]
        wait(button, label: "Write a question")

        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        wait(button, label: "Dismiss keyboard")

        button.tap()
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout),
            "The chevron dismisses the keyboard."
        )
        wait(button, label: "Write a question")
    }

    /// The bar's Done, which is the way out the chevron cannot be: with a
    /// draft in the field the composer's circle is a send, so Done is the only
    /// affordance that puts the keyboard away without sending.
    ///
    /// Done shares the bar with the tier caption, which is the tier's name
    /// alone rather than a sentence so that there is room for Done beside it
    /// (`AskTierCaption` has the widths).
    @MainActor
    func testTheDoneItemPutsTheKeyboardAwayWithADraftInTheField() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let done = app.buttons[Ids.done]
        XCTAssertFalse(done.exists, "Done belongs to the keyboard, not to the bar at rest.")

        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(done.waitForExistence(timeout: uiTimeout))
        field.typeText("a draft")
        wait(field, value: "a draft", "The draft landed before Done.")
        wait(app.buttons[Ids.send], label: "Send")

        done.tap()
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout),
            "Done puts the keyboard away."
        )
        XCTAssertTrue(done.waitForNonExistence(timeout: uiTimeout))
        wait(field, value: "a draft", "and it keeps the draft.")
    }

    /// A field of the host's own in the thread keeps the keyboard a tap gives
    /// it, from a focused composer too, and through a tap on the prose after:
    /// the screen's ways out put away the composer's keyboard alone
    /// (`AskKeyboard`). The field is the demo's, first in the answer's footer
    /// (`DemoLaunchArgument.hostField`), where it stands above the composer
    /// with the keyboard up.
    ///
    /// **Asserted as never going, not as there.** The screen's tap resigned
    /// the field on a later turn of the main queue, 80 to 120 ms after the tap
    /// that focused it, so the keyboard was up as the tap returned either way.
    /// The composer's circle reading "Write a question" says the composer lost
    /// focus, and the typing says who has it.
    @MainActor
    func testAHostsFieldInTheThreadKeepsTheKeyboard() {
        let app = launchScripted(DemoLaunchArgument.hostField)
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        let answer = element(Ids.answer, in: app)
        XCTAssertTrue(answer.waitForExistence(timeout: turnTimeout))
        let note = element(DemoAccessibility.hostField, in: app)
        XCTAssertTrue(note.waitForExistence(timeout: uiTimeout))

        app.textFields[Ids.field].tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout))
        wait(app.buttons[Ids.send], label: "Dismiss keyboard")

        note.tap()
        wait(app.buttons[Ids.send], label: "Write a question")
        XCTAssertFalse(keyboard.waitForNonExistence(timeout: 3), "The host's field keeps the keyboard it took from the composer,")

        answer.tap()
        XCTAssertFalse(keyboard.waitForNonExistence(timeout: 3), "and a tap on the prose leaves it there.")
        note.typeText("kept")
        wait(note, value: "kept", "The keyboard is the host's field's.")
    }

    /// On a phone, whose bars run along the top, History stays in the bar
    /// while the reader types. It leaves only iPhone Duo's strip at the side,
    /// where the keyboard's predictive bar covers the strip's last item
    /// (`AskHistoryItem`), so the test skips where the bars are in the strip.
    /// Beside the Duo's fold it is never there at all: the chats are a pane.
    @MainActor
    func testHistoryStaysInTheBarWhileTheReaderTypesOnAPhone() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // A domain that keeps its chats, which is what puts History in the bar.
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))
        try requireBarsAlongTheTopAndFoot(
            app, "History leaves the strip while the reader types, and beside the fold the chats are a pane instead."
        )
        let history = app.buttons[Ids.history]
        XCTAssertTrue(history.waitForExistence(timeout: uiTimeout), "A domain that keeps its chats has the item.")

        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons[Ids.done].waitForExistence(timeout: uiTimeout), "Done came with the keyboard.")
        XCTAssertTrue(history.exists, "With the bar along the top, typing leaves History where it was.")
    }

    /// The first screen is back where it was once the keyboard has gone —
    /// through the chevron and through Done, the two ways out that never touch
    /// the scroll view, so nothing but the screen itself can put it back.
    ///
    /// `AskKeyboardScrollTarget` is what puts it back. Measured without it, this
    /// test failed on its first assertion, the starters 82.7 pt above where
    /// they started.
    ///
    /// Read off the starters' frame, polled until it is back at its place and
    /// two readings agree (`restingReadings(_:reading:where:)`): the keyboard
    /// reported gone is not taken to mean its animation has finished.
    ///
    /// Where the column ends, not how it gets there. The column can make its
    /// whole trip in a single frame on the way down and still end exactly at
    /// rest — seen in a host, never reproduced in the demo — so a pass here
    /// says nothing about the motion: `AskKeyboard` has the recordings.
    @MainActor
    func testTheFirstScreenComesBackToRestWhenTheKeyboardLeaves() {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        // The place to come back to, so no place to wait for: agreement alone,
        // once the screen is up.
        let rest = restingFrame(of: starters, "The first screen at launch").minY
        let field = app.textFields[Ids.field]
        let button = app.buttons[Ids.send]
        // Making room, the column's last line stands clear over the composer: a
        // column that moved without it would be the keyboard's inset alone, with
        // the screen never told the keyboard was there, and end under it.
        let disclosure = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Questions are answered")
        ).firstMatch
        let disclosureAtRest = restingFrame(of: disclosure, "The disclosure at launch").minY
        let makesRoom = { (message: String) in
            _ = self.restingFrames(of: [disclosure, field], message) {
                $0[0].minY < disclosureAtRest - 1 && $0[0].maxY <= $0[1].minY
            }
        }

        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        makesRoom("The keyboard's show makes room")
        wait(button, label: "Dismiss keyboard")
        button.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout))
        _ = restingFrame(of: starters, "The chevron leaves the first screen where it was") { abs($0.minY - rest) <= 1 }

        field.tap()
        let done = app.buttons[Ids.done]
        XCTAssertTrue(done.waitForExistence(timeout: uiTimeout))
        makesRoom("The second show makes room too")
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout))
        _ = restingFrame(of: starters, "Done leaves the first screen where it was") { abs($0.minY - rest) <= 1 }
    }

    /// While the reader types, the host's mark stands over the starters, in the
    /// middle of the room between the bar and "Try asking". A photo waiting
    /// leaves too little room for it, and it goes; with the photo taken out it is
    /// back.
    ///
    /// **Read off the picture**, since the mark is hidden from accessibility: the
    /// demo's is the one thing between the two drawn in the accent.
    @MainActor
    func testTheMarkStaysOverTheStartersWhileTheReaderTypes() {
        let app = launchScripted(DemoLaunchArgument.photos)
        let bar = app.navigationBars.firstMatch, heading = element(Ids.tryAsking, in: app)
        XCTAssertTrue(heading.waitForExistence(timeout: uiTimeout))
        let markRows = { () -> ClosedRange<CGFloat>? in
            Self.accentRows(in: app.screenshot().image, from: bar.frame.maxY, to: heading.frame.minY)
        }
        let atRest = restingFrame(of: heading, "The first screen at launch").minY
        XCTAssertNotNil(markRows(), "The mark is there at launch.")

        app.textFields[Ids.field].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        let raised = restingFrame(of: heading, "The column makes room") { $0.minY < atRest - 1 }.minY
        let expectMarkInTheMiddle = { (message: String) in
            guard let rows = markRows() else { return XCTFail("\(message): no mark.") }
            let middle = (rows.lowerBound + rows.upperBound) / 2
            XCTAssertEqual(middle, (bar.frame.maxY + raised) / 2, accuracy: 4, message)
        }
        expectMarkInTheMiddle("The mark stands over the starters")

        app.buttons[Ids.attach].tap()
        XCTAssertTrue(element(Ids.pendingPhoto, in: app).waitForExistence(timeout: uiTimeout), "The photo waits.")
        _ = restingFrame(of: heading, "The photo takes its room") { $0.minY < raised - 1 }
        XCTAssertNil(markRows(), "The mark goes.")
        app.buttons[Ids.removePhoto].tap()
        _ = restingFrame(of: heading, "The photo gives its room back") { abs($0.minY - raised) <= 1 }
        expectMarkInTheMiddle("The mark is back")
    }

    /// The rows of `image` between `top` and `bottom`, in points, that hold the
    /// demo's accent, a blue nothing in the first screen's words comes near. Nil
    /// for none.
    private static func accentRows(in image: UIImage, from top: CGFloat, to bottom: CGFloat) -> ClosedRange<CGFloat>? {
        guard let pixels = Pixels(image) else { return nil }
        let rows = (Int(top * image.scale)..<Int(bottom * image.scale)).filter { y in
            (0..<pixels.width).contains { x in
                let (red, _, blue) = pixels[x, y]
                return Int(blue) - Int(red) > 128
            }
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        return CGFloat(first) / image.scale...CGFloat(last + 1) / image.scale
    }

    /// Turned on its side, the first screen sets its copy beside its starters,
    /// and the whole bank sits between the bar and the composer at rest. Turned
    /// back, the screen is where it was.
    ///
    /// Stacked, the column wants about 525pt, and an iPhone 18 Pro on its side
    /// has 402 in all, so a stacked first screen puts the starters behind the
    /// composer and off the screen. iPhone Duo's outer display turned is the
    /// same case, and the only one of the Duo's shapes this simulator can make.
    @MainActor
    func testTheFirstScreenFitsAPhoneOnItsSide() throws {
        try requireXCUIDeviceToTurnTheDevice()
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        // As in `testTheFirstScreenComesBackToRestWhenTheKeyboardLeaves`.
        let rest = restingFrame(of: starters, "The first screen at launch").minY

        // Upright again even when an assertion below stops the test: whatever
        // runs next on this simulator, in any repo, expects a phone upright.
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForTurn(of: app, onItsSide: true)
        let bar = app.navigationBars.firstMatch
        let composer = app.buttons[Ids.send]
        // The heading over the bank, not only the bank: it is the top of the
        // taller half, and the first thing the bar's edge would hide.
        let heading = element(Ids.tryAsking, in: app)
        _ = restingFrames(
            of: [heading, starters, bar, composer], "Nothing of the bank is under the bar, and no starter is behind the composer"
        ) { $0[0].minY >= $0[2].maxY && $0[1].maxY <= $0[3].minY }

        XCUIDevice.shared.orientation = .portrait
        waitForTurn(of: app, onItsSide: false)
        _ = restingFrame(of: starters, "Turned back, the first screen is where it was") { abs($0.minY - rest) <= 1 }
    }

    /// The same in a tab over a host's slot, where the tab bar and the
    /// composer's face hold the foot of the screen: on its side, the bank and
    /// the disclosure sit between the bar and the face at rest.
    ///
    /// The whole column wants 241 pt there and has 206, so it lets its
    /// sentence go and offers two starters
    /// (`AskFirstScreenArrangement.trimsOverSlot`). Upright again, it has its
    /// three.
    @MainActor
    func testTheFirstScreenFitsAPhoneOnItsSideOverTheSlot() throws {
        try requireTheFaceInTheSlot()
        try requireXCUIDeviceToTurnTheDevice()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        let starters = element(Ids.starters, in: app)
        let face = element(Ids.slotField, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(face.waitForExistence(timeout: uiTimeout))
        // Upright first, whichever way the phone was left.
        XCUIDevice.shared.orientation = .portrait
        waitForTurn(of: app, onItsSide: false)
        XCTAssertEqual(questions(in: starters), 3, "Upright, the bank is whole.")

        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForTurn(of: app, onItsSide: true)
        let heading = element(Ids.tryAsking, in: app)
        let disclosure = app.staticTexts["Questions are answered on this device."]
        XCTAssertTrue(heading.exists && disclosure.exists, "The heading and the disclosure are the demo's.")
        let bar = app.navigationBars.firstMatch
        let tabBar = app.tabBars.firstMatch
        _ = restingFrames(
            of: [heading, starters, disclosure, bar, face, tabBar], "Nothing of the bank is under the bar, and neither a starter nor the disclosure is behind the face or the tab bar"
        ) { frames in
            // The face rides above the tab bar or beside it: the foot is whichever is higher.
            let foot = min(frames[4].minY, frames[5].minY)
            return frames[0].minY >= frames[3].maxY && frames[1].maxY <= foot && frames[2].maxY <= foot
        }
        XCTAssertEqual(starters.buttons.count, 2, "On its side over the slot, the bank offers two, and the list only from the bar.")

        XCUIDevice.shared.orientation = .portrait
        waitForTurn(of: app, onItsSide: false)
        XCTAssertEqual(questions(in: starters), 3, "Upright again, the bank is whole.")
    }

    /// Wait for the window to have turned onto its side, or upright again,
    /// before reading a frame after a turn: its frame at rest in the new shape
    /// (`restingReadings(_:reading:where:)`).
    ///
    /// **Turned, not turning.** The settled readings return once two a beat
    /// apart agree, and two taken before the turn begins agree: they are the
    /// frames of the shape the phone is leaving. A run that measured this read
    /// the heading mid-turn and passed.
    ///
    /// **At rest in the new shape, not one reading of it.** Each read of the
    /// window's `frame` asks the app afresh. Mid-turn on a Mac at a load
    /// average of about 600, a wait that stopped at its first reading on the
    /// side read the frame again for its assertion and found the window
    /// upright, 30 ms later (a gate on 2026-11-29). Its width and height came
    /// from two reads of their own as well.
    ///
    /// It fails where nothing turns the window. On iPhone Duo `XCUIDevice`
    /// changes the orientation the device reports and leaves both displays as
    /// they were, so a test that turns the phone has nothing to read there:
    /// it skips there first (`requireXCUIDeviceToTurnTheDevice()`), or takes
    /// the Duo as it is (`turn(_:onItsSide:)`).
    ///
    /// The window's `frame` itself, not `frame(of:)`: the window is always
    /// there, and its snapshot would carry the app's whole tree every beat.
    @MainActor
    private func waitForTurn(of app: XCUIApplication, onItsSide: Bool) {
        let window = app.windows.firstMatch
        _ = restingReadings(
            onItsSide ? "The window turns onto its side" : "The window turns upright again",
            reading: { [window.frame] }, where: { ($0[0].width > $0[0].height) == onItsSide }
        )
    }

    /// New Chat is dead until there is a chat to end.
    @MainActor
    func testNewChatIsDisabledOnAnEmptyThread() throws {
        let app = try launch()
        XCTAssertTrue(element(Ids.starters, in: app).waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(app.buttons[Ids.clear].isEnabled)
    }

    /// A grounded answer shows the rows it stood on, and a tile opens the thing
    /// it names — the whole point of `AskItemOpenAction`, and the one test that
    /// checks the opened row is the one the tile named.
    @MainActor
    func testATileOpensTheRowItNames() throws {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        // The scripted answer always has tiles, so they are asserted rather
        // than skipped when a turn shows none.
        let tiles = element(Ids.results, in: app)
        XCTAssertTrue(tiles.waitForExistence(timeout: uiTimeout), "The scripted answer shows tiles.")
        XCTAssertGreaterThan(tiles.buttons.count, 0)
        // The tile's label is the whole card — "The Long Goodbye, books · 1953"
        // — so the detail's own title is compared as a prefix of it rather than
        // for equality. What is being asserted is that the row which opened is
        // the row the tile named: the id survived the erasure the environment
        // value needs in order to exist at all.
        let tileLabel = tiles.buttons.element(boundBy: 0).label
        tiles.buttons.element(boundBy: 0).tap()
        let detailTitle = app.staticTexts[DemoAccessibility.rowDetailTitle]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: uiTimeout),
                      "Tapping a tile opens something.")
        XCTAssertTrue(tileLabel.hasPrefix(detailTitle.label),
                      "And it is the row the tile named.")
    }

    /// A row the answer names in its prose opens, as its tile does: the
    /// scripted answer names its two tiles' books, and the first name is
    /// drawn as a link (`AskProseLinks`). A tap opens the row the tile
    /// opens; a long press on it selects its words with the system's menu
    /// and opens nothing.
    @MainActor
    func testARowTheProseNamesOpensAsItsTileDoes() throws {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        let answer = element(Ids.answer, in: app)
        XCTAssertTrue(answer.waitForExistence(timeout: turnTimeout))
        let tiles = element(Ids.results, in: app)
        XCTAssertTrue(tiles.waitForExistence(timeout: uiTimeout), "The scripted answer shows tiles.")
        // "The Long Goodbye, books, 1953": the title leads the tile's label.
        let tileLabel = tiles.buttons.element(boundBy: 0).label

        // The link is the system's, inside the prose's text, labelled with
        // the words it covers.
        let link = answer.links.firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: uiTimeout), "The answer's prose links the rows it names.")
        XCTAssertTrue(tileLabel.hasPrefix(link.label), "The first name linked is the first tile's row.")

        link.tap()
        let detailTitle = app.staticTexts[DemoAccessibility.rowDetailTitle]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: uiTimeout), "A tap on the link opens something.")
        XCTAssertTrue(tileLabel.hasPrefix(detailTitle.label), "And it is the row the tile opens.")
        app.buttons["BackButton"].tap()
        XCTAssertTrue(detailTitle.waitForNonExistence(timeout: uiTimeout), "Back on the thread.")

        // A long press selects, as it does anywhere in the prose, and opens
        // nothing. The label, on purpose: the system's Copy carries no
        // identifier of AskKit's. This suite runs in English.
        link.press(forDuration: 1.2)
        XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: uiTimeout),
                      "A long press on a link selects its words with the system's menu.")
        XCTAssertFalse(detailTitle.exists, "And opens nothing.")
    }

    /// An item opens from a tile, from a row behind the evidence line and
    /// from a name in the prose, each time with the navigation bar minimized,
    /// and Back comes back to the thread.
    ///
    /// The failure it guards: a long page under a large title, as
    /// `DemoRowPage` is, never finishes its first layout when it's pushed
    /// while the bar is minimized, and the app hangs until the system kills it
    /// (`AskNavigationBarMinimization`). The demo says nothing of its pushes,
    /// as no host that uses `askItemDestination` has to.
    @MainActor
    func testAnItemOpensFromEveryPlaceWithTheBarMinimized() throws {
        let app = launchScripted()
        try requireBarsAlongTheTopAndFoot(app, "nothing minimizes there, so there is no minimized bar to push under.")
        askUntilTheThreadOverflows(app)

        minimizeTheNavigationBar(in: app)
        let tile = try XCTUnwrap(lowestInReach(tiles(in: app)), "A tile is in reach.")
        assertItOpensItsRow(tile, in: app, "A tile")

        // The newest answer's line, with room under it for its rows once the
        // reader scrolls on.
        minimizeTheNavigationBar(in: app)
        let line = try XCTUnwrap(
            lowestInReach(app.buttons.matching(identifier: Ids.evidence)), "The evidence line has a chevron."
        )
        line.tap()
        let list = element(Ids.evidenceRows, in: app)
        XCTAssertTrue(list.waitForExistence(timeout: uiTimeout), "The chevron opens the rows the answer read.")
        minimizeTheNavigationBar(in: app)
        let row = try XCTUnwrap(lowestInReach(list.buttons), "A row behind the evidence line is in reach.")
        assertItOpensItsRow(row, in: app, "A row behind the evidence line")

        minimizeTheNavigationBar(in: app)
        let name = try XCTUnwrap(
            lowestInReach(element(Ids.root, in: app).links), "A name the prose links is in reach."
        )
        assertItOpensItsRow(name, in: app, "A name in the prose")
    }

    /// A trip to an item's page leaves the thread where it was, though the
    /// navigation bar was minimized as it began and is open as it ends: at the
    /// thread's foot and up the thread, by the back button and by the swipe
    /// from the edge, three trips each, and once with the keyboard up.
    ///
    /// The failure it guards: where the safe area follows the bar, the bar that
    /// opens under the page moves the thread down by its 54 pt, and the reader
    /// comes back to another place than they left
    /// (`AskNavigationBarMinimization`). In tabs, as a host usually has Ask,
    /// so the tab bar minimizes and opens with it.
    @MainActor
    func testATripToAnItemUnderAMinimizedBarMovesNothing() throws {
        let app = launchScripted(DemoLaunchArgument.tabs)
        try requireBarsAlongTheTopAndFoot(app, "nothing minimizes there, so no bar opens under the page.")
        askUntilTheThreadOverflows(app)

        minimizeTheNavigationBar(in: app)
        try assertTripsMoveNothing(3, in: app, "At the foot") { app.buttons["BackButton"].tap() }

        // To the top, and some of the way down, so there is thread both ways.
        for _ in 1...3 { root(app).swipeDown(velocity: .fast) }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
            withVelocity: .slow, thenHoldForDuration: 0.3
        )
        XCTAssertTrue(
            app.navigationBars.buttons[Ids.clear].waitForNonExistence(timeout: uiTimeout),
            "The reader's scroll down minimizes the bar."
        )
        try assertTripsMoveNothing(3, in: app, "Up the thread") {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            )
        }

        app.textFields[Ids.field].tap()
        XCTAssertTrue(app.buttons[Ids.done].waitForExistence(timeout: uiTimeout))
        try assertTripsMoveNothing(1, in: app, "With the keyboard up") { app.buttons["BackButton"].tap() }
    }

    /// A trip to an item's page from the end of the thread leaves the reader
    /// there, with the face in a host's slot and both bars open: ask until the
    /// thread runs past the screen, open a tile, go back.
    ///
    /// The failure it guards: the face leaves the slot under the page, and with
    /// it went the space the slot takes from the thread, so the thread came
    /// back 56 pt short of its end, under the face.
    @MainActor
    func testATripToAnItemFromTheEndOfTheThreadMovesNothing() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        askUntilTheThreadOverflows(app)
        try assertTripsMoveNothing(2, in: app, "At the end") { app.buttons["BackButton"].tap() }
        // The slot goes down with the tab and comes back with it, under the
        // page.
        try assertTripsMoveNothing(1, in: app, "At the end, by way of another tab") {
            tab("Library", in: app).tap()
            XCTAssertTrue(element(DemoAccessibility.glance, in: app).waitForExistence(timeout: uiTimeout))
            tab("Ask", in: app).tap()
            XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: uiTimeout))
            app.buttons["BackButton"].tap()
        }
    }

    /// Up the thread and back to its end, with the face in a host's slot: the
    /// tab bar minimizes on the way and opens again at the end, and the last
    /// lines rest over the face, where the first answer left them.
    ///
    /// The failure it guards: `AskScreen.withComposer(_:)`'s, where the thread
    /// kept a minimized bar's space under an open one, and its last 56 pt ended
    /// under the face.
    @MainActor
    func testTheEndOfTheThreadStaysOverTheFaceAsTheTabBarOpens() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        askUntilTheThreadOverflows(app)
        let face = element(Ids.slotField, in: app)
        let read = { [self] in [lowestFrame(of: [Ids.evidence], in: app), frame(of: face)] }
        let before = restingReadings("The last answer, over the face", reading: read)

        root(app).swipeDown()
        root(app).swipeUp()
        // Where the swipe stops at the thread's end the bar is minimized, and
        // the next one, with nowhere to go, opens it.
        var after = restingReadings("The thread at its end", reading: read)
        for _ in 1...4 where after[1].minY != before[1].minY {
            root(app).swipeUp()
            after = restingReadings("The thread at its end, with the tab bar open", reading: read)
        }
        XCTAssertEqual(after[1].minY, before[1].minY, accuracy: 1, "The tab bar is open again.")
        XCTAssertEqual(after[0].maxY, before[0].maxY, accuracy: 2, "The end of the thread is over the face.")
    }

    /// A tap on a minimized tab bar opens it, and the end of the thread goes up
    /// with the face: the last lines rest over it again. Up the thread the same
    /// tap moves nothing.
    ///
    /// The failure it guards: `AskScrollFollow.restsAtItsEnd(at:)`'s, where
    /// nothing scrolled as the bar opened, and the thread's last 56 pt ended
    /// under the face. And a rise that holds the thread to its end from then
    /// on, which takes it down to the end of the rows the reader opens next. The
    /// keyboard takes the end up over the composer, and back.
    @MainActor
    func testATapThatOpensTheTabBarTakesTheEndOfTheThreadUpWithIt() throws {
        try requireTheFaceInTheSlot()
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        try requireBarsAlongTheTopAndFoot(app, "the tab bar stays whole in the strip, so no tap opens it.")
        askUntilTheThreadOverflows(app)
        let face = element(Ids.slotField, in: app)
        let library = tab("Library", in: app)
        let ask = minimizedTabButton(for: tab("Ask", in: app).frame)
        let openTheBar = { [self] in
            tapThePoint(CGPoint(x: ask.midX, y: ask.midY), in: app)
            XCTAssertTrue(library.waitForExistence(timeout: uiTimeout), "A tap on the minimized bar opens it.")
        }
        let read = { [self] in [lowestFrame(of: [Ids.evidence], in: app), frame(of: face)] }
        let open = restingReadings("The last answer, over the face", reading: read) { $0[0].maxY <= $0[1].minY }

        root(app).swipeDown()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
            withVelocity: .slow, thenHoldForDuration: 0.3
        )
        XCTAssertTrue(library.waitForNonExistence(timeout: uiTimeout), "Part of the way down minimizes the bar.")
        let before = restingReadings("A reader up the thread", reading: read)
        openTheBar()
        let after = restingReadings("The face, over the open bar", reading: read) { abs($0[1].minY - open[1].minY) <= 1 }
        XCTAssertEqual(after[0].maxY, before[0].maxY, accuracy: 1, "The reader is where they were.")

        root(app).swipeUp()
        XCTAssertTrue(library.waitForNonExistence(timeout: uiTimeout), "All the way down minimizes it too.")
        let minimized = restingReadings("The thread at its end, over the minimized bar", reading: read)
        XCTAssertGreaterThan(minimized[0].maxY, open[0].maxY + 20, "The end of the thread came down with it.")
        XCTAssertGreaterThan(before[0].maxY, minimized[0].maxY + 20, "Up the thread, its end was out of sight.")
        openTheBar()
        let back = restingReadings("The end of the thread, over the face again", reading: read) {
            abs($0[0].maxY - open[0].maxY) <= 2 && abs($0[1].minY - open[1].minY) <= 1
        }

        let done = app.buttons[Ids.done]
        face.tap()
        XCTAssertTrue(done.waitForExistence(timeout: uiTimeout), "The face raises the composer over the keyboard.")
        let field = app.textFields[Ids.field]
        let overTheComposer = { [self] in [lowestFrame(of: [Ids.evidence], in: app), frame(of: field)] }
        let typing = restingReadings("The end of the thread, over the raised composer", reading: overTheComposer) { $0[0].maxY <= $0[1].minY }
        XCTAssertLessThan(typing[0].maxY, back[0].maxY - 100, "It came up with the keyboard.")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: uiTimeout))
        let put = restingReadings("The thread, with the keyboard away", reading: read) { abs($0[1].minY - open[1].minY) <= 1 }
        XCTAssertEqual(put[0].maxY, back[0].maxY, accuracy: 2, "It went back down with it.")

        lowestInReach(app.buttons.matching(identifier: Ids.evidence))?.tap()
        XCTAssertTrue(element(Ids.evidenceRows, in: app).waitForExistence(timeout: uiTimeout), "The rows open.")
        let opened = restingReadings("The last answer's rows, open", reading: read)
        XCTAssertEqual(opened[0].minY, back[0].minY, accuracy: 20, "They open in place, under the line.")
    }

    /// Opens the lowest tile in reach and comes back, so many times over, and
    /// finds the tile where it was after each.
    @MainActor
    private func assertTripsMoveNothing(
        _ trips: Int, in app: XCUIApplication, _ place: String, back: () -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let tile = try XCTUnwrap(lowestInReach(tiles(in: app)), "\(place), a tile is in reach.", file: file, line: line)
        let before = restingFrame(of: tile, "\(place), the tile", file: file, line: line)
        let title = app.staticTexts[DemoAccessibility.rowDetailTitle]
        for trip in 1...trips {
            tile.tap()
            XCTAssertTrue(title.waitForExistence(timeout: uiTimeout), "\(place), the tile opens its page.", file: file, line: line)
            back()
            XCTAssertTrue(title.waitForNonExistence(timeout: uiTimeout), "\(place), the page goes.", file: file, line: line)
            XCTAssertEqual(
                restingFrame(of: tile, "\(place), the tile after trip \(trip)", file: file, line: line).minY, before.minY,
                accuracy: 1, "\(place), trip \(trip) leaves the thread where it was.", file: file, line: line
            )
        }
    }

    /// The tiles of every bank on the thread.
    @MainActor
    private func tiles(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: Ids.results).buttons
    }

    /// The lowest of `elements` the reader can tap, or nil with none.
    @MainActor
    private func lowestInReach(_ elements: XCUIElementQuery) -> XCUIElement? {
        elements.allElementsBoundByIndex.filter { $0.isHittable }.max { $0.frame.minY < $1.frame.minY }
    }

    /// Up the thread and back down it, so the scroll down is the reader's and
    /// the navigation bar minimizes, which a bar with no buttons shows.
    @MainActor
    private func minimizeTheNavigationBar(in app: XCUIApplication) {
        root(app).swipeDown()
        root(app).swipeUp()
        XCTAssertTrue(
            app.navigationBars.buttons[Ids.clear].waitForNonExistence(timeout: uiTimeout),
            "The reader's scroll down minimizes the bar."
        )
    }

    /// `element` opens the row it names, and Back leaves that row's page.
    @MainActor
    private func assertItOpensItsRow(
        _ element: XCUIElement, in app: XCUIApplication, _ what: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // "The Long Goodbye, books, 1953": the title leads a tile's label and
        // a row's, and is the whole of a link's.
        let label = element.label
        element.tap()
        let title = app.staticTexts[DemoAccessibility.rowDetailTitle]
        XCTAssertTrue(title.waitForExistence(timeout: uiTimeout), "\(what) opens a page.", file: file, line: line)
        XCTAssertTrue(label.hasPrefix(title.label), "\(what) opens the row it names.", file: file, line: line)
        app.buttons["BackButton"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: uiTimeout), "Back leaves the page.", file: file, line: line)
    }

    /// Copy Question, Copy Answer, Edit & Resend and Ask Again reach a reader's touch
    /// through the question bubble's menu and nowhere else in AskUI (VoiceOver
    /// has them as the bubble's actions too), and the question's tip tells the
    /// reader to open it. The bubble's words were selectable once, and a long
    /// press on them could resolve to selection and never reach the menu
    /// (`AskQuestionBubble`).
    ///
    /// Driven rather than reasoned about, because what a long press reaches
    /// is the system's decision, and a new release can change it.
    @MainActor
    func testTheQuestionBubblesContextMenuIsReachable() throws {
        let app = try launch()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()

        let question = element(Ids.question, in: app)
        XCTAssertTrue(question.waitForExistence(timeout: uiTimeout))
        question.press(forDuration: 1.2)

        // The menu's own items, by their identifiers.
        let copy = app.buttons[Ids.questionCopy]
        let askAgain = app.buttons[Ids.questionAskAgain]
        XCTAssertTrue(
            copy.waitForExistence(timeout: uiTimeout) || askAgain.waitForExistence(timeout: uiTimeout),
            "A long press on the question bubble must reach the context menu — it is the only "
            + "touch entry point to Copy Question, Copy Answer, Edit & Resend and Ask Again anywhere in AskUI."
        )
    }

    // MARK: Entry points

    /// An Ask link puts its question in the composer and the reader in front
    /// of it, and asks nothing. Handed over as a launch argument and routed the
    /// way a link the system opens is; an "Ask about this" button and a
    /// notification action arrive at the same `AskConversationStore.prefill`.
    ///
    /// The apostrophe is on purpose: it is the character the launch-argument
    /// split eats when the question is passed bare.
    @MainActor
    func testAnAskLinkPutsItsQuestionInTheComposer() {
        continueAfterFailure = false
        let question = "What's the oldest thing I have?"
        let app = XCUIApplication()
        app.launchArguments = [
            DemoLaunchArgument.hidesTips, DemoLaunchArgument.resetThread, DemoLaunchArgument.scriptedAnswer,
            DemoLaunchArgument.prefill, DemoLink.askLink(question: question)
        ]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))

        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout), "The field takes focus.")
        wait(field, value: question, "The link's question is in the composer, apostrophe and all.")
        XCTAssertFalse(element(Ids.question, in: app).exists, "A prefill never sends.")
    }

    /// A link that names one of the demo's domains opens there, whichever is on
    /// screen (`DemoHost.open(_:)`): the intent's card shows the library's rows,
    /// and a question about one is no question for the assistant.
    @MainActor
    func testALinkToTheLibraryOpensThereFromTheAssistant() {
        continueAfterFailure = false
        let question = "Tell me about the oldest thing I have"
        let app = launchScripted(
            DemoLaunchArgument.assistant, DemoLaunchArgument.prefill, DemoLink.askLink(question: question, to: .library)
        )
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        wait(field, value: question, "The link's question is in the composer.")
        // The switch is away while the keyboard is up, which the link brings.
        let done = app.buttons[Ids.done]
        XCTAssertTrue(done.waitForExistence(timeout: uiTimeout), "The field takes focus.")
        done.tap()
        let menu = app.buttons[DemoAccessibility.domainMenu]
        XCTAssertTrue(menu.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(
            menu.label, DemoDomainChoice.library.switchLabel, "On the library, though the launch opened on the assistant."
        )
    }

    /// The composer's accessory button runs the host's action. The demo's
    /// prefills a starter, so it lands the way an entry point does: a draft in
    /// a focused field, which is what turns the circle from Dismiss into Send.
    @MainActor
    func testTheComposerAccessoryRunsTheHostsAction() {
        let app = launchScripted()
        let accessory = app.buttons[DemoAccessibility.surprise]
        XCTAssertTrue(accessory.waitForExistence(timeout: uiTimeout))
        accessory.tap()

        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        wait(app.buttons[Ids.send], label: "Send")
        XCTAssertFalse(element(Ids.question, in: app).exists, "The accessory asked nothing.")
    }

    /// A photo waits over the field until the reader sends, goes with the
    /// question it was attached to, and the thread says when the answer read
    /// only the words — which, scripted, with the app answering on its own, it
    /// did.
    @MainActor
    func testAPhotoGoesWithTheQuestionItWasAttachedTo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            DemoLaunchArgument.hidesTips, DemoLaunchArgument.resetThread, DemoLaunchArgument.scriptedAnswer, DemoLaunchArgument.photos
        ]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))

        let attach = app.buttons[Ids.attach]
        XCTAssertTrue(attach.waitForExistence(timeout: uiTimeout), "The composer offers a photo.")
        attach.tap()
        let pending = element(Ids.pendingPhoto, in: app)
        XCTAssertTrue(pending.waitForExistence(timeout: uiTimeout), "The photo waits over the field.")
        app.buttons[Ids.removePhoto].tap()
        XCTAssertTrue(pending.waitForNonExistence(timeout: uiTimeout), "Taken back out, it is gone.")

        attach.tap()
        XCTAssertTrue(pending.waitForExistence(timeout: uiTimeout))
        let field = app.textFields[Ids.field]
        field.tap()
        enter("What goes with this?", into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        XCTAssertTrue(element(Ids.questionPhoto, in: app).exists, "The photo sits with its question.")
        XCTAssertFalse(pending.exists, "And left the composer with it.")
        XCTAssertTrue(
            element(Ids.photoUnread, in: app).exists,
            "The answer read only the words, and the thread says so."
        )
    }

    /// A photo is enough to send: with the field empty the circle is Send,
    /// before the field has focus and after, and the photo is the question.
    /// Nothing here waits for an answer, which only a model can give to a
    /// photo alone.
    @MainActor
    func testAPhotoSendsWithTheFieldEmpty() {
        let app = launch(with: [DemoLaunchArgument.photos])
        let send = app.buttons[Ids.send]
        wait(send, label: "Write a question")
        app.buttons[Ids.attach].tap()
        let pending = element(Ids.pendingPhoto, in: app)
        XCTAssertTrue(pending.waitForExistence(timeout: uiTimeout), "The photo waits,")
        wait(send, label: "Send")
        app.textFields[Ids.field].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        wait(send, label: "Send")
        send.tap()
        XCTAssertTrue(element(Ids.question, in: app).waitForExistence(timeout: uiTimeout), "The photo is the question,")
        XCTAssertTrue(pending.waitForNonExistence(timeout: uiTimeout), "and has left the composer.")
    }

    /// A picture pasted into the field waits over it as a picked one does, and
    /// one that can't be read says so and attaches nothing.
    ///
    /// The menu's own label, on purpose: the system's Paste carries no
    /// identifier of AskKit's. This suite runs in English.
    @MainActor
    func testAPastedPhotoAttachesAndOneThatCannotBeReadSaysSo() {
        let app = launch(with: [DemoLaunchArgument.photos])
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        let paste = app.menuItems["Paste"]
        let pending = element(Ids.pendingPhoto, in: app)

        // Words under a picture's type: what a damaged picture comes to.
        UIPasteboard.general.setData(Data("no picture".utf8), forPasteboardType: "public.png")
        field.press(forDuration: 1.2)
        XCTAssertTrue(paste.waitForExistence(timeout: uiTimeout), "The field offers to paste a picture.")
        paste.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: uiTimeout), "One that can't be read says so,")
        XCTAssertFalse(pending.exists, "and attaches nothing.")
        alert.buttons.firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: uiTimeout))

        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        field.press(forDuration: 1.2)
        XCTAssertTrue(paste.waitForExistence(timeout: uiTimeout))
        paste.tap()
        XCTAssertTrue(pending.waitForExistence(timeout: uiTimeout), "One that can be read waits over the field.")
    }

    // MARK: Under an answer

    /// A pick says why, and offers another. Typed rather than tapped: no
    /// starter asks for a pick.
    @MainActor
    func testAPickSaysWhyAndOffersAnotherPick() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter("What should I read tonight?", into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        XCTAssertTrue(element(Ids.basis, in: app).waitForExistence(timeout: uiTimeout), "A pick says why.")
        XCTAssertTrue(element(DemoAccessibility.spanCard, in: app).exists, "The turn's payload reaches the footer.")
        let another = app.buttons[Ids.anotherPick]
        XCTAssertTrue(another.waitForExistence(timeout: uiTimeout), "A pick offers another.")
        another.tap()

        let questions = app.descendants(matching: .any).matching(identifier: Ids.question)
        let deadline = Date().addingTimeInterval(uiTimeout)
        while questions.count < 2, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertGreaterThanOrEqual(questions.count, 2, "Another pick asks the question again.")
    }

    /// An answer that offers to do something waits for the reader: AskKit's
    /// line says so over the card, which is the whole answer, with what it read
    /// and the thumbs under it. Nothing happens before the tap, and afterwards
    /// the line is gone and the card says what came of it where its buttons
    /// were.
    @MainActor
    func testAnOfferWaitsForTheReadersYes() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter("Can I lend The Peregrine to Sam?", into: field)
        app.buttons[Ids.send].tap()

        let line = element(Ids.proposalLine, in: app)
        XCTAssertTrue(line.waitForExistence(timeout: turnTimeout), "A line says the card waits.")
        XCTAssertEqual(line.label, "Nothing changes until you choose “Mark as lent”.", "And names its button.")
        XCTAssertFalse(element(Ids.answer, in: app).exists, "The card is the whole answer.")
        let confirm = app.buttons[Ids.proposalConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout), "The answer offers to do it.")
        XCTAssertLessThanOrEqual(line.frame.maxY, confirm.frame.minY, "The line is over the card.")
        XCTAssertTrue(app.buttons[Ids.proposalDecline].exists, "And offers not to.")
        XCTAssertFalse(element(Ids.proposalOutcome, in: app).exists, "Nothing is done before the tap.")
        XCTAssertTrue(app.buttons[Ids.feedbackNegative].waitForExistence(timeout: uiTimeout), "It can be rated.")
        assertTheLineAndTheThumbsAreUnderTheCard(in: app)

        confirm.tap()
        let outcome = element(Ids.proposalOutcome, in: app)
        XCTAssertTrue(outcome.waitForExistence(timeout: uiTimeout), "The card says what came of it.")
        XCTAssertEqual(outcome.label, "Marked The Peregrine as lent.", "In the app's words, and nothing else.")
        // Gone, not faded: a button at zero opacity is still one VoiceOver
        // lands on, and still one this query finds.
        XCTAssertTrue(
            app.buttons[Ids.proposalConfirm].waitForNonExistence(timeout: uiTimeout),
            "And there is nothing left to tap."
        )
        XCTAssertFalse(line.exists, "Nor a line saying it waits.")
        XCTAssertLessThanOrEqual(
            outcome.frame.maxY, app.buttons[Ids.feedbackPositive].frame.minY, "The thumbs stay under the card."
        )
    }

    // MARK: Undo

    private static let lent = "Marked The Peregrine as lent."
    private static let undone = "Undone"

    /// Ask to lend a book and say yes on the card.
    @MainActor
    private func lendTheBook(in app: XCUIApplication) {
        sayYes(to: "Can I lend The Peregrine to Sam?", in: app)
        wait(element(Ids.proposalOutcome, in: app), label: Self.lent)
    }

    @MainActor
    private func ask(_ question: String, in app: XCUIApplication) {
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter(question, into: field)
        app.buttons[Ids.send].tap()
    }

    /// Ask something whose answer is a card, and choose its button.
    @MainActor
    private func sayYes(to question: String, in app: XCUIApplication) {
        ask(question, in: app)
        let confirm = app.buttons[Ids.proposalConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: turnTimeout), "The answer offers to do it.")
        confirm.tap()
    }

    /// An order is a card with no words, and no tool offered it: what the model
    /// made of the request did (`DemoDomain.chatActions`). A question after it
    /// is answered as ever, below the card.
    @MainActor
    func testAnOrderIsACard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedStream]
        app.launch()
        sayYes(to: "Mark The Peregrine as lent.", in: app)
        wait(element(Ids.proposalOutcome, in: app), label: Self.lent)
        XCTAssertTrue(app.buttons[Ids.proposalUndo].exists, "The list runs the action, and can take it back.")

        ask("What are my oldest books?", in: app)
        // A card has none.
        XCTAssertTrue(element(Ids.followUps, in: app).waitForExistence(timeout: turnTimeout), "A question goes on to the session.")
    }

    /// What the app asks by itself has its answers under it in a new chat, where no
    /// model has answered, and each is a card by its title.
    @MainActor
    func testTheAppsOwnQuestionHasItsAnswersInANewChat() {
        continueAfterFailure = false
        let app = launchScripted()
        ask("Mark one of them as lent", in: app)
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout), "The app asks which.")
        let answers = element(Ids.followUps, in: app)
        XCTAssertTrue(answers.waitForExistence(timeout: uiTimeout), "With those it means to tap.")
        XCTAssertEqual(answers.buttons.count, 2)
        keep("which-one", of: app)
        answers.buttons.element(boundBy: 1).tap()
        let confirm = app.buttons[Ids.proposalConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: turnTimeout), "One is its card, with no model.")
        confirm.tap()
        wait(element(Ids.proposalOutcome, in: app), label: "Marked Go as lent.")
    }

    /// Two changes in one request are two cards, one after the other: the first
    /// says what comes after it, and the second comes once that is answered, each
    /// with an Undo of its own. What is asked in between ends the rest, and the
    /// thread says so.
    @MainActor
    func testTwoChangesComeOneCardAtATime() {
        continueAfterFailure = false
        let app = launch(with: [DemoLaunchArgument.scriptedStream])
        ask("Mark The Peregrine as lent and mark Go as lent.", in: app)
        let line = element(Ids.proposalLine, in: app), confirm = app.buttons[Ids.proposalConfirm]
        XCTAssertTrue(line.waitForExistence(timeout: turnTimeout), "The first change is a card.")
        XCTAssertEqual(line.label, "Nothing changes until you choose “Mark as lent”.\nStill to come: “mark Go as lent”.")
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout))
        XCTAssertLessThanOrEqual(line.frame.maxY, confirm.frame.minY, "Which is said, and read out, before its button.")
        XCTAssertEqual(app.buttons.matching(identifier: Ids.proposalConfirm).count, 1, "One live card at a time.")
        keep("first-of-two", of: app)
        confirm.tap()

        wait(element(Ids.proposalOutcome, in: app), label: Self.lent)
        let second = app.descendants(matching: .any).matching(identifier: Ids.question)
            .matching(NSPredicate(format: "value == 'mark Go as lent'"))
        XCTAssertTrue(second.firstMatch.waitForExistence(timeout: turnTimeout), "The second comes by itself, in the reader's words.")
        XCTAssertTrue(confirm.waitForExistence(timeout: turnTimeout), "And waits for a yes of its own.")
        XCTAssertEqual(line.label, "Nothing changes until you choose “Mark as lent”.", "Nothing comes after it.")
        XCTAssertFalse(element(Ids.furtherChanges, in: app).exists, "And nothing was left out.")
        keep("second-of-two", of: app)
        confirm.tap()
        let undos = app.buttons.matching(identifier: Ids.proposalUndo)
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: undos)
        XCTAssertEqual(XCTWaiter().wait(for: [both], timeout: turnTimeout), .completed, "Each can be undone by itself.")
    }

    /// A new message while a card waits is the end of what hadn't come.
    @MainActor
    func testWhatHadntComeIsLeftOutOnceSomethingElseIsAsked() {
        let app = launch(with: [DemoLaunchArgument.scriptedStream])
        ask("Mark The Peregrine as lent and mark Go as lent.", in: app)
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: turnTimeout))
        ask("What are my oldest books?", in: app)
        XCTAssertTrue(element(Ids.followUps, in: app).waitForExistence(timeout: turnTimeout), "It is answered as ever.")
        XCTAssertEqual(
            element(Ids.furtherChanges, in: app).label, "Left out: “mark Go as lent”. Ask again for what you still want.", "The thread says so."
        )
        XCTAssertFalse(app.buttons[Ids.proposalConfirm].exists, "Neither card is left to tap.")
        keep("left-out", of: app)
    }

    /// Keep a picture of the screen with the run.
    @MainActor
    private func keep(_ name: String, of app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Ask for something the two readings of the library's actions each have
    /// another of (`DemoScriptedSeam`), and wait for what it can be.
    @MainActor
    private func askWhatCanBeReadTwoWays(about record: String = "Kind of Blue", in app: XCUIApplication) -> XCUIElementQuery {
        ask("Put \(record) away for now.", in: app)
        let choices = app.buttons.matching(identifier: Ids.choice)
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: turnTimeout), "It asks which was meant.")
        XCTAssertEqual(choices.allElementsBoundByIndex.map(\.label), [
            "Leave out of picks: \(record)", "Put in the bag: \(record)", "Edit a detail: \(record)"
        ])
        return choices
    }

    /// Where it isn't clear what was asked for, the reader chooses. What the one
    /// they choose still needs is asked for in its form, which has the thing in
    /// it already, and nothing is done before its card. The rest stays to be
    /// read.
    @MainActor
    func testTheReaderChoosesWhatWasMeantAndFillsInTheRest() {
        let app = launch(with: [DemoLaunchArgument.scriptedStream])
        let choices = askWhatCanBeReadTwoWays(in: app)
        choices.element(boundBy: 0).tap()

        let form = element(Ids.actionForm, in: app)
        XCTAssertTrue(form.waitForExistence(timeout: turnTimeout), "It needs a length of time.")
        XCTAssertTrue(app.staticTexts["Kind of Blue"].waitForExistence(timeout: uiTimeout), "What was said is filled in.")
        goOn(in: app)
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: uiTimeout), "The card is on the thread.")
        XCTAssertTrue(form.waitForNonExistence(timeout: uiTimeout))
        XCTAssertEqual(choices.count, 0, "Nothing is left to choose.")
        XCTAssertEqual(app.staticTexts.matching(identifier: Ids.choice).count, 3, "What there was can still be read.")
        XCTAssertFalse(element(Ids.noChoice, in: app).exists)
    }

    /// An action that has all it needs is a card at once, and none of them is
    /// the chat's to answer.
    @MainActor
    func testNoneOfTheChoicesIsAnsweredInTheChat() {
        let app = launch(with: [DemoLaunchArgument.scriptedStream])
        _ = askWhatCanBeReadTwoWays(in: app)
        app.buttons[Ids.noChoice].tap()
        XCTAssertTrue(element(Ids.followUps, in: app).waitForExistence(timeout: turnTimeout), "The chat answers it.")

        askWhatCanBeReadTwoWays(about: "Rumours", in: app).element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: turnTimeout))
        XCTAssertFalse(element(Ids.actionForm, in: app).exists)
    }

    /// "Undo that" is a card that names the change, and a yes to it undoes the
    /// change on its own card.
    @MainActor
    func testUndoThatIsACardForTheLastChange() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedStream]
        app.launch()
        sayYes(to: "Mark The Peregrine as lent.", in: app)
        wait(element(Ids.proposalOutcome, in: app), label: Self.lent)

        ask("Undo that.", in: app)
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: turnTimeout), "It asks before it undoes anything.")
        let named = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Undo this change' AND label CONTAINS 'Mark The Peregrine as lent'"))
        XCTAssertTrue(named.firstMatch.exists, "And names the change.")
        XCTAssertEqual(element(Ids.proposalOutcome, in: app).label, Self.lent, "Which stands until then.")
        keep("undo-that", of: app)

        app.buttons[Ids.proposalConfirm].tap()
        let undone = app.descendants(matching: .any).matching(identifier: Ids.proposalOutcome)
            .matching(NSPredicate(format: "label == %@", Self.undone))
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: undone)
        XCTAssertEqual(XCTWaiter().wait(for: [both], timeout: turnTimeout), .completed, "Both cards say so.")
        XCTAssertFalse(app.buttons[Ids.proposalUndo].exists, "Nothing is left to undo.")
    }

    /// A card says what it did with Undo beside it, for as long as the chat is
    /// kept: here in the chat a second launch opens on. Undone, it says so,
    /// has no Undo left, and what it changed is changed back.
    @MainActor
    func testAChangeIsUndoneFromItsCardAfterARelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        lendTheBook(in: app)
        XCTAssertTrue(app.buttons[Ids.proposalUndo].exists, "Undo is beside what the card did.")
        app.terminate()

        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        let undo = app.buttons[Ids.proposalUndo]
        XCTAssertTrue(undo.waitForExistence(timeout: uiTimeout), "And still there on the next launch.")
        openTheSettings(in: app)
        XCTAssertTrue(element(DemoAccessibility.loan, in: app).waitForExistence(timeout: uiTimeout), "The book is out.")
        closeTheSettings(in: app)
        undo.tap()
        wait(element(Ids.proposalOutcome, in: app), label: Self.undone)
        XCTAssertTrue(undo.waitForNonExistence(timeout: uiTimeout), "Undone once, and nothing left to undo.")

        openTheSettings(in: app)
        XCTAssertTrue(app.staticTexts["On Loan"].waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(element(DemoAccessibility.loan, in: app).exists, "The book is back.")
    }

    /// A change the reader has since made again somewhere else is left as it
    /// is: the card keeps what it did, and says why under it.
    @MainActor
    func testAnUndoLeavesALaterChangeAlone() {
        let app = launchScripted()
        lendTheBook(in: app)
        openTheSettings(in: app)
        let returned = app.buttons[DemoAccessibility.returned]
        XCTAssertTrue(returned.waitForExistence(timeout: uiTimeout), "The settings card lists the book.")
        returned.tap()
        XCTAssertTrue(returned.waitForNonExistence(timeout: uiTimeout))
        closeTheSettings(in: app)

        app.buttons[Ids.proposalUndo].tap()
        let refusal = element(Ids.proposalUndoOutcome, in: app)
        XCTAssertTrue(refusal.waitForExistence(timeout: uiTimeout), "The card says why nothing was undone.")
        XCTAssertEqual(refusal.label, "This was changed since, so it was left as it is.")
        XCTAssertEqual(element(Ids.proposalOutcome, in: app).label, Self.lent, "What it did still stands over it.")
        XCTAssertTrue(app.buttons[Ids.proposalUndo].isEnabled, "And Undo can be tried again.")
    }

    /// Why an Undo was refused is lines long at the largest text size, under a
    /// card that already filled the screen, and comes into view over the
    /// composer by itself.
    @MainActor
    func testWhatCameOfACardIsInViewAtTheLargestTextSize() {
        let app = launchScripted("-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        lendTheBook(in: app)
        openTheSettings(in: app)
        let returned = app.buttons[DemoAccessibility.returned]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: uiTimeout))
        for _ in 0..<6 where !returned.isHittable { app.swipeUp() }
        returned.tap()
        closeTheSettings(in: app)

        let undo = app.buttons[Ids.proposalUndo]
        XCTAssertTrue(undo.waitForExistence(timeout: uiTimeout))
        undo.tap()
        let refusal = element(Ids.proposalUndoOutcome, in: app)
        XCTAssertTrue(refusal.waitForExistence(timeout: uiTimeout))
        let composer = app.textFields[Ids.field]
        _ = restingReadings(
            "The reason, over the composer", reading: { [frame(of: refusal), frame(of: composer)] },
            where: { !$0[0].isEmpty && $0[0].maxY <= $0[1].minY }
        )
    }

    /// Command-Z undoes the card's change and Shift-Command-Z makes it again,
    /// through the window's own undo stack, with the card following, whether
    /// the keyboard undid it or the card.
    @MainActor
    func testTheKeyboardUndoesAndRedoesTheCardsChange() {
        let app = launchScripted(DemoLaunchArgument.assistant)
        sayYes(to: "Remind me to water the plants at 6 PM", in: app)
        let outcome = element(Ids.proposalOutcome, in: app)
        let added = "Reminder added: water the plants, at 6 PM."
        wait(outcome, label: added)

        press("z", .command, in: app)
        wait(outcome, label: Self.undone)
        press("z", [.command, .shift], in: app)
        wait(outcome, label: added)
        // The card's own Undo is on that stack too, so Redo follows it.
        app.buttons[Ids.proposalUndo].tap()
        wait(outcome, label: Self.undone)
        press("z", [.command, .shift], in: app)
        wait(outcome, label: added)
    }

    // MARK: Handed off

    /// A card opens the app's own sheet over the chat, and says what came of
    /// it: swiped away, that it wasn't done, with the offer still there, and
    /// saved, the app's line with Undo. Neither the demo's sheet nor the test
    /// says that it was closed: SwiftUI letting the sheet's item go does
    /// (`AskHandOffReport`).
    @MainActor
    func testASheetACardOpensSaysWhatCameOfIt() {
        continueAfterFailure = false
        let app = launchScripted()
        sayYes(to: "Help me review The Dispossessed", in: app)
        let review = element(DemoAccessibility.reviewField, in: app)
        XCTAssertTrue(review.waitForExistence(timeout: uiTimeout), "The card opens the app's editor.")
        // From the sheet's bar to the foot of the screen: a swipe of the bar's
        // own stays inside it, and the sheet springs back.
        app.navigationBars["The Dispossessed"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(review.waitForNonExistence(timeout: uiTimeout), "Swiped away.")
        let outcome = element(Ids.proposalOutcome, in: app)
        wait(outcome, label: "Not done")

        app.buttons[Ids.proposalConfirm].tap()
        XCTAssertTrue(review.waitForExistence(timeout: uiTimeout), "And offers it again.")
        review.typeText("Twice as good the second time.")
        app.buttons[DemoAccessibility.reviewSave].tap()
        wait(outcome, label: "Saved your review of The Dispossessed.")
        XCTAssertFalse(app.buttons[Ids.proposalConfirm].exists, "Finished, there is nothing left to open.")

        app.buttons[Ids.proposalUndo].tap()
        wait(outcome, label: Self.undone)
    }

    /// The app gone with the sheet up, as the system can end one behind the
    /// camera: the card can't tell what came of it, says so, and opens it
    /// again.
    @MainActor
    func testACardOpensAgainWhatTheAppQuitWithOpen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        sayYes(to: "Help me review The Dispossessed", in: app)
        let review = element(DemoAccessibility.reviewField, in: app)
        XCTAssertTrue(review.waitForExistence(timeout: uiTimeout))
        // The yes is saved as the sheet opens, and nothing on screen says when.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.terminate()

        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        let outcome = element(Ids.proposalOutcome, in: app)
        XCTAssertTrue(outcome.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(outcome.label, "Can’t tell whether this was done")
        app.buttons[Ids.proposalConfirm].tap()
        XCTAssertTrue(review.waitForExistence(timeout: uiTimeout))
    }

    /// A page a card opens is pushed on the chat's own stack, and the card says
    /// that it was opened and no more.
    @MainActor
    func testAPageACardOpensSaysOnlyThatItWasOpened() {
        let app = launchScripted()
        sayYes(to: "Show my library by year", in: app)
        XCTAssertTrue(element(DemoAccessibility.yearsPage, in: app).waitForExistence(timeout: uiTimeout))
        app.navigationBars.buttons.firstMatch.tap()
        let outcome = element(Ids.proposalOutcome, in: app)
        XCTAssertTrue(outcome.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(outcome.label, "Opened in the app")
        XCTAssertFalse(app.buttons[Ids.proposalConfirm].exists)
        XCTAssertFalse(app.buttons[Ids.proposalOpenAgain].exists)
    }

    // MARK: Chosen from the list

    /// Open the list of actions from the bar and choose the one titled `title`.
    @MainActor
    private func choose(_ title: String, submitting: Bool = false, in app: XCUIApplication) {
        let actions = app.buttons[Ids.actions]
        XCTAssertTrue(actions.waitForExistence(timeout: uiTimeout), "The bar has the list.")
        actions.tap()
        XCTAssertTrue(element(Ids.actionList, in: app).waitForExistence(timeout: uiTimeout))
        let row = found(title, among: Ids.actionRow, in: app)
        if submitting {
            app.searchFields.firstMatch.typeText("\n")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout), "Return on the search puts its keyboard away.")
        }
        row.tap()
    }

    /// The row a search of the list on screen leaves for `title`.
    @MainActor
    private func found(_ title: String, among identifier: String, in app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        field.typeText(title)
        let row = app.buttons.matching(identifier: identifier).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout), "The search finds \(title).")
        return row
    }

    /// The whole way with no model asked: an action, the thing it is about,
    /// what else it needs, and the card a request would have, confirmed and
    /// undone as any is.
    @MainActor
    func testAnActionIsChosenFilledInAndDone() {
        let app = launchScripted()
        choose("Good for", in: app)
        found("The Peregrine", among: Ids.actionThing, in: app).tap()
        XCTAssertTrue(element(Ids.actionForm, in: app).waitForExistence(timeout: uiTimeout), "It needs more than the thing.")
        app.buttons["Guests"].tap()
        app.buttons["A trip"].tap()
        XCTAssertTrue(app.buttons["Guests"].isSelected, "Several can be chosen.")
        let goOn = app.buttons[Ids.actionContinue]
        XCTAssertTrue(goOn.wait(for: \.isEnabled, toEqual: true, timeout: uiTimeout))
        goOn.tap()

        let confirm = app.buttons[Ids.proposalConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout), "The card is on the thread.")
        XCTAssertTrue(element(Ids.actionForm, in: app).waitForNonExistence(timeout: uiTimeout), "And the list has gone.")
        XCTAssertEqual(confirm.label, "Set Occasions", "An action titled with its field has a verb on its card.")
        confirm.tap()
        let outcome = element(Ids.proposalOutcome, in: app)
        wait(outcome, label: "The Peregrine: good for a trip and guests.")
        app.buttons[Ids.proposalUndo].tap()
        wait(outcome, label: Self.undone)
    }

    /// A form whose text two choices say, a thing and which of its details,
    /// opens on that text and follows the second, until the reader writes. What
    /// was there or what is empty is nothing to go on with.
    @MainActor
    func testAFormFollowsTheTwoChoicesItStartsFrom() {
        let app = launchScripted()
        choose("Edit a detail", in: app)
        found("The Peregrine", among: Ids.actionThing, in: app).tap()
        let text = theTextField(in: app)
        // An empty field's value is its prompt.
        for (detail, words) in [
            ("Where it is kept", "The shelf in the hall"), ("Where it came from", "A market in Hay"), ("What is written in it", "Optional")
        ] {
            app.buttons[detail].tap()
            wait(text, value: words, "It opens on what is there.")
            XCTAssertFalse(app.buttons[Ids.actionContinue].isEnabled)
        }
        fillInTheText("To Ana", in: app)
        app.buttons["Where it is kept"].tap()
        goOn(in: app)
        XCTAssertTrue(
            app.staticTexts["The Peregrine, where it is kept: To Ana"].waitForExistence(timeout: uiTimeout), "What the reader wrote stays."
        )
    }

    /// What the app suggests can be gone on with as it stands.
    @MainActor
    func testASuggestionCanBeGoneOnWith() {
        let app = launchScripted()
        choose("Set quiet hours", in: app)
        XCTAssertTrue(element(Ids.actionForm, in: app).waitForExistence(timeout: uiTimeout))
        goOn(in: app)
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: uiTimeout), "The card is on the thread.")
    }

    /// An action's name is the page's own first line, which wraps where the bar
    /// would cut it. The bar says it once that has scrolled away.
    @MainActor
    func testAnActionsNameIsOnItsPageAndThenInTheBar() {
        let title = "Leave out of picks"
        let app = launchScripted()
        choose(title, in: app)
        let things = element(Ids.actionThings, in: app)
        XCTAssertTrue(things.waitForExistence(timeout: uiTimeout))
        let onPage = things.staticTexts[title], inBar = app.navigationBars.staticTexts[title]
        XCTAssertTrue(onPage.waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(inBar.exists, "It is said once.")
        things.swipeUp()
        XCTAssertTrue(inBar.waitForExistence(timeout: uiTimeout))
        found("The Peregrine", among: Ids.actionThing, in: app).tap()
        let form = element(Ids.actionForm, in: app)
        XCTAssertTrue(form.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(form.staticTexts[title].waitForExistence(timeout: uiTimeout), "And so is a form's.")
        XCTAssertTrue(inBar.waitForNonExistence(timeout: uiTimeout))
    }

    /// The list goes for good as its card lands, with the software keyboard up
    /// for a search of the things.
    @MainActor
    func testTheListStaysClosedAfterASearchOfTheThings() {
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        choose("Mark as lent", in: app)
        let row = found("The Peregrine", among: Ids.actionThing, in: app)
        waitForTheKeyboard(in: app)
        row.tap()
        expectTheListGone(in: app)
    }

    /// And up for a field of the form.
    @MainActor
    func testTheListStaysClosedAfterAFormThatWasTypedIn() {
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        choose("Add a note", in: app)
        found("The Peregrine", among: Ids.actionThing, in: app).tap()
        fillInTheText("Hawks", in: app)
        waitForTheKeyboard(in: app)
        goOn(in: app)
        expectTheListGone(in: app)
    }

    /// And minimized on iPad, for a name typed after a year chosen from a menu,
    /// with the search of the list ended by Return.
    @MainActor
    func testTheListStaysClosedAfterReturnATextAndAMenu() {
        fillInAShelf(submitting: true)
    }

    /// The same with the search's own keyboard still up as the row is tapped.
    @MainActor
    func testTheListStaysClosedAfterATextAndAMenu() {
        fillInAShelf(submitting: false)
    }

    /// The same for a form of one text and nothing else.
    @MainActor
    func testTheListStaysClosedAfterReturnAndATextAlone() {
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        choose("Name the library", submitting: true, in: app)
        typeWithTheKeyboardMinimized("Hawks", in: app)
        goOn(in: app)
        expectTheListGone(in: app)
        bringTheKeyboardBack(in: app)
    }

    @MainActor
    func testReturnEndsTheTypingOfAName() {
        let app = launchScripted()
        choose("Name the library", in: app)
        fillInTheText("Hawks\n", in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout), "The typing has ended.")
        XCTAssertEqual(theTextField(in: app).value as? String, "Hawks")
    }

    @MainActor
    func testReturnStartsALineInANote() {
        let app = launchScripted()
        choose("Add a note", in: app)
        found("The Peregrine", among: Ids.actionThing, in: app).tap()
        fillInTheText("Hawks\nOwls", in: app)
        XCTAssertEqual(theTextField(in: app).value as? String, "Hawks\nOwls")
    }

    /// Choose a year for a new shelf, and then type its name.
    @MainActor
    private func fillInAShelf(submitting: Bool) {
        let app = launchScripted(DemoLaunchArgument.tabs, DemoLaunchArgument.slot)
        choose("New shelf", submitting: submitting, in: app)
        element(Ids.actionForm, in: app).buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Which year?")).firstMatch.tap()
        let year = app.buttons["1953"]
        XCTAssertTrue(year.waitForExistence(timeout: uiTimeout), "The menu is open.")
        year.tap()
        typeWithTheKeyboardMinimized("Hawks", in: app)
        goOn(in: app)
        expectTheListGone(in: app)
        bringTheKeyboardBack(in: app)
    }

    /// Type in the form's one text field with iPad's keyboard put away to its
    /// bar by its own key, as it is beside a hardware keyboard. An iPhone's has
    /// no such key, and stays up.
    ///
    /// The simulator keeps it so for every app and later test, until
    /// `bringTheKeyboardBack(in:)`.
    @MainActor
    private func typeWithTheKeyboardMinimized(_ text: String, in app: XCUIApplication) {
        let field = theTextField(in: app)
        field.tap()
        if runsOnAnIPad {
            let hide = app.keyboards.buttons["Hide keyboard"], bar = app.buttons["Keyboard"]
            XCTAssertTrue(hide.waitForExistence(timeout: 3) || bar.exists, "The keyboard has the key that puts it away.")
            if hide.exists { hide.tap() }
            XCTAssertTrue(bar.waitForExistence(timeout: uiTimeout), "The keyboard is its bar alone.")
        }
        field.typeText(text)
    }

    /// Have iPad's software keyboard come up whole again, from the bar it was
    /// put away to.
    @MainActor
    private func bringTheKeyboardBack(in app: XCUIApplication) {
        guard runsOnAnIPad else { return }
        app.buttons[Ids.actions].tap()
        app.searchFields.firstMatch.tap()
        app.buttons["Keyboard"].tap()
        app.buttons["Show Keyboard"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout), "The keyboard is whole again.")
    }

    /// Type in the form's one text field.
    @MainActor
    private func fillInTheText(_ text: String, in app: XCUIApplication) {
        let field = theTextField(in: app)
        field.tap()
        field.typeText(text)
    }

    /// The form's one text field, which is a text view where it has several
    /// lines.
    @MainActor
    private func theTextField(in app: XCUIApplication) -> XCUIElement {
        let form = element(Ids.actionForm, in: app)
        XCTAssertTrue(form.waitForExistence(timeout: uiTimeout))
        return form.descendants(matching: .any).matching(NSPredicate(
            format: "elementType == %d OR elementType == %d", XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue
        )).firstMatch
    }

    /// Tap Continue once the form can be gone on with.
    @MainActor
    private func goOn(in app: XCUIApplication) {
        let goOn = app.buttons[Ids.actionContinue]
        XCTAssertTrue(goOn.wait(for: \.isEnabled, toEqual: true, timeout: uiTimeout))
        goOn.tap()
    }

    @MainActor
    private func waitForTheKeyboard(in app: XCUIApplication) {
        let foot = app.windows.firstMatch.frame.maxY
        _ = restingReadings(
            "The software keyboard, which goes as `typeText` types and comes back", reading: { [frame(of: app.keyboards.firstMatch)] },
            where: { !$0[0].isEmpty && $0[0].maxY <= foot + 1 }
        )
    }

    @MainActor
    private func expectTheListGone(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: uiTimeout), "The card is on the thread.", file: file, line: line)
        // It came back within a second of going.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertFalse(app.buttons[Ids.actionsClose].exists, "The list has gone for good.", file: file, line: line)
    }

    /// Where the thing is all an action needs, choosing it is the way to the
    /// card. One it can't be done to says why and can't be chosen.
    @MainActor
    func testAThingAloneLeadsToTheCardAndOneRefusedSaysWhy() {
        let app = launchScripted()
        choose("Mark as lent", in: app)
        found("The Peregrine", among: Ids.actionThing, in: app).tap()
        let confirm = app.buttons[Ids.proposalConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout))
        confirm.tap()
        wait(element(Ids.proposalOutcome, in: app), label: Self.lent)

        choose("Mark as lent", in: app)
        let row = found("The Peregrine", among: Ids.actionThing, in: app)
        XCTAssertTrue(row.label.contains("already marked as lent"), "It says why: \(row.label)")
        XCTAssertFalse(row.isEnabled)
    }

    /// An action that opens something of the app's opens it as the list goes,
    /// and its card says what came of it.
    @MainActor
    func testAnActionThatOpensASheetOpensItAtOnce() {
        let app = launchScripted()
        choose("Write a review", in: app)
        found("The Dispossessed", among: Ids.actionThing, in: app).tap()
        let review = element(DemoAccessibility.reviewField, in: app)
        XCTAssertTrue(review.waitForExistence(timeout: uiTimeout), "No second yes is asked for.")
        review.tap()
        review.typeText("Twice as good the second time.")
        app.buttons[DemoAccessibility.reviewSave].tap()
        wait(element(Ids.proposalOutcome, in: app), label: "Saved your review of The Dispossessed.")
    }

    /// An answer that says something can't be done in the chat has the way to
    /// what can be under it.
    @MainActor
    func testWhatCantBeDoneLeadsToTheList() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedStream]
        app.launch()
        ask("Sell The Peregrine.", in: app)
        XCTAssertTrue(element(Ids.starters, in: app).waitForNonExistence(timeout: uiTimeout), "The first screen, which has one too, is gone.")
        let chip = app.buttons[Ids.chooseAction]
        XCTAssertTrue(chip.waitForExistence(timeout: turnTimeout))
        chip.tap()
        XCTAssertTrue(element(Ids.actionList, in: app).waitForExistence(timeout: uiTimeout))
        app.buttons[Ids.actionsClose].tap()

        ask("What are my oldest books?", in: app)
        XCTAssertTrue(element(Ids.followUps, in: app).waitForExistence(timeout: turnTimeout))
        XCTAssertFalse(chip.exists, "An answer to a question has none.")
    }

    /// A list asked for while something of the host's is on its way in over the
    /// screen comes up in its place, on that tap. UIKit refuses it if it is
    /// presented then, and it never opened again (`AskPresentation`).
    @MainActor
    func testAListOpensThoughSomethingElseIsComingUp() {
        for (button, list) in [(Ids.actions, Ids.actionList), (Ids.history, Ids.historyList)] {
            let app = XCUIApplication()
            // Chats that are kept, for the list of them.
            app.launchArguments = [
                DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer, DemoLaunchArgument.notice
            ]
            app.launch()
            XCTAssertTrue(app.buttons[button].waitForExistence(timeout: uiTimeout))
            app.buttons[button].tap()
            XCTAssertTrue(element(list, in: app).waitForExistence(timeout: uiTimeout), "\(list) comes up.")
        }
    }

    /// A shake asks whether to undo the card's change, though no field has the
    /// keyboard and so nobody was there to hear it (`AskShakeToUndo`).
    @MainActor
    func testAShakeUndoesTheCardsChange() {
        let app = launchScripted(DemoLaunchArgument.assistant)
        sayYes(to: "Remind me to water the plants at 6 PM", in: app)
        let outcome = element(Ids.proposalOutcome, in: app)
        wait(outcome, label: "Reminder added: water the plants, at 6 PM.")
        shake()
        let undo = app.alerts.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: uiTimeout), "The system asks whether to undo it.")
        undo.tap()
        wait(outcome, label: Self.undone)
    }

    /// Two books an App Intent lent before the app had a window are one Undo in
    /// the window that opens after it, and one Redo (`askUndoesIntents()`).
    @MainActor
    func testAWindowUndoesWhatAShortcutDidWithoutOne() {
        let app = launchScripted(DemoLaunchArgument.lends)
        openTheSettings(in: app)
        let loans = app.staticTexts.matching(identifier: DemoAccessibility.loan)
        XCTAssertTrue(loans.firstMatch.waitForExistence(timeout: uiTimeout), "The intent lent them.")
        XCTAssertEqual(loans.count, 2)

        undoInTheWindow(of: app)
        XCTAssertTrue(loans.firstMatch.waitForNonExistence(timeout: uiTimeout), "One undo takes back both.")

        press("z", [.command, .shift], in: app)
        XCTAssertTrue(loans.firstMatch.waitForExistence(timeout: uiTimeout), "And one redo lends both again.")
        XCTAssertEqual(loans.count, 2)
    }

    /// An undo of what an App Intent did says why it left something, over the
    /// sheet that is up and after the system's own question has gone.
    @MainActor
    func testAWindowSaysWhyAnUndoLeftWhatAShortcutDid() {
        let app = launchScripted(DemoLaunchArgument.lends)
        openTheSettings(in: app)
        let loans = app.staticTexts.matching(identifier: DemoAccessibility.loan)
        XCTAssertTrue(loans.firstMatch.waitForExistence(timeout: uiTimeout), "The intent lent them.")
        loans.firstMatch.swipeLeft()
        app.buttons["Delete"].tap()

        undoInTheWindow(of: app)
        let understood = app.alerts.buttons["OK"]
        XCTAssertTrue(understood.waitForExistence(timeout: uiTimeout), "An alert says that one was changed since.")
        understood.tap()
        XCTAssertTrue(loans.firstMatch.waitForNonExistence(timeout: uiTimeout), "The other was taken back.")
        XCTAssertTrue(app.navigationBars["Settings"].exists, "The sheet stays up.")
    }

    /// With a shake on an iPhone, which asks first, and the keyboard elsewhere.
    @MainActor
    private func undoInTheWindow(of app: XCUIApplication) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return press("z", .command, in: app) }
        shake()
        let undo = app.alerts.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: uiTimeout), "The system asks whether to undo it.")
        undo.tap()
    }

    /// Shake the simulator, as its Device menu does.
    @MainActor
    private func shake() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("com.apple.UIKit.SimulatorShake" as CFString), nil, nil, true
        )
    }

    /// Press a shortcut, after one that does nothing: the simulated keyboard
    /// goes a few seconds after its last key, and the first key that brings it
    /// back reaches no app.
    @MainActor
    private func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags, in app: XCUIApplication) {
        app.typeKey(key, modifierFlags: [.command, .option])
        app.typeKey(key, modifierFlags: modifiers)
    }

    /// Opens the settings card from the bar's menu of domains.
    @MainActor
    private func openTheSettings(in app: XCUIApplication) {
        let menu = app.buttons[DemoAccessibility.domainMenu]
        XCTAssertTrue(menu.waitForExistence(timeout: uiTimeout), "The bar has the switch.")
        menu.tap()
        let settings = app.buttons[DemoAccessibility.settings]
        XCTAssertTrue(settings.waitForExistence(timeout: uiTimeout), "Its menu has the settings.")
        settings.tap()
    }

    @MainActor
    private func closeTheSettings(in app: XCUIApplication) {
        app.navigationBars["Settings"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: uiTimeout))
    }

    /// A card answered at the thread's end leaves the thread there: the card
    /// takes its line's place and gives up the line's height, and what stands
    /// under it stays where it was.
    ///
    /// The failure it guards: `AskScrollFollow.cardAnswered(of:)`'s, where the
    /// thread was left 26 pt past its end.
    @MainActor
    func testACardAnsweredAtTheEndOfTheThreadLeavesItThere() {
        let app = launchScripted()
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let send = app.buttons[Ids.send]
        for question in ["Which books are from 1967", "What records do I own", "Can I lend The Peregrine to Sam?"] {
            field.tap()
            enter(question, into: field)
            // **The pause is what sets it off**, as a reader rereading the
            // question makes it: the answer is ready sooner after Send, and
            // only under one that came that fast did the scroll view leave the
            // thread past its end. Sent at once, this passes without the fix.
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            send.tap()
            wait(send, label: "Write a question")
        }
        let decline = app.buttons[Ids.proposalDecline]
        XCTAssertTrue(decline.waitForExistence(timeout: turnTimeout))
        // The newest turn's: the thread is lazy, and lists the turns above too.
        let evidence = { [self] in lowestFrame(of: [Ids.evidence], in: app) }
        let before = restingReadings(
            "The line under the card, over the composer",
            reading: { [evidence(), frame(of: send)] }, where: { $0[0].maxY <= $0[1].minY }
        )[0]

        decline.tap()
        XCTAssertTrue(element(Ids.proposalOutcome, in: app).waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(element(Ids.proposalLine, in: app).waitForNonExistence(timeout: uiTimeout))
        let after = restingReadings("The line under the answered card", reading: { [evidence()] })[0]
        XCTAssertEqual(after.maxY, before.maxY, accuracy: 2, "The thread is still at its end.")
    }

    /// Under a card that is the whole answer stand the evidence line and the
    /// thumbs, where an answer's words have them, and VoiceOver comes to them
    /// last: the question, the line, the card's buttons and then these, as the
    /// tree lists them.
    @MainActor
    private func assertTheLineAndTheThumbsAreUnderTheCard(
        in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let first = [Ids.question, Ids.proposalLine, Ids.proposalConfirm, Ids.proposalDecline]
        let last = [Ids.evidence, Ids.feedbackPositive, Ids.feedbackNegative]
        func listed(in node: any XCUIElementSnapshot) -> [String] {
            ((first + last).contains(node.identifier) ? [node.identifier] : []) + node.children.flatMap(listed(in:))
        }
        let order = (try? app.snapshot()).map(listed(in:)) ?? []
        XCTAssertEqual(Array(order.prefix(first.count)), first, file: file, line: line)
        // The thumbs stand taller than a line that is no button, beside it, and
        // the tree lists them first there.
        XCTAssertEqual(order.dropFirst(first.count).sorted(), last.sorted(), file: file, line: line)
        let card = app.buttons[Ids.proposalDecline].frame
        for identifier in last {
            XCTAssertGreaterThanOrEqual(
                element(identifier, in: app).frame.minY, card.maxY, "\(identifier) is under the card.", file: file, line: line
            )
        }
    }

    // MARK: The assistant: a domain without rows

    /// An assistant's action, offered and taken (`DemoLaunchArgument.assistant`,
    /// scripted). Its answer has no tiles and no count of items under it: the
    /// line under an answer a tool grounded is in the domain's own words. The
    /// card waits for the reader, and what it adds lands in the app's list.
    @MainActor
    func testTheAssistantsOfferIsGroundedInItsOwnWords() {
        let app = launchScripted(DemoLaunchArgument.assistant)
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter("Remind me to water the plants at 6 PM", into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.proposalLine, in: app).waitForExistence(timeout: turnTimeout))

        // The card before the line: what an answer brings besides its words
        // arrives in waves, so a line asserted first could be one still on
        // its way, and a check that it isn't a count would pass on nothing.
        let confirm = app.buttons[Ids.proposalConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout), "The answer offers the reminder.")
        let evidence = element(Ids.evidence, in: app)
        XCTAssertTrue(evidence.waitForExistence(timeout: uiTimeout), "The answer says what it stood on.")
        XCTAssertEqual(evidence.label, DemoAssistantWords.fromItsTools, "In the domain's words, never a count of items.")
        XCTAssertFalse(element(Ids.results, in: app).exists, "A domain without rows shows no tiles.")
        assertTheLineAndTheThumbsAreUnderTheCard(in: app)

        confirm.tap()
        let outcome = element(Ids.proposalOutcome, in: app)
        XCTAssertTrue(outcome.waitForExistence(timeout: uiTimeout), "The card says what came of it.")
        XCTAssertEqual(outcome.label, "Reminder added: water the plants, at 6 PM.", "In the app's words.")

        openTheSettings(in: app)
        let reminder = element(DemoAccessibility.reminder, in: app)
        XCTAssertTrue(reminder.waitForExistence(timeout: uiTimeout), "The settings card lists the reminder.")
        XCTAssertTrue(reminder.label.contains("water the plants"), "The one the card offered.")
    }

    /// An answer nothing grounded says so. The assistant leaves the line to
    /// AskKit there, so it reads "Not from this app's data" where a count
    /// would stand, and the answer offers nothing.
    @MainActor
    func testTheAssistantsAnswerFromTheModelAloneSaysItIsntFromTheAppsData() {
        let app = launchScripted(DemoLaunchArgument.assistant)
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter("Suggest a name for a houseplant", into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        let evidence = element(Ids.evidence, in: app)
        XCTAssertTrue(evidence.waitForExistence(timeout: uiTimeout), "The answer says what it stood on.")
        // The catalog's English, with its typographic apostrophe: the key's
        // straight one is never what the screen draws.
        XCTAssertEqual(evidence.label, "Not from this app\u{2019}s data", "Nothing grounded it, and the line says so.")
        // Tiles arrive before the line, so none by now is none at all. A card
        // arrives after it, so its absence is waited out.
        XCTAssertFalse(element(Ids.results, in: app).exists, "It shows no tiles.")
        XCTAssertFalse(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: 2), "And offers nothing.")
    }

    // MARK: Two domains, one switch

    /// The bar's menu switches between the demo's two domains
    /// (`DemoDomainSwitch`), and each keeps its own thread: the library's
    /// question is still there after a turn on the assistant and a switch
    /// back, and the assistant's when it comes back too. Scripted, so no model
    /// is needed, and under `resetThread`, as every launch here is, so the
    /// switch doesn't outlast the launch: the next test opens on the library
    /// whichever domain this one left on screen.
    @MainActor
    func testTheSwitchChangesDomainsAndEachKeepsItsThread() {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        let libraryQuestion = starters.buttons.element(boundBy: 0).label
        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(question(libraryQuestion, in: app).waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))
        let menu = app.buttons[DemoAccessibility.domainMenu]
        XCTAssertEqual(menu.label, DemoDomainChoice.library.switchLabel, "What it switches, and the library on screen.")

        switchDomain(to: .assistant, in: app)
        wait(menu, label: DemoDomainChoice.assistant.switchLabel)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout), "On a thread of its own, at its first screen.")
        let assistantQuestion = starters.buttons.element(boundBy: 0).label
        XCTAssertNotEqual(assistantQuestion, libraryQuestion, "Its own starters.")
        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(question(assistantQuestion, in: app).waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        switchDomain(to: .library, in: app)
        XCTAssertTrue(
            question(libraryQuestion, in: app).waitForExistence(timeout: uiTimeout),
            "The library's thread is as it was left."
        )
        XCTAssertFalse(question(assistantQuestion, in: app).exists, "And holds nothing the assistant was asked.")
        XCTAssertEqual(menu.label, DemoDomainChoice.library.switchLabel, "The switch names the library.")

        switchDomain(to: .assistant, in: app)
        XCTAssertTrue(
            question(assistantQuestion, in: app).waitForExistence(timeout: uiTimeout),
            "So is the assistant's."
        )
    }

    /// The switch steps aside while the keyboard is up, and Done takes its
    /// place: with both in the bar, and the chats beside New Chat, the title
    /// and the tier caption had no room left (`DemoDomainSwitch`). Asserted
    /// on the items rather than the title, since this launch keeps no chats
    /// to put the chats' item in the bar, and the title fits either way here.
    @MainActor
    func testTheSwitchStepsAsideWhileTheReaderTypes() {
        let app = launchScripted()
        let menu = app.buttons[DemoAccessibility.domainMenu]
        XCTAssertTrue(menu.waitForExistence(timeout: uiTimeout), "The bar has the switch at rest.")
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        let done = app.buttons[Ids.done]
        XCTAssertTrue(done.waitForExistence(timeout: uiTimeout), "Done comes with the keyboard.")
        XCTAssertTrue(menu.waitForNonExistence(timeout: uiTimeout), "And the switch goes for it.")
        done.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: uiTimeout), "With the keyboard away, the switch is back.")
    }

    /// Pick `choice` in the bar's menu of domains.
    ///
    /// The menu's item by its name, which is the item's alone: the bar's button
    /// is labelled with what it switches as well (`DemoDomainChoice.switchLabel`).
    @MainActor
    private func switchDomain(to choice: DemoDomainChoice, in app: XCUIApplication) {
        let menu = app.buttons[DemoAccessibility.domainMenu]
        XCTAssertTrue(menu.waitForExistence(timeout: uiTimeout), "The bar has the switch.")
        XCTAssertNotEqual(menu.label, choice.switchLabel, "A switch to the domain on screen tests nothing.")
        menu.tap()
        let item = app.buttons.matching(NSPredicate(format: "label == %@", choice.name)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: uiTimeout), "The menu offers \(choice.name).")
        item.tap()
    }

    /// The question bubble asking `text`: the bubble's label is "Your
    /// question" on every one, and its value the question.
    @MainActor
    private func question(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND value == %@", Ids.question, text))
            .firstMatch
    }

    /// The reader's chats, wherever the screen keeps them: the pane beside
    /// iPhone Duo's fold, where the bar has no History, or the sheet History
    /// opens everywhere else. Which one is there is the screen's to decide,
    /// so the test reads it rather than asking which device it is on.
    @MainActor
    private func openTheChats(in app: XCUIApplication) -> (list: XCUIElement, isPane: Bool) {
        let pane = element(Ids.historyPane, in: app)
        let history = app.buttons[Ids.history]
        let deadline = Date().addingTimeInterval(uiTimeout)
        while !pane.exists, !history.exists, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        if pane.exists { return (pane, true) }
        history.tap()
        return (element(Ids.historyList, in: app), false)
    }

    /// New Chat files the chat, and the list of chats opens it again: the
    /// sheet History opens, or beside a fold the pane.
    @MainActor
    func testAnEarlierChatCanBeOpenedAgain() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // A domain that keeps its chats, starting from none: without the clean
        // slate the list holds whatever the run before this one filed.
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))

        let question = "What should I read tonight?"
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter(question, into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        app.buttons[Ids.clear].tap()
        let questions = app.descendants(matching: .any).matching(identifier: Ids.question)
        XCTAssertTrue(questions.firstMatch.waitForNonExistence(timeout: uiTimeout), "New Chat emptied the thread.")

        let chats = openTheChats(in: app)
        XCTAssertTrue(chats.list.waitForExistence(timeout: uiTimeout), "The list of chats came up.")
        let row = chats.list.buttons.matching(NSPredicate(format: "label CONTAINS %@", question)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: uiTimeout), "The chat New Chat put away is listed.")
        row.tap()

        if chats.isPane {
            XCTAssertTrue(chats.list.exists, "Beside the fold the pane stays when a chat is chosen.")
        } else {
            // The sheet closes once the chat is on screen, after the archive
            // has filed what New Chat ended and read the chosen chat, so it
            // waits as work does, not as motion: on a Mac at a load of about
            // 900 the open took past `uiTimeout`, and the chat did open.
            XCTAssertTrue(chats.list.waitForNonExistence(timeout: turnTimeout), "The list goes once the chosen chat opens.")
        }
        XCTAssertTrue(questions.firstMatch.waitForExistence(timeout: uiTimeout), "The chosen chat is the thread again.")
    }

    /// Delete All Chats asks first, then leaves nothing to go back to: not the
    /// chat New Chat filed, and not the one on screen. From the sheet History
    /// opens, or beside a fold from the pane, which goes with the chats.
    @MainActor
    func testEveryChatCanBeDeleted() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))

        let field = app.textFields[Ids.field]
        let questions = app.descendants(matching: .any).matching(identifier: Ids.question)
        for question in ["What should I read tonight?", "What have I lent out?"] {
            if questions.firstMatch.exists {
                app.buttons[Ids.clear].tap()
                XCTAssertTrue(questions.firstMatch.waitForNonExistence(timeout: uiTimeout), "New Chat filed the first chat.")
            }
            XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
            field.tap()
            enter(question, into: field)
            app.buttons[Ids.send].tap()
            XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))
        }

        let chats = openTheChats(in: app)
        XCTAssertTrue(chats.list.waitForExistence(timeout: uiTimeout), "The list of chats came up.")
        app.buttons[Ids.historyDeleteAll].tap()

        // The dialog's own button, not the bar's that opened it. The first
        // match, because on the iOS 27.2 simulator two buttons answer to the
        // identifier the app sets once, on the dialog's button: "Multiple
        // matching elements found" without it.
        let confirm = app.buttons[Ids.historyDeleteAllConfirm].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout), "Deleting every chat asks first.")
        confirm.tap()

        XCTAssertTrue(chats.list.waitForNonExistence(timeout: uiTimeout), "The list closes with nothing left in it.")
        XCTAssertTrue(questions.firstMatch.waitForNonExistence(timeout: uiTimeout), "The chat on screen went too.")
        if chats.isPane {
            // Beside the fold the bar has no History to open: with nothing to
            // list, the pane stays away.
            XCTAssertFalse(chats.list.waitForExistence(timeout: 3), "Nothing is left to go back to.")
        } else {
            app.buttons[Ids.history].tap()
            XCTAssertTrue(
                app.staticTexts["No earlier chats"].waitForExistence(timeout: uiTimeout), "Nothing is left to go back to."
            )
        }
    }

    /// Beside a fold, before the reader has a chat, the first screen takes
    /// both panes: what Ask is on the leading side, and what to ask on the
    /// trailing side, over the composer
    /// (`AskFirstScreenArrangement.takesBothPanes`). Asked a question, the
    /// leading pane is the chats'.
    ///
    /// Around the demo's stand-in fold (`DemoLaunchArgument.fold`), on a phone
    /// on its side: the arrangement, and nothing else of iPhone Duo.
    ///
    /// **The fold is where the conversation's pane begins**, `ask.root`'s
    /// leading edge. The stand-in runs through the middle of the screen's own
    /// view, and on a phone that is the window's middle: 437.3 against 437 on
    /// an iPhone 18 Pro on its side. On iPhone Duo, taken open on its side as
    /// it was left (`turn(_:onItsSide:)`), the strip takes the window's last
    /// 84 pt, and the stand-in is at 434 where the window's middle is 475.5.
    @MainActor
    func testBesideAFoldWithNoChatsTheFirstScreenTakesBothPanes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // A domain that keeps its chats, starting from none.
        app.launchArguments = [
            DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer, DemoLaunchArgument.fold, "book"
        ]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))

        try turn(app, onItsSide: true)

        let starters = element(Ids.starters, in: app)
        let headline = app.staticTexts["Ask about your things"]
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(headline.waitForExistence(timeout: uiTimeout), "The headline is the demo's.")
        let screen = root(app)
        let composer = app.buttons[Ids.send]
        _ = restingFrames(
            of: [screen, headline, starters, composer], "What Ask is keeps to the leading side of the fold, and what to ask and the composer to the trailing side"
        ) { frames in
            let fold = frames[0].minX
            return frames[1].maxX <= fold && frames[2].minX >= fold && frames[3].minX >= fold
        }
        XCTAssertFalse(element(Ids.historyPane, in: app).exists, "With no chats, the pane lists none.")

        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))
        XCTAssertTrue(
            element(Ids.historyPane, in: app).waitForExistence(timeout: uiTimeout),
            "Asked a question, the leading pane is the chats'."
        )
        XCTAssertTrue(headline.waitForNonExistence(timeout: uiTimeout), "And the first screen is gone from it.")
    }

    /// Beside iPhone Duo's fold the reader's chats stay on screen in a pane of
    /// their own: every chat newest first, the open one marked, and an earlier
    /// one opened beside the list, where the mark moves to it and no row moves.
    ///
    /// Around a stand-in fold (`DemoLaunchArgument.fold`), with the phone on
    /// its side so that each side of the fold is wide enough for a pane:
    /// upright, a phone's halves are too narrow and the screen stays whole.
    /// The arrangement alone. The Duo's bar strip and its sizes are for the
    /// Duo simulator to show.
    @MainActor
    func testBesideAFoldTheChatsStayOnScreenWithTheOpenOneMarked() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer, DemoLaunchArgument.fold, "book"
        ]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))
        let pane = element(Ids.historyPane, in: app)
        XCTAssertFalse(pane.exists, "Upright, neither side of the fold is wide enough for a pane.")

        // Two chats, filed upright, where the keyboard leaves the field room.
        let earlierQuestion = "What should I read tonight?"
        let openQuestion = "What have I lent out?"
        let field = app.textFields[Ids.field]
        let questions = app.descendants(matching: .any).matching(identifier: Ids.question)
        for question in [earlierQuestion, openQuestion] {
            if questions.firstMatch.exists {
                app.buttons[Ids.clear].tap()
                XCTAssertTrue(questions.firstMatch.waitForNonExistence(timeout: uiTimeout), "New Chat filed the first chat.")
            }
            XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
            field.tap()
            enter(question, into: field)
            app.buttons[Ids.send].tap()
            XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))
        }

        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForTurn(of: app, onItsSide: true)
        XCTAssertTrue(pane.waitForExistence(timeout: uiTimeout), "On its side, the chats take the leading pane.")
        XCTAssertFalse(app.buttons[Ids.history].exists, "They are on screen, so the bar has no button for them.")

        let open = element(Ids.historyCurrent, in: app)
        XCTAssertTrue(open.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(open.label.contains(openQuestion), "The chat on screen is a row of the list,")
        XCTAssertTrue(open.isSelected, "marked as the open one.")
        let earlier = pane.buttons.matching(NSPredicate(format: "label CONTAINS %@", earlierQuestion)).firstMatch
        XCTAssertTrue(earlier.waitForExistence(timeout: uiTimeout), "The chat New Chat put away is listed,")
        let place = restingFrames(
            of: [earlier, open], "The chat New Chat put away is listed under the newer one"
        ) { $0[0].minY > $0[1].minY }[0].minY

        earlier.tap()
        wait(open, labelContaining: earlierQuestion)
        // The bubble's label says whose words they are; the words are its value.
        let shown = questions.matching(NSPredicate(format: "value CONTAINS %@", earlierQuestion)).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: uiTimeout), "The chat is the thread beside the list,")
        // A check that the row stayed, so no place to wait for: read once the
        // chosen chat is on screen, which any move of the row's would follow
        // (the list filing the chat, the bar minimizing over the thread), and
        // agreement is the rest.
        XCTAssertEqual(restingFrame(of: open, "The opened chat's row").minY, place, accuracy: 1, "and, opened, it is marked where it was.")
        XCTAssertTrue(pane.exists, "The pane stays.")
    }

    /// Around iPhone Duo's own fold, open on its side, by touch: a question
    /// asked from the first screen's two halves, New Chat, an earlier chat
    /// opened from the pane, and Delete All Chats.
    ///
    /// It takes the device as it finds it, and skips wherever a question asked
    /// leaves no pane of chats: every device but the Duo open on its side.
    /// Nothing turns or opens the Duo from a test, so set the pose first. The
    /// stand-in fold's two tests above pin the arrangement on a phone.
    @MainActor
    func testAroundTheDuosOwnFoldThePanesTakeTheReadersTouch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // A domain that keeps its chats, starting from none.
        app.launchArguments = [DemoLaunchArgument.hidesTips, DemoLaunchArgument.freshHistory, DemoLaunchArgument.scriptedAnswer]
        app.launch()
        XCTAssertTrue(root(app).waitForExistence(timeout: uiTimeout))
        let pane = element(Ids.historyPane, in: app)
        let starters = element(Ids.starters, in: app)
        let headline = app.staticTexts["Ask about your things"]
        let questions = app.descendants(matching: .any).matching(identifier: Ids.question)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(pane.exists, "With no chats, the pane lists none.")

        let starter = starters.buttons.element(boundBy: 0)
        let earlierQuestion = starter.label
        starter.tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout), "A starter asks its question.")
        try XCTSkipUnless(
            pane.waitForExistence(timeout: uiTimeout),
            "No fold with room for two panes: this is for iPhone Duo open on its side."
        )
        XCTAssertTrue(headline.waitForNonExistence(timeout: uiTimeout), "Asked a question, the leading pane is the chats'.")
        XCTAssertFalse(app.buttons[Ids.history].exists, "They are on screen, so the bar has no button for them.")
        let composer = app.buttons[Ids.send]
        let fold = restingFrames(
            of: [pane, composer], "The composer keeps to the conversation's pane"
        ) { $0[1].minX >= $0[0].maxX }[0].maxX

        app.buttons[Ids.clear].tap()
        XCTAssertTrue(questions.firstMatch.waitForNonExistence(timeout: uiTimeout), "New Chat emptied the thread.")
        XCTAssertTrue(pane.exists, "The chats stay beside it,")
        _ = restingFrame(of: starters, "The chats stay beside the thread New Chat emptied, and the first screen is in the conversation's pane") {
            $0.minX >= fold
        }
        // New Chat takes the keyboard, and in a window as short as the inner
        // display on its side the first screen lets its headline go while the
        // keyboard is up. Done brings it back.
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout))
        app.buttons[Ids.done].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(headline.waitForExistence(timeout: uiTimeout))
        XCTAssertGreaterThanOrEqual(headline.frame.minX, fold, "the whole of it, with the keyboard put away.")

        let openQuestion = "What have I lent out?"
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter(openQuestion, into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        let open = element(Ids.historyCurrent, in: app)
        XCTAssertTrue(open.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(open.label.contains(openQuestion), "The chat on screen is a row of the list.")
        let earlier = pane.buttons.matching(NSPredicate(format: "label CONTAINS %@", earlierQuestion)).firstMatch
        XCTAssertTrue(earlier.waitForExistence(timeout: uiTimeout), "The chat New Chat put away is listed,")
        let place = restingFrames(
            of: [earlier, open], "The chat New Chat put away is listed under the newer one"
        ) { $0[0].minY > $0[1].minY }[0].minY
        earlier.tap()
        wait(open, labelContaining: earlierQuestion)
        let shown = questions.matching(NSPredicate(format: "value CONTAINS %@", earlierQuestion)).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: uiTimeout), "The chat is the thread beside the list,")
        // As beside the stand-in fold: read once the chosen chat is on screen.
        XCTAssertEqual(restingFrame(of: open, "The opened chat's row").minY, place, accuracy: 1, "and, opened, it is marked where it was.")

        app.buttons[Ids.historyDeleteAll].tap()
        // The dialog's own button, not the pane's that opened it, and the
        // first match, for the reason `testEveryChatCanBeDeleted` gives.
        let confirm = app.buttons[Ids.historyDeleteAllConfirm].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout), "Deleting every chat asks first.")
        confirm.tap()
        XCTAssertTrue(pane.waitForNonExistence(timeout: uiTimeout), "With nothing left to list, the pane goes,")
        XCTAssertTrue(headline.waitForExistence(timeout: uiTimeout))
        XCTAssertLessThanOrEqual(headline.frame.maxX, fold, "and the first screen takes both panes again.")
        _ = restingFrame(of: starters, "What to ask keeps to the trailing side") { $0.minX >= fold }
    }

    /// Wait for an element's label to contain `text`.
    @MainActor
    private func wait(_ element: XCUIElement, labelContaining text: String) {
        let matched = expectation(
            for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element
        )
        wait(for: [matched], timeout: uiTimeout)
    }

    /// A starter the reader does not want can be turned down, and it goes.
    @MainActor
    func testAStarterCanBeTurnedDown() {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        let first = starters.buttons.element(boundBy: 0)
        let label = first.label
        first.press(forDuration: 1.2)

        let decline = app.buttons[Ids.declineSuggestion]
        XCTAssertTrue(decline.waitForExistence(timeout: uiTimeout), "A long press offers to turn it down.")
        decline.tap()
        XCTAssertTrue(starters.buttons[label].waitForNonExistence(timeout: uiTimeout), "The starter goes.")
        XCTAssertFalse(element(Ids.question, in: app).exists, "Turning a starter down asks nothing.")
    }

    /// The thumbs, on a Debug build, where `AskDiagnostics.isEnabled` holds as
    /// it does on TestFlight. The chosen thumb reads as selected.
    @MainActor
    func testAnAnswerCanBeRated() {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        let helpful = app.buttons[Ids.feedbackPositive]
        XCTAssertTrue(helpful.waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(helpful.isSelected)
        helpful.tap()
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: helpful)
        wait(for: [selected], timeout: uiTimeout)
        XCTAssertFalse(app.buttons[Ids.feedbackNegative].isSelected)
    }

    /// At the largest text size the answer's footer keeps its line whole.
    ///
    /// Beside the thumbs the evidence line was left a character's width, and
    /// broke to a letter a line: many times taller than wide. With the thumbs
    /// under it, the line has the column.
    ///
    /// The size goes in as a launch argument, so the device's own setting
    /// stays as it was.
    @MainActor
    func testTheFooterKeepsItsLineWholeAtTheLargestTextSize() throws {
        let app = launchScripted("-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        // Upright, whichever way the phone was left. On its side the column
        // is wide enough for the line beside the thumbs at any text size, so
        // the footer as it was passes there too: run on a phone another
        // session had left in landscape, this test passed against the layout
        // it exists to catch. iPhone Duo, which no test turns, runs it only
        // where it was left upright, and skips it on its side.
        try turn(app, onItsSide: false)

        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout))

        let helpful = app.buttons[Ids.feedbackPositive]
        let notHelpful = app.buttons[Ids.feedbackNegative]
        XCTAssertTrue(helpful.waitForExistence(timeout: uiTimeout))
        let evidence = element(Ids.evidence, in: app)
        XCTAssertTrue(evidence.waitForExistence(timeout: uiTimeout), "The answer says how much it read.")

        XCTAssertGreaterThan(
            evidence.frame.width, evidence.frame.height,
            "The line reads across, not a letter a line."
        )
        XCTAssertFalse(evidence.frame.intersects(helpful.frame), "The thumbs are clear of the line.")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(helpful.frame.minX, window.minX, "Both thumbs are inside the window.")
        XCTAssertLessThanOrEqual(notHelpful.frame.maxX, window.maxX, "Both thumbs are inside the window.")
    }

    // MARK: The audit

    /// Apple's own checks, on the first screen the demo opens to in light: the
    /// ready one, or the can't-serve one where there is no model.
    ///
    /// Outside `launch()`'s model-availability skip on purpose: contrast, hit
    /// regions and element descriptions are properties of the layout, not of
    /// whether a model answered, so this arm has to run on a machine where the
    /// on-device model is unavailable. It is also the only test here that
    /// catches a `.tertiary` string too faint to read, a target under 44pt or an
    /// unlabelled button — for every host at once, since they share this
    /// screen.
    @MainActor
    func testTheScreenPassesApplesAccessibilityAudit() throws {
        try auditTheFirstScreen(in: .light)
    }

    /// The same audit in dark, which reads its own pixels: a gray that clears
    /// it on a light ground says nothing of one on black.
    @MainActor
    func testTheScreenPassesApplesAccessibilityAuditInDark() throws {
        try auditTheFirstScreen(in: .dark)
    }

    /// The audit, with the demo launched in `appearance`
    /// (`DemoLaunchArgument.appearance` says why not the device's).
    ///
    /// **Contrast is a call of its own.** In one call with `.dynamicType` and
    /// another check the audit fails the disclosure line in both appearances and "Try asking" in
    /// light at every strength of their gray, #3C3C43 at 100% on white (10.9:1)
    /// and #EBEBF5 at 100% on black (17.7:1) included, so those verdicts don't
    /// read the color. On its own call it does: in light it fails the first
    /// screen's grays at 50%, nearly passes them at 60% and 68% and passes
    /// 76% (`askDeemphasizedText`), and in dark it passes `.secondary`.
    @MainActor
    private func auditTheFirstScreen(in appearance: DemoAppearance) throws {
        let app = launch(with: [DemoLaunchArgument.appearance, appearance.rawValue])

        // Chip rows, whose glass capsules the contrast audit misreads — see the
        // handler below. By identifier alone, the rule `launch()` spells out:
        // the bank is an explicit container (`AskChipRow` says why), and a
        // query by type that stopped finding it would empty this list, unmask
        // the capsules' false positives, and fail the audit on a change that
        // broke nothing.
        let chipRows = chipRowFrames(in: app)

        try app.performAccessibilityAudit(for: .contrast) { issue in
            // A measured false positive, suppressed narrowly rather than by
            // dropping `.contrast` from the audit.
            //
            // The audit reads an element's contrast from its screenshot over
            // the element's RECTANGULAR bounds. A glass capsule does not fill
            // those bounds: its rounded corners are transparent, and they
            // composite to near-black. So the comparison it makes on a chip is
            // the capsule fill against its own corners — #202020 vs #000000,
            // which is 1.29:1 and fails.
            //
            // The contrast a reader actually sees is the label against the
            // capsule: #FFFFFF on #202020, measured off this same element
            // screenshot at 16.29:1, against a 4.5:1 bar. Nothing is wrong with
            // the chip.
            //
            // Scoped to contrast issues on elements inside a chip row, so a
            // real contrast failure anywhere else on the screen still fails
            // this test — which is the whole point of the arm.
            guard issue.auditType == .contrast, let element = issue.element else { return false }
            let frame = element.frame
            return chipRows.contains { $0.intersects(frame) }
        }

        try app.performAccessibilityAudit(for: Self.everyCheckButContrast)
    }

    /// Every check the audit has, contrast apart: the default `.all` but for
    /// the check that runs in a call of its own (`auditTheFirstScreen`). On
    /// iOS that includes `.textClipped` and `.trait`.
    private static let everyCheckButContrast = XCUIAccessibilityAuditType.all.subtracting(.contrast)

    /// The frames of the chip rows on screen, whose glass capsules the contrast
    /// audit misreads (`auditTheFirstScreen` has the measurement), found by
    /// identifier alone for the reason given there.
    @MainActor
    private func chipRowFrames(in app: XCUIApplication) -> [CGRect] {
        [Ids.starters, Ids.followUps, Ids.coaching]
            .map { element($0, in: app) }
            .filter(\.exists)
            .map(\.frame)
    }

    // MARK: Apple's audit on a thread

    /// A thread with a scripted answer and its tiles, by Apple's audit: every
    /// check but contrast, then contrast alone, in light. The first screen's
    /// audit never saw a turn: the question bubble on its fill, the answer, the
    /// tiles, the evidence line.
    @MainActor
    func testAnAnswerWithTilesPassesApplesAccessibilityAudit() throws {
        try auditTheThread(.answerWithTiles, in: .light)
    }

    /// The same, in dark, where the bubble's words are white on the accent.
    @MainActor
    func testAnAnswerWithTilesPassesApplesAccessibilityAuditInDark() throws {
        try auditTheThread(.answerWithTiles, in: .dark)
    }

    /// A turn that ended before its first word, with Try Again under the line
    /// that says so, by the same audit, in light.
    @MainActor
    func testAFailureWithTryAgainPassesApplesAccessibilityAudit() throws {
        try auditTheThread(.failureWithTryAgain, in: .light)
    }

    /// The same, in dark.
    @MainActor
    func testAFailureWithTryAgainPassesApplesAccessibilityAuditInDark() throws {
        try auditTheThread(.failureWithTryAgain, in: .dark)
    }

    /// The thread states the audit is run on.
    private enum AuditedThread {
        /// The scripted answer: prose, two tiles and the evidence line.
        case answerWithTiles
        /// A turn held in flight and stopped before its first word: the line
        /// that says so, and Try Again. No model is needed for either.
        case failureWithTryAgain
    }

    /// `state` on screen in `appearance`, audited in two calls: every check
    /// but contrast, then contrast alone, which can't share a call
    /// (`auditTheFirstScreen`). One measured false positive is let through,
    /// on the elements it was measured on and nothing else: a partial Dynamic
    /// Type verdict below the answer's words (`grewOffScreen(_:below:)`).
    /// Contrast lets nothing through: the thread's chips and Try Again are
    /// fills, not the glass capsules whose corners the audit misreads on the
    /// first screen.
    @MainActor
    private func auditTheThread(_ state: AuditedThread, in appearance: DemoAppearance) throws {
        let app: XCUIApplication
        switch state {
        case .answerWithTiles:
            app = launchScripted(DemoLaunchArgument.appearance, appearance.rawValue, DemoLaunchArgument.drawsAtRest)
            let starters = element(Ids.starters, in: app)
            XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
            starters.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(element(Ids.answer, in: app).waitForExistence(timeout: turnTimeout), "The answer came.")
            XCTAssertTrue(element(Ids.results, in: app).waitForExistence(timeout: uiTimeout), "With its tiles.")
            XCTAssertTrue(element(Ids.evidence, in: app).waitForExistence(timeout: uiTimeout), "And its evidence line.")
        case .failureWithTryAgain:
            app = launch(with: [
                DemoLaunchArgument.holdTurn, DemoLaunchArgument.appearance, appearance.rawValue, DemoLaunchArgument.drawsAtRest
            ])
            let starters = element(Ids.starters, in: app)
            XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
            starters.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(element(Ids.thinking, in: app).waitForExistence(timeout: uiTimeout), "The turn is held.")
            app.buttons[Ids.send].tap()   // reads "Cancel" here
            XCTAssertTrue(app.buttons[Ids.retry].waitForExistence(timeout: uiTimeout), "Try Again is offered.")
        }
        XCTAssertTrue(element(Ids.question, in: app).exists, "The question is on the thread.")
        // Nothing to wait for: launched drawn at rest
        // (`DemoLaunchArgument.drawsAtRest`), what the answer brings is at full
        // from its first frame, so the audit reads the contrast a reader is
        // left with, never a piece still coming up out of its blur.

        let answer = element(Ids.answer, in: app)
        let foot = answer.exists ? answer.frame.maxY : .infinity
        try app.performAccessibilityAudit(for: Self.everyCheckButContrast) { issue in
            Self.grewOffScreen(issue, below: foot)
        }
        try app.performAccessibilityAudit(for: .contrast)
    }

    /// Whether `issue` is the Dynamic Type check's "partially unsupported" on
    /// an element that starts below `foot`, the bottom of the answer's words.
    ///
    /// **The audit grows the text in place, and the thread keeps its top.**
    /// Measured with `simctl ui content_size` on a settled scripted answer:
    /// at the largest size the answer's words fill the screen and the evidence
    /// line, the payload card and the confirmation card's buttons go under the
    /// composer and off the bottom, where the audit can't see them grow. They
    /// do grow: launched at that size, with the thread following its foot,
    /// the evidence line is 51.3 pt tall where it is 14.3 at the default, and
    /// the payload card's "1939–2023" 58.7 where it is 18. So only a partial
    /// verdict is let through, and only below the answer; an element that
    /// doesn't grow at all is "unsupported", which fails anywhere, and so does
    /// a partial verdict on the question or the answer itself.
    @MainActor
    private static func grewOffScreen(_ issue: XCUIAccessibilityAuditIssue, below foot: CGFloat) -> Bool {
        guard issue.auditType == .dynamicType,
              issue.compactDescription.localizedCaseInsensitiveContains("partially"),
              let element = issue.element else { return false }
        return element.frame.minY >= foot
    }

    /// The actions to choose from, and what is left of them once one is chosen,
    /// by Apple's audit: every check but contrast, then contrast alone, in light.
    @MainActor
    func testTheChoicesPassApplesAccessibilityAudit() throws {
        try auditTheChoices(in: .light)
    }

    /// The same, in dark.
    @MainActor
    func testTheChoicesPassApplesAccessibilityAuditInDark() throws {
        try auditTheChoices(in: .dark)
    }

    @MainActor
    private func auditTheChoices(in appearance: DemoAppearance) throws {
        let app = launch(with: [
            DemoLaunchArgument.scriptedStream, DemoLaunchArgument.appearance, appearance.rawValue, DemoLaunchArgument.drawsAtRest
        ])
        let choices = askWhatCanBeReadTwoWays(in: app), foot = element(Ids.question, in: app).frame.maxY
        for isOpen in [true, false] {
            if !isOpen {
                choices.element(boundBy: 1).tap()
                XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: turnTimeout), "It is a card at once.")
                XCTAssertTrue(app.staticTexts[Ids.choice].firstMatch.isHittable, "What there was is still on screen.")
            }
            try app.performAccessibilityAudit(for: Self.everyCheckButContrast) { issue in
                Self.grewOffScreen(issue, below: foot)
            }
            try app.performAccessibilityAudit(for: .contrast)
        }
    }

    /// The confirmation card, by Apple's audit: every check but contrast, then
    /// contrast alone, in light.
    @MainActor
    func testTheConfirmationCardPassesApplesAccessibilityAudit() throws {
        try auditTheConfirmationCard(in: .light)
    }

    /// The same, in dark.
    @MainActor
    func testTheConfirmationCardPassesApplesAccessibilityAuditInDark() throws {
        try auditTheConfirmationCard(in: .dark)
    }

    /// The line over the card, and its two buttons: the confirm button's words on the host's accent
    /// and "Not Now" on its gray, and every other check on the thread around
    /// them, in a call of their own (`auditTheThread`).
    ///
    /// **The confirm button's words are black on the demo's accent**, the
    /// system blue, where white falls under text's 4.5:1: 3.52:1 in light and
    /// 3.23:1 in dark, to black's 5.97:1 and 6.49:1 (`AskOnAccentLabel`). The
    /// audit read white there as "nearly passed", and passes black in both
    /// appearances, so it lets nothing through on the card: the confirm
    /// button and "Not Now" are held to it as they are.
    @MainActor
    private func auditTheConfirmationCard(in appearance: DemoAppearance) throws {
        let app = launchScripted(DemoLaunchArgument.appearance, appearance.rawValue, DemoLaunchArgument.drawsAtRest)
        let field = app.textFields[Ids.field]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        field.tap()
        enter("Can I lend The Peregrine to Sam?", into: field)
        app.buttons[Ids.send].tap()
        XCTAssertTrue(element(Ids.proposalLine, in: app).waitForExistence(timeout: turnTimeout))
        XCTAssertTrue(app.buttons[Ids.proposalConfirm].waitForExistence(timeout: uiTimeout), "The answer offers to do it.")
        XCTAssertTrue(app.buttons[Ids.proposalDecline].exists, "And offers not to.")
        // At full already, though it is the last of the answer's waves: drawn
        // at rest, as `auditTheThread`'s are.

        let foot = element(Ids.question, in: app).frame.maxY
        try app.performAccessibilityAudit(for: Self.everyCheckButContrast) { issue in
            Self.grewOffScreen(issue, below: foot)
        }
        try app.performAccessibilityAudit(for: .contrast)
    }

    /// The nothing-to-ask screen's button, by Apple's contrast audit alone, in
    /// light.
    @MainActor
    func testTheNothingToAskButtonPassesTheContrastAudit() throws {
        try auditTheNothingToAskButton(in: .light)
    }

    /// The same, in dark.
    @MainActor
    func testTheNothingToAskButtonPassesTheContrastAuditInDark() throws {
        try auditTheNothingToAskButton(in: .dark)
    }

    /// The screen with nothing to ask about and a button to add a first item,
    /// which needs a model to show (`launch()` skips without one: with none
    /// the first screen says why instead).
    ///
    /// **The button's words are black on the demo's accent**, the system blue,
    /// where white falls under text's 4.5:1 (`AskOnAccentLabel`). In dark the
    /// audit read white, 3.23:1 on the accent's #0091FF, as "nearly passed",
    /// and passes black, 6.49:1 on that accent, so in dark it lets nothing
    /// through.
    ///
    /// **In light the audit says "failed", and that verdict doesn't read the
    /// label.** The button is a glass capsule, and its element screenshot had
    /// the label white on a fill of #0087FD, 3.57:1, about the confirmation
    /// card's flat button's 3.52:1, which "nearly passed". The same button with
    /// the black label it draws now, 5.97:1 on that fill in the screenshot's
    /// own pixels, failed too, while in a flat `.borderedProminent` fill, white
    /// corners and all, white nearly passed and black passed. So what fails is
    /// the glass's shaded fill and rim, not what a reader sees, and the light
    /// verdict on this one element is let through whatever it says.
    @MainActor
    private func auditTheNothingToAskButton(in appearance: DemoAppearance) throws {
        let app = try launch(DemoLaunchArgument.emptyLibrary, "button", DemoLaunchArgument.appearance, appearance.rawValue)
        XCTAssertTrue(app.buttons[Ids.nothingAction].waitForExistence(timeout: uiTimeout), "The screen offers its button.")

        try app.performAccessibilityAudit(for: .contrast) { issue in
            appearance == .light && issue.element?.identifier == Ids.nothingAction
        }
    }

    /// The composer with nothing in it, by Apple's contrast audit alone, in
    /// light.
    @MainActor
    func testTheEmptyComposerPassesTheContrastAudit() throws {
        try auditTheEmptyComposer(in: .light)
    }

    /// The same, in dark.
    @MainActor
    func testTheEmptyComposerPassesTheContrastAuditInDark() throws {
        try auditTheEmptyComposer(in: .dark)
    }

    /// The composer with nothing in it, in `appearance`: the accessory
    /// button's glyph and the send circle's, both bare on the capsule's
    /// accent tint (`AskSendCircle`), with nothing drawn in the field between
    /// them. Launched scripted, which leaves the first
    /// screen as it is wherever a model can serve (`DemoDomain.answersWithoutModel`)
    /// and keeps the composer live where none can.
    ///
    /// **The one measurement of the glass AskUI can't make itself.** What the
    /// glyph is drawn in is chosen from an estimate of the tinted glass as a
    /// flat blend (`AskGlassForeground`), and Liquid Glass isn't one.
    /// This reads the pixels. Scoped to issues on the composer's own elements,
    /// so it says nothing new about the rest of the screen, which
    /// `auditTheFirstScreen` covers.
    @MainActor
    private func auditTheEmptyComposer(in appearance: DemoAppearance) throws {
        let app = launchScripted(DemoLaunchArgument.appearance, appearance.rawValue)
        let field = app.textFields[Ids.field]
        // Empty at launch, since no draft outlives one.
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout), "The composer came up.")
        let composer = [field.frame, app.buttons[Ids.send].frame, app.buttons[DemoAccessibility.surprise].frame]
            .reduce(CGRect.null) { $0.union($1) }

        try app.performAccessibilityAudit(for: .contrast) { issue in
            // Everything off the composer is the audit above's to judge.
            guard let element = issue.element else { return false }
            return !composer.intersects(element.frame)
        }
    }

    /// The answer's prose selects with the system's own menu, and the
    /// question's menu still holds Copy Answer.
    ///
    /// `AskAnswerProse` asks for `.textSelection(.enabled)`, and on iOS a long
    /// press on it selects a word and raises the system's edit menu, with Copy,
    /// Look Up and Translate for that word or a range the reader drags out.
    /// The prose has no menu of AskKit's: Copy Answer, which copies the whole
    /// answer in one tap, is on the question's (`AskQuestionBubble`).
    ///
    /// **Found by the menu's own element type.** The edit menu's Copy is a
    /// `menuItem` holding a `staticText`, both labelled "Copy", and no
    /// `button`. This test once asserted the opposite through
    /// `app.buttons["Copy"]`, which can't find that item, so it passed while
    /// the press was selecting a word under it. `app.menuItems["Copy"]` finds
    /// the one item; `descendants(matching: .any)["Copy"]` finds two for it,
    /// the item and its text, and isn't tied to the edit menu. The question's
    /// own Copy is a button with an identifier of AskKit's, and the control
    /// below checks that the query doesn't reach it.
    @MainActor
    func testAnAnswersProseSelectsWithTheSystemsMenu() {
        let app = launchScripted()
        let starters = element(Ids.starters, in: app)
        XCTAssertTrue(starters.waitForExistence(timeout: uiTimeout))
        starters.buttons.element(boundBy: 0).tap()
        let answer = element(Ids.answer, in: app)
        XCTAssertTrue(answer.waitForExistence(timeout: turnTimeout))
        // The label, on purpose: the system's Copy carries no identifier of
        // AskKit's. This suite runs in English.
        let systemCopy = app.menuItems["Copy"]

        // The control: the question's menu, which a press on the answer must
        // not be what brings up, and which the system's query can't mistake
        // for its own.
        element(Ids.question, in: app).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons[Ids.questionCopy].waitForExistence(timeout: uiTimeout),
                      "A long press on the question brings up its menu.")
        XCTAssertTrue(app.buttons[Ids.questionCopyAnswer].exists, "Copy Answer is in it.")
        XCTAssertTrue(app.buttons[Ids.questionAskAgain].exists, "And Ask Again.")
        XCTAssertFalse(systemCopy.exists, "The question's Copy is AskKit's button, not the system's menu item.")
        tapTheNavigationBar(of: app)
        XCTAssertTrue(app.buttons[Ids.questionCopy].waitForNonExistence(timeout: uiTimeout))

        // The answer as the reader meets it: `ask.answer` is the prose itself.
        answer.press(forDuration: 1.2)
        XCTAssertTrue(systemCopy.waitForExistence(timeout: uiTimeout),
                      "A long press on the answer's prose selects it and raises the system's Copy.")
        XCTAssertFalse(app.buttons[Ids.questionCopy].exists, "And not the question's menu.")
        tapTheNavigationBar(of: app)
        XCTAssertTrue(systemCopy.waitForNonExistence(timeout: uiTimeout),
                      "A tap elsewhere puts the system's menu away.")
    }

    /// A tap that does nothing but put away what a long press brought up: in
    /// the middle of the navigation bar, where a phone has its title.
    @MainActor
    private func tapTheNavigationBar(of app: XCUIApplication) {
        let bar = app.navigationBars.firstMatch.frame
        tapThePoint(CGPoint(x: bar.midX, y: bar.midY), in: app)
    }

    /// A tap at a point on screen, taken from the window.
    ///
    /// Not from `app`: on iPhone Duo's inner display on its side the
    /// application's frame reads upright, 669 × 951, in a window 951 × 669,
    /// and a tap at its middle left the question's menu up.
    @MainActor
    private func tapThePoint(_ point: CGPoint, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - window.frame.minX, dy: point.y - window.frame.minY))
            .tap()
    }
}
