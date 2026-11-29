import ImageIO
import MusicKit
import OSLog

/// Plays Apple Music albums as records, through MusicKit's own player. It also loads the library albums the
/// record list offers, until the real picker comes in M6.
@MainActor
final class AppleMusicPlayback: RecordPlayback {
    private(set) var record: Record?
    var onRecordEnded: (() -> Void)?

    /// The MusicKit tracks of each loaded record, in the record's track order.
    private var library: [String: [Track]] = [:]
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

    private let player = ApplicationMusicPlayer.shared
    private let logger = Logger(subsystem: "com.amitka.recordplayer", category: "apple-music")

    var trackIndex: Int { starting?.track ?? (isSounding ? playerTrack : nil) ?? parked?.track ?? 0 }
    var time: Double { starting?.time ?? (isSounding ? player.playbackTime : nil) ?? parked?.time ?? 0 }
    var isPlaying: Bool { starting != nil || isSounding }

    private var isSounding: Bool { player.state.playbackStatus == .playing && queuedRecordID == record?.id }

    /// The track of `record` the player is on, nil when its queue holds something else.
    private var playerTrack: Int? {
        guard queuedRecordID != nil, queuedRecordID == record?.id, let entry = player.queue.currentEntry else {
            return nil
        }
        if let matched, matched.entryID == entry.id { return matched.track }
        let index: Int? = switch entry.item {
        case .song(let song): tracks.firstIndex { $0.id == song.id } ?? tracks.firstIndex { $0.title == song.title }
        case .musicVideo(let video): tracks.firstIndex { $0.id == video.id }
        default: tracks.firstIndex { $0.title == entry.title }
        }
        guard let index else { return nil }
        matched = (entry.id, index)
        return index
    }

    // MARK: Library

    /// Asks for access when it has not been given, then loads the library's albums with their tracks. Empty when
    /// access is refused or the library cannot be read.
    func libraryRecords() async -> [Record] {
        var status = MusicAuthorization.currentStatus
        if status == .notDetermined { status = await MusicAuthorization.request() }
        guard status == .authorized else {
            logger.error("Apple Music access: \(String(describing: status), privacy: .public)")
            return []
        }
        let albums: [Album]
        do {
            var request = MusicLibraryRequest<Album>()
            request.limit = 100
            albums = Array(try await request.response().items)
        } catch {
            logger.error("Library request failed: \(String(describing: error), privacy: .public)")
            return []
        }
        let detailed = await withTaskGroup(of: (Int, Album?).self) { group in
            for (index, album) in albums.enumerated() {
                group.addTask { (index, try? await album.with([.tracks])) }
            }
            var found = [Album?](repeating: nil, count: albums.count)
            for await (index, album) in group { found[index] = album }
            return found
        }
        var records: [Record] = []
        for album in detailed.compactMap({ $0 }) {
            guard let made = Self.record(from: album) else { continue }
            library[made.record.id] = made.tracks
            records.append(made.record)
        }
        records.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        logger.info("Library: \(records.count, privacy: .public) albums")
        return records
    }

    /// The album as a record, with the tracks it plays. Tracks with no known length are left out, because the
    /// grooves are laid out by length. Nil when no track is left.
    private static func record(from album: Album) -> (record: Record, tracks: [Track])? {
        let playable = (album.tracks ?? []).filter { ($0.duration ?? 0) > 0 }
        guard !playable.isEmpty else { return nil }
        let artwork = album.artwork.map { cover in
            Artwork(id: "music:art:" + album.id.rawValue) { pixels in await Self.image(of: cover, pixels: pixels) }
        }
        let record = Record(
            id: "music:album:" + album.id.rawValue,
            title: album.title,
            artist: album.artistName,
            artwork: artwork,
            // An album's tracks share its cover, so they carry none of their own.
            tracks: playable.map { track in
                RecordTrack(
                    title: track.title, artist: track.artistName, album: album.title, artwork: nil,
                    duration: track.duration ?? 0
                )
            }
        )
        return (record, playable)
    }

    /// Library covers come as `musicKit:` URLs, which `URLSession` loads like web ones (checked in M1).
    private nonisolated static func image(of artwork: MusicKit.Artwork, pixels: Int) async -> CGImage? {
        guard let url = artwork.url(width: pixels, height: pixels),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }

    // MARK: RecordPlayback

    func play(track: Int, at time: Double) {
        guard let record, tracks.indices.contains(track) else { return }
        startTask?.cancel()
        starting = (track, time)
        parked = nil
        lastHeard = nil
        let needsQueue = queuedRecordID != record.id || playerTrack != track
        let queue = tracks
        startTask = Task {
            do {
                if needsQueue {
                    player.queue = ApplicationMusicPlayer.Queue(for: queue, startingAt: queue[track])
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
                if abs(player.playbackTime - time) > 1 { player.playbackTime = time }
                starting = nil
                startWatching()
            } catch {
                logger.error("Play failed: \(String(describing: error), privacy: .public)")
                if !Task.isCancelled {
                    starting = nil
                    parked = (track, time)
                }
            }
        }
    }

    func pause() {
        let position = (track: trackIndex, time: time)
        startTask?.cancel()
        startTask = nil
        starting = nil
        stopWatching()
        if queuedRecordID != nil { player.pause() }
        parked = record == nil ? nil : position
    }

    func load(_ record: Record?) {
        startTask?.cancel()
        startTask = nil
        starting = nil
        stopWatching()
        if queuedRecordID != nil { player.stop() }
        queuedRecordID = nil
        matched = nil
        parked = nil
        self.record = record
        tracks = record.flatMap { library[$0.id] } ?? []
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

    private func stopWatching() {
        watch?.cancel()
        watch = nil
        lastHeard = nil
    }

    private func check() {
        guard starting == nil, let record else { return }
        if isSounding, let track = playerTrack {
            lastHeard = (track, player.playbackTime)
            return
        }
        // Stopped without being asked: the end of the record when the last track had all but finished.
        guard let heard = lastHeard, heard.track == record.tracks.count - 1,
              heard.time > record.tracks[heard.track].duration - 3 else { return }
        logger.info("Record ended")
        stopWatching()
        parked = (heard.track, record.tracks[heard.track].duration)
        onRecordEnded?()
    }
}
