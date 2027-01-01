#if canImport(FoundationModels) && !os(tvOS)

import AskActions

/// Whether an order took what it is about from the card before it.
///
/// Code tells that from what the model wrote and what the app's own lookups
/// find, and the model whether the request points back (house rule 7).
nonisolated extension AskOrderDesk {
    /// What says which of the app's things an order is about.
    enum Namer: Sendable {
        /// The request does, or nothing was found for a name it has.
        case request
        /// Only the thread can have: the reader wrote no name, and what the pick
        /// wrote for one finds nothing, or finds what the thread was on.
        case thread
        /// Nothing, for an action that needs none.
        case nobody
    }

    /// What says which thing `pick`, an order for the actions called `name`, is
    /// about. A name in another script is the request's: the lookup finds
    /// something by it that the thread wasn't on.
    nonisolated(nonsending) func namer(of pick: AskPick, for name: String, in request: String) async -> Namer {
        var namer = Namer.nobody
        for order in orders(for: name, from: pick, of: request) {
            guard let need = order.action.subject else { continue }
            guard !AskMatching.says(pick.thing, in: request) else { return .request }
            let things = await need.things(for: AskThingWords(pick.thing, in: request))
            if !things.isEmpty {
                let before = await need.things(for: AskThingWords("", in: thread))
                guard things.allSatisfy(before.contains) else { return .request }
            }
            namer = .thread
        }
        return namer
    }
}

#endif
