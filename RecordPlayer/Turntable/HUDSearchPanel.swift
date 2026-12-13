import SwiftUI
import TurntableCore

/// The Browse screen, the panel's first: a search field and Recents, the albums recently played on Apple Music.
/// Typing turns the list into Apple Music catalog results. Picking an album fetches its tracks, then hands it to
/// `choose`. Apple Music catalog albums only (Amit, 2026-11-30).
struct HUDSearchPanel: View {
    let model: TurntableModel
    /// Where records come from. Nil while none is available.
    let source: RecordSource?
    /// Bumped to focus the search field, once the panel has slid to the search.
    var focusRequest = 0
    /// Loads the picked record.
    let choose: (Record) -> Void
    /// Shows the player for the record already on the platter.
    let showPlayer: () -> Void
    let hide: () -> Void

    /// `--search <term>` (debug) starts with that query, for screenshots.
    @State private var query = HUDSearchPanel.initialQuery

    #if DEBUG
    /// `--panel <state>` (debug) shows one of the list's states and keeps it, for screenshots: loading, offline,
    /// recents-failed, no-recents, search-loading, search-failed, no-match, pick-failed, pick-unavailable. The
    /// search ones need `--search <term>`.
    private static var forcedState: String? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--panel"), arguments.count > flag + 1 else { return nil }
        return arguments[flag + 1]
    }

    private func force(_ state: String, source: RecordSource) async {
        let timeout = "The request timed out."
        switch state {
        case "loading": return
        case "offline": libraryProblem = .offline
        case "recents-failed": libraryProblem = .failed(title: "", detail: "", reason: timeout)
        case "no-recents": library = []
        case "pick-failed", "pick-unavailable":
            library = (try? await source.browse()) ?? []
            guard let first = library?.first else { return }
            failedPick = first
            pickProblem = state == "pick-failed"
                ? .failed(title: "Couldn\u{2019}t open \u{201C}\(first.title)\u{201D}", detail: "", reason: timeout)
                : .unavailable(title: "\u{201C}\(first.title)\u{201D} isn\u{2019}t on Apple Music")
        default: library = (try? await source.browse()) ?? []
        }
    }
    #endif

    /// `--panel none` (debug): the list as if no source were connected.
    private static var forcesNoSource: Bool {
        #if DEBUG
        forcedState == "none"
        #else
        false
        #endif
    }

    private static var initialQuery: String {
        #if DEBUG
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--search"), arguments.count > flag + 1 { return arguments[flag + 1] }
        #endif
        return ""
    }

    /// The albums recently played on Apple Music. Nil while they load.
    @State private var library: [RecordChoice]?
    @State private var libraryProblem: RecordSourceProblem?
    /// Nil until the search for the current query has answered.
    @State private var catalog: [RecordChoice]?
    @State private var catalogProblem: RecordSourceProblem?
    @State private var pickProblem: RecordSourceProblem?
    /// The album whose opening failed, shown with `pickProblem`.
    @State private var failedPick: RecordChoice?
    /// The record being fetched. The panel waits while it is set.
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

    private static let contentWidth = HUDLayout.detailWidth - 2 * HUDLayout.detailPadding

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !term.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HUDPanelHeader(model: model, hide: hide) { EmptyView() } trailing: { EmptyView() }
                .padding(.bottom, 10)
            Text("Music Library")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 14)
            searchField
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .disabled(loadingID != nil)
        }
        .disabled(source == nil || model.change != nil)
        .padding(HUDLayout.detailPadding)
        .frame(width: HUDLayout.detailWidth)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Music Library")
        .onAppear { searchFocused = model.record == nil }
        .task(id: libraryAttempt) { await loadLibrary() }
        .onChange(of: query) { pickProblem = nil }
        .task(id: SearchKey(term: isSearching ? term : "", attempt: searchAttempt)) { await runSearch() }
    }

    // MARK: Loading

    private func loadLibrary() async {
        guard let source else { return }
        library = nil
        libraryProblem = nil
        #if DEBUG
        if let forced = Self.forcedState {
            await force(forced, source: source)
            return
        }
        #endif
        do {
            let loaded = try await source.browse()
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
        #if DEBUG
        switch Self.forcedState {
        case "search-loading": return
        case "search-failed":
            catalogProblem = .failed(title: "", detail: "", reason: "The request timed out.")
            return
        case "no-match":
            catalog = []
            return
        default: break
        }
        #endif
        guard isSearching, let source, source.canSearch else { return }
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

    /// The record on the platter only brings the player back; any other is fetched, kept as recent, and loaded.
    private func pick(_ choice: RecordChoice) async {
        guard let source else { return }
        if choice.id == model.record?.id {
            showPlayer()
            return
        }
        loadingID = choice.id
        pickProblem = nil
        failedPick = choice
        // The label's cover starts loading now, while the album's details are fetched, so it is ready when the
        // record lands on the platter.
        if let artwork = choice.artwork {
            Task.detached(priority: .userInitiated) { _ = await artwork.image(pixels: CoverStaging.previewPixels) }
        }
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
        error as? RecordSourceProblem ?? .failed(title: "Something went wrong", detail: "Try again in a moment.")
    }

    // MARK: Search field

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(searchFocused ? 0.7 : 0.4))
            TextField("Search Apple Music", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.95))
                .focused($searchFocused)
                // Escape leaves the field, so the deck's plain keys (space, arrows, H, L, 1–4) work again.
                .onExitCommand { searchFocused = false }
                .onChange(of: focusRequest) {
                    // After the panel's 0.35 s slide: the search screen is disabled until it shows.
                    Task {
                        try? await Task.sleep(for: .seconds(0.4))
                        searchFocused = true
                    }
                }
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
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(searchFocused ? Color.hudAccent.opacity(0.7) : .white.opacity(0.12), lineWidth: searchFocused ? 1 : 0.5)
        )
        .animation(.easeOut(duration: 0.15), value: searchFocused)
    }

    // MARK: Content

    /// Each state of the list, an issue or a list. A change crossfades.
    @ViewBuilder
    private var content: some View {
        Group {
            if source == nil || Self.forcesNoSource {
                HUDIssue(symbol: "opticaldisc", title: "No albums yet", detail: "Your albums will show here.")
            } else if let pickProblem, let failedPick {
                pickIssue(pickProblem, choice: failedPick)
            } else if isSearching {
                searchResults
            } else if let libraryProblem {
                issue(libraryProblem, failed: "Couldn\u{2019}t load recent albums") { libraryAttempt += 1 }
            } else if let library {
                let played = library.filter { $0.kind == .album }
                if played.isEmpty {
                    HUDIssue(symbol: "clock.arrow.circlepath", title: "No recent albums", detail: "Search above to find one.")
                } else {
                    scrolling { section("Recents", played) }
                }
            } else {
                loader
            }
        }
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.25), value: contentKey)
    }

    /// Which of `content`'s states shows, so a change between them crossfades.
    private var contentKey: String {
        if source == nil || Self.forcesNoSource { return "none" }
        if pickProblem != nil, failedPick != nil { return "pick" }
        if isSearching {
            if catalogProblem != nil { return "search problem" }
            return catalog?.contains { $0.kind == .album } == true ? "results" : "search mark"
        }
        if libraryProblem != nil { return "library problem" }
        guard let library else { return "loading" }
        return library.contains { $0.kind == .album } ? "recents" : "no recents"
    }

    /// The loader in the middle of the space under the search field.
    private var loader: some View {
        searchState(isLoading: true)
    }

    /// The loader, or when nothing matched, the same square crossed out with a nudge to change the words under it.
    /// One view for both, so the loader's note glides to a stop and is crossed out in place.
    private func searchState(isLoading: Bool) -> some View {
        HUDIssue(
            title: isLoading ? "Loading" : "No albums match \u{201C}\(term)\u{201D}",
            detail: isLoading ? nil : "Try another spelling or fewer words."
        ) {
            HUDSearchMark(isLoading: isLoading)
        }
        .animation(.easeInOut(duration: 0.4), value: isLoading)
    }

    /// Apple Music catalog albums that match, once the search answers.
    @ViewBuilder
    private var searchResults: some View {
        let found = (catalog ?? []).filter { $0.kind == .album }
        if let catalogProblem {
            issue(catalogProblem, failed: "Couldn\u{2019}t search albums") { searchAttempt += 1 }
        } else if catalog == nil || found.isEmpty {
            searchState(isLoading: catalog == nil)
        } else {
            scrolling { section("Apple Music", found) }
        }
    }

    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.bottom, 8)
            .padding(.horizontal, HUDListRow.bleed)
        }
        // Wider than the column, so the rows' highlights reach past it without being clipped.
        .padding(.horizontal, -HUDListRow.bleed)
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
            .hudLabelStyle(0.45)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 18)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func rows(_ choices: [RecordChoice]) -> some View {
        ForEach(choices) { choice in
            HUDSearchRow(
                choice: choice, isCurrent: choice.id == model.record?.id, isLoading: choice.id == loadingID
            ) {
                Task { await pick(choice) }
            }
        }
    }

    // MARK: Issues

    /// A list that couldn't load. The panel speaks only of music: a lost connection is the top alert's to tell
    /// (Amit, 2026-12-13), so offline it just finds none. The system's own words show on hover.
    private func issue(
        _ problem: RecordSourceProblem, failed title: String, retry: @escaping () -> Void
    ) -> HUDIssue<HUDIssueSymbol> {
        if problem == .offline {
            return HUDIssue(
                symbol: "music.note.slash", title: "No music found", detail: "[Check again](rp:retry) in a moment.",
                act: { _ in retry() }
            )
        }
        return HUDIssue(
            symbol: "exclamationmark.circle", title: title, detail: "[Try again](rp:retry) in a moment.",
            help: problem.reason, act: { _ in retry() }
        )
    }

    /// An album that couldn't be opened: its cover in place of the icon, and the list gone until another is picked.
    @ViewBuilder
    private func pickIssue(_ problem: RecordSourceProblem, choice: RecordChoice) -> some View {
        if problem == .offline {
            issue(problem, failed: "") { Task { await pick(choice) } }
        } else {
            HUDIssue(
                title: problem.title, detail: Self.pickDetail(problem), help: problem.reason,
                act: { action in
                    if action == "retry" {
                        Task { await pick(choice) }
                    } else {
                        pickProblem = nil
                    }
                }
            ) {
                HUDChoiceCover(choice: choice, side: HUDIssueTile.side, radius: HUDIssueTile.side / 4)
            }
        }
    }

    private static func pickDetail(_ problem: RecordSourceProblem) -> String {
        if case .unavailable = problem { return "[Pick another album](rp:back)." }
        return "[Try again](rp:retry), or [pick another album](rp:back)."
    }
}

