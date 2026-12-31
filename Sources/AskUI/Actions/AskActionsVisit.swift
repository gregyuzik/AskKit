#if os(iOS) || os(macOS) || os(visionOS)

import Observation

/// Where in the list of actions the reader is while it is open, and the form
/// they are filling in.
///
/// **Held by what presents the sheet** (`AskActionsPresentation`), and never in
/// the sheet's content. SwiftUI can build that again while the sheet is up, and
/// what is kept in it goes then: a list that kept its own place was at its top
/// again over the card it had just made, and took its content's going for the
/// reader's.
@Observable
final class AskActionsVisit {
    /// The pages over the list.
    var path: [AskActionPage] = [] {
        // Back from the page they went on from, while the app was answering.
        didSet { if path.count < oldValue.count, form?.isGoingOn == true { leave() } }
    }
    /// The form of the action chosen last.
    private(set) var form: AskActionForm?
    /// Why the way on from a page with no room to say it was refused.
    private(set) var refusal: String?
    let refusalAlert = AskPresentation()
    /// The form the visit is for, where it isn't for the list.
    let only: AskActionForm?

    init(on form: AskActionForm? = nil) {
        only = form
        self.form = form
    }

    /// Turns to `form`, and from the one before it.
    func turn(to form: AskActionForm) {
        leave()
        self.form = form
    }

    /// Says why the reader can't go on, over whatever page they are on.
    func refuse(_ why: String) {
        refusal = why
        refusalAlert.ask()
    }

    /// The reader has gone from the form: no card comes of what was under way.
    func leave() { form?.leave() }
}

#endif
