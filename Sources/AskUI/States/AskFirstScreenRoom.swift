#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// The room over the first screen's starters while the keyboard leaves too
/// little for the whole column, and where the mark stands in it, apart from
/// the view so the arithmetic can be pinned (`AskFirstScreenRoomTests`).
nonisolated struct AskFirstScreenRoom: Equatable {
    /// Where the half that only informs starts, over the top of what the scroll
    /// view shows, so under zero.
    let top: CGFloat
    /// Where that half ends, a gap over what to ask.
    let bottom: CGFloat

    /// - Parameter about: The half's frame in the scroll view. Nil where the
    ///   whole half shows. To the point, so the view hears of a move and not of
    ///   a rounding.
    init?(about: CGRect) {
        guard about.minY < 0 else { return nil }
        top = about.minY.rounded()
        bottom = about.maxY.rounded()
    }

    /// How far down the column the mark goes, from the top of the half, to stand
    /// in the middle of the room over what to ask. Nil where the room is too
    /// little for the mark and a gap on either side of it.
    func markShift(markSize: CGFloat, gap: CGFloat) -> CGFloat? {
        let room = bottom + gap
        guard room >= markSize + 2 * gap else { return nil }
        return (room - markSize) / 2 - top
    }
}

/// The words over the starters, fading as the column makes way for the
/// keyboard, and gone by half-way, since the mark then stands where they were.
///
/// **One progress, on the screen's one animation** (`AskStage.animation`), and
/// the fade drawn from it, rather than a shorter animation of its own: so the
/// words come back as the mark leaves them, and a keyboard turned round part of
/// the way takes the words back from where they are.
struct AskMakesWay: ViewModifier, Animatable {
    /// How far the column has made way: zero at rest, one with the keyboard up.
    var progress: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(Self.opacity(progress))
    }

    nonisolated static func opacity(_ progress: CGFloat) -> CGFloat {
        min(1, max(0, 1 - 2 * progress))
    }
}

#endif
