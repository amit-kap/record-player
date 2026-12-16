#if DEBUG
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import RealityKit
import TurntableCore
import UniformTypeIdentifiers

/// Debug only: renders the turntable to a PNG without a window, so the look can be checked from the command line.
///
///     RecordPlayer --snapshot out.png [--size 1280x800] [--view top|side|tonearm] [--play] [--track 2] [--swing 0.4]
///         [--frames 300] [--change lifting|dropping --progress 0.5] [--empty]
///         [--floor stone|none] [--floor-set dir [--floor-tile 1.0] [--floor-size 8] [--floor-mirror 0.05]
///         [--floor-rough 1.0] [--floor-tint ffffff] [--floor-studio] [--floor-contact 0.5] [--floor-turn 0]]
///         [--floor-flat cccccc [--floor-size 8] [--floor-contact 0.5]] [--no-deck]
///         [--pose yaw,elevation,halfW,halfH[,offX,offY,offZ]] [--print-camera]
///         [--sun x,y,z [--sun-intensity 5000] [--sun-color fff0dc]
///         [--sun-reach m] [--sun-bias 0.5]]
///         [--ibl equirect.png|jpg|hdr [--ibl-strength 1] [--ibl-turn 0]]
///
/// `--play` and `--track` play the test record muted, so the label carries the track's cover; without them the
/// record is silent and shows the placeholder label. `--change` swaps the record and stops in the middle of the
/// lift or the drop; `--empty` takes the record off.
///
/// For compositing over a picture: `--pose` replaces the view's camera pose (degrees, metres) and goes through the
/// scene's own fitting. `--print-camera` prints one `CAMERA {json}` line with the final camera. `--sun` points from
/// the deck toward the sun in world axes (x right, y up, z toward the front camera), switches the lamps off and lights
/// the deck with one shadowed sun. `--ibl` replaces the studio on the deck and the floor; a positive `--ibl-turn`
/// turns the image clockwise seen from above (+x toward +z). `--floor-flat` is a plain matte floor and `--no-deck`
/// leaves only the floor.
extension Record {
    /// A silent record for stills without music: five tracks, so the needle has bands to drop on.
    static let placeholder = Record(
        id: "placeholder", title: "Placeholder", artist: "", artwork: nil,
        tracks: [190, 180, 210, 220, 200].enumerated().map {
            RecordTrack(title: "Track \($0.offset + 1)", artist: "", album: "", artwork: nil, duration: $0.element)
        }
    )
}

@MainActor
enum TurntableSnapshot {
    /// Renders and returns true when the launch arguments ask for a snapshot.
    static func runIfRequested() async -> Bool {
        let arguments = CommandLine.arguments
        if arguments.contains("--playback-check") {
            await playbackCheck()
            return true
        }
        guard let flag = arguments.firstIndex(of: "--snapshot"), arguments.count > flag + 1 else {
            return false
        }
        var width = 1280
        var height = 800
        if let value = value(after: "--size", in: arguments) {
            let parts = value.split(separator: "x").compactMap { Int($0) }
            if parts.count == 2 { (width, height) = (parts[0], parts[1]) }
        }
        let track = value(after: "--track", in: arguments).flatMap(Int.init)
        let phase: RecordChange.Phase? = switch value(after: "--change", in: arguments) {
        case "lifting": .lifting
        case "dropping": .dropping
        default: nil
        }
        do {
            try await render(
                to: URL(fileURLWithPath: arguments[flag + 1]),
                width: width,
                height: height,
                view: value(after: "--view", in: arguments).flatMap(TurntableCameraView.init(rawValue:)) ?? .top,
                play: arguments.contains("--play") || track != nil,
                track: track ?? 1,
                swing: value(after: "--swing", in: arguments).flatMap(Float.init),
                stopAt: phase.map { ($0, value(after: "--progress", in: arguments).flatMap(Float.init) ?? 0.5) },
                empty: arguments.contains("--empty")
            )
        } catch {
            FileHandle.standardError.write(Data("snapshot failed: \(error)\n".utf8))
        }
        return true
    }

