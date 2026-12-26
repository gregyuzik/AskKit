#if os(iOS) || os(visionOS)
import SwiftUI

extension EnvironmentValues {
    /// The window the screen is in, as its probe finds it (`AskScreenWindow`),
    /// which `AskScreen` sets on its composer so a hardware Return asks that
    /// window's first responder whether an input method is composing
    /// (`AskMarkedText`), and on iOS the chevron puts the keyboard away in
    /// that window and no other (`AskKeyboard.putAway(_:in:)`). Nil outside
    /// the screen.
    @Entry var askScreenWindow: AskScreenWindow?
}
#endif
