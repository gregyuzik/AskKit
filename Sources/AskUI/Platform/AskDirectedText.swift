#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// The app's own words, drawn verbatim in the direction the rest of the thread
/// draws words of their language in (`AskWritingDirection`): right to left in an
/// Arabic app where they hold a word of Arabic, though they open on a Latin
/// name.
///
/// `Text(verbatim:)` alone follows the first letter that has a direction, so a
/// card titled "Koi Scarf · موسم" would read in the opposite order from the
/// bubble over it, which says the same.
struct AskDirectedText: View {
    private let words: String

    @Environment(\.locale) private var locale

    init(_ words: String) { self.words = words }

    var body: some View { Text(AskWritingDirection.directed(words, in: locale)) }
}

#endif
