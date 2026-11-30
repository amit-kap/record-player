#if DEBUG
import ImageIO
import MusicKit
import OSLog
import SwiftUI

/// M1's playback test, in a window of its own: sign in to Apple Music, load one album, play, pause, skip and show
/// its cover. It answers the plan's risk 1 (does MusicKit play full tracks on macOS) and risk 2 (does a library
/// album's cover load as an image the label can use). Open it from Window → Apple Music Test, or with
/// `--musickit-test`.
struct MusicKitTestView: View {
    @State private var test = MusicKitTest()

    var body: some View {
        HSplitView {
            albums
                .frame(minWidth: 260, idealWidth: 300)
            details
                .frame(minWidth: 420)
        }
        .frame(minWidth: 760, minHeight: 560)
        .task { await test.start() }
    }

    private var albums: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("Access") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Authorization: \(test.statusText)")
                    Text("Subscription: \(test.subscriptionText)")
                    if test.status != .authorized {
                        Button("Allow Apple Music access") { Task { await test.requestAccess() } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Library albums") { Task { await test.loadLibrary() } }
                TextField("Search the catalog", text: $test.query)
                    .onSubmit { Task { await test.search() } }
            }
            .disabled(test.status != .authorized)
            List(test.results, id: \.id) { album in
                Button {
                    Task { await test.choose(album) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(album.title).lineLimit(1)
                        Text(album.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let album = test.album {
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 4) {
                        if let artwork = album.artwork {
                            ArtworkImage(artwork, width: 160)
                        }
                        Text("MusicKit view").font(.caption2).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 4) {
                        if let cover = test.cover {
                            Image(decorative: cover, scale: 1)
                                .resizable()
                                .frame(width: 160, height: 160)
                        } else {
                            Rectangle().fill(.quaternary).frame(width: 160, height: 160)
                        }
                        Text("Loaded as an image").font(.caption2).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(album.title).font(.headline)
                        Text(album.artistName).foregroundStyle(.secondary)
                        Text("\(test.tracks.count) tracks").font(.caption)
                        Text(test.coverNote).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }

                GroupBox("Now playing") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(test.nowPlaying).lineLimit(1)
                        Text("\(Self.clock(test.time)) / \(Self.clock(test.duration))  ·  \(test.playbackText)")
                            .monospacedDigit()
                        HStack {
                            Button("Previous") { Task { await test.previous() } }
                            Button(test.isPlaying ? "Pause" : "Play") { Task { await test.togglePlay() } }
                                .keyboardShortcut(.space, modifiers: [])
                            Button("Next") { Task { await test.next() } }
                            Button("Jump to 15 s before the end") { test.jumpNearEnd() }
                                .help("Checks that the track plays to its end and the next one starts")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("Pick an album on the left.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: 200)
            }

            GroupBox("Log") {
                ScrollView {
                    Text(test.log.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
        .padding()
    }

    private static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–:––" }
        let whole = Int(seconds)
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

@MainActor
@Observable
final class MusicKitTest {
    var status = MusicAuthorization.currentStatus
    var canPlayCatalog: Bool?
    var query = ""
    var results: [Album] = []
    var album: Album?
    var tracks: [Track] = []
    var cover: CGImage?
    var coverNote = ""
    var nowPlaying = "Nothing"
    var time: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var playbackText = "stopped"
    var log: [String] = []

    private let player = ApplicationMusicPlayer.shared
    private let logger = Logger(subsystem: "com.amitka.recordplayer", category: "musickit-test")

    var statusText: String {
        switch status {
        case .authorized: "allowed"
        case .denied: "denied (allow it in System Settings → Privacy & Security → Media & Apple Music)"
        case .restricted: "restricted"
        case .notDetermined: "not asked yet"
        @unknown default: "unknown"
        }
    }

    var subscriptionText: String {
        switch canPlayCatalog {
        case .some(true): "can play the catalog"
        case .some(false): "cannot play the catalog (no active subscription?)"
        case .none: "not checked"
        }
    }

    /// Runs while the window is open: asks for access once, then follows the player.
    func start() async {
        note("Window opened. Authorization: \(statusText)")
        // Onboarding probe: what the account reports before access is allowed, and every change after.
        await checkSubscription(label: "Before asking")
        Task { await followSubscription() }
        Task { await recheckWhenActive() }
        if status == .notDetermined {
            await requestAccess()
        } else if status == .authorized {
            await checkSubscription()
        }
        if status == .authorized { await loadLibrary() }
        while !Task.isCancelled {
            follow()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    func requestAccess() async {
        status = await MusicAuthorization.request()
        note("Asked for access: \(statusText)")
        if status == .authorized { await checkSubscription() }
    }

    private func checkSubscription(label: String = "Subscription") async {
        do {
            let subscription = try await MusicSubscription.current
            canPlayCatalog = subscription.canPlayCatalogContent
            note("\(label): \(Self.describe(subscription)), authorization \(statusText)")
        } catch {
            fail("\(label) check", error)
        }
    }

    /// Logs each subscription change while the window is open, e.g. signing in or subscribing in Music.
    private func followSubscription() async {
        for await subscription in MusicSubscription.subscriptionUpdates {
            canPlayCatalog = subscription.canPlayCatalogContent
            note("Update: \(Self.describe(subscription)), authorization \(MusicAuthorization.currentStatus)")
        }
    }

    /// Reads access and the account again each time the app comes to the front, e.g. back from System Settings.
    private func recheckWhenActive() async {
        for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
            status = MusicAuthorization.currentStatus
            note("App active again. Authorization: \(statusText)")
            await checkSubscription(label: "Recheck")
        }
    }

    private static func describe(_ subscription: MusicSubscription) -> String {
        "canPlayCatalogContent=\(subscription.canPlayCatalogContent) canBecomeSubscriber=\(subscription.canBecomeSubscriber) hasCloudLibraryEnabled=\(subscription.hasCloudLibraryEnabled)"
    }

    func loadLibrary() async {
        do {
            var request = MusicLibraryRequest<Album>()
            request.limit = 50
            let response = try await request.response()
            results = Array(response.items)
            note("Library: \(results.count) albums")
        } catch {
            fail("Library request", error)
        }
    }

    func search() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return }
        do {
            var request = MusicCatalogSearchRequest(term: term, types: [Album.self])
            request.limit = 25
            let response = try await request.response()
            results = Array(response.albums)
            note("Catalog search \"\(term)\": \(results.count) albums")
        } catch {
            fail("Catalog search", error)
        }
    }

    /// Loads the album's tracks and cover, and queues it from the first track.
    func choose(_ chosen: Album) async {
        do {
            let detailed = try await chosen.with([.tracks])
            album = detailed
            tracks = Array(detailed.tracks ?? [])
            note("Loaded \"\(detailed.title)\": \(tracks.count) tracks")
            player.queue = [detailed]
            try await Self.prepare()
            note("Queued")
        } catch {
            fail("Loading the album", error)
        }
        await loadCover()
    }

    /// Risk 2: the label needs the cover as an image, not only MusicKit's own view.
    private func loadCover() async {
        cover = nil
        guard let artwork = album?.artwork else {
            coverNote = "No artwork on this album"
            note(coverNote)
            return
        }
        guard let url = artwork.url(width: 600, height: 600) else {
            coverNote = "Artwork has no URL"
            note(coverNote)
            return
        }
        let scheme = url.scheme ?? "none"
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let source = CGImageSourceCreateWithData(data as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                cover = image
                coverNote = "Cover loaded: \(image.width)×\(image.height) from a \(scheme) URL"
            } else {
                coverNote = "Got \(data.count) bytes from a \(scheme) URL, but they are not an image"
            }
        } catch {
            coverNote = "Could not load the \(scheme) URL: \(error.localizedDescription)"
        }
        note(coverNote)
    }

    func togglePlay() async {
        if isPlaying {
            player.pause()
            note("Pause")
        } else {
            do {
                try await Self.play()
                note("Play")
            } catch {
                fail("Play", error)
            }
        }
    }

    func next() async {
        do {
            try await Self.skipToNext()
            note("Next")
        } catch {
            fail("Next", error)
        }
    }

    func previous() async {
        do {
            try await Self.skipToPrevious()
            note("Previous")
        } catch {
            fail("Previous", error)
        }
    }

    /// A preview stops at 30 seconds, so this checks for a full track: it should play on to the end and go on.
    func jumpNearEnd() {
        guard duration > 20 else { return }
        player.playbackTime = duration - 15
        note("Jumped to \(Int(duration - 15)) s of \(Int(duration)) s")
    }

    // The player is not Sendable, so its async calls run off the main actor on the shared instance itself.
    nonisolated private static func prepare() async throws { try await ApplicationMusicPlayer.shared.prepareToPlay() }
    nonisolated private static func play() async throws { try await ApplicationMusicPlayer.shared.play() }
    nonisolated private static func skipToNext() async throws { try await ApplicationMusicPlayer.shared.skipToNextEntry() }
    nonisolated private static func skipToPrevious() async throws {
        try await ApplicationMusicPlayer.shared.skipToPreviousEntry()
    }

    /// Reads the player's state; MusicKit's own observable object is for SwiftUI views, so this polls it.
    private func follow() {
        time = player.playbackTime
        let state = player.state.playbackStatus
        isPlaying = state == .playing
        playbackText = switch state {
        case .playing: "playing"
        case .paused: "paused"
        case .stopped: "stopped"
        case .interrupted: "interrupted"
        case .seekingForward: "seeking forward"
        case .seekingBackward: "seeking back"
        @unknown default: "unknown"
        }
        let entry = player.queue.currentEntry
        let title = entry.map { [$0.title, $0.subtitle].compactMap { $0 }.joined(separator: " — ") } ?? "Nothing"
        if title != nowPlaying {
            nowPlaying = title
            note("Now playing: \(title)")
        }
        switch entry?.item {
        case .song(let song): duration = song.duration ?? 0
        case .musicVideo(let video): duration = video.duration ?? 0
        default: duration = 0
        }
    }

    private func note(_ text: String) {
        let stamp = Date.now.formatted(date: .omitted, time: .standard)
        log.append("\(stamp)  \(text)")
        logger.info("\(text, privacy: .public)")
    }

    private func fail(_ action: String, _ error: Error) {
        note("\(action) failed: \(String(describing: error))")
    }
}

/// Window → Apple Music Test.
struct MusicKitTestCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Apple Music Test") { MusicKitTestWindow.show() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
        }
    }
}

/// A plain AppKit window, because a SwiftUI `Window` scene kept reopening at every launch.
@MainActor
enum MusicKitTestWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let made = NSWindow(contentViewController: NSHostingController(rootView: MusicKitTestView()))
            made.title = "Apple Music Test"
            made.isReleasedWhenClosed = false
            made.isRestorable = false
            made.setContentSize(NSSize(width: 900, height: 600))
            made.center()
            window = made
        }
        window?.makeKeyAndOrderFront(nil)
    }
}
#endif
