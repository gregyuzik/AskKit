#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Testing

@testable import AskUI

/// Which chip takes VoiceOver's focus from one "Don't Suggest This" takes away
/// (`AskChipFocus`). The focus itself isn't reachable from a test: these pin
/// the chip that is asked, and the bank asks it once it has been drawn again.
@Suite(.hangBackstop) struct AskChipFocusTests {
    private let starters = [AskStarter(id: "a", text: "A?"), AskStarter(id: "b", text: "B?"), AskStarter(id: "c", text: "C?")]

    /// The one after it, which stands where it stood.
    @Test func theNextChipTakesTheFocus() {
        #expect(AskChipFocus.afterDeclining(starters[0], in: starters, hasAction: false) == .question("b"))
        #expect(AskChipFocus.afterDeclining(starters[1], in: starters, hasAction: true) == .question("c"))
    }

    /// After the last there is none, so the one before it.
    @Test func afterTheLastTheChipBeforeItDoes() {
        #expect(AskChipFocus.afterDeclining(starters[2], in: starters, hasAction: true) == .question("b"))
    }

    /// **The only question leaves "Another pick", or no bank at all**, whose
    /// focus is the screen's to give.
    @Test func theOnlyQuestionLeavesTheActionOrNothing() {
        #expect(AskChipFocus.afterDeclining(starters[0], in: [starters[0]], hasAction: true) == .action)
        #expect(AskChipFocus.afterDeclining(starters[0], in: [starters[0]], hasAction: false) == nil)
    }
}

#endif
