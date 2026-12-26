#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI
#if !os(macOS)
// For the pasteboard item's type identifier: `setItems(_:options:)` takes a
// dictionary keyed by type, where `.string` takes a bare string.
import UniformTypeIdentifiers
#endif

/// The pasteboard of this device and no other the reader is signed in on.
///
/// On iOS and visionOS through `setItems(_:options:)` rather than
/// `.string`: `.localOnly` keeps it off Universal Clipboard and every
/// other signed-in device, and the 120 s expiry stops it sitting there for
/// any app that comes forward to read.
///
/// On the Mac through `prepareForNewContents(with: .currentHostOnly)`,
/// which empties the pasteboard as `clearContents()` does and keeps what
/// follows off Universal Clipboard. AppKit has no expiry to set, so there
/// it stays until something else is copied.
enum AskLocalPasteboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: text]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(120)
            ]
        )
        #endif
    }
}

#endif
