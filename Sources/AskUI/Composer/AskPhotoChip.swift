#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import CoreGraphics
import Foundation
public import SwiftUI

/// A photo waiting in the composer for the question it will go with
/// (`AskConversationStore.attachPhoto`).
nonisolated public struct AskPendingPhoto: Sendable {
    /// What the thread keeps of it.
    public let photo: AskQuestionPhoto
    /// Its pixels, which go to the model with the question and never to disk.
    public let image: CGImage
    /// Tells this photo from the one that waited before it, for VoiceOver to
    /// hear of each once (`AskSpeechLedger.Line.photoAttached`).
    let id = UUID()
}

/// The photo waiting in the composer: the photo itself, with a cross on its
/// corner that takes it back out.
///
/// **No words, and no plate behind it.** The reader has just picked the photo,
/// so the picture says what waits, and a line reading "Photo attached" beside
/// it said it twice. VoiceOver still hears those words, with the host's own for
/// which photo it is.
///
/// **Over the composer's capsule, not in it.** The field is the composer, and
/// a thumbnail inside the capsule leaves a question room for a word: the
/// budget that keeps `AskComposerAccessory` to one button.
///
/// **Nothing about which model reads it.** Every tier is sent the photo, so
/// there is nothing to warn of before the reader sends.
struct AskPhotoChip: View {
    let pending: AskPendingPhoto
    let onRemove: () -> Void

    /// The remove button's glyph as the text scales it, which its target and
    /// the photo grow by (`AskPhotoChipMetrics`).
    @ScaledMetric(relativeTo: .title3) private var removeGlyph: CGFloat = AskPhotoChipMetrics.removeGlyph

    private var thumbnail: CGFloat { AskPhotoChipMetrics.thumbnail(removeGlyph: removeGlyph) }
    private var target: CGFloat { AskPhotoChipMetrics.target(removeGlyph: removeGlyph) }
    private var overhang: CGFloat { AskPhotoChipMetrics.overhang(removeGlyph: removeGlyph) }

    private static let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        thumbnailImage
            // The button's target is bigger than its disc, and reaches past
            // the photo's corner: room for it here, so all of it takes a tap.
            .padding([.top, .trailing], overhang)
            .overlay(alignment: .topTrailing) { removeButton }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var thumbnailImage: some View {
        Image(decorative: pending.image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(width: thumbnail, height: thumbnail)
            .clipShape(Self.shape)
            // A photo as pale as the page, or as dark, still has an edge.
            .overlay { Self.shape.strokeBorder(.primary.opacity(0.15), lineWidth: 1) }
            // A photo keeps its colors under Smart Invert, as Photos keeps
            // its own: inverted, it shows the reader a negative of what they
            // picked.
            .accessibilityIgnoresInvertColors()
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(Self.attachedLabel)
            // **Which photo, in the host's words**: "Photo attached" alone
            // left a VoiceOver reader no way to tell the right one would go.
            // The question above it reads the same words
            // (`AskQuestionBubble`).
            .accessibilityValue(Text(verbatim: pending.photo.label))
            .accessibilityIdentifier(AskAccessibility.pendingPhoto)
    }

    private var removeButton: some View {
        Button(action: onRemove) {
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                // **White on a dark disc, whatever the photo.** The disc sits
                // on the reader's picture, which can be any color, so neither
                // half of it is taken from the page: a white cross keeps its
                // contrast against the disc, and the white ring keeps the
                // disc's edge on a dark photo.
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.65))
                .background { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                .frame(width: target, height: target)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        // The disc is the button's shape, so Button Shapes adds none.
        .askHoverEffect(in: .circle)
        .accessibilityLabel(Self.removeLabel)
        .askHelp(Self.removeLabel)
        .accessibilityIdentifier(AskAccessibility.removePhoto)
    }

    /// What VoiceOver calls the waiting photo, and a photo above a question
    /// that the host gave no words (`AskQuestionBubble`).
    static var attachedLabel: Text {
        Text(verbatim: attached)
    }

    /// `attachedLabel`'s words, which VoiceOver also hears as the photo comes
    /// (`AskScreen`).
    static var attached: String {
        String(localized: "Photo attached", bundle: #bundle, comment: "What VoiceOver calls the photo waiting above the Ask composer to go with the reader's next question, and a photo above a question when the app gave it no description. Also spoken by VoiceOver as the photo is attached.")
    }

    /// What VoiceOver calls the remove button, and the Mac's help tag on it.
    static var removeLabel: Text {
        Text("Remove photo", bundle: #bundle, comment: "VoiceOver label for the cross on the photo waiting above the Ask composer, which takes the photo back out.")
    }
}

/// How big the waiting photo and its remove button are, apart from the view so
/// the arithmetic can be pinned (`AskLargeTextTests`).
///
/// **Grown by what the cross grows, not in proportion to it** (`AskGrowth`),
/// as the composer's circles are, so the cross never covers the photo and the
/// photo never takes the screen.
nonisolated enum AskPhotoChipMetrics {
    /// The photo at the default text size, and the least it is at any.
    static let thumbnail: CGFloat = 72
    /// The remove button's `.title3` glyph at the default size.
    static let removeGlyph: CGFloat = 20
    /// The gap between the disc and the photo's corner.
    static let inset: CGFloat = 5
    /// The remove button's target at the default size, and the least it is
    /// at any: a touch target, 60 pt on visionOS, and on the Mac 28 pt, the
    /// size of the composer's circle there, whose hit region is 32.
    #if os(macOS)
    static let target: CGFloat = 28
    #else
    static let target: CGFloat = AskGrowth.touchTarget
    #endif

    static func thumbnail(removeGlyph scaled: CGFloat) -> CGFloat {
        AskGrowth.grown(thumbnail, glyph: removeGlyph, scaled: scaled)
    }

    static func target(removeGlyph scaled: CGFloat) -> CGFloat {
        AskGrowth.grown(target, glyph: removeGlyph, scaled: scaled)
    }

    /// How far the target reaches past the photo's corner, with the disc
    /// `inset` inside it.
    static func overhang(removeGlyph scaled: CGFloat) -> CGFloat {
        max(0, (target(removeGlyph: scaled) - scaled) / 2 - inset)
    }
}

#endif
