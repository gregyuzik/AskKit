#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// The thread on its way to its end: where it is and how fast it is going, a
/// frame at a time.
///
/// **Stepped, because SwiftUI's animated `scrollTo` doesn't survive its content
/// changing size**, and an answer is content changing size. Traced on an iPhone
/// 18 Pro simulator: an answer's tiles grew the thread 273 pt and its
/// follow-ups another 116 pt 50 ms later, the second `scrollTo` cut into the
/// first, and the thread stood still for half a second, still `.animating`,
/// 389 pt short. A follow-up tapped took its bank away in the update that
/// brought its question, and the animation set off from 188 pt too low. Neither
/// `ScrollPosition`'s pages nor `ScrollViewProxy`'s say what an animated scroll
/// does as its content grows.
///
/// So the spring is Apple's, `Spring.update(value:velocity:target:deltaTime:)`,
/// and so is each step, `ScrollPosition.scrollTo(y:)`, and the end is read
/// again for every one (`AskScrollFollow.glideStep(after:)`): content that
/// grows on the way only moves the target, and the glide keeps its speed.
nonisolated struct AskThreadGlide {
    /// Critically damped, so it never passes the end and pulls the newest line
    /// back off the bottom edge. Long enough that an answer's tiles are carried
    /// up rather than thrown, and short enough to keep up with a line about
    /// every 180 ms.
    static let spring = Spring(duration: 0.4)

    /// The most one step moves the spring on. After a frame that came late the
    /// thread goes on from where it was, rather than leaping to where it would
    /// have been.
    static let longestStep: TimeInterval = 1.0 / 30

    /// Where the thread is, as `AskThreadGeometry.offset` counts.
    private(set) var offset: CGFloat
    /// In points a second, positive down the thread.
    private(set) var velocity: CGFloat = 0

    /// Whether the first step goes the whole way: Reduce Motion takes the
    /// position without the travel (house rule 8).
    private let goesAtOnce: Bool

    init(from offset: CGFloat, atOnce: Bool = false) {
        self.offset = offset
        goesAtOnce = atOnce
    }

    /// Moves on by one frame toward `end`, and says whether it has arrived.
    ///
    /// **With no time gone it moves nothing**, as at its first step, which can
    /// come inside the update that set it off. A position written in the
    /// update that lays the scroll view out moves nothing: a tab bar that
    /// opened sent the thread to its new end at once there, under Reduce
    /// Motion, and it stayed 56 pt short with the glide over.
    mutating func step(to end: CGFloat, after seconds: TimeInterval) -> Bool {
        guard seconds > 0 else { return false }
        if !goesAtOnce {
            Self.spring.update(
                value: &offset, velocity: &velocity, target: end, deltaTime: min(seconds, Self.longestStep)
            )
            guard abs(end - offset) < 0.5, abs(velocity) < 30 else { return false }
        }
        offset = end
        velocity = 0
        return true
    }
}

/// Moves the thread's scroll view along the follow's glide while there is one.
///
/// **A view of its own, so a step redraws nothing else.** Each one writes
/// `position`, and held by the screen, it would run the screen's body at the
/// display's rate.
struct AskThreadGliding: ViewModifier {
    let follow: AskScrollFollow

    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .background {
                if follow.isGliding {
                    TimelineView(.animation) { context in
                        Color.clear.onChange(of: context.date, initial: true) { last, now in
                            guard let top = follow.glideStep(after: now.timeIntervalSince(last)) else { return }
                            position.scrollTo(y: top)
                        }
                    }
                }
            }
    }
}

/// A task that starts again each time one of the follow's counts changes.
///
/// **A modifier, so the count is read in its body and not the thread's.** A
/// key is read where `task(id:)` is written: there, every line an answer
/// gained would build the thread's scroll view again.
struct AskFollowTask<Key: Equatable>: ViewModifier {
    let follow: AskScrollFollow
    let key: KeyPath<AskScrollFollow, Key>
    let action: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content.task(id: follow[keyPath: key]) { await action() }
    }
}

/// What to do in the update that changes one of the follow's counts, read here
/// for the reason `AskFollowTask` gives.
struct AskFollowChange<Key: Equatable>: ViewModifier {
    let follow: AskScrollFollow
    let key: KeyPath<AskScrollFollow, Key>
    let action: @MainActor () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: follow[keyPath: key]) { action() }
    }
}

#endif