    /// Plays the test record muted and prints what the turntable does, step by step. Exits with 1 when a check fails.
    private static func playbackCheck() async {
        guard let library = LocalPlayback.testLibrary() else {
            print("no test record")
            exit(1)
        }
        let playback = library.playback
        playback.isMuted = true
        playback.load(library.records[0])
        let model = TurntableModel(playback: playback)
        guard let scene = try? await TurntableScene(
            spec: model.spec, theme: snapshotTheme, lighting: snapshotLighting, trackStarts: model.trackStarts
        ) else {
            print("no scene")
            exit(1)
        }
        func run(_ seconds: Double, _ label: String) async {
            for _ in 0..<Int(seconds * 60) {
                scene.update(deltaTime: 1.0 / 60, model: model)
                try? await Task.sleep(for: .milliseconds(16))
            }
            let progress = model.geometry.progress(swing: scene.currentSwing)
            let expected = model.layout.progress(track: playback.trackIndex, time: playback.time)
            print(String(
                format: "%@: track %d, %d s, sounding %d, motor %d, needle %d, arm %.4f, music %.4f, title %@",
                label, model.currentTrack, model.elapsedSeconds, playback.isPlaying ? 1 : 0,
                model.isMotorOn ? 1 : 0, model.isNeedleDown ? 1 : 0, progress, expected,
                model.nowPlaying?.title ?? "-"
            ))
        }
        print("tracks:", model.record?.tracks.map { "\($0.title) / \($0.artist) / \(Int($0.duration)) s" } ?? [])
        print("starts:", model.trackStarts)
        print("albums:", model.record?.tracks.map(\.album) ?? [])
        var failures: [String] = []
        func check(_ condition: Bool, _ what: String) {
            print("check:", what, condition ? "ok" : "FAILED")
            if !condition { failures.append(what) }
        }
        /// Runs frames until the label shows `model`'s artwork in full, and checks that took under `limit` seconds.
        func labelSwap(to model: TurntableModel, _ what: String, within limit: Double = 1) async {
            let wanted = model.nowPlayingArtwork?.id
            let clock = ContinuousClock()
            let start = clock.now
            while scene.shownArtworkID != wanted, clock.now - start < .seconds(2) {
                scene.update(deltaTime: 1.0 / 60, model: model)
                try? await Task.sleep(for: .milliseconds(16))
            }
            let elapsed = clock.now - start
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            print(String(format: "label: %@ in %.3f s", what, seconds))
            check(scene.shownArtworkID == wanted && seconds < limit, "label \(what) within \(limit) s")
        }
        check(model.nowPlayingArtwork != nil, "the record has artwork before playing")
        // The scene has seen nothing yet: the worst case, the cover is loaded only once it is needed.
        await labelSwap(to: model, "cold cover, no prewarm")
        // As in the app, the record sits on the platter for a moment before play is pressed.
        await run(1.5, "at rest")
        model.togglePlay()
        await labelSwap(to: model, "shows the first cover when play is pressed")
        await run(4, "start pressed")
        let first = model.nowPlayingArtwork?.id
        check(first != nil, "artwork while playing track 1")
        model.nextTrack()
        await labelSwap(to: model, "shows track 2's prewarmed cover after next", within: 0.5)
        await run(3, "next")
        let second = model.nowPlayingArtwork?.id
        check(second != nil && second != first, "artwork differs on track 2")
        if let artwork = model.nowPlayingArtwork {
            let image = await artwork.image(pixels: 256)
            check(image?.width == 256, "artwork loads at 256 px")
        }
        model.nextTrack()
        await labelSwap(to: model, "shows track 3's prewarmed cover after next", within: 0.5)
        await run(3, "next")
        model.nextTrack()
        await run(1, "next on last track")
        model.previousTrack()
        await run(3, "previous, early in track")
        await run(2, "keeps playing")
        model.previousTrack()
        await run(3, "previous, 4 s in")
        // A slow stream (T20): nothing on the deck moves until the sound is ready, then the arm swings and plays.
        model.startStop()
        await run(2, "stopped before a slow start")
        playback.prepareDelay = .seconds(1.5)
        let restSwing = scene.currentSwing
        model.play(track: 1)
        await run(1, "slow start, still loading")
        check(model.isLoadingSound && model.isCueing && model.currentTrack == 1, "the dot shows on the picked track while it loads")
        check(!model.isMotorOn && !model.isNeedleDown && abs(scene.currentSwing - restSwing) < 0.001,
              "the platter and the arm wait while the sound loads")
        check(!playback.isPlaying, "no sound while loading")
        await run(2.5, "slow start, ready")
        check(model.isMotorOn && model.isNeedleDown && !model.isCueing, "the deck moves once the sound is ready")
        check(playback.isPlaying && playback.trackIndex == 1, "the picked track sounds after the arm lands")
        model.play(track: 2)
        await run(0.7, "slow next, loading")
        check(model.isCueing && !playback.isPlaying, "a playing record goes quiet while the next track loads")
        check(model.currentTrack == 2, "the loading dot sits on the picked track")
        await run(3, "slow next, ready")
        check(playback.isPlaying && playback.trackIndex == 2, "the next track sounds once ready")
        playback.prepareDelay = .zero
        let before = (track: playback.trackIndex, time: playback.time)
        model.togglePlay()
        await run(2, "pause pressed")
        check(!model.isNeedleDown && !model.isMotorOn && !playback.isPlaying, "pause lifts the needle and sends the arm home")
        model.togglePlay()
        await run(2, "play pressed")
        check(model.isPlaying && playback.trackIndex == before.track && playback.time >= before.time,
              "play swings back to where pause stopped")
        // The media keys reach Apple Music's player service, which tells the deck (simulated here).
        playback.onRemoteChange?(false)
        await run(1.5, "paused from outside")
        check(!model.isNeedleDown && !playback.isPlaying, "a pause from outside stops the deck")
        playback.onRemoteChange?(true)
        await run(2, "played from outside")
        check(model.isPlaying && playback.trackIndex == before.track, "a play from outside starts the deck where it stopped")
        model.startStop()
        await run(2, "stop button")
        model.startStop()
        await run(3, "start button")
        // Carry the arm to the middle of the record and drop it.
        let grab = model.geometry.pivot + model.geometry.armDirection(swing: scene.currentSwing) * 0.2
        if model.beginDrag(at: grab, currentSwing: scene.currentSwing) {
            await run(0.5, "arm lifted")
            let swing = model.geometry.swing(forProgress: 0.5)
            model.drag(to: model.geometry.pivot + model.geometry.armDirection(swing: swing) * 0.2)
            model.endDrag()
        }
        await run(3, "dropped at 0.5")
        // A drop 2 mm past a gap settles into it (T29).
        if model.layout.trackCount > 1, model.beginDrag(
            at: model.geometry.pivot + model.geometry.armDirection(swing: scene.currentSwing) * 0.2,
            currentSwing: scene.currentSwing
        ) {
            let band = model.geometry.leadInRadius - model.geometry.leadOutRadius
            let swing = model.geometry.swing(forProgress: model.layout.trackStarts[1] + 0.002 / band)
            model.drag(to: model.geometry.pivot + model.geometry.armDirection(swing: swing) * 0.2)
            model.endDrag()
            await run(2, "dropped 2 mm past the second track's gap")
            check(playback.trackIndex == 1 && playback.time < 2.5, "a drop near a gap plays that track from its start")
        }
        if model.beginDrag(at: model.geometry.pivot + model.geometry.armDirection(swing: scene.currentSwing) * 0.2, currentSwing: scene.currentSwing) {
            let swing = model.geometry.swing(forProgress: 0.9985)
            model.drag(to: model.geometry.pivot + model.geometry.armDirection(swing: swing) * 0.2)
            model.endDrag()
        }
        await run(1.5, "dropped near the end")
        await run(2, "after the record ends")
        let silent = TurntableModel(spec: model.spec, record: .placeholder)
        await labelSwap(to: silent, "returns to the placeholder without a record")
        await labelSwap(to: model, "shows the cover again")
        // A second record at rest asks for another cover; switching straight back must not let it win.
        if let other = LocalPlayback.testLibrary() {
            other.playback.isMuted = true
            other.playback.load(other.records[1])
            scene.update(deltaTime: 1.0 / 60, model: TurntableModel(spec: model.spec, playback: other.playback))
            await labelSwap(to: model, "keeps the latest cover after a quick change")
            await run(0.5, "after the quick change")
            check(scene.shownArtworkID == model.nowPlayingArtwork?.id, "the stale cover did not win")
        }
        // A refused start stops the deck and says why; Retry plays once the refusal is gone.
        playback.refusal = .failed(title: "Refused for the check", detail: "")
        model.play(track: 1)
        await run(1.5, "refused start")
        check(model.problem != nil, "a refusal is shown")
        check(!model.isPlaying && !playback.isPlaying, "a refusal stops the deck")
        check(model.targetSwing == model.geometry.restSwing, "a refusal sends the arm home")
        playback.refusal = nil
        model.retry()
        await run(2, "retried")
        check(model.problem == nil, "retry clears the refusal")
        check(playback.isPlaying && playback.trackIndex == 1, "retry plays the refused track")
        model.startStop()
        await run(2, "stopped after retry")
        await recordChangeCheck(model: model, scene: scene, playback: playback, records: library.records)
        print(failures.isEmpty ? "playback check: all assertions passed" : "playback check: FAILED \(failures)")
        if !failures.isEmpty { exit(1) }
    }

