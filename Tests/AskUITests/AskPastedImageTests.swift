#if os(iOS) || os(macOS) || os(visionOS)

import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import AskUI

/// An image pasted into the composer's field: how much of it is kept.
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
        let image = try await AskPastedImage(importing: data, contentType: .image).image
        #expect(CGSize(width: image.width, height: image.height) == kept)
    }
}

#endif
