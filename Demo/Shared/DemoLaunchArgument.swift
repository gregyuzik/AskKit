import Foundation

/// Launch arguments the demo honours, declared once and compiled into **both**
/// the app and the UI-test bundle.
///
/// The two are separate processes with no module between them, so a launch
/// argument is otherwise a string literal typed twice — and a typo in either
/// copy is silent: the app simply does not reset, and the test fails somewhere
/// else entirely. In the project, it's in the Compile Sources of the three app
/// targets and the UI-test target.
///
/// Each one but `scriptedStream`, `holdTurn`, `assistant`, `hidesTips`,
/// `appearance`, `drawsAtRest`, `notice` and `hostField` is also in the Run arguments of
/// the three app schemes (`AskKitDemo_iOS`, `_macOS` and `_visionOS`), off, so it
/// can be ticked in Xcode's scheme editor; those eight are passed at launch, or added to
/// a scheme by hand. A new one goes into all three, added there in Xcode.
nonisolated enum DemoLaunchArgument {
    /// Start with an empty thread: `AskPersistence.perLaunch` instead of
    /// `.thread`, so nothing is restored and nothing is saved. In either
    /// domain, and the domain switched to isn't remembered either: the launch
    /// opens on the library, or on the assistant under `assistant`, whatever
    /// an earlier launch was left on (`DemoHost.atLaunch()`).
    ///
    /// A persisted thread and a UI-test suite do not mix — "the first screen
    /// shows three chips" passes alone and fails after any test that left a
    /// turn on disk — and nor does a remembered domain: a test that switched
    /// would open every test after it on the assistant.
    static let resetThread = "-askResetThread"

    /// Keep chats (`.thread`), but start with none: the chat on disk, every
    /// earlier one, any thread set aside because it couldn't be read and the
    /// feedback attachments are deleted before the store reads them, in both
    /// domains' folders, once, at launch. The domain the demo was left on is
    /// forgotten too, so the launch opens on the library (or the assistant
    /// under `assistant`), and a switch from there is remembered as usual. So
    /// are the books marked as lent (`DemoLoans`), the reviews of them
    /// (`DemoReviews`) and what else the cards set (`DemoChoices`).
    ///
    /// For the history test, which needs a domain that keeps its chats and a
    /// list holding only what the test filed itself. Read in Debug builds
    /// only, which the UI tests run: it deletes the app's own chats.
    static let freshHistory = "-askFreshHistory"

    /// Answer every question with a fixed answer that has tiles, without
    /// asking a model.
    ///
    /// Tiles are the model's choice, so on a real turn a test of what a tile
    /// does can only skip when the model chooses none, and report green
    /// having checked nothing. So the tests that tap a tile
    /// (`AskItemOpenAction`) take the model out of the question instead.
    ///
    /// Not follow-ups: those need a kept conversation, which a deterministic
    /// answer never creates.
    ///
    /// No model is needed at all: without Apple Intelligence the first screen
    /// keeps its starters and a live composer (`DemoDomain.answersWithoutModel`).
    static let scriptedAnswer = "-askScriptedAnswer"

    /// Answer every question with a fixed answer written a few characters at a
    /// time, after a search of the demo's own things (`DemoScriptedSeam`): the
    /// same stream every time, at the on-device model's pace, with no model.
    /// "Mark … as lent" is an order, and has its card, and `DemoScriptedWords`
    /// has what a question can ask of its answer.
    ///
    /// For what only shows while an answer is written, such as how the thread
    /// moves under it, which a real model writes differently each time and
    /// `scriptedAnswer` never shows, since its answer lands in one piece.
    ///
    /// Not in the schemes' Run arguments: pass it at launch.
    static let scriptedStream = "-askScriptedStream"

    /// Hold every turn in flight until Stop: the demo answers every question
    /// itself, as under `scriptedAnswer`, and its answer never comes, so the
    /// wait row stays up. The turn's deadline is ten minutes rather than 45 s.
    ///
    /// For what only shows while a turn is in flight: screenshots of the wait
    /// row, and a profile of what the screen costs while it waits, which a
    /// real turn ends before a 10 s trace does.
    ///
    /// Not in the schemes' Run arguments: pass it at launch, as
    /// `xcrun simctl launch <device> com.example.askkitdemo -askHoldTurn`.
    static let holdTurn = "-askHoldTurn"

    /// Open an Ask link at launch: the argument after this flag is
    /// `askkitdemo://ask?q=…` (`DemoLink.askLink(question:to:)`). It goes through
    /// the router a link the system opens goes through, so a UI test covers
    /// `AskLink` as well as `AskConversationStore.prefill(_:)` — and, like
    /// every entry point, it never sends.
    ///
    /// **A link, not the question.** XCUITest hands launch arguments over
    /// through a shell-style split: "What's the oldest thing I have?" arrives
    /// as `Whats\ the\ oldest\ thing\ I\ have?`, its apostrophe eaten and every
    /// space escaped. A link encoded down to letters and digits leaves the
    /// split nothing to mangle.
    static let prefill = "-askPrefill"

    /// The composer's accessory button is the photo button instead of the
    /// demo's Surprise me, since a composer has one accessory button, and the
    /// photo it attaches is one the demo draws.
    static let photos = "-askPhotos"

    /// Host the screen in a tab, the way a host usually does on iPhone and iPad:
    /// a `TabView` of two, Ask first. At regular width on an iPad the tab bar
    /// sits at the top of the window, in the navigation bar's row, which is a
    /// bar the screen has to share. iOS only; elsewhere the flag does nothing.
    static let tabs = "-askTabs"

    /// With `tabs`, rest the composer in the tab bar's slot
    /// (`askComposerSlot`): its face rides beside the bar when the bar
    /// minimizes, and a tap raises the composer over the keyboard. The Library
    /// tab puts a host's own accessory in the slot (`DemoGlance`). Without
    /// `tabs` there is no tab bar and no slot, and the flag does nothing.
    static let slot = "-askSlot"

    /// Arrange the screen around a fold the simulator doesn't have: the
    /// argument after this flag is `book`, `bookBent`, `upright` or
    /// `uprightBent` (`AskSimulatedFold`). iPhone Duo's two panes, or the
    /// first screen's halves, on an iPhone or an iPad.
    ///
    /// The arrangement alone: no bar strip, and not the Duo's sizes. The Duo
    /// simulator shows the rest, in the poses someone can set on it.
    static let fold = "-askFold"

    /// Own nothing: the demo's overview reads as empty, so the first screen
    /// is the nothing-to-ask one, a mark and a sentence. With `button` as the
    /// argument after this flag the screen has its button too, which a host
    /// gives it for adding a first item.
    ///
    /// The demo has nothing to add, so its button shows the Library tab
    /// where there is one (`tabs`) and does nothing else. Only the overview
    /// is empty, which is all the first screen reads: a question typed
    /// anyway still searches the thirty rows.
    ///
    /// Where no model can serve, the first screen says that instead: the
    /// reason outranks an empty library (`AskStage`).
    static let emptyLibrary = "-askEmptyLibrary"

    /// Open on the assistant (`DemoAssistantDomain`) rather than on the
    /// domain the demo was left on: a domain without rows, which converts
    /// units with one tool, proposes reminders with another, and answers from
    /// the model alone when neither applies. Its answers carry no tiles, and
    /// the line under each says what it stood on: the assistant's own words
    /// where a tool grounded it, and AskKit's "Not from this app's data"
    /// where nothing did.
    ///
    /// The reader reaches it without the flag too, from the demo's switch
    /// (`DemoDomainSwitch`); the flag is for tests and scripts, which need
    /// to know where a launch opens. The library is still a switch away.
    /// `resetThread`, `freshHistory`, `scriptedAnswer`, `prefill` and `fold`
    /// work with the assistant as they do with the library; `photos`, `tabs`,
    /// `slot`, `hostField` and `emptyLibrary`, which are about the library's
    /// screen, do nothing there.
    static let assistant = "-askAssistant"

    /// Lend two books with the demo's own App Intent (`DemoLendIntent`) as the
    /// app launches, before it has a window: a window that opens then has the
    /// undo of what a shortcut did (`askUndoesIntents(_:)`).
    ///
    /// The app runs it itself, through App Intents (`callAsFunction(donate:)`).
    /// A test of the app from outside, as Siri runs an intent, is
    /// AppIntentsTesting's, which refuses an app and a test bundle that no team
    /// signed, and CI signs neither.
    static let lends = "-askLends"

    /// Show no tips: `Tips.hideAllTipsForTesting()` before TipKit starts
    /// (`AskKitDemoApp.startTips()`), so none of AskUI's tips comes up.
    ///
    /// **Every UI test launches with it.** A popover tip lays a dismiss
    /// region over the whole window, and the tap a test meant for a button
    /// lands on that instead. A walk of the tips themselves launches without
    /// it, on a fresh install, since TipKit keeps what it has shown across
    /// launches. A capture of the Mac's window hides them with or without it.
    ///
    /// Not in the schemes' Run arguments: pass it at launch.
    static let hidesTips = "-askHidesTips"

    /// Draw the demo in light or dark, the argument after this flag
    /// (`DemoAppearance`), whatever the device is set to: the scene's root
    /// takes it as its preferred color scheme (`AskKitDemoApp`), so the app
    /// launches in it, with nothing waiting on the system.
    ///
    /// **For the UI tests' audits, which read the pixels.** Set on the device
    /// instead (`XCUIDevice.appearance`), the change is the system's to
    /// deliver, and under load it hadn't: the setter returned after two
    /// seconds, and the app launched then was still drawn light when it was
    /// audited "in dark" seven seconds later. Passed at launch, there is
    /// nothing to wait for.
    ///
    /// Not in the schemes' Run arguments: pass it at launch. At the simulator,
    /// the device's own appearance does the same.
    static let appearance = "-askAppearance"

    /// Draw every answer at rest (`askDrawsAtRest(_:)`): what an answer brings
    /// is at full from its first frame, its prose comes without the reveal,
    /// and the screen moves nothing of its own.
    ///
    /// **For the UI tests' audits, which read the pixels.** An answer's pieces
    /// arrive in waves for up to a second after it lands, on the wall clock,
    /// and an audit that slept a second for them could read a piece still in
    /// its blur on a Mac drawing late. At rest, the audit reads the screen a
    /// reader is left with, with nothing to wait for.
    ///
    /// Not in the schemes' Run arguments: pass it at launch.
    static let drawsAtRest = "-askDrawsAtRest"

    /// Put a text field of the host's own first in every answer's footer, above
    /// the payload card: a field the reader types into inside the thread, as a
    /// host's note on an answer would be. The screen's tap and its other ways
    /// of putting the keyboard away take the composer's keyboard alone, so
    /// this field keeps what a tap gives it (`AskKeyboard`).
    ///
    /// Not in the schemes' Run arguments: pass it at launch.
    static let hostField = "-askHostField"

    /// Bring up a notice of the host's own under the reader's next touch: a
    /// popover presented with UIKit, still on its way in as the finger lifts,
    /// and so in the way of a list that touch asks for (`DemoNotice`). On iOS
    /// alone.
    ///
    /// Not in the schemes' Run arguments: pass it at launch.
    static let notice = "-askNotice"

    /// On the Mac, in a Debug build: write the window to a PNG at the path
    /// after this flag, then quit (`DemoWindowCapture`). How the README's Mac
    /// images are made. A script launches the demo as its own child and hands
    /// it the file as `/dev/fd/4`, which a sandboxed app can write where it
    /// can write no path outside its container.
    static let captureWindow = "-askCaptureWindow"

    /// With `captureWindow`: the seconds to wait once the window is up before
    /// writing it, the argument after this flag. Eight without one.
    static let captureAfter = "-askCaptureAfter"

    /// With `captureWindow`: the window's content size, the argument after
    /// this flag, as `1280x800`, which is the size without one.
    static let captureSize = "-askCaptureSize"

    /// The argument after `flag`, when there is one.
    static func value(after flag: String, in arguments: [String] = CommandLine.arguments) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}

