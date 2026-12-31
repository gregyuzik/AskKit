/// A few actions under one title, for a list somebody reads: "Loans", "Your
/// Shelves".
///
///     AskActionList {
///         AskActionSection(String(localized: "Loans")) {
///             lend
///             takeBack
///         }
///         statistics
///     }
///
/// It changes nothing in how an action runs or is kept.
nonisolated public struct AskActionSection: Sendable {
    /// The title, in the reader's language, or nil for the actions listed
    /// under none (`AskActionList.sections`).
    public let title: String?
    /// The actions, in the order they were listed.
    public let actions: [AskAnyAction]

    /// `actions` under `title`. One already in a section of its own stays in
    /// that one.
    public init(_ title: String, @AskActionListBuilder _ actions: () -> [AskAnyAction]) {
        self.init(title: title, actions: actions().map { action in
            var action = action
            action.section = action.section ?? title
            return action
        })
    }

    private init(title: String?, actions: [AskAnyAction]) {
        self.title = title
        self.actions = actions
    }

    /// `actions` by their sections, each where its first action was listed.
    package static func sections(of actions: [AskAnyAction]) -> [AskActionSection] {
        var titles: [String?] = []
        for action in actions where !titles.contains(action.section) { titles.append(action.section) }
        return titles.map { title in AskActionSection(title: title, actions: actions.filter { $0.section == title }) }
    }
}

nonisolated extension AskActionList {
    /// The actions by their sections, for a list to show: each section where
    /// its first action was listed, and those listed under none together.
    public var sections: [AskActionSection] { AskActionSection.sections(of: actions) }
}
