#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

nonisolated func lrLog(_ what: String, stack: Bool = false) {
    NSLog("LR %@", what)
    guard stack else { return }
    for line in Thread.callStackSymbols.dropFirst(1).prefix(140) {
        NSLog("LR    %@", String(line.dropFirst(4).split(separator: " ", maxSplits: 2).enumerated().filter { $0.offset != 1 }.map(\.element).joined(separator: " ").prefix(300)))
    }
}
final class LRMade { let id = UUID().uuidString.prefix(4); init() { } }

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
/// The sheet closes as the card goes on the thread behind it. For an action that
/// opens something of the app's, the screen opens that once the sheet has gone
/// (`onCard`).
struct AskActionsSheet<Domain: AskDomain>: View {
    let store: AskConversationStore<Domain>
    /// Whether the app takes what a card opens (`askDraftOpener`).
    let opens: Bool
    /// The turn the card is on, as the sheet is about to close.
    let onCard: (AskTurn<Domain.Row>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var path: [AskActionPage] = []
    @State private var form: AskActionForm?
    /// Why the way on from a page with no room to say it was refused.
    @State private var refusal: String?
    @State private var showsRefusal = false
    @State private var lrID = UUID()

    var body: some View {
        _ = lrLog("sheet body \(lrID.uuidString.prefix(4)) path \(path.count)", stack: path.isEmpty)
        _ = Self._logChanges()
        NavigationStack(path: $path) {
            AskActionChooser(actions: { store.domain.chatActions }, opens: opens, onChoose: choose)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                            .accessibilityIdentifier(AskAccessibility.actionsClose)
                    }
                }
                .navigationDestination(for: AskActionPage.self, destination: destination)
        }
        .alert(refusal ?? "", isPresented: $showsRefusal) {}
        #if os(macOS)
        // As the list of chats has: a sheet on the Mac is as big as its content
        // asks, and a list asks for no height (`AskThreadHistorySheet`).
        .frame(minWidth: 420, idealWidth: 480, minHeight: 340, idealHeight: 480)
        #endif
        // Back from the page they went on from, while the app was answering.
        .onChange(of: path) { before, now in
            if now.count < before.count, form?.isGoingOn == true { form?.leave() }
        }
        .onAppear { lrLog("sheet appears") }
        .onDisappear { lrLog("sheet disappears, going on \(form?.isGoingOn == true)", stack: true); form?.leave() }
    }

    @ViewBuilder
    private func destination(_ page: AskActionPage) -> some View {
        switch page {
        case .form(let form):
            AskActionFormPage(form: form) { Task { await goOn(with: form) } }
        case .things(let name, let form, let leadsOn):
            if let need = form.needs.first(where: { $0.name == name }) {
                AskActionThings(form: form, need: need, leadsOn: leadsOn) { chose(in: form, leadsOn: leadsOn) }
            }
        }
    }

    private func choose(_ action: AskAnyAction) {
        form?.leave()
        let form = AskActionForm(
            action, from: { [store] in store.domain.chatActions },
            offer: { [store] card, titles in await store.offer(card, about: titles) != nil }
        )
        self.form = form
        guard let first = form.needs.first else {
            Task { await goOn(with: form, settlingFirst: true) }
            return
        }
        path = [first.kind.isThing && !first.isOptional ? .things(first.name, of: form, leadsOn: true) : .form(form)]
    }

    /// The reader has chosen a thing, or all of several: back to the form they
    /// came from, or on to it, or on to the card where there is no more to fill
    /// in.
    private func chose(in form: AskActionForm, leadsOn: Bool) {
        if !leadsOn {
            // Once, though a second tap can come before the list has gone.
            if case .things = path.last { path.removeLast() }
        } else if form.needs.count > 1 {
            path.append(.form(form))
        } else {
            Task { await goOn(with: form, settlingFirst: true) }
        }
    }

    private func goOn(with form: AskActionForm, settlingFirst: Bool = false) async {
        let page = path
        lrLog("go on")
        let there = await form.goOn(settlingFirst: settlingFirst)
        lrLog("went on: \(there)")
        if there {
            if let turn = store.turns.last { onCard(turn) }
            return dismiss()
        }
        // Nothing is said of what the reader has turned away from.
        guard self.form === form, path == page else { return }
        // The form's own page says it under what it is about.
        if case .form = path.last { return }
        guard let why = form.refusal ?? form.refusals.values.first else { return }
        refusal = why
        showsRefusal = true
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
