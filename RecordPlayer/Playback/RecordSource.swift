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
    /// Something else; the text says what, plainly.
    case failed(String)

    var message: String {
        switch self {
        case .accessDenied: "Record Player isn't allowed to use Apple Music. Allow it in System Settings → Privacy & Security → Media & Apple Music."
        case .noSubscription: "Playing needs an Apple Music subscription."
        case .offline: "You're offline. Connect to the internet to reach Apple Music."
        case .failed(let text): text
        }
    }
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
        guard let record = records.first(where: { $0.id == choice.id }) else { throw RecordSourceProblem.failed("That record is gone.") }
        return record
    }

    func record(id: String) async -> Record? { records.first { $0.id == id } }
}