/// What `DemoLaunchArgument.appearance` takes, declared once for the reason
/// `DemoLaunchArgument` is.
nonisolated enum DemoAppearance: String, Sendable {
    case light
    case dark
}

/// The demo's URL scheme: `askkitdemo://ask?q=…` opens with the question in the
/// composer, through `AskLink`. Declared in `AskKitDemo/Info.plist` as well.
///
/// A link can say which of the demo's two domains it is for, in a query item of
/// the demo's own beside `AskLink`'s, which reads only its own.
nonisolated enum DemoLink {
    static let scheme = "askkitdemo"
    private static let domainItem = "domain"

    /// `url`, opening on `choice` whichever domain is on screen.
    static func link(_ url: URL, to choice: DemoDomainChoice) -> URL {
        url.appending(queryItems: [URLQueryItem(name: domainItem, value: choice.rawValue)])
    }

    /// The domain `url` is for, or nil when it names none of the demo's.
    static func domain(of url: URL) -> DemoDomainChoice? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == domainItem }?.value
            .flatMap(DemoDomainChoice.init(rawValue:))
    }

    /// `askkitdemo://ask?q=…`, with everything but letters and digits
    /// percent-encoded. The UI-test bundle does not import AskCore, so this is
    /// `AskLink.url` spelled out — and stricter, for the launch-argument split
    /// `DemoLaunchArgument.prefill` describes.
    static func askLink(question: String, to choice: DemoDomainChoice? = nil) -> String {
        let encoded = question.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return "\(scheme)://ask?q=\(encoded)" + (choice.map { "&\(domainItem)=\($0.rawValue)" } ?? "")
    }
}

