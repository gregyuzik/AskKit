import Foundation
import Testing

@testable import AskCore

/// The mirror counts the quota coming back: each publish that takes
/// `quotaReached` from true to false, and nothing else. The store's quota
/// banner compares a refusal against it (`AskConversationStore.showsQuotaBanner`).
@Suite(.hangBackstop) @MainActor struct AskModelStatusQuotaResetsTests {

    @Test func onlyTheQuotaComingBackCounts() {
        let status = AskModelStatus()
        let spent = AskModelStatus.Snapshot(nextTier: .onDevice, quotaReached: true)
        let back = AskModelStatus.Snapshot(nextTier: .onDevice)

        status.apply(back)
        #expect(status.quotaResets == 0, "a quota never spent hasn't come back")
        status.apply(spent)
        status.apply(spent)
        #expect(status.quotaResets == 0, "spent, and spent still")
        status.apply(back)
        #expect(status.quotaResets == 1)
        status.apply(back)
        #expect(status.quotaResets == 1, "back, and back still")
        status.apply(spent)
        status.apply(.init(nextTier: nil, unavailability: .offline))
        #expect(status.quotaResets == 2, "a publish that says the quota isn't spent is the quota back, whatever else it says")
    }
}
