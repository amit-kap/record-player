import OSLog
import Observation
import simd
import TurntableCore

/// What the turntable is doing. The 3D scene and the controls both read and drive this.
@MainActor
@Observable
final class TurntableModel {
    /// The record player being shown.
    let spec: TurntableSpec
    var geometry: TurntableGeometry { spec.geometry }
    /// Makes the sound. Nil means a silent turntable.
    @ObservationIgnored private let playback: RecordPlayback?
    /// What sits on the platter. Nil is an empty platter.
    private(set) var record: Record?
    private(set) var layout: RecordLayout

    /// A record being swapped, while the change runs. Controls do nothing until it is over.
    private(set) var change: RecordChange?
    /// The record that is coming, and how it is laid out, while a change runs.
    private var incoming: (record: Record?, layout: RecordLayout)?

    /// Where the tonearm should be.
    private(set) var targetSwing: Float
    /// The needle is meant to be on the record.
    private(set) var isNeedleDown = false
    /// The platter motor. Play/pause switches it and the needle stays where it is.
    private(set) var isMotorOn = false
    private(set) var isDragging = false
    /// The button being held down.
    private(set) var pressedControl: TurntableControl?

    /// The track under the needle, counted from 0.
    private(set) var currentTrack = 0
    /// Whole seconds into the current track.
    private(set) var elapsedSeconds = 0

    /// The needle is down and the sound is still loading.
    private(set) var isLoadingSound = false

    /// Why the last start was refused. The arm has gone home; it clears on the next start or record.
    private(set) var problem: RecordSourceProblem?
    /// The sound has stopped while the deck keeps going: a stream waiting for data.
    private(set) var isStreamStalled = false

    /// Where each track starts, as 0...1 between the first and last groove.
    var trackStarts: [Float] { layout.trackStarts }
    /// Where the tracks of the record that is coming start, while a change runs.
    var incomingTrackStarts: [Float]? { incoming?.record == nil ? nil : incoming?.layout.trackStarts }
    /// The cover the label will show for the record that is coming: its first song's.
    var incomingArtwork: Artwork? {
        guard let record = incoming?.record else { return nil }
        return record.tracks.first?.artwork ?? record.artwork
    }

    private var dragOffset: Float = 0
    /// The needle is touching the record, as the scene last reported it.
    private var isNeedleOnRecord = false
    /// Where to start playing when the needle next touches down or the platter next starts.
    private var pendingStart: RecordLayout.Position?
    /// A start picked from the controls, waiting for its sound to be ready. Until then nothing on the deck moves:
    /// the platter stays still and the arm stays where it is, raised if it was playing (T20).
    private var cueing: RecordLayout.Position?
    /// Counts starts, so a sound that gets ready after another start, a drag or a new record is ignored.
    private var cueCount = 0

    /// A start is waiting for its sound, and the needle is held up.
    var isCueing: Bool { cueing != nil }

    private let log = Logger(subsystem: "com.amitka.recordplayer", category: "deck")

    /// Where play/pause stopped the record, with the arm sent home: the next play starts there again.
    private var resumeAt: RecordLayout.Position?

    /// A dropped needle this close to a track's start, along the record, lands on that start (T29).
    static let snapMillimetres: Float = 3

    /// Previous restarts the track when it is further in than this, in seconds.
    private let restartThreshold: Double = 3

    /// `record` is on the platter to begin with; without one, the player's current record.
    init(spec: TurntableSpec = TurntableSpec.all[0], playback: RecordPlayback? = nil, record: Record? = nil) {
        self.spec = spec
        self.playback = playback
        let first = record ?? playback?.record
        self.record = first
        self.layout = RecordLayout(durations: first?.tracks.map(\.duration) ?? [])
        self.targetSwing = spec.geometry.restSwing
        playback?.onRecordEnded = { [weak self] in self?.recordEnded() }
        playback?.onPlaybackFailed = { [weak self] problem in self?.playbackFailed(problem) }
        playback?.onStallChanged = { [weak self] stalled in self?.setStalled(stalled) }
        playback?.onRemoteChange = { [weak self] play in self?.remote(play: play) }
        setStalled(false)
    }

    /// The platter turns while the motor runs under the needle, and as soon as the arm is carried over the record.
    var wantsSpin: Bool {
        (isNeedleDown && isMotorOn) || (isDragging && geometry.landingSwing(dropAt: targetSwing) != nil)
    }