/// Words the demo's assistant writes that the UI test reads back, declared
/// once for the reason `DemoLaunchArgument` is.
nonisolated enum DemoAssistantWords {
    /// The evidence line under an answer one of the assistant's tools
    /// grounded (`DemoAssistantDomain.evidence(for:)`).
    static let fromItsTools = "From this app's tools"
}

/// What a question can ask of its answer under
/// `DemoLaunchArgument.scriptedStream`, declared once for the reason
/// `DemoLaunchArgument` is.
nonisolated enum DemoScriptedWords {
    /// An answer of a few lines (`DemoScriptedSeam`).
    static let inShort = "in short"
    /// A payload card whose last line comes two updates of the screen after it
    /// (`DemoSpanCard`), as in a host's card that measures itself first: the
    /// answer grows once more when the thread has been asked down to its end
    /// and hasn't drawn a frame of the way there.
    static let lateLine = "with a late line"
}

/// The demo's two domains, as the reader switches between them
/// (`DemoDomainSwitch`), named there for what each is asked about. Declared
/// once for the reason `DemoLaunchArgument` is: the UI test picks them by
/// name.
nonisolated enum DemoDomainChoice: String, CaseIterable, Sendable {
    /// The library: thirty made-up things behind one search (`DemoDomain`).
    case library
    /// The assistant, with no rows of its own (`DemoAssistantDomain`).
    case assistant

    /// What the switch is called where only its symbol shows: what it chooses,
    /// not what is chosen.
    static let switchName = "Ask About"
    /// What the switch says while this domain is on screen.
    var switchLabel: String { "\(Self.switchName), \(name)" }

    /// The name in the menu. "Your Things" for the library, after the first
    /// screen's "Ask about your things", and not "Library", which is the
    /// second tab's name under `DemoLaunchArgument.tabs`: two places with
    /// one name would read as one. "Assistant" for the assistant, the short
    /// of its title, "Ask the Assistant" (`DemoAssistantDomain.brand`).
    var name: String {
        switch self {
        case .library: "Your Things"
        case .assistant: "Assistant"
        }
    }

    /// The symbol beside the name.
    var systemImage: String {
        switch self {
        case .library: "books.vertical"
        case .assistant: "sparkles"
        }
    }

    /// Where the choice is kept between launches (`DemoHost.atLaunch()`).
    static let defaultsKey = "demo.domain"
}

