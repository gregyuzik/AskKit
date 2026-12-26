#if os(iOS) || os(macOS) || os(visionOS)

import Foundation
import Testing

@testable import AskUI

/// What AskUI's catalog hands back for `en`, read from the compiled `en` table
/// and not through the process's language, so the answer is the same on a Mac
/// set to French.
///
/// The keys are the source text, written with the typewriter apostrophe so that
/// code and translations hang on one spelling; the English a reader sees takes
/// the typographic one (`TRANSLATION.md`). An `en` value that differs from its
/// key is how the catalog says so.
@Suite(.hangBackstop) struct AskEnglishCatalogTests {
    private static var english: Bundle {
        guard let url = Bundle.module.url(forResource: "en", withExtension: "lproj"),
              let bundle = Bundle(url: url)
        else { preconditionFailure("the package ships an en table") }
        return bundle
    }

    private static var keys: [String] {
        guard let url = english.url(forResource: "Localizable", withExtension: "strings"),
              let data = try? Data(contentsOf: url),
              // `unsafe`: `format:` is a pointer to write the format through; nil writes nothing.
              let table = (try? unsafe PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String]
        else { preconditionFailure("the en table is a strings file") }
        return table.keys.sorted()
    }

    /// The line that varies by device.
    private static let notOnThisDevice = "Private Cloud Compute isn't available on this device."

    @Test func everyKeyWithAnApostropheReadsWithTheTypographicOne() {
        // Two lines differ from their keys beyond the apostrophe, and each has
        // a test of its own below: the one that names the device, and a menu
        // item in title style.
        let apostrophed = Self.keys.filter {
            $0.contains("'") && $0 != Self.notOnThisDevice && $0 != "Don't suggest this"
        }
        #expect(apostrophed.count >= 9, "the table was found, and it is not empty")
        for key in apostrophed {
            let line = String(localized: String.LocalizationValue(key), bundle: Self.english)
            #expect(line == key.replacingOccurrences(of: "'", with: "\u{2019}"), "\(key)")
        }
    }

    /// The Mac says "this Mac" where the other devices say "this device", as
    /// AskCore's lines do.
    @Test func theMacNamesItself() {
        let line = String(localized: String.LocalizationValue(Self.notOnThisDevice), bundle: Self.english)
        #if os(macOS)
        #expect(line == "Private Cloud Compute isn\u{2019}t available on this Mac.")
        #else
        #expect(line == "Private Cloud Compute isn\u{2019}t available on this device.")
        #endif
    }

    /// **The menu items share one style of capitals**, title style, beside
    /// "New Chat" and "Edit & Resend" in the same menu (`TRANSLATION.md`).
    @Test(arguments: [
        ("Copy question", "Copy Question"), ("Copy answer", "Copy Answer"), ("Ask again", "Ask Again"),
        ("Don't suggest this", "Don\u{2019}t Suggest This"), ("Earlier chats", "Earlier Chats"),
        ("Show options", "Show Options"), ("Not now", "Not Now")
    ])
    func aMenuItemReadsInTitleStyle(key: String, item: String) {
        #expect(String(localized: String.LocalizationValue(key), bundle: Self.english) == item)
    }

    @Test func noEnglishLineHoldsATypewriterApostrophe() {
        for key in Self.keys {
            let line = String(localized: String.LocalizationValue(key), bundle: Self.english)
            #expect(!line.contains("'"), "\(key)")
        }
    }
}

#endif
