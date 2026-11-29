import Foundation

/// Remembers which record was on the platter, so the app starts with it there.
enum LastRecord {
    private static let key = "lastRecord"
    /// Stored when the platter was left empty.
    private static let empty = "none"

    /// What to start with.
    enum Saved: Equatable {
        /// Nothing saved yet: a first launch.
        case nothing
        /// The platter was left empty.
        case empty
        case record(id: String)
    }

    /// The saved choice. With `--empty` (debug) the platter starts empty for that launch only.
    static var saved: Saved {
        if isEmptyFlag { return .empty }
        guard let saved = UserDefaults.standard.string(forKey: key) else { return .nothing }
        return saved == empty ? .empty : .record(id: saved)
    }

    private static var isEmptyFlag: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--empty")
        #else
        false
        #endif
    }

    /// The record to start with from a fixed set: `preferred` when given, otherwise the saved one, otherwise the
    /// first record. A saved empty platter stays empty.
    static func initial(from records: [Record], preferred: Record? = nil) -> Record? {
        if isEmptyFlag { return nil }
        if let preferred { return preferred }
        switch saved {
        case .empty: return nil
        case .nothing: return records.first
        case .record(let id): return records.first { $0.id == id } ?? records.first
        }
    }

    /// Call when the user loads a record, or empties the platter with nil.
    static func save(_ record: Record?) {
        UserDefaults.standard.set(record?.id ?? empty, forKey: key)
    }
}
