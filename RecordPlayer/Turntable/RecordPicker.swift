import SwiftUI

/// The popover that loads a record: the library's albums and playlists, a search of the catalog, and a row that
/// empties the platter. Picking a row fetches that record's tracks, then hands it to `choose`.
struct RecordPicker: View {
    let model: TurntableModel
    let source: RecordSource
    /// Loads a record, or empties the platter with nil.
    let choose: (Record?) -> Void

    /// `--search <term>` (debug) starts with that query, for screenshots.
    @State private var query = RecordPicker.initialQuery

    private static var initialQuery: String {
        #if DEBUG
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--search"), arguments.count > flag + 1 { return arguments[flag + 1] }
        #endif
        return ""
    }
    /// Nil while the library loads.
    @State private var library: [RecordChoice]?
    @State private var libraryProblem: RecordSourceProblem?
    /// Nil until the search for the current query has answered.
    @State private var catalog: [RecordChoice]?
    @State private var catalogProblem: RecordSourceProblem?
    @State private var pickProblem: RecordSourceProblem?
    /// The row being fetched. The list waits while it is set.
    @State private var loadingID: String?
    /// Bumped by "Try again" to rerun the failed call.
    @State private var libraryAttempt = 0
    @State private var searchAttempt = 0
    @FocusState private var searchFocused: Bool

    /// What a search task is keyed on: a new query or a retry cancels the old one.
    private struct SearchKey: Hashable {
        let term: String
        let attempt: Int
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { source.canSearch && !term.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if source.canSearch {
                searchField
                    .padding(.bottom, 8)
            }
            content
                .frame(minHeight: 120, maxHeight: 400)
                .fixedSize(horizontal: false, vertical: true)
                .disabled(loadingID != nil)
            Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5).padding(.vertical, 4)
            removeRecord
        }
        .disabled(model.change != nil)
        .padding(12)
        .frame(width: 340)
        .frame(maxHeight: 560)
        .hudGlass()
        .onAppear { searchFocused = true }
        .task(id: libraryAttempt) { await loadLibrary() }
        .task(id: SearchKey(term: isSearching ? term : "", attempt: searchAttempt)) { await runSearch() }
    }

    // MARK: Loading

    private func loadLibrary() async {
        library = nil
        libraryProblem = nil
        do {
            let loaded = try await source.library()
            guard !Task.isCancelled else { return }
            library = loaded
        } catch is CancellationError {
        } catch {
            libraryProblem = Self.problem(error)
        }
    }

    /// Waits for typing to pause, then searches the catalog. A newer query cancels this one.
    private func runSearch() async {
        catalog = nil
        catalogProblem = nil
        guard isSearching else { return }
        let asked = term
        do {
            try await Task.sleep(for: .milliseconds(300))
            let found = try await source.search(asked)
            guard !Task.isCancelled else { return }
            catalog = found
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            catalogProblem = Self.problem(error)
        }
    }

    private func pick(_ choice: RecordChoice) async {
        loadingID = choice.id
        pickProblem = nil
        do {
            let record = try await source.record(for: choice)
            loadingID = nil
            choose(record)
        } catch {
            loadingID = nil
            pickProblem = Self.problem(error)
        }
    }

    private static func problem(_ error: Error) -> RecordSourceProblem {
        error as? RecordSourceProblem ?? .failed("Something went wrong.")
    }

    // MARK: Search field

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.4))
            TextField("Search Apple Music", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.9))
                .focused($searchFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.08)))
    }

    // MARK: List

    @ViewBuilder
    private var content: some View {
        if isSearching {
            searchResults
        } else if let libraryProblem {
            problemView(libraryProblem) { libraryAttempt += 1 }
        } else if let library {
            if library.isEmpty {
                libraryEmpty
            } else {
                scrolling {
                    section("Albums", library.filter { $0.kind == .album })
                    section("Playlists", library.filter { $0.kind == .playlist })
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var libraryEmpty: some View {
        VStack(spacing: 4) {
            Text("Your library is empty.")
            if source.canSearch { Text("Search Apple Music to find a record.") }
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.5))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The library's matches at once, then the catalog's once it answers.
    private var searchResults: some View {
        let mine = (library ?? []).filter { $0.title.localizedStandardContains(term) || $0.subtitle.localizedStandardContains(term) }
        let mineIDs = Set(mine.map(\.id))
        let found = (catalog ?? []).filter { !mineIDs.contains($0.id) }
        let isEmpty = mine.isEmpty && catalog != nil && found.isEmpty && catalogProblem == nil
        return scrolling {
            if isEmpty {
                message("No albums or playlists match “\(term)”.").frame(height: 96)
            } else {
                section("In your library", mine)
                header("Apple Music")
                if let catalogProblem {
                    problemView(catalogProblem) { searchAttempt += 1 }.frame(height: 96)
                } else if catalog == nil {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 48)
                } else {
                    rows(found)
                }
            }
        }
    }

    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                if let pickProblem {
                    message(pickProblem.message).padding(.vertical, 8)
                }
                content()
            }
        }
        .scrollIndicators(.never)
    }

    /// A header and its rows; nothing when there are no rows.
    @ViewBuilder
    private func section(_ title: String, _ choices: [RecordChoice]) -> some View {
        if !choices.isEmpty {
            header(title)
            rows(choices)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .hudLabelStyle()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func rows(_ choices: [RecordChoice]) -> some View {
        ForEach(choices) { choice in
            RecordPickerRow(
                choice: choice, isCurrent: choice.id == model.record?.id, isLoading: choice.id == loadingID
            ) {
                Task { await pick(choice) }
            }
        }
    }

    // MARK: States

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.5))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What went wrong, and a button that runs the call again.
    private func problemView(_ problem: RecordSourceProblem, retry: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Text(problem.message)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
            Button("Try again", action: retry)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.hudAccent)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Remove

    private var removeRecord: some View {
        Button { choose(nil) } label: {
            Text("Remove record")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(model.record == nil ? 0.3 : 0.7))
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.record == nil || loadingID != nil)
    }
}

/// One album or playlist: cover, title and artist. The record on the platter carries a checkmark.
private struct RecordPickerRow: View {
    let choice: RecordChoice
    let isCurrent: Bool
    let isLoading: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                RecordPickerCover(choice: choice)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title)
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(isCurrent ? 0.95 : 0.75))
                    if let subtitle {
                        Text(subtitle)
                            .hudLabelStyle(0.4)
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)
                Spacer(minLength: 0)
                if isLoading {
                    ProgressView().controlSize(.small)
                } else if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.hudAccent)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(isHovered ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// A playlist says so; an album shows its artist.
    private var subtitle: String? {
        switch choice.kind {
        case .album: choice.subtitle.isEmpty ? nil : choice.subtitle
        case .playlist: choice.subtitle.isEmpty ? "Playlist" : "Playlist · \(choice.subtitle)"
        }
    }
}

/// A 40-point cover, loaded when its row appears.
private struct RecordPickerCover: View {
    let choice: RecordChoice

    @State private var image: CGImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        shape
            .fill(.white.opacity(0.08))
            .overlay {
                if let image {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: choice.kind == .playlist ? "music.note.list" : "music.note")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.3))
                }
            }
            .clipShape(shape)
            .frame(width: 40, height: 40)
            .task(id: choice.id) { image = await choice.artwork?.image(pixels: 80) }
            .accessibilityHidden(true)
    }
}
