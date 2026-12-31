#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

/// What an action needs, asked for with the system's own controls: a section
/// for each value, with why it won't do under it.
struct AskActionFormPage: View {
    let form: AskActionForm
    let onContinue: () -> Void

    @State private var titlePlace = AskActionTitle.Place()

    var body: some View {
        Form {
            AskActionTitle(form.action.title, place: $titlePlace)
            ForEach(form.needs, id: \.name) { need in
                AskNeedSection(form: form, need: need)
            }
            if let refusal = form.refusal {
                Section { AskRefusalLine(refusal) }
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier(AskAccessibility.actionForm)
        .askActionTitle(form.action.title, place: $titlePlace)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                AskContinueButton(isEnabled: form.canGoOn, action: onContinue)
            }
        }
        .disabled(form.isGoingOn)
        // Asked as each value changes, and once for a run of keystrokes.
        .task(id: form.values) {
            if form.isRead || form.isBeingTyped { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            await form.settle()
        }
        // A reader who can't see the line come up under what they chose.
        .onChange(of: form.refusal ?? form.refusals.values.first) { _, line in
            if let line { AskSpeech.announce(line, priority: .high) }
        }
    }
}

/// One value an action needs, and why it won't do.
private struct AskNeedSection: View {
    let form: AskActionForm
    let need: AskAnyNeed

    var body: some View {
        Section {
            if need.isOptional, need.kind.opensOn != nil {
                // Nothing to show as chosen while it is left out, so it is
                // taken in first.
                Toggle(question, isOn: Binding { form.values[need.name] != nil } set: { isIn in
                    form.choose(isIn ? need.kind.opensOn : nil, for: need.name)
                })
                if form.values[need.name] != nil { control.labelsHidden() }
            } else {
                control
            }
        } header: {
            if hasHeader { Text(question) }
        } footer: {
            AskRefusalLine(form.refusals[need.name] ?? outOfRange)
        }
    }

    private var question: String { AskActionLines.question(for: need, askedAs: form.kind(of: need)) }

    /// Whether the question stands over the control, which has no room for it
    /// beside what it shows.
    private var hasHeader: Bool {
        switch form.kind(of: need) {
        case .text, .things, .thing, .choices: true
        case .choice(let choices): !AskNeedControl.isMenu(choices)
        case .hours, .length: !need.isOptional
        case .number(let range, let isWhole): !AskNeedControl.isStepped(range, isWhole: isWhole)
        default: false
        }
    }

    /// What a number can be, where the one typed isn't.
    private var outOfRange: String? {
        guard case .number = need.kind, let value = form.values[need.name], !need.takes(value) else { return nil }
        return need.askedOfItsKind
    }

    private var control: some View { AskNeedControl(form: form, need: need, question: question) }
}

#endif
