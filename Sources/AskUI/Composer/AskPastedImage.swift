#if os(iOS) || os(macOS) || os(visionOS)

import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// An image pasted into the composer's field, as the pixels a photo the host's
/// picker hands `AskConversationStore.attachPhoto` carries.
///
/// **Why a type of AskKit's own.** No `Transferable` in the 27.2 SDKs gives a
/// `CGImage`: SwiftUI's `Image` is `Transferable` but has no pixels to read,
/// `NSImage` is the Mac's alone, and `UIImage` isn't one. So the paste comes
/// in as an image's data, through Apple's documented
/// `DataRepresentation(importedContentType:importing:)` for `.image`, which
/// takes PNG, JPEG, HEIC, TIFF and every other type that conforms to it.
nonisolated struct AskPastedImage: Transferable {
    let image: CGImage

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            guard let image = await decode(data) else { throw CocoaError(.fileReadCorruptFile) }
            return AskPastedImage(image: image)
        }
    }

    /// The longest side a pasted image keeps, in pixels: what AskEvaluations
    /// reads a sample's photo at.
    static let longestSide = 4_096

    /// The image upright, decoded off the main actor, at its full size or
    /// with its long side at `longestSide`, whichever is smaller.
    ///
    /// **Upright**: ImageIO's `kCGImageSourceCreateThumbnailWithTransform`
    /// turns it "to match the image's orientation", so a camera photo
    /// doesn't arrive on its side. **Limited**, because what is pasted can
    /// come from anywhere, and a small file can name dimensions whose pixels
    /// no device has the memory for. The limit costs the answer nothing: the
    /// on-device model reads an image for 67 to 195 tokens, whatever its size
    /// (`AskSeedCosts.onDeviceTurnReserve`).
    @concurrent static func decode(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension View {
    /// Makes the composer's field take a pasted image, the Edit menu's Paste
    /// and ⌘V alike, and hand it to `attach`; with `attach` nil, the field
    /// pastes as it always has. Text pastes into the field as before.
    ///
    /// **On the field itself**, through SwiftUI's
    /// `pasteDestination(for:action:validator:)`: "The system enables the
    /// Paste command for your app when the view in focus provides a paste
    /// destination." Of several images, the first attaches, as a second photo
    /// replaces the first.
    ///
    /// **Not on visionOS**, whose 27.2 SDK marks `pasteDestination`
    /// `@available(visionOS, unavailable)`, and has no other SwiftUI way in:
    /// `onPasteCommand` is the Mac's alone. There an image paste does what it
    /// did, nothing.
    @ViewBuilder
    func askPastesPhoto(_ attach: ((CGImage) -> Void)?) -> some View {
        #if os(iOS) || os(macOS)
        if let attach {
            pasteDestination(for: AskPastedImage.self) { images in
                guard let first = images.first else { return }
                attach(first.image)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#endif