/// Identifiers the demo's own views carry — the ones outside `AskAccessibility`,
/// which is AskUI's namespace and not the host's to add to.
nonisolated enum DemoAccessibility {
    static let rowDetailTitle = "demo.rowDetail.title"
    /// The composer's accessory button the demo hands `AskScreen`, Surprise me.
    static let surprise = "demo.surprise"
    /// The card the demo draws from a turn's payload.
    static let spanCard = "demo.spanCard"
    /// The host's own field in an answer's footer
    /// (`DemoLaunchArgument.hostField`).
    static let hostField = "demo.hostField"
    /// The host's own accessory the demo puts in the slot on its Library tab.
    static let glance = "demo.glance"
    /// The bar's menu that switches domains on iOS and iPadOS, and the
    /// toolbar's pop-up that does on the Mac (`DemoDomainSwitch`).
    static let domainMenu = "demo.domainMenu"
    /// The settings button, on both domains (`DemoSettingsItem`), which opens
    /// the settings card: in the bar's menu of domains on iOS and iPadOS.
    static let settings = "demo.settings"
    /// One reminder in the settings card's Reminders section
    /// (`DemoReminderSection`).
    static let reminder = "demo.reminder"
    /// One book in the settings card's On Loan section (`DemoLoanSection`),
    /// and the button that takes it back.
    static let loan = "demo.loan"
    static let returned = "demo.returned"
    /// The review editor a card opens over the chat: its field and its Save
    /// (`DemoReviewEditor`).
    static let reviewField = "demo.review.field"
    static let reviewSave = "demo.review.save"
    /// What the reader wrote about a book, on its page (`DemoRowPage`).
    static let review = "demo.review"
    /// The page of the library's years a card opens (`DemoYearsPage`).
    static let yearsPage = "demo.years"
}
