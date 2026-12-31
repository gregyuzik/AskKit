#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

/// What the list of actions and its forms say in words of AskKit's own. An
/// action's title, what a value is asked with (`AskNeed.asking(_:)`) and what is
/// refused are the app's.
nonisolated enum AskActionLines {
    /// The question a form puts to a value: the app's own, or AskKit's for one
    /// of its kind, or of the kind the form asks for it as
    /// (`AskActionForm.kind(of:)`).
    static func question(for need: AskAnyNeed, askedAs kind: AskNeedKind) -> String {
        guard need.question == nil else { return need.asked }
        return switch kind {
        case .thing, .choice: which
        case .things(_, let limit): several(upTo: limit)
        case .choices: several
        default: need.asked
        }
    }

    private static var which: String {
        String(localized: "Which one?", bundle: #bundle,
               comment: "Heading in a form over a list to choose one from: one of the reader's things, such as a book, or one of a few choices, such as a theme. Use a word or a gender that fits any.")
    }

    private static func several(upTo limit: Int) -> String {
        String(localized: "Which ones? You can choose up to \(limit).", bundle: #bundle,
               comment: "Heading in a form over a list to choose several of the reader's things from, such as books. The argument is the most they can choose, always more than one. No word in it agrees with the number, so it reads the same for any. Use a word or a gender that fits any.")
    }

    private static var several: String {
        String(localized: "Which ones?", bundle: #bundle,
               comment: "Heading in a form over a list of choices, of which the reader can choose several, such as the seasons a jacket is for. Use a word or a gender that fits any.")
    }

    /// What the list of actions is called: its title, the button that opens it
    /// and the menu bar's item.
    static var title: Text {
        Text("Actions", bundle: #bundle,
             comment: "Everything the app can do from the Ask chat, such as lending a book or changing a setting: the toolbar button that lists it, the menu bar item that does the same, and the title of that list.")
    }

    /// The chip that opens the list, on the first screen and under an answer
    /// that has nowhere else to go.
    @MainActor static func chip(_ perform: @escaping () -> Void) -> AskChipRow.Action {
        AskChipRow.Action(
            title: Text("Choose an action", bundle: #bundle, comment: "Chip in the Ask chat, beside suggested questions or under an answer saying that something can't be done in the chat: opens the list of everything the app can do, to choose from."),
            systemImage: symbol,
            hint: hint,
            identifier: AskAccessibility.chooseAction,
            perform: perform
        )
    }

    static var hint: Text {
        Text("Lists everything this chat can do", bundle: #bundle, comment: "VoiceOver hint on the chip and the toolbar button that open the list of actions in the Ask chat.")
    }

    static let symbol = "list.bullet"

    static var choose: String {
        String(localized: "Choose", bundle: #bundle,
               comment: "Shown in a form in place of one of the reader's things, such as a book, until they have chosen one. Tapping it opens the list to choose from.")
    }

    static var none: String {
        String(localized: "None", bundle: #bundle,
               comment: "In a form, the choice to leave a value out: no book, no theme, no length of time. Use a word or a gender that fits any.")
    }

    static var optional: String {
        String(localized: "Optional", bundle: #bundle,
               comment: "In a form, shown in an empty text field that can be left empty. Use a word or a gender that fits any.")
    }

    /// What an empty field shows: that it can be left so, or nothing.
    static func prompt(isOptional: Bool) -> Text { Text(verbatim: isOptional ? optional : "") }

    static var nothingToChoose: String {
        String(localized: "There's nothing to choose from.", bundle: #bundle,
               comment: "Shown in place of a list to choose one of the reader's things from, such as a book, when there are none.")
    }

    static var from: String {
        String(localized: "From", bundle: #bundle,
               comment: "In a form, beside the time of day something starts, over the one it ends ('Until'): the hours to be quiet at night.")
    }

    static var until: String {
        String(localized: "Until", bundle: #bundle,
               comment: "In a form, beside the time of day something ends, under the one it starts ('From'): the hours to be quiet at night.")
    }

    static func gone(_ title: String) -> String {
        String(localized: "“\(title)” isn't here anymore.", bundle: #bundle,
               comment: "Said in a form, under a thing the reader chose, such as a book, when it was deleted while the form was open. The argument is its name.")
    }
}

#endif
