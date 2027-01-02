#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// What `AskScreen` is handed besides its store and the host's four views:
/// the accent and the spectrum, the nothing-to-ask button, what the photo
/// button does, the accessory button, what the builders depend on, how the
/// prose's links look, the color of its quieter text, and the first screen's
/// sentence.
///
/// **One value, so a modifier that replaces one view carries the rest over
/// whole.** Each of `mark(_:)`, `tiles(_:)`, `evidenceDisclosure(_:)` and
/// `answerFooter(_:)` makes a screen of a new type, which can't copy itself:
/// it builds the new screen from its parts. Spelled field by field, every
/// option the screen gained would have to be added to each modifier as well,
/// and one left out would be an option a host set that the next modifier
/// dropped. A new option goes here, and no modifier names it.
struct AskScreenConfiguration {
    /// The color the screen tints its own surfaces with.
    var accent: Color
    /// What the reveal's caret wears in place of the accent, or nil for the
    /// accent alone (`AskSpectrum`).
    var spectrum: AskSpectrum?
    /// The button on the nothing-to-ask first screen, its label and what it
    /// does, or nil for no button. Only the host knows where adding something
    /// goes.
    var nothingToAskAction: AskNothingToAskAction?
    /// What the composer's photo button does, and whether there is one (the
    /// initializer's `onAttach`).
    var onAttach: (() -> Void)?
    /// The accessory button before the composer's field, in place of the photo
    /// button.
    var composerAccessory: AskComposerAccessory?
    /// What the builders draw from besides the turn they are handed, when the
    /// host names it (`AskScreen.buildersDepend(on:)`). The thread's rows
    /// compare it.
    var buildersToken: AskBuildersToken?
    /// How the names an answer's prose links look
    /// (`AskScreen.proseLinkLook(_:)`).
    var proseLinkLook: AskProseLinkLook = .automatic
    /// The color of the screen's quieter text, or nil for AskKit's own gray
    /// (`AskScreen.quietTextColor(_:)`).
    var quietTextColor: Color?
    /// What of the host's the screen is asked from, or nil for the app as a
    /// whole (`AskScreen.askedFrom(_:)`).
    var askedFrom: String?
    /// What the ready first screen says under its headline, or nil for the
    /// brand's sentence (`AskScreen.firstScreenSentence(_:)`).
    var firstScreenSentence: String?
}

#endif
