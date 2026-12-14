#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// The room over the first screen's starters with the column's end at the foot
/// of what its scroll view shows, where the keyboard brings it, and where the
/// mark stands in it: apart from the view so the arithmetic can be pinned
/// (`AskFirstScreenRoomTests`).
///
/// **From sizes alone**, and not from where the scroll view has the column: a
/// scroll view settles on its offset a layout pass after the one that changed
/// its size, and the mark has to know where it goes in that one.
nonisolated struct AskFirstScreenRoom: Equatable {
    /// Where the half that only informs starts, under the top of what the scroll
    /// view shows: under zero where it is cut off there.
    let top: CGFloat
    /// Where that half ends, a gap over what to ask.
    let bottom: CGFloat

    /// - Parameters:
    ///   - about: The height of the half that only informs.
    ///   - toEnd: How far the column's end is under the top of that half.
    ///   - shown: The height of what the scroll view shows.
    init(about: CGFloat, toEnd: CGFloat, shown: CGFloat) {
        top = shown - toEnd
        bottom = top + about
    }

    /// The room, read from the half that only informs. Nil where the column is
    /// in no scroll view, as a host may draw it.
    init?(about proxy: GeometryProxy) {
        guard let shown = proxy.bounds(of: .scrollView(axis: .vertical)), let column = proxy.bounds(of: Self.column)
        else { return nil }
        self.init(about: proxy.size.height, toEnd: column.maxY, shown: shown.height)
    }

    /// Whether the half that only informs is cut off at the top.
    var cutsAbout: Bool { top < 0 }

    /// The whole column, its margins too, whose end the scroll view goes to.
    static var column: NamedCoordinateSpace { .named("AskFirstScreen.column") }

    /// How far down the column the mark goes, from the top of the half, to stand
    /// in the middle of the room over what to ask. Room or no room
    /// (`holdsMark(markSize:gap:)`), so a mark that fades as a photo takes its
    /// room does it where it stands.
    func markOffset(markSize: CGFloat, gap: CGFloat) -> CGFloat {
        (bottom + gap - markSize) / 2 - top
    }

    /// Whether the room is enough for the mark and a gap on either side of it.
    func holdsMark(markSize: CGFloat, gap: CGFloat) -> Bool {
        bottom + gap >= markSize + 2 * gap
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
