#if os(iOS) || os(macOS) || os(visionOS)

import Observation
import SwiftUI
import Testing

@testable import AskUI

/// Whether what `reads` read has been written since, armed once. Heard in
/// the write itself, which is on the main actor, as the screen's are.
@MainActor
private final class Written {
    private(set) var wasWritten = false

    init(_ reads: @escaping @MainActor () -> Void) {
        withObservationTracking { reads() } onChange: { [weak self] in
            MainActor.assumeIsolated { self?.wasWritten = true }
        }
    }
}

/// What the face in a host's slot draws with, and how the Ask screen's style
/// reaches it: as the screen appears, and again whenever what the face draws
/// of it changes, not only as it appears.
@Suite(.hangBackstop) @MainActor struct AskComposerFaceStyleTests {

    private func accessory(_ systemImage: String, _ identifier: String = "scan") -> AskComposerAccessory {
        AskComposerAccessory(systemImage: systemImage, label: Text(verbatim: "Scan"), identifier: identifier) {}
    }

    /// A slot's face draws the app's accent and no button until the screen
    /// under it first writes.
    @Test func aSlotsFaceStartsInTheAppsAccentWithNoButton() {
        let style = AskComposerFaceStyle()
        #expect(style.accent == .accentColor)
        #expect(style.accessory == nil)
    }

    /// **A change after the screen appeared reaches the face.** The face reads
    /// the style in its body, so a write is one it hears and draws again on.
    @Test func aChangedAccentReachesTheFaceAfterTheScreenAppeared() {
        let style = AskComposerFaceStyle()
        style.update(accent: .blue, accessory: nil)
        let written = Written { _ = style.accent }
        style.update(accent: .orange, accessory: nil)
        #expect(written.wasWritten)
        #expect(style.accent == .orange)
    }

    @Test func aChangedAccessoryReachesTheFaceAfterTheScreenAppeared() {
        let style = AskComposerFaceStyle()
        style.update(accent: .blue, accessory: nil)
        let written = Written { _ = style.accessory }
        style.update(accent: .blue, accessory: accessory("barcode.viewfinder"))
        #expect(written.wasWritten)
        #expect(style.accessory?.systemImage == "barcode.viewfinder")
    }

    /// What the screen writes again on: any change to what the face draws of
    /// its style, the accent or the button's glyph, words or identifier.
    @Test func theScreenWritesAgainOnAnyChangeToWhatTheFaceDraws() {
        let scan = AskComposerFaceLook(accent: .blue, accessory: accessory("barcode.viewfinder"))
        #expect(scan != AskComposerFaceLook(accent: .orange, accessory: accessory("barcode.viewfinder")))
        #expect(scan != AskComposerFaceLook(accent: .blue, accessory: accessory("dice")))
        #expect(scan != AskComposerFaceLook(accent: .blue, accessory: accessory("barcode.viewfinder", "surprise")))
        #expect(scan != AskComposerFaceLook(accent: .blue, accessory: nil))
        let photo = AskComposerAccessory.leading(nil, acceptsAttachments: true, onAttach: {})
        #expect(AskComposerFaceLook(accent: .blue, accessory: photo) != AskComposerFaceLook(accent: .blue, accessory: nil))
    }

    /// And on nothing else: a host's body building its accessory again, with
    /// a new closure and the same glyph, words and identifier, is no change
    /// for the face to draw.
    @Test func aRebuiltButtonThatDrawsTheSameIsNoChange() {
        #expect(
            AskComposerFaceLook(accent: .blue, accessory: accessory("barcode.viewfinder"))
                == AskComposerFaceLook(accent: .blue, accessory: accessory("barcode.viewfinder"))
        )
        // The photo button too, whose words come from AskKit's catalog: a
        // screen that passes `onAttach` builds it again on every pass.
        #expect(
            AskComposerFaceLook(accent: .blue, accessory: .leading(nil, acceptsAttachments: true, onAttach: {}))
                == AskComposerFaceLook(accent: .blue, accessory: .leading(nil, acceptsAttachments: true, onAttach: {}))
        )
    }

    /// **But a tap runs the newest closure**, as the composer's own button
    /// does. A host's holds what its body read, here the shelf a scan goes to,
    /// and the button it is on draws the same for every shelf.
    @Test func aTapOnTheFacesButtonRunsWhatTheScreensNewestPassWasHanded() {
        let style = AskComposerFaceStyle()
        let store = makeStore(asker: ScriptedAsker())
        var scanned: [String] = []
        func screen(shelf: String) -> some View {
            AskScreen(store: store, composerAccessory: AskComposerAccessory(
                systemImage: "barcode.viewfinder", label: Text(verbatim: "Scan"), identifier: "scan"
            ) { scanned.append(shelf) })
                .environment(\.askComposerSlotFaceStyle, style)
        }
        let renderer = ImageRenderer(content: screen(shelf: "Jazz"))
        _ = renderer.cgImage
        style.runAccessory()
        let written = Written { _ = (style.accent, style.accessory) }
        renderer.content = screen(shelf: "Folk")
        _ = renderer.cgImage
        style.runAccessory()
        #expect(scanned == ["Jazz", "Folk"])
        #expect(!written.wasWritten, "and the face drew nothing again for it")
    }
}

#endif