    /// Changes when the media keys' Now Playing entry should: a new record or track, or the sound starting or
    /// stopping.
    var mediaKeysKey: String { "\(record?.id ?? "")#\(currentTrack)#\(nowPlaying?.title ?? "")#\(isMotorOn)" }

    /// The needle is down and the platter turns.
    var isPlaying: Bool { isNeedleDown && isMotorOn }

    /// Controls work only with a record on the platter and no change running.
    private var isReady: Bool { record != nil && change == nil }

    /// The track under the needle, or nil on a silent turntable or with the arm at rest.
    var nowPlaying: RecordTrack? {
        guard isNeedleDown, let tracks = record?.tracks, tracks.indices.contains(currentTrack) else { return nil }
        return tracks[currentTrack]
    }

    /// The cover of the track under the needle (or the last one played), else the record's. Nil with no record.
    /// It changes in the same update as `nowPlaying`.
    var nowPlayingArtwork: Artwork? {
        guard let record else { return nil }
        let tracks = record.tracks
        return (tracks.indices.contains(currentTrack) ? tracks[currentTrack].artwork : nil) ?? record.artwork
    }

    // MARK: Tonearm

    /// Starts carrying the tonearm if `point` is on it. Returns false when the press missed the arm.
    func beginDrag(at point: SIMD2<Float>, currentSwing: Float) -> Bool {
        let fromPivot = simd_length(point - geometry.pivot)
        guard change == nil, fromPivot > 0.05,
              geometry.distanceToArm(from: point, swing: currentSwing) < spec.armGrabDistance
        else { return false }
        dragOffset = currentSwing - geometry.swing(toward: point)
        isDragging = true
        resumeAt = nil
        isNeedleDown = false
        pendingStart = nil
        cancelCue()
        targetSwing = currentSwing
        return true
    }

    func drag(to point: SIMD2<Float>) {
        guard isDragging else { return }
        targetSwing = geometry.clampedSwing(geometry.swing(toward: point) + dragOffset)
    }

    /// Lets go of the tonearm: it lands on the record if it is over any of it, the bare rim included, otherwise it
    /// goes back to its rest.
    func endDrag() {
        guard isDragging else { return }
        isDragging = false
        if record != nil, var landing = geometry.landingSwing(dropAt: targetSwing) {
            // Within a few millimetres of a gap the needle settles into it, so the track plays from its start.
            let tolerance = Self.snapMillimetres / 1000 / (geometry.leadInRadius - geometry.leadOutRadius)
            if let start = layout.nearestStart(toProgress: geometry.progress(swing: landing), within: tolerance) {
                landing = geometry.swing(forProgress: start)
            }
            targetSwing = landing
            lowerNeedle()
        } else {
            returnArm()
        }
    }

    private func lowerNeedle() {
        problem = nil
        setStalled(false)
        isNeedleDown = true
        isMotorOn = true
        let start = layout.position(forProgress: geometry.progress(swing: targetSwing))
        pendingStart = start
        showPosition(start)
    }

    /// `--stall` keeps the stall on for one launch, for screenshots.
    private func setStalled(_ stalled: Bool) {
        #if DEBUG
        if CommandLine.arguments.contains("--stall") { isStreamStalled = true; return }
        #endif
        isStreamStalled = stalled
    }

    private func returnArm() {
        cancelCue()
        isNeedleDown = false
        isMotorOn = false
        setStalled(false)
        pendingStart = nil
        targetSwing = geometry.restSwing
    }

    // MARK: Controls

    /// The start/stop button on the plinth. With the arm at rest it plays from the first groove; with the needle
    /// down it lifts the needle and sends the arm home.
    func startStop() {
        guard !isDragging, isReady else { return }
        resumeAt = nil
        if cueing != nil {
            playback?.pause()
            returnArm()
        } else if isNeedleDown {
            returnArm()
        } else {
            play(track: 0)
        }
    }

