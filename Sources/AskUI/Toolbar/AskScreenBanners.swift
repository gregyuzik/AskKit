#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
public import SwiftUI

/// The banners over the conversation, the quota's and the unreadable chat's,
/// and the first screen or the thread under them (`AskScreen.conversation`).
///
/// **At the accessibility sizes the banners take at most half the height, and
/// scroll in it.** Outside every scroll view, a banner takes the height it
/// needs out of the thread's, and at those sizes that can be all of it: the
/// quota's sentence with "Show Options" under it runs to several hundred
/// points on a phone, more than the thread has between the bars on its side,
/// and the unreadable chat's sentence, which can be squeezed, is cut off
/// instead. A stack offers the less flexible of its two children half its
/// height first, and the content under the banners takes any height, so
/// banners that fit in that half are drawn as they are, and banners that
/// don't scroll in it. Half is what the stack gives, chosen rather than
/// measured on a device; `AskScreenBannersTests` holds the layout to it.
///
/// **A scroll view only while they don't fit** (`ViewThatFits`), so at every
/// other size, and at these whenever the banners fit, the screen is as it was.
/// Whether the navigation bar follows that second scroll view for its edge
/// effect or its minimizing, while it is there, hasn't been looked at.
///
/// **Not in the content's scroll view.** When the quota comes back is about
/// the next question, which is asked at the foot of the thread, and at the
/// top of a long thread's content the banner would scroll away out of sight.
struct AskScreenBanners<Banners: View, Content: View>: View {
    private let banners: Banners
    private let content: Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder banners: () -> Banners, @ViewBuilder content: () -> Content) {
        self.banners = banners()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            if dynamicTypeSize.isAccessibilitySize {
                // Each candidate one view, since `ViewThatFits` takes each of
                // its children as a candidate, and the banners are two.
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 0) { banners }
                    ScrollView {
                        VStack(spacing: 0) { banners }
                    }
                }
            } else {
                banners
            }
            content
        }
    }
}

/// Over the thread, not in it: it shows once a question has failed on the
/// quota (`AskConversationStore.showsQuotaBanner`), and what it says, when
/// the quota comes back, is about every question after that one, which
/// stays where it failed in the thread.
///
/// Glass that comes and goes, so it materializes, in a glass group of its
/// own that holds nothing while it's away (`askGlassTransition`).
///
/// **Animated on whether it shows, on the group alone**, as the jump pill
/// is (`AskJumpPill`): it arrives with a turn's failure or the seam's
/// update of the mirror, neither with an animation of its own, so the
/// glass had no transaction to materialize in. On the group, so the
/// animation is the banner's and not the thread's below it (house rule
/// 4). Neither banner has been watched arriving on a simulator: the demo
/// can't spend a quota or write a thread that doesn't decode.
struct AskQuotaNotice<Domain: AskDomain>: View {
    let store: AskConversationStore<Domain>
    let reduceMotion: Bool

    var body: some View {
        AskGlassGroup {
            if store.showsQuotaBanner {
                AskQuotaBanner(
                    resetDate: store.status.resetDate,
                    canRequestMore: store.status.hasLimitIncreaseSuggestion,
                    onShowOptions: { Task { await store.showLimitIncrease() } }
                )
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
                .askReadingColumn()
                .askGlassTransition(reduceMotion: reduceMotion)
            }
        }
        .animation(reduceMotion ? .none : AskStage.animation, value: store.showsQuotaBanner)
    }
}

/// Over the first screen, never over a thread: it explains an empty screen
/// where the reader's chat used to be, and goes once something fills it.
/// It materializes as the quota banner does, on an animation of its own.
struct AskUnreadableThreadNotice<Domain: AskDomain>: View {
    let store: AskConversationStore<Domain>
    let reduceMotion: Bool

    var body: some View {
        AskGlassGroup {
            if store.showsUnreadableThreadNotice {
                AskUnreadableThreadBanner()
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                    .askReadingColumn()
                    .askGlassTransition(reduceMotion: reduceMotion)
            }
        }
        .animation(reduceMotion ? .none : AskStage.animation, value: store.showsUnreadableThreadNotice)
    }
}

#endif
