import AskCore
import AskUI
import SwiftUI

/// What a turn's search also knew, under the answer: the years its rows span.
///
/// The two halves a payload card needs — a payload the tool recorded
/// (`DemoYearSpan`, read back with `AskAnswer.payload(as:)`) and
/// `AskAnswerCard` to draw it in, so every host's cards under an answer read as
/// one family. A turn that recorded nothing draws nothing, and neither does a
/// payload that no longer decodes.
struct DemoSpanCard: View {
    /// The payload, decoded once where the row makes the card rather than on
    /// each pass of `body`. A plain value is one SwiftUI compares as it is,
    /// so `body` runs again when the span changes, and not when something
    /// else about the turn does, such as the reader's feedback or a
    /// proposal's outcome.
    private let span: DemoYearSpan?
    /// `DemoScriptedWords.lateLine`.
    private let hasLateLine: Bool

    init(turn: AskTurn<DemoRow>) {
        span = turn.answer?.payload(as: DemoYearSpan.self)
        hasLateLine = CommandLine.arguments.contains(DemoLaunchArgument.scriptedStream)
            && turn.question.contains(DemoScriptedWords.lateLine)
    }

    var body: some View {
        if let span {
            AskAnswerCard {
                VStack(alignment: .leading, spacing: 4) {
                    // One line while both pieces fit on it. Side by side at the
                    // largest text sizes each had half a phone's column, less
                    // than a word, and broke inside "searched" and the years.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            count(of: span)
                            Spacer(minLength: 8)
                            years(of: span)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            count(of: span)
                            years(of: span)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.subheadline)
                    if hasLateLine { DemoLateLine(text: "\(span.newest - span.oldest) years apart") }
                }
            }
            .accessibilityIdentifier(DemoAccessibility.spanCard)
            // The footer's first piece, so the step after the evidence line.
            .askArrival()
        }
    }

    private func count(of span: DemoYearSpan) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "calendar")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(verbatim: "\(span.count) searched")
        }
    }

    private func years(of span: DemoYearSpan) -> some View {
        Text(verbatim: "\(year(span.oldest))–\(year(span.newest))")
            .monospacedDigit()
    }

    private func year(_ value: Int) -> String {
        value.formatted(.number.grouping(.never))
    }
}

/// A line that draws nothing until two updates of the screen after it appears
/// (`DemoScriptedWords.lateLine`).
private struct DemoLateLine: View {
    let text: String

    @State private var updates = 0

    var body: some View {
        VStack {
            if updates == 2 { Text(verbatim: text).font(.subheadline) }
        }
        .task(id: updates) {
            if updates < 2 { updates += 1 }
        }
    }
}
