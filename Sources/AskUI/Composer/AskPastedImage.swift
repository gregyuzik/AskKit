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
///
/// **An image that won't decode comes in all the same**, with no pixels. An
/// import that throws tells SwiftUI, which tells nobody, and the reader would
/// see a paste that did nothing.
nonisolated struct AskPastedImage: Transferable {
    /// The pixels, or nil for data that is no image this device can read.
    let image: CGImage?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { AskPastedImage(image: await decode($0)) }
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

    /// Hand the first of `images` that could be read to `attach`, as a second
    /// photo replaces the first, and say whether there was one.
    @MainActor
    static func attachFirst(of images: [AskPastedImage], to attach: (CGImage) -> Void) -> Bool {
        guard let image = images.lazy.compactMap(\.image).first else { return false }
        attach(image)
        return true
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
    /// destination." Of several images, the first that can be read attaches,
    /// and where none can, an alert says so.
    ///
    /// **Not on visionOS**, whose 27.2 SDK marks `pasteDestination`
    /// `@available(visionOS, unavailable)`, and has no other SwiftUI way in:
    /// `onPasteCommand` is the Mac's alone. There an image paste does what it
    /// did, nothing.
    @ViewBuilder
    func askPastesPhoto(_ attach: ((CGImage) -> Void)?) -> some View {
        #if os(iOS) || os(macOS)
        if let attach {
            modifier(AskPhotoPaste(attach: attach))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS) || os(macOS)
/// A field that takes a pasted photo (`askPastesPhoto`), and the alert where
/// what was pasted won't read.
private struct AskPhotoPaste: ViewModifier {
    let attach: (CGImage) -> Void

    @State private var couldNotRead = AskPresentation()

    func body(content: Content) -> some View {
        content
            .pasteDestination(for: AskPastedImage.self) { images in
                if !AskPastedImage.attachFirst(of: images, to: attach) { couldNotRead.ask() }
            }
            // With only the system's OK, as the alert over a chat that
            // wouldn't open has (`askChatRefusalAlert`).
            .alert(
                Text(
                    "Couldn't read the photo you pasted",
                    bundle: #bundle,
                    comment: "Title of an alert with only an OK button, and read by VoiceOver, when an image the reader pasted into the Ask composer can't be opened: its data is damaged, or in a format the device can't read. Nothing was attached or sent."
                ),
                isPresented: couldNotRead.isPresented
            ) {}
            .askTakesItsTurn(couldNotRead)
    }
}
#endif

#endif
