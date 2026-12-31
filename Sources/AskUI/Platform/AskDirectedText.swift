#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// The reader's words, the model's or the app's own, drawn as they are, in the
/// direction the app's language is read in where they are written in it
/// (`AskWritingDirection`): a question in an Arabic app reads right to left
/// though it opens on a Latin name.
///
/// **One view for all of them, so that two that say the same read the same.**
/// `Text(verbatim:)` alone follows the first letter that has a direction, and a
/// card titled "Koi Scarf · موسم" would read in the opposite order from the
/// bubble over it.
struct AskDirectedText: View {
    private let words: String

    @Environment(\.locale) private var locale

    init(_ words: String) { self.words = words }

    var body: some View { Text(AskWritingDirection.directed(words, in: locale)) }
}

#endif