    /// Loads other records while playing and while empty, and checks the sound, the arm, the swap and the label.
    private static func recordChangeCheck(
        model: TurntableModel, scene: TurntableScene, playback: LocalPlayback, records: [Record]
    ) async {
        var failures = 0
        func check(_ condition: Bool, _ what: String) {
            print("check:", what, condition ? "ok" : "FAILED")
            if !condition { failures += 1 }
        }
        func run(until done: () -> Bool, limit: Double) async -> Double {
            var elapsed = 0.0
            while !done(), elapsed < limit {
                scene.update(deltaTime: 1.0 / 60, model: model)
                try? await Task.sleep(for: .milliseconds(16))
                elapsed += 1.0 / 60
            }
            return elapsed
        }
        func run(_ seconds: Double) async { _ = await run(until: { false }, limit: seconds) }
        guard records.count > 1 else { return }
        let old = records[0]
        let new = records[1]
        // Start from a known state: the first record, playing track 1.
        if model.record?.id != old.id { model.load(old); _ = await run(until: { model.change == nil }, limit: 20) }
        model.startStop()
        if !model.isNeedleDown { model.togglePlay() }
        await run(3)
        check(model.isPlaying && playback.isPlaying, "playing before the change")

        model.load(new)
        check(model.change != nil, "a change starts")
        let grabbed = model.beginDrag(
            at: model.geometry.pivot + model.geometry.armDirection(swing: scene.currentSwing) * 0.2,
            currentSwing: scene.currentSwing
        )
        model.togglePlay()
        model.nextTrack()
        check(!grabbed && !model.isNeedleDown && !model.isMotorOn, "controls and the arm do nothing during a change")
        check(model.record?.id == old.id, "the old record stays on the platter until it is lifted")
        await run(0.3)
        check(!playback.isPlaying, "the old audio stops")
        var armWasHome = true
        var sawLift = false
        let took = await run(until: {
            if model.change?.phase == .lifting {
                sawLift = true
                armWasHome = armWasHome && abs(scene.currentSwing - model.geometry.restSwing) < 0.011
            }
            return model.change == nil
        }, limit: 12)
        print(String(format: "record change took %.2f s", took))
        check(sawLift && armWasHome, "the arm is home while the record lifts")
        check(model.change == nil, "the change finishes")
        check(model.record?.id == new.id && playback.record?.id == new.id, "the new record is on the platter")
        check(model.layout.trackCount == new.tracks.count, "the layout is the new record's")
        check(model.nowPlaying == nil && !model.isNeedleDown, "the needle is up after the change")
        await run(0.5)
        check(scene.shownArtworkID == new.tracks[0].artwork?.id, "the label shows the new record's cover")

        model.togglePlay()
        await run(2)
        check(model.nowPlaying?.title == new.tracks[0].title && playback.isPlaying, "track 1 of the new record plays")
        check(playback.record?.id == new.id, "the player holds the new record")

        model.load(nil)
        _ = await run(until: { model.change == nil }, limit: 12)
        check(model.record == nil && !playback.isPlaying, "removing the record empties the platter")
        model.togglePlay()
        model.startStop()
        model.play(track: 0)
        await run(1)
        check(!model.isNeedleDown && !playback.isPlaying, "an empty platter does not play")
        let grab = model.geometry.pivot + model.geometry.armDirection(swing: scene.currentSwing) * 0.2
        if model.beginDrag(at: grab, currentSwing: scene.currentSwing) {
            model.drag(to: model.geometry.pivot + model.geometry.armDirection(swing: model.geometry.swing(forProgress: 0.5)) * 0.2)
            model.endDrag()
        }
        await run(2)
        check(!model.isNeedleDown && abs(scene.currentSwing - model.geometry.restSwing) < 0.011, "the arm drops back to rest over an empty platter")

        model.load(old)
        _ = await run(until: { model.change == nil }, limit: 12)
        check(model.record?.id == old.id, "a record loads onto the empty platter")
        await run(0.5)
        check(scene.shownArtworkID == old.tracks[0].artwork?.id, "the label shows that record's cover")
        if failures > 0 {
            print("playback check: FAILED record change")
            exit(1)
        }
    }

