#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

/// Everything the chat can do, for the reader to choose from: the app's own
/// list (`AskDomain.chatActions`) in its sections, and a form for what the one
/// chosen needs. It ends in the card the chat has for the action already, with
/// no model asked, so it works for everybody: in a language the model reads
/// badly, and on a device with none.
///
/// **What comes first is what narrows most.** An action that needs a thing of
/// the reader's opens on the list of them, and where that is all it needs, a tap
/// on one is the way on. Anything else opens a form, and one that needs nothing
/// goes straight on.
///
/// Opened on an action chosen in the thread, it is that action's form alone.
///
/// The sheet closes as the card goes on the thread behind it (`onCard`). For an
/// action that opens something of the app's, the screen opens that once the
/// sheet has gone.
///
/// **It keeps nothing of its own**, since SwiftUI can build it again while it is
/// up: where the reader is outlives it (`AskActionsVisit`), and what presents
/// the sheet closes it.
struct AskActionsSheet<Domain: AskDomain>: View {
    let store: AskConversationStore<Domain>
    /// Whether the app takes what a card opens (`askDraftOpener`).
    let opens: Bool
    @Bindable var visit: AskActionsVisit
    /// The card is on the thread: closes the sheet.
    let onCard: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $visit.path) {
            first
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                            .accessibilityIdentifier(AskAccessibility.actionsClose)
                    }
                }
                .navigationDestination(for: AskActionPage.self, destination: destination)
        }
        .alert(visit.refusal ?? "", isPresented: visit.refusalAlert.isPresented) {}
        .askTakesItsTurn(visit.refusalAlert)
        #if os(macOS)
        // As the list of chats has: a sheet on the Mac is as big as its content
        // asks, and a list asks for no height (`AskThreadHistorySheet`).
        .frame(minWidth: 420, idealWidth: 480, minHeight: 340, idealHeight: 480)
        #endif
    }

    @ViewBuilder
    private var first: some View {
        if let form = visit.only {
            formPage(form)
        } else {
            AskActionChooser(actions: { store.domain.chatActions }, opens: opens, onChoose: choose)
        }
    }

    private func formPage(_ form: AskActionForm) -> some View {
        AskActionFormPage(form: form) { Task { await goOn(with: form) } }
    }

    @ViewBuilder
    private func destination(_ page: AskActionPage) -> some View {
        switch page {
        case .form(let form): formPage(form)
        case .things(let name, let form, let leadsOn):
            if let need = form.needs.first(where: { $0.name == name }) {
                AskActionThings(form: form, need: need, leadsOn: leadsOn) { chose(in: form, leadsOn: leadsOn) }
            }
        }
    }

    private func choose(_ action: AskAnyAction) {
        let form = store.form(for: action)
        visit.turn(to: form)
        guard let first = form.needs.first else {
            Task { await goOn(with: form, settlingFirst: true) }
            return
        }
        visit.path = [first.kind.isThing && !first.isOptional ? .things(first.name, of: form, leadsOn: true) : .form(form)]
    }

    /// The reader has chosen a thing, or all of several: back to the form they
    /// came from, or on to it, or on to the card where there is no more to fill
    /// in.
    private func chose(in form: AskActionForm, leadsOn: Bool) {
        if !leadsOn {
            // Once, though a second tap can come before the list has gone.
            if case .things = visit.path.last { visit.path.removeLast() }
        } else if form.needs.count > 1 {
            visit.path.append(.form(form))
        } else {
            Task { await goOn(with: form, settlingFirst: true) }
        }
    }

    private func goOn(with form: AskActionForm, settlingFirst: Bool = false) async {
        let page = visit.path
        if await form.goOn(settlingFirst: settlingFirst) { return onCard() }
        // Nothing is said of what the reader has turned away from.
        guard visit.form === form, visit.path == page else { return }
        // The form's own page says it under what it is about.
        if case .form = visit.path.last { return }
        if visit.path.isEmpty, visit.only === form { return }
        if let why = form.refusal ?? form.refusals.values.first { visit.refuse(why) }
    }
}

extension AskConversationStore {
    /// A form for `action`, whose card goes on this thread, with what `request`
    /// says of it filled in.
    func form(for action: AskAnyAction, saying request: AskActionRequest? = nil) -> AskActionForm {
        AskActionForm(
            action, saying: request, from: { [self] in domain.chatActions },
            offer: { [self] card, titles in await offer(card, about: titles) != nil }
        )
    }
}

/// A page over the list of actions, with the form it fills in: a page is built
/// from its value alone.
enum AskActionPage: Hashable {
    /// What the action needs.
    case form(AskActionForm)
    /// The things the need of this name can be: the first of the action's
    /// needs, whose choice leads on, or one the form asks for, which it goes
    /// back to.
    case things(String, of: AskActionForm, leadsOn: Bool)
}

#endif
