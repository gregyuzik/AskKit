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
                AskTitledLines(title: action.title, line: refusal ?? action.detail)
            } icon: {
                Image(systemName: action.systemImage)
            }
            .contentShape(.rect)
        }
        // The text's own first level, as a chat's row is (`AskEarlierChatButton`).
        .tint(HierarchicalShapeStyle.primary)
        .askRowButton()
        .disabled(refusal != nil)
        .accessibilityIdentifier(AskAccessibility.actionRow)
    }
}

extension View {
    /// A button that is the whole of its row. A list draws one as the row on
    /// iOS and visionOS, and on the Mac as a push button stretched across it.
    func askRowButton() -> some View {
        #if os(macOS)
        buttonStyle(.plain)
        #else
        self
        #endif
    }
}

/// A row's title with a quieter line under it.
struct AskTitledLines: View {
    let title: String
    let line: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let line {
                Text(line)
                    .font(.subheadline)
                    // Its own gray, which a row that can't be chosen doesn't
                    // dim: the line is why it can't.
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