    /// `--theme <id>` renders the deck in that theme, for checking one without the app.
    private static var snapshotTheme: TurntableTheme {
        TurntableTheme.named(value(after: "--theme", in: CommandLine.arguments)) ?? .studio
    }

    /// `--lighting <id>` renders the deck under that lighting.
    private static var snapshotLighting: TurntableLighting {
        TurntableLighting.named(value(after: "--lighting", in: CommandLine.arguments)) ?? .studio
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.count > index + 1 else { return nil }
        return arguments[index + 1]
    }

    static func render(
        to url: URL, width: Int, height: Int, view: TurntableCameraView, play: Bool, track: Int, swing: Float?,
        stopAt: (phase: RecordChange.Phase, progress: Float)?, empty: Bool
    ) async throws {
        let library = LocalPlayback.testLibrary()
        let playback = play || stopAt != nil || empty ? library?.playback : nil
        playback?.isMuted = true
        let first = empty ? nil : library?.records.first
        playback?.load(first)
        let model = TurntableModel(playback: playback, record: playback == nil ? .placeholder : first)
        let scene = try await TurntableScene(spec: model.spec, theme: snapshotTheme, lighting: snapshotLighting, trackStarts: model.trackStarts)
        scene.show(view, in: CGSize(width: width, height: height), animated: false)
        await scene.useGrassFromLaunchFlags()
        let args = CommandLine.arguments
        if let pose = value(after: "--pose", in: args) {
            let n = pose.split(separator: ",").compactMap { Float($0) }
            if n.count == 4 || n.count == 7 {
                scene.usePose(CameraPose(
                    yaw: n[0], elevation: n[1], halfExtent: [n[2], n[3]],
                    offset: n.count == 7 ? [n[4], n[5], n[6]] : .zero
                ))
            } else {
                print("--pose: expected yaw,elevation,halfW,halfH[,offX,offY,offZ]")
            }
        }
        // Marketing stills: `--floor stone` puts the deck on a stone slab, `--zoom 2.5` pulls the camera back.
        if value(after: "--floor", in: CommandLine.arguments) == "stone" {
            try await scene.useStoneFloor(texture: stoneTexture(pixels: 4096))
        }
        // Design test stills: `--floor-set dir` stands the deck on a scanned surface (color, optional normal and roughness).
        if let set = value(after: "--floor-set", in: CommandLine.arguments) {
            let args = CommandLine.arguments
            let folder = URL(fileURLWithPath: set, isDirectory: true)
            func map(_ name: String) -> CGImage? {
                for ext in ["jpg", "png"] {
                    let file = folder.appendingPathComponent("\(name).\(ext)")
                    if let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                       let image = CGImageSourceCreateImageAtIndex(source, 0, nil) { return image }
                }
                return nil
            }
            if let color = map("color") {
                let hex = value(after: "--floor-tint", in: args).flatMap { Int($0, radix: 16) } ?? 0xFFFFFF
                let tint = NSColor(
                    red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1
                )
                try await scene.useScannedFloor(
                    color: color, normal: map("normal"), roughness: map("roughness"),
                    tile: value(after: "--floor-tile", in: args).flatMap(Float.init) ?? 1,
                    size: value(after: "--floor-size", in: args).flatMap(Float.init) ?? 8,
                    mirror: value(after: "--floor-mirror", in: args).flatMap(Float.init) ?? 0.05,
                    roughnessScale: value(after: "--floor-rough", in: args).flatMap(Float.init) ?? 1,
                    tint: tint, keepsStudioLight: args.contains("--floor-studio"),
                    contact: value(after: "--floor-contact", in: args).flatMap(Float.init) ?? 0.5,
                    turn: value(after: "--floor-turn", in: args).flatMap(Float.init) ?? 0
                )
            } else {
                print("--floor-set: no color.jpg or color.png in \(set)")
            }
        }
        let ibl = value(after: "--ibl", in: CommandLine.arguments)
        if let flat = value(after: "--floor-flat", in: CommandLine.arguments) {
            let args = CommandLine.arguments
            let hex = Int(flat, radix: 16) ?? 0xCCCCCC
            try await scene.useFlatFloor(
                color: NSColor(
                    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1
                ),
                size: value(after: "--floor-size", in: args).flatMap(Float.init) ?? 8,
                contact: value(after: "--floor-contact", in: args).flatMap(Float.init) ?? 0.5,
                keepsStudioLight: args.contains("--floor-studio") || ibl != nil
            )
        }
        if let ibl {
            let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: ibl) as CFURL, nil)
            // Read as floats when the file has them, so lamps brighter than white keep their strength.
            if let image = source.flatMap({
                CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary)
            }) {
                try await scene.useEnvironment(
                    image, strength: value(after: "--ibl-strength", in: CommandLine.arguments).flatMap(Float.init) ?? 1,
                    turn: value(after: "--ibl-turn", in: CommandLine.arguments).flatMap(Float.init) ?? 0
                )
            } else {
                print("--ibl: cannot read \(ibl)")
            }
        }
        if CommandLine.arguments.contains("--no-deck") { scene.hideDeck() }
        let transparent = value(after: "--floor", in: CommandLine.arguments) == "none"
        if transparent { scene.removeFloor() }

        if let swing {
            // Carry the arm to the requested swing and let go.
            let grab = model.geometry.pivot + model.geometry.armDirection(swing: model.geometry.restSwing) * 0.2
            if model.beginDrag(at: grab, currentSwing: model.geometry.restSwing) {
                model.drag(to: model.geometry.pivot + model.geometry.armDirection(swing: swing) * 0.2)
                model.endDrag()
            }
        } else if play {
            model.togglePlay()
            for _ in 1..<max(1, track) { model.nextTrack() }
        }
        let frames = value(after: "--frames", in: CommandLine.arguments).flatMap(Int.init) ?? 300
        for _ in 0..<frames {
            scene.update(deltaTime: 1.0 / 60, model: model)
        }
        if let stopAt, let library {
            // Swap to the second record and stop partway through the lift or the drop.
            model.load(library.records[1])
            var guardFrames = 0
            while guardFrames < 3000 {
                guardFrames += 1
                scene.update(deltaTime: 1.0 / 60, model: model)
                try await Task.sleep(for: .milliseconds(2))
                if let change = model.change, change.phase == stopAt.phase, change.progress >= stopAt.progress { break }
            }
        }
        // The cover loads in the background: keep running frames until the label shows it.
        let clock = ContinuousClock()
        let start = clock.now
        while stopAt == nil, scene.shownArtworkID != model.nowPlayingArtwork?.id, clock.now - start < .seconds(3) {
            scene.update(deltaTime: 1.0 / 60, model: model)
            try await Task.sleep(for: .milliseconds(16))
        }

        // Set after the frames above, which keep fitting the camera to the view.
        if let zoom = value(after: "--zoom", in: CommandLine.arguments).flatMap(Float.init) {
            let placed = scene.sceneCamera
            let position = placed.target + (placed.position - placed.target) * zoom
            scene.camera.look(at: placed.target, from: position, upVector: placed.up, relativeTo: nil)
        }
        // The sun's shadow is drawn out to a distance from the camera, so it is set once the camera is final.
        if let sun = value(after: "--sun", in: CommandLine.arguments) {
            let args = CommandLine.arguments
            let n = sun.split(separator: ",").compactMap { Float($0) }
            if n.count == 3, simd_length(SIMD3<Float>(n[0], n[1], n[2])) > 0 {
                let hex = value(after: "--sun-color", in: args).flatMap { Int($0, radix: 16) } ?? 0xFFF0DC
                scene.useSun(
                    toSun: [n[0], n[1], n[2]],
                    intensity: value(after: "--sun-intensity", in: args).flatMap(Float.init) ?? 5000,
                    color: NSColor(
                        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255, alpha: 1
                    ),
                    reach: value(after: "--sun-reach", in: args).flatMap(Float.init)
                        ?? simd_length(scene.cameraAxes.position) + 3,
                    bias: value(after: "--sun-bias", in: args).flatMap(Float.init) ?? 0.5
                )
            } else {
                print("--sun: expected x,y,z")
            }
        }
        if CommandLine.arguments.contains("--print-camera") {
            let c = scene.cameraAxes
            func list(_ v: SIMD3<Float>) -> String { "[\(v.x),\(v.y),\(v.z)]" }
            print("CAMERA {\"position\":\(list(c.position)),\"right\":\(list(c.right)),\"up\":\(list(c.up)),"
                + "\"forward\":\(list(c.forward)),\"target\":\(list(scene.sceneCamera.target)),"
                + "\"vfovDegrees\":\(TurntableScene.verticalFOV * 180 / .pi),\"groundHeight\":\(scene.groundHeight),"
                + "\"width\":\(width),\"height\":\(height)}")
        }
        GrassStills.prepare(scene)
        let renderer = try RealityRenderer()
        renderer.entities.append(scene.root)
        renderer.activeCamera = scene.camera
        // 4x multisampling runs out of memory past about 5600 px a side, so big stills render without it and
        // are scaled down afterwards instead.
        renderer.cameraSettings.antialiasing = width * height > 5600 * 5600 ? .none : .multisample4X
        if transparent {
            renderer.cameraSettings.colorBackground = .color(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0))
        }

        guard let device = MTLCreateSystemDefaultDevice() else { throw CocoaError(.featureUnsupported) }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw CocoaError(.featureUnsupported)
        }

        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        if try await GrassStills.renderFrames(
            scene: scene, model: model, renderer: renderer, texture: texture, output: output, to: url
        ) { return }
        // A few frames, so shadows and lighting have settled.
        for _ in 0..<3 {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                do {
                    try renderer.updateAndRender(deltaTime: 1.0 / 60, cameraOutput: output) { _ in
                        done.resume()
                    }
                } catch {
                    done.resume()
                }
            }
        }
        // The handler can come before the GPU has written the last frame out; reading at once gave black or
        // banded images under load.
        try? await Task.sleep(for: .milliseconds(150))

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(
            &pixels,
            bytesPerRow: width * 4,
            from: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0
        )
        guard
            let provider = CGDataProvider(data: Data(pixels) as CFData),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(
                    rawValue: (transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue
                ),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ),
            let canvas = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil
            )
        else { throw CocoaError(.fileWriteUnknown) }

        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let composed = canvas.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, composed, nil)
        CGImageDestinationFinalize(destination)
    }
}
#endif