/// One album or playlist: cover, title and artist. The record on the platter carries a checkmark.
private struct HUDSearchRow: View {
    let choice: RecordChoice
    let isCurrent: Bool
    let isLoading: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                HUDChoiceCover(choice: choice, side: 40, radius: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title)
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(0.95))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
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
            .padding(.vertical, 8)
            .hudListRow(isSelected: false, radius: 12)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// A playlist says so; an album shows its artist.
    private var subtitle: String? {
        switch choice.kind {
        case .album: choice.subtitle.isEmpty ? nil : choice.subtitle
        case .playlist: choice.subtitle.isEmpty ? "Playlist" : "Playlist \u{00B7} \(choice.subtitle)"
        }
    }
}

/// A choice's cover, loaded at the screen's pixel size when it appears, with a symbol until then.
private struct HUDChoiceCover: View {
    let choice: RecordChoice
    let side: CGFloat
    let radius: CGFloat

    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(.white.opacity(0.08))
            .overlay {
                if let image {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: choice.kind == .playlist ? "music.note.list" : "music.note")
                        .font(.system(size: side * 0.3))
                        .foregroundStyle(.white.opacity(0.3))
                }
            }
            .clipShape(shape)
            .frame(width: side, height: side)
            .task(id: choice.id) { image = await choice.artwork?.image(pixels: Int((side * displayScale).rounded(.up))) }
            .accessibilityHidden(true)
    }
}

