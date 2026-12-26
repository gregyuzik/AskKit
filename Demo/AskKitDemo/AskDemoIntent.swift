import AppIntents
import AskCore
import AskIntents
import SwiftUI

/// "Ask the Demo" in the Shortcuts app: one question of the library
/// (`DemoDomain`), answered outside its chat, as docs/ADOPTING.md's "Siri and
/// Shortcuts" shows it.
struct AskDemoIntent: LongRunningIntent, CancellableIntent {
    static let title: LocalizedStringResource = "Ask the Demo"
    static let description = IntentDescription("Ask about the thirty things in the demo's library.")
    static let supportedModes: IntentModes = .background
    /// Only for whoever can unlock the device. The answer is about the reader's
    /// own things, said aloud and drawn on a card, and App Intents' default,
    /// `.alwaysAllowed`, runs an intent on a locked device for anyone who asks.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(
        title: "Question",
        description: "The question in your own words, about the books, records, tools and clothes in the library",
        requestValueDialog: "What would you like to know about your things?"
    )
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask the demo \(\.$question)")
    }

    @Dependency private var engine: AskEngine<DemoDomain>

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let answer = try await engine.answerOnce(question, for: self)
        return .result(
            value: answer.plainText,
            dialog: IntentDialog(full: "\(answer.plainText)", supporting: ""),
            view: AskAnswerSnippet(answer) { row in
                AskSnippetRow(row.title, detail: row.detail, opens: row.askLink) {
                    Image(systemName: row.kind.symbol)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.fill.tertiary)
                }
            }
        )
    }
}

private extension DemoRow {
    /// The library's composer with a question about this row in it, whichever
    /// domain the demo was left on.
    var askLink: URL? {
        AskLink.url(scheme: DemoLink.scheme, question: "Tell me about \(title)").map { DemoLink.link($0, to: .library) }
    }
}

private extension DemoRow.Kind {
    var symbol: String {
        switch self {
        case .book: "book.closed"
        case .record: "opticaldisc"
        case .tool: "hammer"
        case .garment: "tshirt"
        }
    }
}
