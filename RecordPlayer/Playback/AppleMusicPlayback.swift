import Combine
import ImageIO
import MusicKit
import OSLog
import TurntableCore

/// Plays Apple Music albums and playlists as records, through MusicKit's own player, and offers the library and
/// the catalog to the picker.
@MainActor
final class AppleMusicPlayback: RecordPlayback, RecordSource {
    private(set) var record: Record?
    var onRecordEnded: (() -> Void)?
    var onPlaybackFailed: ((RecordSourceProblem) -> Void)?
    var onStallChanged: ((Bool) -> Void)?
    var onRemoteChange: ((Bool) -> Void)?

    /// The tracks of `record`.
    private var tracks: [Track] = []
    /// The record whose tracks are in the player's queue.
    private var queuedRecordID: String?
    /// A start asked for that is not sounding yet. Its track and time stand in for the player's meanwhile, so the
    /// needle does not jump to wherever the player was before.
    private var starting: (track: Int, time: Double)?
    private var startTask: Task<Void, Never>?
    /// Where the sound was paused or the record ended. Read while not playing, since the player may have moved on.
    private var parked: (track: Int, time: Double)?
    /// The last queue entry matched to a track, so each frame need not search the record.
    private var matched: (entryID: String, track: Int)?
    /// The position last seen while playing, to tell the end of the record from a pause.
    private var lastHeard: (track: Int, time: Double)?
    private var watch: Task<Void, Never>?
    /// Notices the sound stopping while the player still says it plays.
    private var stall = StreamStall()
    private var isStalled = false

    private let player = ApplicationMusicPlayer.shared
    /// A `prepare` is running: the player's own state changes then are the app's doing.
    private var isPreparing = false
    /// Counts prepares, so a late timeout leaves a newer one alone.
    private var prepareCount = 0
    /// Seconds a prepare may take before it gives up.
    private static let prepareLimit = 20
    /// Watches the player for starts and pauses the app did not ask for.
    private var stateWatch: AnyCancellable?