    /// Play/pause, for the keyboard, the panel and the media keys. Pausing lifts the needle and sends the arm home
    /// (Amit, 2026-12-13); playing again swings it back to where it stopped. With nothing to resume it plays from
    /// the first groove.
    func togglePlay() {
        guard !isDragging, isReady else { return }
        if cueing != nil {
            // Pressed again while the sound loads: never mind, and the arm goes home.
            playback?.pause()
            returnArm()
        } else if isNeedleDown {
            let here = playback.map { RecordLayout.Position(track: $0.trackIndex, time: $0.time) }
                ?? RecordLayout.Position(track: currentTrack, time: Double(elapsedSeconds))
            playback?.pause()
            returnArm()
            resumeAt = here
        } else {
            play(from: resumeAt ?? RecordLayout.Position(track: 0, time: 0))
        }
    }

    /// The media keys or Control Center started or paused Apple Music's player: the deck does the same.
    private func remote(play: Bool) {
        log.info("remote \(play ? "play" : "pause", privacy: .public): playing \(self.isPlaying, privacy: .public), cueing \(self.isCueing, privacy: .public)")
        guard play != (isPlaying || isCueing) else { return }
        togglePlay()
    }

    /// The track the deck is on: under the needle, or where play/pause stopped it.
    private var activeTrack: Int? {
        isNeedleDown ? currentTrack : resumeAt?.track
    }

    /// Moves the needle to the start of the next track.
    func nextTrack() {
        guard !isDragging, isReady, let track = activeTrack, track + 1 < layout.trackCount else { return }
        play(track: track + 1)
    }

    /// Moves the needle back to the start of this track, or of the one before when this one has only just begun.
    func previousTrack() {
        guard !isDragging, isReady, let track = activeTrack else { return }
        let time = isNeedleDown
            ? (playback.map { $0.trackIndex == currentTrack ? $0.time : 0 } ?? Double(elapsedSeconds))
            : resumeAt?.time ?? 0
        play(track: time > restartThreshold ? track : max(track - 1, 0))
    }

    /// Plays a track from its start, from rest too. The sound is made ready first, with the track's dot blinking;
    /// only then does the platter spin up and the arm swing over and lower, and the sound starts as the needle
    /// lands (T20).
    func play(track: Int) {
        play(from: RecordLayout.Position(track: track, time: 0))
    }

    /// Plays from `start`, the same way.
    private func play(from start: RecordLayout.Position) {
        guard !isDragging, isReady, (0..<layout.trackCount).contains(start.track) else { return }
        resumeAt = nil
        problem = nil
        setStalled(false)
        showPosition(start)
        guard let playback else {
            begin(start)
            return
        }
        // A playing record goes quiet and its needle lifts where it is while the next track loads.
        if playback.isPlaying { playback.pause() }
        pendingStart = nil
        cueCount += 1
        let count = cueCount
        cueing = start
        updateLoading()
        playback.prepare(track: start.track, at: start.time) { [weak self] ready in
            guard let self, self.cueCount == count, self.cueing != nil else { return }
            self.cueing = nil
            if ready { self.begin(start) }
            self.updateLoading()
        }
    }

    /// Swings the arm to `start` with the platter turning, to play from there as the needle lands.
    private func begin(_ start: RecordLayout.Position) {
        targetSwing = geometry.swing(forProgress: layout.progress(track: start.track, time: start.time))
        isNeedleDown = true
        isMotorOn = true
        pendingStart = start
        showPosition(start)
    }

    /// Forgets a start that was waiting for its sound.
    private func cancelCue() {
        guard cueing != nil else { return }
        cueCount += 1
        cueing = nil
        updateLoading()
    }

    // MARK: Changing the record

    /// Puts `record` on the platter, or empties it with nil. A record already there is sent off first: the arm goes
    /// home, the platter stops and the sound ends; then the scene lifts the old record off and drops the new one on.
    /// Does nothing while a change runs, or for the record that is already there.
    func load(_ record: Record?) {
        guard change == nil, !isDragging, record?.id != self.record?.id else { return }
        resumeAt = nil
        cancelCue()
        playback?.pause()
        returnArm()
        problem = nil
        setStalled(false)
        incoming = (record, RecordLayout(durations: record?.tracks.map(\.duration) ?? []))
        change = RecordChange(hasOutgoing: self.record != nil, hasIncoming: record != nil)
    }

    /// Puts `record` straight onto an empty platter, with no change: for the last record, restored once Apple Music
    /// has loaded after launch.
    func place(_ record: Record) {
        guard self.record == nil, change == nil, !isDragging, !isNeedleDown else { return }
        self.record = record
        resumeAt = nil
        problem = nil
        setStalled(false)
        layout = RecordLayout(durations: record.tracks.map(\.duration))
        currentTrack = 0
        elapsedSeconds = 0
        pendingStart = nil
        playback?.load(record)
    }

