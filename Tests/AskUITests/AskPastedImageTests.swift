#if os(iOS) || os(macOS) || os(visionOS)

import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import AskUI

/// An image pasted into the composer's field: how much of it is kept, and what
/// becomes of one that won't read. Where the alert shows is the field's, which
/// needs a window and a pasteboard.
@Suite("A pasted image", .hangBackstop) @MainActor struct AskPastedImageTests {

    private func png(width: Int, height: Int) throws -> Data {
        let data = NSMutableData()
        let file = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, flatPicture(width: width, height: height), nil)
        try #require(CGImageDestinationFinalize(file))
        return data as Data
    }

    /// A small file can name dimensions no device has the memory for, so the
    /// long side is limited, and the shape kept. One within the limit keeps
    /// every pixel.
    @Test("Its long side is limited, and a smaller one is left alone", arguments: [
        (CGSize(width: 5_000, height: 1_250), CGSize(width: 4_096, height: 1_024)),
        (CGSize(width: 1_250, height: 5_000), CGSize(width: 1_024, height: 4_096)),
        (CGSize(width: 640, height: 480), CGSize(width: 640, height: 480))
    ])
    func itsLongSideIsLimited(pasted: CGSize, kept: CGSize) async throws {
        let data = try png(width: Int(pasted.width), height: Int(pasted.height))
        let image = try #require(try await AskPastedImage(importing: data, contentType: .image).image)
        #expect(CGSize(width: image.width, height: image.height) == kept)
    }

    /// Thrown, a failure would reach SwiftUI and stop there, and the reader
    /// would see a paste that did nothing.
    @Test("One that won't read comes in without pixels, and says so")
    func oneThatWillNotReadSaysSo() async throws {
        let damaged = try await AskPastedImage(importing: Data("no image".utf8), contentType: .image)
        #expect(damaged.image == nil)
        var attached: [CGImage] = []
        #expect(!AskPastedImage.attachFirst(of: [damaged]) { attached.append($0) })
        #expect(attached.isEmpty)

        let readable = AskPastedImage(image: onePixel())
        #expect(AskPastedImage.attachFirst(of: [damaged, readable, readable]) { attached.append($0) })
        #expect(attached.count == 1, "the first that reads, and only that one")
    }
}

#endif
