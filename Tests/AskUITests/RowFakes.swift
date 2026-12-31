#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import SwiftUI
import Testing

@testable import AskUI

/// A namespace, which only a view can make.
@MainActor func drawnNamespace() throws -> Namespace.ID {
    final class Captured {
        var namespace: Namespace.ID?
    }
    struct Probe: View {
        let captured: Captured
        @Namespace private var space

        var body: some View {
            captured.namespace = space
            // Something to draw, or the renderer makes no picture.
            return Color.clear.frame(width: 1, height: 1)
        }
    }
    let captured = Captured()
    _ = try #require(ImageRenderer(content: Probe(captured: captured)).cgImage)
    return try #require(captured.namespace)
}

extension AskAnswer<UIRow> {
    /// Which of two actions a request was for, as a saved thread has it: only
    /// the engine makes one.
    static func offeringTwo() throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(#"""
        {
            "text": "Did you mean one of these?", "matches": [], "tiles": [], "isTruncated": false,
            "followUps": ["Lend: Dune", "Delete: Dune", "None of these"],
            "choices": [
                {"title": "Lend: Dune", "systemImage": "book", "action": "lend", "thing": "Dune", "isFirstOfSeveral": false},
                {"title": "Delete: Dune", "systemImage": "trash", "action": "delete", "thing": "Dune", "isFirstOfSeveral": false}
            ]
        }
        """#.utf8))
    }
}

/// One turn's row as the thread builds it, its calls going nowhere.
@MainActor func threadRow<Disclosure: View, Footer: View>(
    _ turn: AskTurn<UIRow>,
    morph: Namespace.ID,
    token: AskBuildersToken? = nil,
    offersFeedback: Bool = false,
    proposalPhase: AskProposalPhase? = nil,
    focusesWaitRow: Bool = false,
    takesNewestFocus: Bool = false,
    spectrum: AskSpectrum? = nil,
    showsMenuTip: Bool = false,
    @ViewBuilder disclosure: @escaping () -> Disclosure = { EmptyView() },
    @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
) -> AskThreadRow<UIDomain, EmptyView, EmptyView, Disclosure, Footer> {
    AskThreadRow(
        turn: turn, previous: nil, isLast: false, showsChips: false, followUps: [],
        offersAnotherPick: false, arrivalEnding: nil, offersFeedback: offersFeedback, proposalPhase: proposalPhase,
        awaitsProposalOutcome: false, isEvidenceExpanded: true, focusesWaitRow: focusesWaitRow,
        takesNewestFocus: takesNewestFocus, accent: .blue, spectrum: spectrum, morph: morph, domain: UIDomain(),
        mark: { _ in EmptyView() }, tiles: { _, _ in EmptyView() },
        evidenceDisclosure: { _ in disclosure() }, answerFooter: { _ in footer() },
        buildersToken: token,
        onFollowUp: { _ in }, onCoaching: { _ in }, onDecline: { _ in }, onRerollPick: {},
        onRetry: {}, onStop: {}, onWaitRowFocused: {}, onEndingHeard: {}, onRate: { _ in },
        onCopy: { _ in }, onCopyAnswer: {}, onEdit: {},
        onAskAgain: {}, showsMenuTip: showsMenuTip, evidenceExpansion: .constant(true), onConfirmProposal: { _ in },
        onOpenProposal: { _, _, _ in }, onDeclineProposal: {}, onProposalOutcomeFocused: {}
    )
}

#endif
