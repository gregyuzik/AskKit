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
/// It changes nothing in how an action runs or is kept. A model that chooses
/// among many actions can be asked for the section first, and `guide` is what
/// it is told of one:
///
///     AskActionSection(String(localized: "Loans"), guide: "lending books and getting them back") {
///         lend
///         takeBack
///     }
nonisolated public struct AskActionSection: Sendable {
    /// The title, in the reader's language, or nil for the actions listed
    /// under none (`AskActionList.sections`).
    public let title: String?
    /// What a request for one of the actions is about, in a short English
    /// phrase for a model: "lending books and getting them back". Nil has the
    /// model go by the names of the actions.
    public let guide: String?
    /// The actions, in the order they were listed.
    public let actions: [AskAnyAction]

    /// `actions` under `title`. One already in a section of its own stays in
    /// that one.
    ///
    /// - Parameter guide: what a request for one of them is about, in a short
    ///   English phrase for a model.
    public init(_ title: String, guide: String? = nil, @AskActionListBuilder _ actions: () -> [AskAnyAction]) {
        self.init(title: title, guide: guide, actions: actions().map { action in
            guard action.section == nil else { return action }
            var action = action
            (action.section, action.sectionGuide) = (title, guide)
            return action
        })
    }

    private init(title: String?, guide: String?, actions: [AskAnyAction]) {
        self.title = title
        self.guide = guide
        self.actions = actions
    }

    /// `actions` by their sections, each where its first action was listed.
    package static func sections(of actions: [AskAnyAction]) -> [AskActionSection] {
        var titles: [String?] = []
        for action in actions where !titles.contains(action.section) { titles.append(action.section) }
        return titles.map { title in
            let own = actions.filter { $0.section == title }
            return AskActionSection(title: title, guide: own.lazy.compactMap(\.sectionGuide).first, actions: own)
        }
    }
}

nonisolated extension AskActionList {
    /// The actions by their sections, for a list to show: each section where
    /// its first action was listed, and those listed under none together.
    public var sections: [AskActionSection] { AskActionSection.sections(of: actions) }
}