/// The square shown while albums load and when none match. Loading, a music note glides through it left to right,
/// again and again, like a carousel. When loading ends with nothing found, the next note glides to the middle and
/// stops, then Apple's slash draws across it (`music.note` to `music.note.slash`), lifts off and draws again. With
/// reduced motion the note rests in the middle and is simply crossed out.
struct HUDSearchMark: View {
    let isLoading: Bool
    var side: CGFloat = HUDIssueTile.side

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the gliding began to slow, and where the carousel was then.
    @State private var stop: (date: Date, phase: Double)?
    /// The note has stopped in the middle.
    @State private var isSettled = false
    @State private var isCrossed = false

    /// Seconds for one note to cross the square.
    private static let period = 1.2
    /// Seconds for the last note to glide to the middle.
    private static let settle = 0.6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || isSettled)) { context in
            ZStack {
                if isSettled {
                    Image(systemName: isCrossed ? "music.note.slash" : "music.note")
                        .font(.system(size: side * 0.4, weight: .medium))
                        .contentTransition(.symbolEffect(.replace.magic(fallback: .replace)))
                } else {
                    // Two notes a square apart, so one enters on the left as the other leaves on the right.
                    let base = position(at: context.date)
                    ForEach([-1.0, 0.0], id: \.self) { lap in
                        Image(systemName: "music.note")
                            .font(.system(size: side * 0.4, weight: .medium))
                            .offset(x: (base + lap) * side)
                    }
                }
            }
            .foregroundStyle(.white.opacity(0.5))
            .hudStateTile(side: side)
        }
        .task(id: isLoading) { await run() }
        .accessibilityElement()
        .accessibilityLabel(isLoading ? "Loading" : "No match")
    }

    /// How far the carousel has turned, from 0 (a note in the middle) to 1 (the next note in the middle). Slowing,
    /// it eases out to 1 and stays.
    private func position(at date: Date) -> Double {
        if reduceMotion { return 0 }
        let phase = { (date: Date) in date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period }
        guard let stop else { return phase(date) }
        let t = min(date.timeIntervalSince(stop.date) / Self.settle, 1)
        let eased = 1 - (1 - t) * (1 - t)
        return stop.phase + (1 - stop.phase) * eased
    }

    private func run() async {
        if isLoading {
            stop = nil
            isSettled = false
            isCrossed = false
            return
        }
        if reduceMotion {
            isSettled = true
            isCrossed = true
            return
        }
        if !isSettled {
            let now = Date()
            stop = (now, position(at: now))
            try? await Task.sleep(for: .seconds(Self.settle))
            guard !Task.isCancelled else { return }
            isSettled = true
        }
        // Crossed for 1.6 seconds, plain for 0.6, again and again while shown.
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(isCrossed ? 1.6 : 0.25))
            guard !Task.isCancelled else { return }
            withAnimation { isCrossed.toggle() }
            if !isCrossed { try? await Task.sleep(for: .seconds(0.35)) }
        }
    }
}

/// A list row on either screen: room on both sides, and a soft rounded highlight that fades in on hover and stays on
/// the selected row. It reaches `bleed` past the content column, so the text sits a little in from the panel's
/// headings; its scroll view must be widened by `bleed` to keep the corners.
struct HUDListRow: ViewModifier {
    static let bleed: CGFloat = 8
    static let inset: CGFloat = 12

    let isSelected: Bool
    let radius: CGFloat

    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Self.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.white.opacity(isSelected ? 0.07 : isHovered ? 0.045 : 0))
            )
            .padding(.horizontal, -Self.bleed)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.2), value: isHovered)
            .animation(.easeOut(duration: 0.25), value: isSelected)
    }
}

extension View {
    func hudListRow(isSelected: Bool, radius: CGFloat) -> some View {
        modifier(HUDListRow(isSelected: isSelected, radius: radius))
    }
}

extension View {
    /// The rounded square that holds the loader and the no-match mark.
    func hudStateTile(side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: side / 4, style: .continuous)
        return frame(width: side, height: side)
            .background(shape.fill(.white.opacity(0.08)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
    }
}
