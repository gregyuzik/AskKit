#if os(iOS) || os(macOS) || os(visionOS)

import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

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
    mutating func step(to end: CGFloat, after seconds: TimeInterval) -> Bool {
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
                    AskGlideClock(follow: follow, position: $position)
                }
            }
    }
}

/// Steps the glide once for each frame the display shows, while it is in the
/// tree.
///
/// **From a display link, not a `TimelineView`**, whose date can only be acted
/// on inside SwiftUI's update (`onChange(of:)`). A step writes `position`,
/// which runs the update again, and in a frame that came late the timeline
/// then read a later date and stepped again. SwiftUI drops what is past the
/// second and logs "onChange(of: Date) action tried to update multiple times
/// per frame". Traced on an iPhone 18 Pro simulator as cards landed: the thread
/// went back to where the frame began, the follow read that as the reader
/// scrolling up, and the glide ended there, short of the end. Nor does a
/// position written in the update that lays the scroll view out move anything.
/// A link's call comes once a frame, outside any update.
private struct AskGlideClock: View {
    let follow: AskScrollFollow
    @Binding var position: ScrollPosition

    @State private var frames = AskFrames()

    var body: some View {
        Color.clear
            .onAppear {
                let isRunning = frames.start { seconds in
                    guard let top = follow.glideStep(after: seconds) else { return }
                    position.scrollTo(y: top)
                }
                // With no display there is no frame to step in, and a glide
                // left waiting for one would keep the next from setting off.
                if !isRunning { follow.endGlide() }
            }
            .onDisappear { frames.stop() }
    }
}

/// The display's frames, each with the seconds since the one before.
///
/// From `targetTimestamp`, as Apple asks of anything a link moves ("Always use
/// `targetTimestamp` to drive any animation", *Optimizing iPhone and iPad apps
/// to support ProMotion displays*).
final class AskFrames: NSObject {
    private var link: CADisplayLink?
    private var step: ((TimeInterval) -> Void)?
    private var lastTarget: CFTimeInterval?

    /// Calls `step` for each frame until `stop()`, which the link, holding this
    /// object, has to be given. False where there is no display.
    func start(_ step: @escaping (TimeInterval) -> Void) -> Bool {
        stop()
        #if os(macOS)
        // AppKit makes its own, for a screen.
        let link = NSScreen.main?.displayLink(target: self, selector: #selector(frame(_:)))
        #else
        let link: CADisplayLink? = CADisplayLink(target: self, selector: #selector(frame(_:)))
        #endif
        guard let link else { return false }
        self.step = step
        self.link = link
        // `.common`, so a menu or a scroll elsewhere doesn't hold the glide up.
        link.add(to: .main, forMode: .common)
        return true
    }

    func stop() {
        link?.invalidate()
        link = nil
        step = nil
        lastTarget = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        step?(seconds(from: link.timestamp, to: link.targetTimestamp))
    }

    /// The seconds since the frame before this one, which is due at `target`:
    /// the frame's own length for the first, so the glide sets off in it.
    func seconds(from start: CFTimeInterval, to target: CFTimeInterval) -> TimeInterval {
        defer { lastTarget = target }
        return target - (lastTarget ?? start)
    }
}

#endif
