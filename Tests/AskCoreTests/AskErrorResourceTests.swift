import Foundation
import Testing

@testable import AskCore

/// What Siri and Shortcuts say when an App Intent throws an `AskError`: they
/// read `localizedStringResource` and no other line of an error's, so without
/// it every failure is the system's own "something went wrong".
@Suite(.hangBackstop) struct AskErrorResourceTests {

    nonisolated static let all: [AskError] = AskUnavailability.allCases.map { .modelUnavailable($0) } + [
        .couldNotAnswer, .ungrounded, .refused, .privateCloudUnreachable, .contextTooLarge, .photosNotSupported,
        .requestNotSupported, .quotaReached(resetDate: nil), .quotaReached(resetDate: .now), .model(tag: "tag"), .stopped
    ]

    @Test(arguments: all) func theLineIsTheOneTheThreadShows(error: AskError) throws {
        let shown = try #require(error.errorDescription)
        #expect(!shown.isEmpty)
        #expect(String(localized: error.localizedStringResource) == shown)
    }

    /// A question can be asked in a language other than the app's: Siri has a
    /// language of its own, and so has a shortcut. The system sets the
    /// resource's locale and looks the line up itself, which a string already
    /// read in the app's language can't offer it.
    @Test(arguments: all) func theLineIsReadInTheLanguageItIsAskedFor(error: AskError) throws {
        var resource = error.localizedStringResource
        let english = String(localized: resource)
        resource.locale = Locale(identifier: "de")
        let table = try #require(Bundle.module.url(forResource: "de", withExtension: "lproj").flatMap(Bundle.init(url:)))
        let german = String(localized: String.LocalizationValue(resource.key), bundle: table)
        #expect(german != resource.key)
        #expect(String(localized: resource) == german)
        #expect(english != german || Bundle.module.preferredLocalizations.first == "de")
    }
}
