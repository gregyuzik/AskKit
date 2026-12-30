import AskActions
import AskCore
import AskUI
import SwiftUI

/// The settings button both domains' screens have in the bar, and the card it
/// opens (`DemoSettings`).
///
/// **On the Mac the card is the app's Settings window**, the `Settings` scene
/// `AskKitDemoApp` declares, where a Mac app keeps its settings: the app menu's
/// Settings… and ⌘, open it, and this button is another way there. A sheet
/// would leave both doing nothing. Everywhere else it is a sheet, which has no
/// window of the app's to go to.
///
/// **Leading on the phone, not `.secondaryAction`.** SDK 27 moves a secondary
/// action into the overflow menu, a "More" button beside New Chat, another
/// trailing item — and a title stack centres only while its subtitle clears the
/// items on both sides, so the demo's title would sit left of centre. Leading,
/// with the domain switch after it (`DemoDomainSwitch`), the demo's two host
/// items stand opposite New Chat and the chats, and the title is centred at
/// rest, as a host's is. The Mac has no top bar to lead.
///
/// **While the keyboard is up, two items still.** `AskScreen` puts its own Done
/// there then, and the switch steps aside for it, so the side holds the gear
/// and Done. A third would cost the title: measured on an iPhone with the
/// caption at its longest, one item and Done centre the subtitle to within a
/// point, three leave it 12pt right of centre, and with the chats beside New
/// Chat the title and its caption leave the bar altogether. The assistant's
/// longer title, "Ask the Assistant", centres on the same two at rest (measured
/// on an iPhone 18 Pro, `DemoAssistantDomain.brand`).
struct DemoSettingsItem: ViewModifier {
    let host: DemoHost

    #if !os(macOS)
    @State private var isShown = false
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content.toolbar {
            ToolbarItem(placement: .secondaryAction) {
                SettingsLink { label }
                    .symbolRenderingMode(.monochrome)
                    .accessibilityIdentifier(DemoAccessibility.settings)
            }
        }
        #else
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isShown = true
                    } label: {
                        label
                    }
                    .symbolRenderingMode(.monochrome)
                    .accessibilityIdentifier(DemoAccessibility.settings)
                }
            }
            .sheet(isPresented: $isShown) {
                DemoSettings(host: host)
            }
        #endif
    }

    private var label: some View {
        Label {
            Text(verbatim: "Ask settings")
        } icon: {
            Image(systemName: "gearshape")
        }
    }
}

/// The settings of the domain on screen: where `AskPrivateCloudCard` can
/// actually be looked at, and under it what the domain's cards have changed:
/// the library's books on loan and what else they set, or the assistant's
/// reminders.
///
/// The demo holds no Private Cloud Compute entitlement, so the card reads
/// "isn't enabled in this build" here, and its other states only in a host that
/// holds one. That is the honest answer, and the reason the card takes its
/// state from the seam's mirror rather than probing for itself.
struct DemoSettings: View {
    /// The host, so the Mac's window, which stays open beside the screen,
    /// follows a switch of domains.
    let host: DemoHost

    var body: some View {
        switch host.screen {
        case .library(let ask):
            DemoSettingsForm(ask: ask) {
                DemoLoanSection(actions: ask.domain.actions)
                DemoChoicesSection(choices: ask.domain.actions.choices)
            }
        case .assistant(let ask):
            DemoSettingsForm(ask: ask) { DemoReminderSection(list: ask.domain.actions.reminders) }
        }
    }
}

/// One domain's settings: AskUI's card, then the host's own sections.
private struct DemoSettingsForm<Domain: AskDomain, Extra: View>: View {
    let ask: DemoAsk<Domain>
    @ViewBuilder let extra: Extra

    #if !os(macOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    var body: some View {
        #if os(macOS)
        // A settings window has a title and a close button of its own.
        form
            .formStyle(.grouped)
            .frame(width: 480)
            .frame(minHeight: 320)
        #else
        NavigationStack {
            form
                .navigationTitle(Text(verbatim: "Settings"))
                .toolbar {
                    // The system's close button, as the History sheet has it.
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                }
        }
        #endif
    }

    private var form: some View {
        Form {
            Section {
                AskPrivateCloudCard(store: ask.store, onRunEval: { [ask] in await ask.runEval() })
            } header: {
                Text(verbatim: "Ask")
            }
            extra
        }
        .task { await ask.seam.refreshStatus() }
    }
}

/// The books out on loan, where a host's own screen would show them, each
/// with a way to take it back that isn't the card's: a loan ended here is one
/// the card's Undo leaves alone.
///
/// The button runs the action a card or a shortcut would, on the window's undo
/// stack. `Task.immediate`, so the row goes in the same update as the tap.
struct DemoLoanSection: View {
    let actions: DemoLibraryActions

    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Section {
            let books = DemoRow.all.filter { actions.loans.loans[$0.id] != nil }
            if books.isEmpty {
                Text(verbatim: "None. Ask to lend a book, and mark it with the card under the answer.")
                    .askDeemphasizedText()
            } else {
                ForEach(books) { book in
                    LabeledContent {
                        Button {
                            Task.immediate {
                                _ = try? await actions.all.run(actions.takeBack.request(book.id), undoManager: undoManager)
                            }
                        } label: {
                            Text(verbatim: actions.takeBack.title)
                        }
                        .accessibilityIdentifier(DemoAccessibility.returned)
                    } label: {
                        Text(verbatim: book.displayTitle)
                            .accessibilityIdentifier(DemoAccessibility.loan)
                    }
                }
            }
        } header: {
            Text(verbatim: "On Loan")
        }
    }
}

#Preview {
    DemoSettings(host: previewHost)
}
