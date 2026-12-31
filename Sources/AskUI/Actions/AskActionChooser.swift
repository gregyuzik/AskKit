#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

/// The app's actions in its own sections, and a search of them.
///
/// One that can't be done now stays in its place with the reason under it, so
/// the reader learns that the app has it and what it waits for.
struct AskActionChooser: View {
    let actions: () -> AskChatActions?
    /// Whether the app takes what a card opens.
    let opens: Bool
    let onChoose: (AskAnyAction) -> Void

    @State private var query = ""
    /// Why each action can't be done now, by its id.
    @State private var refusals: [String: String] = [:]

    var body: some View {
        let sections = AskActionSection.sections(of: shown)
        List {
            ForEach(sections, id: \.title) { section in
                Section {
                    ForEach(section.actions) { action in
                        AskActionRow(action: action, refusal: refusals[action.id]) { onChoose(action) }
                    }
                } header: {
                    if let title = section.title { Text(title) }
                }
            }
        }
        .accessibilityIdentifier(AskAccessibility.actionList)
        .overlay {
            if sections.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query)
        .navigationTitle(AskActionLines.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // Again each time the reader comes back to the list.
        .task { refusals = await Self.refusals(of: actions()) }
    }

    private var shown: [AskAnyAction] {
        (actions()?.choosable(opens: opens) ?? []).filter { action in
            AskActionSearch.finds(query, in: [action.title, action.detail, action.section])
        }
    }

    /// Off the main actor, since the app is asked about each of them.
    @concurrent nonisolated private static func refusals(of actions: AskChatActions?) async -> [String: String] {
        var refusals: [String: String] = [:]
        for action in actions?.list.actions ?? [] {
            refusals[action.id] = await actions?.list.refusal(knowing: AskActionRequest(action: action.id))?.line
        }
        return refusals
    }
}

/// An action as a row: its symbol and title, and what follows from it or why it
/// can't be done now.
private struct AskActionRow: View {
    let action: AskAnyAction
    let refusal: String?
    let onChoose: () -> Void

    var body: some View {
        Button(action: onChoose) {
            Label {
                AskTitledLines(title: action.title, line: refusal ?? action.detail, isRefused: refusal != nil)
            } icon: {
                if refusal == nil {
                    Image(systemName: action.systemImage)
                } else {
                    Image(systemName: action.systemImage).askDeemphasizedText()
                }
            }
            .contentShape(.rect)
        }
        // The text's own first level, as a chat's row is (`AskEarlierChatButton`).
        .tint(HierarchicalShapeStyle.primary)
        .askRowButton(isRefused: refusal != nil)
        .disabled(refusal != nil)
        .accessibilityIdentifier(AskAccessibility.actionRow)
    }
}

extension View {
    /// A button that is the whole of its row. A list draws one as the row on
    /// iOS and visionOS, and on the Mac as a push button stretched across it.
    ///
    /// Disabled because the app refuses it (`isRefused`), it draws itself: the
    /// system dims the whole of a disabled button, and the line in this one is
    /// why it can't be chosen, which is there to be read.
    @ViewBuilder
    func askRowButton(isRefused: Bool) -> some View {
        if isRefused {
            buttonStyle(AskRefusedRowButtonStyle())
        } else {
            #if os(macOS)
            buttonStyle(.plain)
            #else
            self
            #endif
        }
    }
}

private struct AskRefusedRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// A row's title with a quieter line under it.
struct AskTitledLines: View {
    let title: String
    let line: String?
    /// Whether the app refuses it, and `line` is why.
    var isRefused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isRefused {
                AskDirectedText(title).askDeemphasizedText()
            } else {
                AskDirectedText(title)
            }
            if let line {
                AskDirectedText(line)
                    .font(.subheadline)
                    .askDeemphasizedText()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How the list of actions and a list of things are searched.
nonisolated enum AskActionSearch {
    /// Whether `texts` hold every word of `query` between them, in any order,
    /// whatever their case and accents.
    static func finds(_ query: String, in texts: [String?]) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            texts.contains { $0?.localizedStandardContains(word) == true }
        }
    }
}

#endif
