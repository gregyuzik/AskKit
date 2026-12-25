/// The gray AskKit's quieter text is drawn in on a light ground: iOS's
/// secondary label hue, #3C3C43, at 76% rather than `.secondary`'s 60%, which
/// is under text's 4.5:1 there. In AskCore since AskUI
/// (`askDeemphasizedText()`, which has the measurements) and AskIntents
/// (`AskSnippetRow`) both draw it.
package nonisolated enum AskQuietGray {
    package static let red = 60.0 / 255
    package static let green = 60.0 / 255
    package static let blue = 67.0 / 255
    package static let opacity = 0.76
}
