#if canImport(FoundationModels) && !os(tvOS)

import AskActions

/// Whether an order says what it is about.
///
/// Code tells that from what the model wrote and what the app's own lookups
/// find, and never from what the reader's words mean (house rule 7).
nonisolated extension AskOrderDesk {
    /// Whether `request` names none of the app's things for `pick`, an order for
    /// the actions called `name`: they need none, or what the pick wrote for one
    /// isn't in it, and finds nothing but what the thread was on.
    ///
    /// A name in another script isn't in it either, and finds something else.
    nonisolated(nonsending) func namesNothing(_ pick: AskPick, for name: String, in request: String) async -> Bool {
        for order in orders(for: name, from: pick, of: request) {
            guard let need = order.action.subject else { continue }
            guard !AskMatching.says(pick.thing, in: request) else { return false }
            let things = await need.things(for: AskThingWords(pick.thing, in: request))
            guard !things.isEmpty else { continue }
            let before = await need.things(for: AskThingWords("", in: thread))
            guard things.allSatisfy(before.contains) else { return false }
        }
        return true
    }
}

#endif
