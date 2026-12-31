#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

/// The reader's things an action can be done to, to choose one from or several:
/// the app's own list (`AskNeed.listed(by:)`), and a search of it. Those it
/// can't be done to come last, with the reason.
struct AskActionThings: View {
    let form: AskActionForm
    let need: AskAnyNeed
    /// Whether the choice leads on to what else the action needs, or its card,
    /// where the form isn't there to go back to.
    let leadsOn: Bool
    let onChosen: () -> Void

    @State private var query = ""
    /// The things, or nil until the app has listed them.
    @State private var candidates: [AskActionForm.Candidate]?
    @State private var titlePlace = AskActionTitle.Place()

    var body: some View {
        let shown = candidates?.filter { AskActionSearch.finds(query, in: [$0.thing.title, $0.thing.detail]) } ?? []
        List {
            AskActionTitle(form.action.title, place: $titlePlace)
            if !shown.isEmpty || need.isOptional {
                Section {
                    if need.isOptional, query.isEmpty { none }
                    ForEach(shown) { candidate in row(candidate) }
                } header: {
                    Text(AskActionLines.question(for: need, askedAs: need.kind))
                } footer: {
                    AskRefusalLine(form.refusals[need.name])
                }
            }
        }
        .accessibilityIdentifier(AskAccessibility.actionThings)
        .overlay {
            if candidates == nil {
                ProgressView()
            } else if candidates?.isEmpty == true {
                ContentUnavailableView(AskActionLines.nothingToChoose, systemImage: form.action.systemImage)
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query)
        .askActionTitle(form.action.title, place: $titlePlace)
        .toolbar {
            if leadsOn, limit != nil {
                ToolbarItem(placement: .confirmationAction) {
                    AskContinueButton(isEnabled: !chosen.isEmpty && !form.isGoingOn && form.refusals[need.name] == nil, action: onChosen)
                }
            }
        }
        .disabled(form.isGoingOn)
        // And again once one of them turned out to be gone.
        .task(id: form.refusals[need.name]) { candidates = await form.candidates(for: need) }
    }

    /// The most that can be chosen, or nil for one.
    private var limit: Int? {
        if case .things(_, let limit) = need.kind { limit } else { nil }
    }

    private var chosen: [AskThing] { form.things[need.name] ?? [] }

    private func row(_ candidate: AskActionForm.Candidate) -> some View {
        let isChosen = chosen.contains { $0.id == candidate.id }
        let isOneTooMany = limit.map { chosen.count >= $0 } == true && !isChosen
        return AskChoiceRow(
            title: candidate.thing.title, line: candidate.refusal ?? candidate.thing.detail, isChosen: isChosen,
            isRefused: candidate.refusal != nil && !isChosen
        ) {
            guard limit == nil else { return form.toggle(candidate.thing, for: need) }
            form.choose([candidate.thing], for: need)
            onChosen()
        }
        .disabled(candidate.refusal != nil && !isChosen || isOneTooMany)
        .accessibilityIdentifier(AskAccessibility.actionThing)
    }

    /// Goes without one.
    private var none: some View {
        AskChoiceRow(title: AskActionLines.none, line: nil, isChosen: chosen.isEmpty) {
            form.choose([], for: need)
            onChosen()
        }
    }
}

/// A row to choose with a tap, checked while it is chosen.
struct AskChoiceRow: View {
    let title: String
    let line: String?
    let isChosen: Bool
    /// Whether it can't be chosen, and `line` is why.
    var isRefused = false
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack {
                AskTitledLines(title: title, line: line, isRefused: isRefused)
                if isChosen {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        // Said as the row's being selected.
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .askRowButton(isRefused: isRefused)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The way on from a form, or a list of things, to the action's card.
struct AskContinueButton: View {
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let title = Text("Continue", bundle: #bundle, comment: "Button at the top of a form where the reader has filled in what an action needs, such as which book to lend and to whom. The next step shows what will be done, to confirm.")
            // The system dims it while it is disabled, but not in a host that
            // sets a text color at its root: the label wears that at full
            // strength, enabled or not. A quieter level of the same color says
            // it in both.
            if isEnabled { title } else { title.foregroundStyle(.tertiary) }
        }
        .disabled(!isEnabled)
        .accessibilityIdentifier(AskAccessibility.actionContinue)
    }
}

/// Why what is chosen won't do, or nothing.
struct AskRefusalLine: View {
    private let line: String?

    init(_ line: String?) { self.line = line }

    var body: some View {
        if let line {
            Label(line, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.primary)
                .accessibilityIdentifier(AskAccessibility.actionRefusal)
        }
    }
}

#endif
