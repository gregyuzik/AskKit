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
///
/// **From where the thread is, which isn't always where the glide had it.** "A
/// scroll view may automatically adjust its content offset based on the current
/// context" (`ScrollContentOffsetAdjustmentBehavior.automatic`), and no page
/// says when. Traced on an iPhone 18 Pro simulator: an answer's follow-ups
/// landed on its cards before the glide's first frame, and the scroll view took
/// the thread to its new end by itself. The first step, taken from where the
/// glide was asked for, brought it back up 222 pt, the follow read that as the
/// reader scrolling up, and the thread rested there, the follow-ups under the
/// composer.
///
/// **And to where the end is a frame later too.** The growth a glide is asked
/// for with is the last turn's own height, which may be known before the scroll
/// view reports its content's: traced there, 36 to 98 ms before on a busy
/// phone, with one frame between them. That frame finds the thread at the end
/// it had, and a glide that was over with it left the follow-ups' 64 pt under
/// the composer, since the growth had been asked for already. So a glide is
/// over at a frame that finds the end where the one before did, both of them
/// since it was last asked for.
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

    /// Where the last step put the thread, as `AskThreadGeometry.offset`
    /// counts, or nil before the first.
    private(set) var offset: CGFloat?
    /// In points a second, positive down the thread.
    private(set) var velocity: CGFloat = 0
    /// The end the last step put the thread at, or nil while it is on its way.
    private var reached: CGFloat?
    /// Whether the glide is over: the last two steps found the same end, and
    /// put the thread there.
    private(set) var hasArrived = false

    /// Whether the last step put the thread at its end, which the next one may
    /// find further on.
    var isAtEnd: Bool { reached != nil }

    /// Whether the first step goes the whole way: Reduce Motion takes the
    /// position without the travel (house rule 8).
    private let goesAtOnce: Bool

    init(atOnce: Bool = false) {
        goesAtOnce = atOnce
    }

    /// Asked for again on the way, by a growth the scroll view may not have
    /// reported yet.
    mutating func askedAgain() { reached = nil }

    /// Moves on by one frame toward `end` from `place`, where the thread is,
    /// and answers with where that puts it.
    ///
    /// **From the glide's own last step unless the thread is nearer the end**,
    /// which is the scroll view's doing or the reader's, and starts the glide
    /// again from there. A thread further back is one the last step hasn't
    /// reached yet, and a point's difference is the pixel the step was rounded
    /// to: traced, up to 0.17 pt.
    mutating func step(from place: CGFloat, to end: CGFloat, after seconds: TimeInterval) -> CGFloat {
        var next = offset ?? place
        if abs(end - place) < abs(end - next) - 1 {
            next = place
            velocity = 0
        }
        if !goesAtOnce {
            Self.spring.update(
                value: &next, velocity: &velocity, target: end, deltaTime: min(seconds, Self.longestStep)
            )
        }
        let isThere = goesAtOnce || (abs(end - next) < 0.5 && abs(velocity) < 30)
        if isThere {
            next = end
            velocity = 0
        }
        hasArrived = isThere && reached.map { abs(end - $0) < 0.5 } ?? false
        reached = isThere ? end : nil
        offset = next
        return next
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
        surface
            .onAppear {
                frames.start { seconds in
                    guard let top = follow.glideStep(after: seconds) else { return }
                    position.scrollTo(y: top)
                }
            }
            .onDisappear { frames.stop() }
    }

    private var surface: some View {
        #if os(macOS)
        AskFrameView(view: frames.view)
        #else
        Color.clear
        #endif
    }
}

#if os(macOS)
/// Puts the view the Mac's link belongs to in the window.
private struct AskFrameView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}
#endif

/// The display's frames, each with the seconds since the one before.
///
/// From `targetTimestamp`, as Apple asks of anything a link moves ("Always use
/// `targetTimestamp` to drive any animation", *Optimizing iPhone and iPad apps
/// to support ProMotion displays*).
final class AskFrames: NSObject {
    #if os(macOS)
    /// The Mac's link is a view's, which goes with the window from one display
    /// to another ("will track those changes automatically", `NSScreen.h`). A
    /// screen's own would leave a glide waiting on a display that has gone.
    /// Lazy, since a clock is made again for each step.
    lazy var view = NSView()
    #endif

    private var link: CADisplayLink?
    private var step: ((TimeInterval) -> Void)?
    private var lastTarget: CFTimeInterval?

    /// Calls `step` for each frame until `stop()`, which the link, holding this
    /// object, has to be given.
    func start(_ step: @escaping (TimeInterval) -> Void) {
        stop()
        #if os(macOS)
        let link = view.displayLink(target: self, selector: #selector(frame(_:)))
        #else
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        #endif
        self.step = step
        self.link = link
        // `.common`, so a menu or a scroll elsewhere doesn't hold the glide up.
        link.add(to: .main, forMode: .common)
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
