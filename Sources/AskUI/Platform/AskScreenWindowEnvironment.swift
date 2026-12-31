#if os(iOS) || os(visionOS)
import SwiftUI

extension EnvironmentValues {
    /// The window the screen is in, as its probe finds it (`AskScreenWindow`),
    /// which `AskScreen` sets: a hardware Return in its composer asks that
    /// window's first responder whether an input method is composing
    /// (`AskMarkedText`), on iOS the chevron puts the keyboard away in that
    /// window and no other (`AskKeyboard.putAway(_:in:)`), and what the screen
    /// puts up waits for what is moving over it (`AskPresentation`). A sheet of
    /// AskKit's sets its own for its content (`askSheet`). Nil outside the
    /// screen.
    @Entry var askScreenWindow: AskScreenWindow?
}
#endif