#if DEBUG
/// A dark, matte stone surface: soft clouds over a fine grain, for marketing stills.
@MainActor
func stoneTexture(pixels: Int) -> CGImage {
    let grey = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
    let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
    let canvas = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: grey, bitmapInfo: CGImageAlphaInfo.none.rawValue
    )!
    canvas.setFillColor(gray: 0.5, alpha: 1)
    canvas.fill(rect)
    // Seeded, so every still gets the same slab and crops from different renders line up.
    var random = SeededRandom(seed: 7)
    /// A layer of `cells` x `cells` random greys, stretched over the slab.
    func layer(cells: Int, alpha: CGFloat, smooth: Bool) {
        let bytes = (0..<cells * cells).map { _ in UInt8.random(in: 0...255, using: &random) }
        let image = CGImage(
            width: cells, height: cells, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: cells, space: grey,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: smooth,
            intent: .defaultIntent
        )!
        canvas.interpolationQuality = smooth ? .high : .none
        canvas.setAlpha(alpha)
        canvas.draw(image, in: rect)
    }
    layer(cells: 6, alpha: 0.5, smooth: true)
    layer(cells: 24, alpha: 0.3, smooth: true)
    layer(cells: 96, alpha: 0.2, smooth: true)
    layer(cells: pixels / 2, alpha: 0.12, smooth: false)
    // Down to a near-black charcoal.
    canvas.setAlpha(0.9)
    canvas.setFillColor(gray: 0, alpha: 1)
    canvas.fill(rect)
    return canvas.makeImage()!
}
/// SplitMix64: a small random generator that gives the same numbers for the same seed.
struct SeededRandom: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
#endif
