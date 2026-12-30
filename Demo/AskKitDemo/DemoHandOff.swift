import SwiftUI

import AskCore
import AskUI

/// What the library's two hand-offs open, as their cards' payload carries it:
/// a sheet that says what came of it, and a page that doesn't.
nonisolated enum DemoHandOff: Codable, Hashable, Sendable {
    /// The review editor, for the book with this id.
    case review(String)
    /// The page of what years each shelf spans.
    case years
}

/// Opens what a card hands off to: the router a host copies.
///
/// **One for each screen, in its `@State`**, so in an app with two windows the
/// sheet comes up over the chat it was opened from.
@Observable
final class DemoRoutes: AskHandOffRouter {
    /// The review being written, with the report that says how it went. In the
    /// sheet's item and nowhere else, so SwiftUI lets the report go as the
    /// sheet closes, and a sheet swiped away needs no code
    /// (`AskHandOffReport`).
    var review: Review?
    /// The page over the chat.
    var page: DemoHandOff?

    struct Review: Identifiable {
        let id = UUID()
        let book: DemoRow
        let report: AskHandOffReport
    }

    func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
        switch proposal.payload(as: DemoHandOff.self) {
        case .review(let id):
            guard let book = DemoRow.withID(id) else {
                // Nothing opened, and the card says why.
                report.failed("That isn't on the shelf any more.")
                return .willReport
            }
            review = Review(book: book, report: report)
            return .willReport
        case .years:
            page = .years
            return .opened
        case nil:
            report.failed()
            return .willReport
        }
    }
}

// MARK: - The sheet

/// What a book's review said before one was saved and what was saved, so an
/// undo can tell whether it has been written over since.
nonisolated struct DemoReviewEdit: Codable, Sendable {
    let was: String?
    let wrote: String
}

/// What the reader wrote about their books, which a book's page shows
/// (`DemoRowPage`). Kept between launches as the loans are (`DemoLoans`).
@Observable
final class DemoReviews {
    /// Each review, by its book's id.
    private(set) var reviews: [String: String]

    @ObservationIgnored private let defaults: UserDefaults?

    /// Where the reviews are kept between launches.
    static let defaultsKey = "demo.reviews"

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        reviews = defaults?.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    /// Save a book's review, and return what takes it back.
    func save(_ review: String, of book: String) -> DemoReviewEdit {
        let edit = DemoReviewEdit(was: reviews[book], wrote: review)
        keep(review, for: book)
        return edit
    }

    /// Put back what was there before `edit`, and say whether what it wrote
    /// was still there.
    func undo(_ edit: DemoReviewEdit, of book: String) -> Bool {
        guard reviews[book] == edit.wrote else { return false }
        keep(edit.was, for: book)
        return true
    }

    private func keep(_ review: String?, for book: String) {
        reviews[book] = review
        defaults?.set(reviews, forKey: Self.defaultsKey)
    }
}

/// The editor a card opens over the chat: its Save says the review is
/// finished, with what undoes it, and closing it any other way says nothing.
struct DemoReviewEditor: View {
    let review: DemoRoutes.Review
    let reviews: DemoReviews

    @State private var text = ""
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField(text: $text, axis: .vertical) { Text(verbatim: "What did you think of it?") }
                    .lineLimit(4...)
                    .focused($isWriting)
                    .accessibilityIdentifier(DemoAccessibility.reviewField)
            }
            .formStyle(.grouped)
            .navigationTitle(Text(verbatim: review.book.displayTitle))
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save() } label: { Text(verbatim: "Save") }
                        .disabled(text.isEmpty)
                        .accessibilityIdentifier(DemoAccessibility.reviewSave)
                }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 260)
        #endif
        .onAppear {
            text = reviews.reviews[review.book.id] ?? ""
            isWriting = true
        }
    }

    private func save() {
        let edit = reviews.save(text, of: review.book.id)
        review.report.finished(AskPerformed("Saved your review of \(review.book.displayTitle).", undo: edit))
        dismiss()
    }
}

// MARK: - The page

/// The years each shelf spans: a page a card opens on the chat's own stack,
/// with nothing to report.
struct DemoYearsPage: View {
    var body: some View {
        Form {
            ForEach(DemoRow.Kind.allCases, id: \.self) { kind in
                if let span = DemoYearSpan(DemoRow.all.filter { $0.kind == kind }) {
                    LabeledContent {
                        Text(verbatim: "\(span.oldest.formatted(.number.grouping(.never)))–\(span.newest.formatted(.number.grouping(.never)))")
                    } label: {
                        Text(verbatim: "\(span.count) \(kind.scope)")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(verbatim: "Your Library by Year"))
        .accessibilityIdentifier(DemoAccessibility.yearsPage)
    }
}