    /// Moves a change on. The scene calls it every frame, because it knows whether the arm is home, whether the
    /// platter has stopped and whether the incoming record's grooves are built.
    func advanceChange(by dt: Float, armIsHome: Bool, platterIsStopped: Bool, incomingIsReady: Bool) {
        guard var running = change, let incoming else { return }
        let events = running.advance(
            by: dt, armIsHome: armIsHome, platterIsStopped: platterIsStopped, incomingIsReady: incomingIsReady
        )
        change = events.contains(.finished) ? nil : running
        if events.contains(.swap) {
            record = incoming.record
            layout = incoming.layout
            currentTrack = 0
            elapsedSeconds = 0
            pendingStart = nil
            playback?.load(incoming.record)
        }
        if events.contains(.finished) { self.incoming = nil }
    }

    /// The sound was refused: the deck stops, rather than spinning in silence, and says why.
    private func playbackFailed(_ problem: RecordSourceProblem) {
        guard !isDragging else { return }
        returnArm()
        self.problem = problem
    }

    /// Puts the refusal away without trying again.
    func dismissProblem() {
        problem = nil
        setStalled(false)
    }

    /// Plays again from the track the refusal stopped on.
    func retry() {
        guard problem != nil else { return }
        play(track: currentTrack)
    }

    private func recordEnded() {
        guard !isDragging else { return }
        returnArm()
    }

    private func showPosition(_ position: RecordLayout.Position) {
        if currentTrack != position.track { currentTrack = position.track }
        let seconds = Int(position.time)
        if elapsedSeconds != seconds { elapsedSeconds = seconds }
    }

    // MARK: Frame updates

    /// Called every frame by the scene, which knows whether the needle has actually reached the record.
    func advance(needleOnRecord: Bool) {
        isNeedleOnRecord = needleOnRecord
        let shouldSound = needleOnRecord && isNeedleDown && isMotorOn && !isDragging && cueing == nil

        guard let playback else {
            // Silent turntable: nothing moves the arm inward, the needle just sits in its groove.
            return
        }
        if shouldSound {
            if let start = pendingStart {
                // The needle has just landed, or the platter has just started again.
                pendingStart = nil
                log.info("needle down: play track \(start.track, privacy: .public) at \(Int(start.time), privacy: .public) s")
                playback.play(track: start.track, at: start.time)
            }
            // The needle follows the music inward.
            let position = RecordLayout.Position(track: playback.trackIndex, time: playback.time)
            targetSwing = geometry.swing(forProgress: layout.progress(track: position.track, time: position.time))
            showPosition(position)
        }
        updateLoading()
        if !shouldSound, playback.isPlaying {
            // A stopped platter keeps its place; a lifted arm starts again from wherever it lands.
            if isNeedleDown, !isDragging, pendingStart == nil {
                log.info("sound off the record: needle \(needleOnRecord, privacy: .public), motor \(self.isMotorOn, privacy: .public), cueing \(self.cueing != nil, privacy: .public)")
                pendingStart = RecordLayout.Position(track: playback.trackIndex, time: playback.time)
            }
            playback.pause()
        }
    }

    /// Loading lasts from the press until the sound begins: while the sound gets ready, then the arm's swing.
    private func updateLoading() {
        let starting = isNeedleDown && isMotorOn && !isDragging && (pendingStart != nil || playback?.isStarting == true)
        let loading = cueing != nil || (playback != nil && starting)
        if isLoadingSound != loading { isLoadingSound = loading }
    }

    // MARK: Buttons

    /// Presses the button under `point`, if there is one.
    func press(at point: SIMD2<Float>) {
        pressedControl = spec.control(at: point)
    }

    /// Lets the held button go without it acting.
    func cancelPress() {
        pressedControl = nil
    }

    /// Lets the held button go. It acts only if the pointer is still on it.
    func release(at point: SIMD2<Float>) {
        guard let control = pressedControl else { return }
        pressedControl = nil
        guard spec.contains(point, in: control) else { return }
        switch control {
        case .startStop: startStop()
        case .previous: previousTrack()
        case .next: nextTrack()
        }
    }
}
