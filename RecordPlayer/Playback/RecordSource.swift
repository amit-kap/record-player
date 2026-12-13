import Foundation

/// One album or playlist the picker offers. Its tracks load only when it is picked.
struct RecordChoice: Identifiable, Sendable, Equatable {
    enum Kind: Sendable { case album, playlist }

    /// The id of the record it loads.
    let id: String
    let kind: Kind
    let title: String
    /// The artist, or a playlist's curator. Empty when unknown.
    let subtitle: String
    let artwork: Artwork?
    /// In the user's library, rather than found in the catalog.
    let isInLibrary: Bool

    static func == (lhs: RecordChoice, rhs: RecordChoice) -> Bool { lhs.id == rhs.id }
}

/// Why a source could not do what was asked, in words the picker and the deck can show.
enum RecordSourceProblem: Error, Equatable, Sendable {
    case accessDenied
    case noSubscription
    case offline
    /// Something else: what happened, what it means or what to do, and the system's own words when it gave any.
    case failed(title: String, detail: String, reason: String? = nil)
    /// This album can't be had here, so trying again won't help: pick another.
    case unavailable(title: String)

    /// What the user can do about it, as the alert's button.
    enum Fix: Sendable { case retry, openMusic, openSettings }

    /// What happened, in a few words.
    var title: String {
        switch self {
        case .accessDenied: "Record Player can\u{2019}t reach Apple Music"
        case .noSubscription: "Apple Music subscription needed"
        case .offline: "No internet connection"
        case .failed(let title, _, _): title
        case .unavailable(let title): title
        }
    }

    /// What it means, or what to do, in one short line.
    var detail: String {
        switch self {
        case .accessDenied: "Turn it on in Privacy & Security \u{203A} Media & Apple Music."
        case .noSubscription: "Sign in to the Music app with an account that has one."
        case .offline: "Music can\u{2019}t play while this Mac is offline."
        case .failed(_, let detail, _): detail
        case .unavailable: "Pick another album."
        }
    }

    /// The system's own words, shown on hover.
    var reason: String? {
        if case .failed(_, _, let reason) = self { return reason }
        return nil
    }

    var fix: Fix {
        switch self {
        case .accessDenied: .openSettings
        case .noSubscription: .openMusic
        case .offline, .failed, .unavailable: .retry
        }
    }

    /// Title and detail on one line, for logs.
    var message: String { "\(title). \(detail)" }
}

/// Where records come from: what to offer before any search and, when it can, a catalog to search.
@MainActor
protocol RecordSource: AnyObject {
    /// What the Browse screen lists before anything is typed. Throws a `RecordSourceProblem`.
    func browse() async throws -> [RecordChoice]
    /// Whether `search` reaches anything.
    var canSearch: Bool { get }
    /// Catalog albums and playlists that match `term`. Throws a `RecordSourceProblem`.
    func search(_ term: String) async throws -> [RecordChoice]
    /// The picked album or playlist as a record, with its tracks. Throws a `RecordSourceProblem`.
    func record(for choice: RecordChoice) async throws -> Record
    /// The record saved under `id`, for putting the last record back at launch. Nil when it is gone.
    func record(id: String) async -> Record?
}

/// A fixed set of records, for the debug test library.
@MainActor
final class FixedRecordSource: RecordSource {
    private let records: [Record]

    init(records: [Record]) { self.records = records }

    func browse() async throws -> [RecordChoice] {
        records.map {
            RecordChoice(
                id: $0.id, kind: .album, title: $0.title, subtitle: $0.artist, artwork: $0.artwork, isInLibrary: true
            )
        }
    }

    var canSearch: Bool { false }

    func search(_ term: String) async throws -> [RecordChoice] { [] }

    func record(for choice: RecordChoice) async throws -> Record {
        guard let record = records.first(where: { $0.id == choice.id }) else { throw RecordSourceProblem.unavailable(title: "That album is gone") }
        return record
    }

    func record(id: String) async -> Record? { records.first { $0.id == id } }
}