    init() {
        // The media keys and Control Center reach MusicKit's player service, not the app (seen 2026-12-13 in
        // mediaremoted: every command went to com.apple.MediaPlayer.RemotePlayerService). The deck follows it.
        stateWatch = player.state.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.followPlayer() }
        }
    }

    /// A start or pause from outside: hands it to the turntable, which runs its own start or stop.
    private func followPlayer() {
        guard record != nil, queuedRecordID == record?.id, starting == nil, !isPreparing else { return }
        switch player.state.playbackStatus {
        case .playing where watch == nil && parked != nil:
            // Started from outside while the deck was still: quiet again, and let the deck start it properly.
            logger.info("remote: play")
            player.pause()
            onRemoteChange?(true)
        case .paused where watch != nil && !isAtEnd && network.isOnline:
            logger.info("remote: pause")
            remotePause()
        default:
            break
        }
    }

    /// The last track had all but finished when the sound was last heard.
    private var isAtEnd: Bool {
        guard let record, let heard = lastHeard else { return false }
        return heard.track == record.tracks.count - 1 && heard.time > record.tracks[heard.track].duration - 3
    }

    private func remotePause() {
        if let heard = lastHeard { parked = heard }
        stopWatching()
        resetStall()
        onRemoteChange?(false)
    }
    private let logger = Logger(subsystem: "com.amitka.recordplayer", category: "apple-music")

    var trackIndex: Int { starting?.track ?? (isSounding ? playerTrack : nil) ?? parked?.track ?? 0 }
    var time: Double { starting?.time ?? (isSounding ? player.playbackTime : nil) ?? parked?.time ?? 0 }
    var isPlaying: Bool { starting != nil || isSounding }
    var isStarting: Bool { starting != nil }

    private var isSounding: Bool { player.state.playbackStatus == .playing && queuedRecordID == record?.id }

    /// The track of `record` the player is on, nil when its queue holds something else.
    private var playerTrack: Int? {
        guard queuedRecordID != nil, queuedRecordID == record?.id, let entry = player.queue.currentEntry else {
            return nil
        }
        if let matched, matched.entryID == entry.id { return matched.track }
        let streamed = streams[queuedRecordID ?? ""]
        let index: Int? = switch entry.item {
        case .song(let song):
            streamed?.tracks.firstIndex { $0?.id == song.id }
                ?? tracks.firstIndex { $0.id == song.id } ?? tracks.firstIndex { $0.title == song.title }
        case .musicVideo(let video): tracks.firstIndex { $0.id == video.id }
        default: tracks.firstIndex { $0.title == entry.title }
        }
        guard let index else { return nil }
        matched = (entry.id, index)
        return index
    }

    // MARK: Records

    /// Asks for access when it has not been given. Throws when it is refused.
    private func ensureAccess() async throws {
        var status = MusicAuthorization.currentStatus
        if status == .notDetermined { status = await MusicAuthorization.request() }
        guard status == .authorized else {
            logger.error("Apple Music access: \(String(describing: status), privacy: .public)")
            throw RecordSourceProblem.accessDenied
        }
    }

    /// Every item of a library request, page by page.
    private static func all<Item: MusicLibraryRequestable>(_ type: Item.Type) async throws -> [Item] {
        var items: [Item] = []
        var request = MusicLibraryRequest<Item>()
        request.limit = 100
        var page = try await request.response().items
        items.append(contentsOf: page)
        while page.hasNextBatch, let next = try await page.nextBatch() {
            items.append(contentsOf: next)
            page = next
        }
        return items
    }

    /// The picked album or playlist with its tracks, and the MusicKit tracks that play it.
    private var loaded: [String: [Track]] = [:]
    /// For a library album: the Apple Music album that plays it through the subscription, and for each of the
    /// record's tracks its song there.
    private var streams: [String: (album: Album, tracks: [Track?])] = [:]
    /// The library and catalog items behind each choice, so picking one need not look it up again.
    private var albums: [String: Album] = [:]
    private var playlists: [String: Playlist] = [:]

    private static let libraryAlbum = "music:album:"
    private static let libraryPlaylist = "music:playlist:"
    private static let catalogAlbum = "music:catalog-album:"
    private static let catalogPlaylist = "music:catalog-playlist:"

    /// The albums recently played on Apple Music, newest first. Apple Music catalog only (Amit, 2026-11-30): albums
    /// that exist only in My library are left out, and nothing is read from My library.
    func browse() async throws -> [RecordChoice] {
        try await ensureAccess()
        do {
            // Albums, playlists and stations come back together; only the albums are kept.
            // Apple Music gives at most 10 a page; three pages are read.
            var request = MusicRecentlyPlayedContainerRequest()
            request.limit = 10
            var page = try await request.response().items
            var items = Array(page)
            for _ in 0..<2 {
                guard page.hasNextBatch, let next = try await page.nextBatch() else { break }
                items.append(contentsOf: next)
                page = next
            }
            let played: [Album] = items.compactMap { item in
                if case .album(let album) = item { return album }
                return nil
            }
            var choices: [RecordChoice] = []
            var seen: Set<String> = []
            for album in played {
                // A library-only album has an id like "l.xxxx"; a catalog album's id is a number.
                guard !album.id.rawValue.hasPrefix("l."), !album.id.rawValue.hasPrefix("i.") else { continue }
                let id = Self.catalogAlbum + album.id.rawValue
                guard seen.insert(id).inserted else { continue }
                albums[id] = album
                choices.append(Self.choice(id: id, album: album, isInLibrary: false))
            }
            logger.info("Recently played: \(played.count, privacy: .public) albums, \(choices.count, privacy: .public) from the catalog")
            return choices
        } catch {
            logger.error("Recently played request failed: \(String(describing: error), privacy: .public)")
            throw Self.problem(from: error, title: "Couldn\u{2019}t load your recent albums")
        }
    }

    /// Search reaches the Apple Music catalog, albums only.
    var canSearch: Bool { true }

    func search(_ term: String) async throws -> [RecordChoice] {
        try await ensureAccess()
        var request = MusicCatalogSearchRequest(term: term, types: [Album.self])
        request.limit = 25
        do {
            let response = try await request.response()
            var choices: [RecordChoice] = []
            for album in response.albums {
                let id = Self.catalogAlbum + album.id.rawValue
                albums[id] = album
                choices.append(Self.choice(id: id, album: album, isInLibrary: false))
            }
            return choices
        } catch where (error as? URLError)?.code == .cancelled || error is CancellationError {
            throw CancellationError()
        } catch {
            logger.error("Search failed: \(String(describing: error), privacy: .public)")
            throw Self.problem(from: error, title: "Couldn\u{2019}t search Apple Music")
        }
    }

    func record(for choice: RecordChoice) async throws -> Record {
        try await ensureAccess()
        do {
            if let album = albums[choice.id] { return try await record(id: choice.id, album: album) }
            if let playlist = playlists[choice.id] { return try await record(id: choice.id, playlist: playlist) }
            if let record = try await lookUp(id: choice.id) { return record }
            throw RecordSourceProblem.failed(
                title: "This album isn\u{2019}t on Apple Music", detail: "It can\u{2019}t be streamed. Pick another album."
            )
        } catch let problem as RecordSourceProblem {
            throw problem
        } catch {
            logger.error("Loading \(choice.id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            throw Self.problem(from: error, title: "Couldn\u{2019}t open \u{201C}\(choice.title)\u{201D}")
        }
    }

    func record(id: String) async -> Record? {
        guard (try? await ensureAccess()) != nil else { return nil }
        do {
            return try await lookUp(id: id)
        } catch {
            logger.error("Restoring \(id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Finds a saved record again by its id.
    private func lookUp(id: String) async throws -> Record? {
        func raw(_ prefix: String) -> MusicItemID? {
            id.hasPrefix(prefix) ? MusicItemID(String(id.dropFirst(prefix.count))) : nil
        }
        if let item = raw(Self.libraryAlbum) {
            var request = MusicLibraryRequest<Album>()
            request.filter(matching: \.id, equalTo: item)
            guard let album = try await request.response().items.first else { return nil }
            return try await record(id: id, album: album)
        }
        if let item = raw(Self.libraryPlaylist) {
            var request = MusicLibraryRequest<Playlist>()
            request.filter(matching: \.id, equalTo: item)
            guard let playlist = try await request.response().items.first else { return nil }
            return try await record(id: id, playlist: playlist)
        }
        if let item = raw(Self.catalogAlbum) {
            guard let album = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: item)
                .response().items.first else { return nil }
            return try await record(id: id, album: album)
        }
        if let item = raw(Self.catalogPlaylist) {
            guard let playlist = try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: item)
                .response().items.first else { return nil }
            return try await record(id: id, playlist: playlist)
        }
        return nil
    }

    private func record(id: String, album: Album) async throws -> Record {
        let detailed = try await album.with([.tracks])
        var tracks = Array(detailed.tracks ?? []).filter { ($0.duration ?? 0) > 0 }
        if id.hasPrefix(Self.libraryAlbum) {
            // A library album only streams, through the subscription (Amit, 2026-11-29). Songs the Apple Music album
            // lacks are left off the record.
            guard let stream = await stream(for: detailed, playing: tracks) else {
                throw RecordSourceProblem.failed(
                    title: "\u{201C}\(detailed.title)\u{201D} isn\u{2019}t on Apple Music",
                    detail: "It can\u{2019}t be streamed. Pick another album."
                )
            }
            let kept = zip(tracks, stream.tracks).filter { $0.1 != nil }
            tracks = kept.map(\.0)
            streams[id] = (stream.album, kept.map(\.1))
        } else {
            // An Apple Music album is queued as an album too: its songs queued one by one can fail.
            streams[id] = (detailed, tracks.map { Optional($0) })
        }
        let cover = Self.artwork(detailed.artwork, id: id)
        var record = try made(id: id, title: detailed.title, artist: detailed.artistName, artwork: cover, tracks: tracks) { _ in
            // An album's tracks share its cover, so they carry none of their own.
            (detailed.title, nil)
        }
        // "Music" is Apple's catch-all genre, listed after the real one.
        record.genre = detailed.genreNames.first { $0 != "Music" }
        record.year = detailed.releaseDate.map { Calendar(identifier: .gregorian).component(.year, from: $0) }
        return record
    }

    private func record(id: String, playlist: Playlist) async throws -> Record {
        let detailed = try await playlist.with([.tracks])
        let tracks = Array(detailed.tracks ?? [])
        let cover = Self.artwork(detailed.artwork, id: id)
        return try made(
            id: id, title: detailed.name, artist: detailed.curatorName ?? "", artwork: cover, tracks: tracks
        ) { track in
            // A playlist's songs each come from their own album, with its cover.
            (track.albumTitle ?? "", Self.artwork(track.artwork, id: "music:track-art:" + track.id.rawValue))
        }
    }

    /// The record of `tracks`, keeping those that play. Tracks with no known length are left out, because the
    /// grooves are laid out by length.
    private func made(
        id: String, title: String, artist: String, artwork: Artwork?, tracks: [Track],
        details: (Track) -> (album: String, artwork: Artwork?)
    ) throws -> Record {
        let playable = tracks.filter { ($0.duration ?? 0) > 0 }
        guard !playable.isEmpty else {
            throw RecordSourceProblem.failed(
                title: "\u{201C}\(title)\u{201D} can\u{2019}t play", detail: "None of its songs are available to stream here."
            )
        }
        loaded[id] = playable
        return Record(
            id: id, title: title, artist: artist, artwork: artwork,
            tracks: playable.map { track in
                let (album, cover) = details(track)
                return RecordTrack(
                    title: track.title, artist: track.artistName, album: album, artwork: cover,
                    duration: track.duration ?? 0
                )
            }
        )
    }

    /// The Apple Music album that streams a library album through the subscription, with each of `tracks` matched
    /// to its song there by disc and track number, then title (nil where that album lacks it). The one its catalog id names, else, when that edition
    /// is not sold in this storefront (*Wasting Light (Deluxe Version)*), the edition a search finds with the same
    /// artist and title that shares the most songs. Nil when there is none or the catalog cannot be reached.
    private func stream(for album: Album, playing tracks: [Track]) async -> (album: Album, tracks: [Track?])? {
        var candidates: [Album] = []
        if let catalogID = Self.catalogID(of: album.playParameters),
           let found = try? await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(catalogID))
            .response().items.first {
            candidates.append(found)
        } else {
            let title = Self.plain(album.title, edition: false)
            var search = MusicCatalogSearchRequest(term: "\(album.artistName) \(title)", types: [Album.self])
            search.limit = 10
            let hits = (try? await search.response().albums) ?? []
            candidates = hits.filter {
                Self.plain($0.artistName) == Self.plain(album.artistName) && Self.plain($0.title, edition: false) == title
            }
        }
        var best: (album: Album, tracks: [Track?], count: Int)?
        for candidate in candidates.prefix(3) {
            guard let full = try? await candidate.with([.tracks]) else { continue }
            let songs = Array(full.tracks ?? [])
            func key(_ track: Track) -> String { "\(track.discNumber ?? 1)-\(track.trackNumber ?? 0)" }
            let byNumber = Dictionary(songs.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
            let matched: [Track?] = tracks.map { track in
                if let song = byNumber[key(track)], Self.plain(song.title) == Self.plain(track.title) { return song }
                return songs.first { Self.plain($0.title) == Self.plain(track.title) }
            }
            let count = matched.compactMap { $0 }.count
            if count > (best?.count ?? 0) { best = (full, matched, count) }
        }
        guard let best else {
            logger.info("\(album.title, privacy: .public): no Apple Music album")
            return nil
        }
        logger.info("\(album.title, privacy: .public): streams \(best.count, privacy: .public) of \(tracks.count, privacy: .public) tracks from \(best.album.title, privacy: .public)")
        return (best.album, best.tracks)
    }

    /// A title folded for matching: case and accents ignored, and with `edition` false, the edition left out
    /// ("Wasting Light (Deluxe Version)" is "wasting light").
    private static func plain(_ title: String, edition: Bool = true) -> String {
        var text = title
        if !edition {
            text = text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\s+-\s+(Single|EP)$"#, with: "", options: .regularExpression)
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    /// A library item's catalog id, which MusicKit keeps only in its play parameters.
    private static func catalogID(of parameters: PlayParameters?) -> String? {
        guard let parameters, let data = try? JSONEncoder().encode(parameters),
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return fields["catalogId"] as? String
    }

    private static func choice(id: String, album: Album, isInLibrary: Bool) -> RecordChoice {
        RecordChoice(
            id: id, kind: .album, title: album.title.isEmpty ? "Untitled album" : album.title, subtitle: album.artistName,
            artwork: artwork(album.artwork, id: id), isInLibrary: isInLibrary
        )
    }

    private static func choice(id: String, playlist: Playlist, isInLibrary: Bool) -> RecordChoice {
        RecordChoice(
            id: id, kind: .playlist, title: playlist.name.isEmpty ? "Untitled playlist" : playlist.name,
            subtitle: playlist.curatorName ?? "",
            artwork: artwork(playlist.artwork, id: id), isInLibrary: isInLibrary
        )
    }

    private static func artwork(_ cover: MusicKit.Artwork?, id: String) -> Artwork? {
        cover.map { cover in Artwork(id: "art:" + id) { pixels in await Self.image(of: cover, pixels: pixels) } }
    }

    /// Library covers come as `musicKit:` URLs, which `URLSession` loads like web ones (checked in M1).
    private nonisolated static func image(of artwork: MusicKit.Artwork, pixels: Int) async -> CGImage? {
        #if DEBUG
        // `--cover-delay <ms>` stands in for a slow connection: every cover fetch waits this long first.
        if let flag = CommandLine.arguments.firstIndex(of: "--cover-delay"), CommandLine.arguments.count > flag + 1,
           let ms = Int(CommandLine.arguments[flag + 1]) {
            try? await Task.sleep(for: .milliseconds(ms))
        }
        #endif
        guard let url = artwork.url(width: pixels, height: pixels),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }

    // MARK: Problems

    /// Read so a failure can say "offline" when that is the reason.
    private let network = NetworkStatus.shared

    /// A plain reason for `error`, titled `title` (what could not be done).
    private static func problem(from error: Error, title: String) -> RecordSourceProblem {
        if let problem = error as? RecordSourceProblem { return problem }
        if (error as? URLError)?.code == .notConnectedToInternet { return .offline }
        return .failed(
            title: title, detail: "Apple Music didn\u{2019}t answer. Try again in a moment.",
            reason: deepestReason(of: error as NSError)
        )
    }

    /// Why the player refused to play, as plainly as the system says it.
    private func playbackProblem(from error: Error) async -> RecordSourceProblem {
        if !network.isOnline { return .offline }
        if let subscription = try? await MusicSubscription.current, !subscription.canPlayCatalogContent {
            return .noSubscription
        }
        let reason = Self.deepestReason(of: error as NSError)
        let title = record.flatMap { record in
            tracks.indices.contains(trackIndex) ? record.tracks[trackIndex].title : nil
        }
        let what = title.map { "\u{201C}\($0)\u{201D}" } ?? "this song"
        if error is StartTimedOut {
            return .failed(title: "\(what.prefix(1).uppercased())\(what.dropFirst()) didn\u{2019}t start", detail: "Apple Music took too long to answer.")
        }
        return .failed(
            title: "Couldn\u{2019}t play \(what)", detail: "Apple Music wouldn\u{2019}t play it. Try again, or pick another song.",
            reason: reason
        )
    }

    /// The most specific readable description in an error's chain, skipping the generic ones.
    private static func deepestReason(of error: NSError) -> String? {
        var reasons: [String] = []
        var current: NSError? = error
        while let next = current {
            let text = next.localizedFailureReason ?? next.localizedDescription
            if !text.contains("couldn\u{2019}t be completed"), !text.contains("couldn't be completed"),
               !text.hasPrefix("Failed to prepare") {
                reasons.append(text)
            }
            current = next.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return reasons.last
    }

    // MARK: RecordPlayback

    func prepare(track: Int, at time: Double, ready: @escaping @MainActor (Bool) -> Void) {
        guard let record, tracks.indices.contains(track) else {
            ready(false)
            return
        }
        startTask?.cancel()
        starting = nil
        lastHeard = nil
        resetStall()
        guard network.isOnline else {
            // MusicKit never answers a prepare made offline (seen 2026-12-13): the deck would load for ever.
            logger.notice("prepare: offline, refused at once")
            parked = (track, time)
            ready(false)
            onPlaybackFailed?(.offline)
            return
        }
        let needsQueue = queuedRecordID != record.id || playerTrack != track
        let queue = tracks
        let streamed = streams[record.id].flatMap { stream in stream.tracks[track].map { (stream.album, $0) } }
        let begun = ContinuousClock.now
        isPreparing = true
        prepareCount += 1
        let count = prepareCount
        // A prepare that hangs (the connection lost on the way) gives up, so the deck never loads for ever.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.prepareLimit))
            guard let self, self.isPreparing, self.prepareCount == count else { return }
            self.logger.error("prepare: no answer after \(Self.prepareLimit, privacy: .public) s")
            self.startTask?.cancel()
            self.startTask = nil
            self.isPreparing = false
            self.queuedRecordID = nil
            self.matched = nil
            self.parked = (track, time)
            ready(false)
            self.onPlaybackFailed?(self.network.isOnline ? .failed(
                title: "Couldn\u{2019}t start this song", detail: "Apple Music took too long to answer."
            ) : .offline)
        }
        startTask = Task {
            defer { if self.prepareCount == count { isPreparing = false } }
            do {
                if needsQueue {
                    // Queued as in `play`: an album from its song, anything else from the track on.
                    if let (album, start) = streamed {
                        player.queue = ApplicationMusicPlayer.Queue(album: album, startingAt: start)
                    } else {
                        player.queue = ApplicationMusicPlayer.Queue(for: Array(queue[track...]))
                    }
                    queuedRecordID = record.id
                    matched = nil
                    try await Self.prepare()
                }
                guard !Task.isCancelled else { return }
                logger.notice("prepare: track \(track, privacy: .public) ready after \(ContinuousClock.now - begun, privacy: .public)")
                parked = (track, time)
                ready(true)
            } catch is CancellationError {
                // Another start, a pause or a new record took over.
            } catch {
                logger.error("Prepare failed: \(String(describing: error), privacy: .public)")
                guard !Task.isCancelled else { return }
                queuedRecordID = nil
                matched = nil
                let problem = await playbackProblem(from: error)
                guard !Task.isCancelled else { return }
                parked = (track, time)
                ready(false)
                onPlaybackFailed?(problem)
            }
        }
    }

    func play(track: Int, at time: Double) {
        guard let record, tracks.indices.contains(track) else { return }
        startTask?.cancel()
        starting = (track, time)
        parked = nil
        lastHeard = nil
        resetStall()
        let needsQueue = queuedRecordID != record.id || playerTrack != track
        let queue = tracks
        let streamed = streams[record.id].flatMap { stream in stream.tracks[track].map { (stream.album, $0) } }
        let pressed = ContinuousClock.now
        startTask = Task {
            do {
                if needsQueue {
                    // The queue starts at the track itself: naming a start item can fail ("Prepare queue failed
                    // with unexpected start item"). Earlier tracks need no place in it, since going back queues the
                    // record again from there.
                    if let (album, start) = streamed {
                        // A library album plays from the subscription, as the Apple Music album. Queued as an album:
                        // its songs queued one by one can fail ("Failed to prepare to play", seen with Bossanova).
                        player.queue = ApplicationMusicPlayer.Queue(album: album, startingAt: start)
                    } else {
                        player.queue = ApplicationMusicPlayer.Queue(for: Array(queue[track...]))
                    }
                    queuedRecordID = record.id
                    matched = nil
                    try await Self.prepare()
                }
                guard !Task.isCancelled else { return }
                if time > 0.5 || !needsQueue { player.playbackTime = time }
                try await Self.play()
                // A pause asked for while the player was starting.
                guard !Task.isCancelled else {
                    player.pause()
                    return
                }
                // A purchase streams from iCloud and can take seconds to sound. Until it does, `starting` keeps
                // the needle where it was dropped; reading the idle player would send the arm to the first groove,
                // which lifts the needle and starts the track again, over and over.
                let deadline = ContinuousClock.now + .seconds(30)
                while player.state.playbackStatus != .playing {
                    guard ContinuousClock.now < deadline else { throw StartTimedOut() }
                    try await Task.sleep(for: .milliseconds(100))
                }
                if abs(player.playbackTime - time) > 1 { player.playbackTime = time }
                logger.notice("play: track \(track, privacy: .public) sounding after \(ContinuousClock.now - pressed, privacy: .public)")
                starting = nil
                resetStall()
                startWatching()
            } catch is CancellationError {
                // A pause or another start took over.
            } catch {
                logger.error("Play failed: \(String(describing: error), privacy: .public) \((error as NSError).userInfo, privacy: .public)")
                guard !Task.isCancelled else { return }
                // A failed queue is dropped, so the next try builds it again.
                queuedRecordID = nil
                matched = nil
                let problem = await playbackProblem(from: error)
                guard !Task.isCancelled else { return }
                starting = nil
                parked = (track, time)
                onPlaybackFailed?(problem)
            }
        }
    }

    func pause() {
        let position = (track: trackIndex, time: time)
        startTask?.cancel()
        startTask = nil
        starting = nil
        stopWatching()
        resetStall()
        if queuedRecordID != nil { player.pause() }
        parked = record == nil ? nil : position
    }

    func load(_ record: Record?) {
        startTask?.cancel()
        startTask = nil
        starting = nil
        stopWatching()
        resetStall()
        if queuedRecordID != nil { player.stop() }
        queuedRecordID = nil
        matched = nil
        parked = nil
        self.record = record
        tracks = record.flatMap { loaded[$0.id] } ?? []
    }

    // The player is not Sendable, so its async calls run off the main actor, on the shared instance itself.
    private nonisolated static func prepare() async throws { try await ApplicationMusicPlayer.shared.prepareToPlay() }
    private nonisolated static func play() async throws { try await ApplicationMusicPlayer.shared.play() }

    // MARK: End of the record

    /// While the sound plays, looks for the player stopping at the end of the last track. MusicKit says nothing
    /// when a queue runs out, so this checks twice a second.
    private func startWatching() {
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.check()
            }
        }
    }

    /// Feeds the stall detector. A new track starts the count again, since its time jumps.
    private func watchStall(track: Int?) {
        if track != stallTrack {
            stallTrack = track
            stall.reset()
        }
        let interrupted = player.state.playbackStatus == .interrupted
        setStalled(stall.feed(now: ProcessInfo.processInfo.systemUptime, time: player.playbackTime, isInterrupted: interrupted))
    }

    private var stallTrack: Int?

    private func resetStall() {
        stall.reset()
        stallTrack = nil
        setStalled(false)
    }

    private func setStalled(_ value: Bool) {
        guard value != isStalled else { return }
        isStalled = value
        onStallChanged?(value)
    }

    private func stopWatching() {
        watch?.cancel()
        watch = nil
        lastHeard = nil
    }

    private func check() {
        guard starting == nil, let record else { return }
        if isSounding, let track = playerTrack {
            lastHeard = (track, player.playbackTime)
            watchStall(track: track)
            return
        }
        // Stopped without being asked: the end of the record when the last track had all but finished.
        guard let heard = lastHeard, heard.track == record.tracks.count - 1,
              heard.time > record.tracks[heard.track].duration - 3 else {
            if player.state.playbackStatus == .paused, network.isOnline {
                // Paused from outside, and the state change was missed. Offline, a pause is the stream running
                // dry (seen 2026-12-13 at a track change with the cable out), so it counts as a stall instead.
                logger.info("remote: pause, seen by the watch")
                remotePause()
                return
            }
            // Not the end: the player may be buffering, or another app may have taken the audio.
            watchStall(track: lastHeard?.track)
            return
        }
        resetStall()
        logger.info("Record ended")
        stopWatching()
        parked = (heard.track, record.tracks[heard.track].duration)
        onRecordEnded?()
    }
}

/// Apple Music took the start but never began to sound.
private struct StartTimedOut: LocalizedError {
    var errorDescription: String? { "It didn\u{2019}t start within 30 seconds." }
}
