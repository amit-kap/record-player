import OSLog
import AppKit
import ImageIO
import os
import RealityKit
import TurntableCore

enum TurntableSceneError: Error {
    case modelMissing
    case partMissing(String)
}

/// The 3D turntable: the body is loaded from `Turntable.usdz`; the record, lights, ground and camera are built in code.
/// Heights are metres above the top of the plinth.
@MainActor
final class TurntableScene {
    let root = Entity()
    let camera = PerspectiveCamera()

    /// The tonearm's swing as drawn right now. It trails the model's target.
    private(set) var currentSwing: Float

    private let spec: TurntableSpec
    private var geometry: TurntableGeometry { spec.geometry }
    private var theme: TurntableTheme
    private var lighting: TurntableLighting
    /// The theme and lighting being faded from, and how far the fade is, 0...1.
    private var themeChange: (from: TurntableTheme, fromLighting: TurntableLighting, progress: Float)?
    /// A change asked for while another fades: it starts when that one ends, which then hurries, so no fade is cut.
    private var queuedLook: (theme: TurntableTheme, lighting: TurntableLighting)?
    /// How long one theme takes to fade into the next, in seconds.
    private static let themeChangeTime: Float = 0.9
    /// The most a running fade takes once another change waits behind it.
    private static let hurriedChangeTime: Float = 0.2
    /// The parts themes refinish, in the deck and in its mirrored copy, with the materials they were loaded with.
    /// Each has an overlay: a copy in the same place, drawn over the part while a new surface fades in, since one
    /// surface cannot be mixed into another.
    private var themedParts: [String: [(model: ModelEntity, original: [any Material], overlay: ModelEntity)]] = [:]
    /// The themes' surface maps, by name, loaded with the scene so a theme change never waits for a file.
    private var surfaceMaps: [String: SurfaceMaps] = [:]

    private struct SurfaceMaps {
        var normal: TextureResource
        var roughness: TextureResource
        var color: TextureResource?
    }
    /// The upside-down copy of the deck that the table mirrors.
    private var mirrorCopy: Entity?
    /// The spots that make up the key lamp, each with its offset on the lamp's face, and the rim.
    private var keyLamps: [(entity: Entity, offset: SIMD3<Float>)] = []
    private var rimLamp = Entity()
    /// The spread the key's spots were placed at; each lighting's own `keySize` scales it.
    private let keyLampSize: Float = 0.07
    /// Where the gaps between tracks are drawn on the record now, 0...1 between the first and last groove.
    private var drawnStarts: [Float]
    /// The grooved surface of the record, whose material is rebuilt when the record changes.
    private var vinylSurface = ModelEntity()
    /// The grooves of the record that is coming, once built: at most this and the drawn ones exist.
    private var preparedVinyl: (starts: [Float], material: PhysicallyBasedMaterial)?
    /// The grooves being built, for the record that is coming.
    private var vinylBuild: (starts: [Float], task: Task<Void, Never>)?
    private var recordOpacity: Float = 1
    /// The record the label was last set for, to tell a new record from a new song.
    private var labelRecordID: String?
    private var ground = ModelEntity()
    /// The studio the deck mirrors.
    private let studio = Entity()
    /// The dimmer studio that only the table mirrors.
    private let groundStudio = Entity()
    /// The deck's body as loaded.
    private var deck = Entity()
    private var spinning = Entity()
    private var arm = Entity()
    private var platter = PlatterMotion()
    /// 0 = needle on the record, 1 = arm raised.
    private var lift: Float = 1
    private var buttons: [TurntableControl: Entity] = [:]
    private var buttonRest: [TurntableControl: SIMD3<Float>] = [:]
    /// The record turns with the platter but is built in code, so it has its own upright frame.
    private let record = Entity()
    /// The model keeps Blender's z-up axes inside its parts; these are their orientations as loaded.
    private var spinBase = simd_quatf(angle: 0, axis: [0, 1, 0])
    private var armBase = simd_quatf(angle: 0, axis: [0, 1, 0])
    private var buttonTravel: [TurntableControl: Float] = [:]
    private var strobeLamp = Entity()
    private let strobeLight = Entity()
    private var strobeIsOn = false
    /// The speed-check dots on the platter rim, one ring per row.
    private var strobeRings: [ModelEntity] = []
    /// Seconds the scene has run, for the lamp's flashes.
    private var strobeClock: Double = 0

    /// The label as printed now, and a copy just above it that fades a new one in.
    private let label: LabelDisc
    private let incomingLabel: LabelDisc
    private var incomingTexture: TextureResource
    private let placeholderLabel: TextureResource
    /// The artwork the label shows or is changing to. Nil is the placeholder.
    private var labelArtwork: Artwork?
    /// Counts label changes, so a cover that finishes loading after a newer change is dropped.
    private var labelRequest = 0
    /// 0...1 while the incoming label fades in; nil when it is not showing.
    private var labelFade: Float?
    private var incomingArtworkID: String?
    /// The id of the artwork the label shows in full, nil for the placeholder. Debug checks read it.
    private(set) var shownArtworkID: String?
    /// Label textures ready to show, by artwork id, least recently used first. A cover that could not be loaded
    /// is kept as the placeholder.
    private var labelTextures: [(id: String, texture: TextureResource)] = []
    /// Label textures being built, by artwork id.
    private var labelLoads: [String: Task<TextureResource, Never>] = [:]
    /// How many label textures are kept: the tracks around the current one and a few just played.
    private static let labelCacheSize = 5
    /// Label images are this many pixels on a side: sharp in the close-up view, with mipmaps for the spin.
    private static let labelPixels = 2048
    /// How long one label takes to fade into the next, in seconds.
    private static let labelFadeTime: Float = 0.3

    static let verticalFOV: Float = 20 * .pi / 180
    /// How long a change of view takes, in seconds.
    private static let viewChangeTime: Float = 0.9

    /// The camera as placed right now. Presses are read through it.
    private(set) var sceneCamera: SceneCamera
    private var cameraView: TurntableCameraView = .top
    private var viewSize = CGSize(width: 1280, height: 800)
    private var viewChange: (from: SceneCamera, progress: Float)?

    /// `progress` hears how far the build has come, 0...1, after each of its steps; the loader shows it.
    init(
        spec: TurntableSpec, theme: TurntableTheme, lighting: TurntableLighting = .studio, trackStarts: [Float],
        progress: @MainActor (Double) -> Void = { _ in }
    ) async throws {
        self.spec = spec
        self.theme = theme
        self.lighting = lighting
        self.drawnStarts = trackStarts
        self.currentSwing = spec.geometry.restSwing
        self.sceneCamera = SceneCamera.fitting(
            spec.pose(for: .top).framing, in: CGSize(width: 1280, height: 800), verticalFOV: Self.verticalFOV
        )
        let placeholder = try await TextureResource(
            image: TurntableTextures.placeholderLabel(), options: Self.labelTextureOptions
        )
        self.placeholderLabel = placeholder
        self.incomingTexture = placeholder
        let labelMesh = try TurntableMeshes.disc(radius: spec.labelRadius)
        self.label = LabelDisc(mesh: labelMesh, finish: theme.label)
        self.incomingLabel = LabelDisc(mesh: labelMesh, finish: theme.label)

        progress(0.05)
        buildGround()
        try await loadModel()
        progress(0.45)
        try await buildRecord()
        progress(0.6)
        try buildStrobe()
        buildReflection()
        buildLights()
        progress(0.65)
        try await applyEnvironment()
        try await loadSurfaces()
        progress(0.8)
        collectThemedParts()
        applyLook(from: nil, fromLighting: nil, progress: 1)

        camera.camera.fieldOfViewInDegrees = Self.verticalFOV * 180 / .pi
        camera.camera.near = 0.05
        camera.camera.far = 20
        root.addChild(camera)
        place(sceneCamera)
        applyLightReceiver(to: root)
        ground.components.set(ImageBasedLightReceiverComponent(imageBasedLight: groundStudio))
        setStrobe(on: false)
        poseArm()
    }

    /// Loaded entities do not reliably inherit the image-based light, so every one gets it.
    private func applyLightReceiver(to entity: Entity) {
        entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: studio))
        for child in entity.children { applyLightReceiver(to: child) }
    }

    // MARK: Camera

    /// Poses the user has adjusted; they replace the deck's own for those views.
    var adjustedPoses: [TurntableCameraView: CameraPose] = [:] {
        didSet { if viewChange == nil { place(fittedCamera()) } }
    }

    private var pose: CameraPose { adjustedPoses[cameraView] ?? spec.pose(for: cameraView) }

    /// Shows a view in a window of `size`. A change of view glides there; a change of size is immediate.
    func show(_ view: TurntableCameraView, in size: CGSize, animated: Bool = true) {
        if view != cameraView {
            viewChange = animated ? (sceneCamera, 0) : nil
            cameraView = view
        }
        viewSize = size
        if viewChange == nil { place(fittedCamera()) }
    }

    /// The deck's first appearance: the camera starts a little further back and glides in to the current view, with
    /// the same curve as a change of view.
    func settleIn() {
        let placed = fittedCamera()
        var from = placed
        from.position = placed.target + (placed.position - placed.target) * 1.08
        viewChange = (from, 0)
        place(from)
    }

    /// Whether the record's grooves and its label are built, so the first picture shown is the whole deck.
    var isDressed: Bool { vinylBuild == nil && labelLoads.isEmpty && labelFade == nil }

    /// How strongly the current view blurs what is nearer or further than its target, 0...1. It fades with a
    /// change of view.
    private(set) var blur: Float = 0
    /// Distance from the camera to what it is looking at, in metres.
    /// The tonearm view holds still but keeps the needle sharp wherever the arm is.
    var focusDistance: Float {
        guard pose.followsStylus else { return simd_length(sceneCamera.position - sceneCamera.target) }
        let tip = geometry.stylusPosition(swing: currentSwing)
        return simd_length(sceneCamera.position - [tip.x, spec.recordTop + lift * spec.armLiftTravel, tip.y])
    }

    private func fittedCamera() -> SceneCamera {
        let pose = pose
        var framing = pose.framing
        if pose.followsStylus {
            let middle = geometry.stylusPosition(swing: geometry.swing(forRadius: (geometry.leadInRadius + geometry.leadOutRadius) / 2))
            framing.target += [middle.x, spec.recordTop, middle.y]
        }
        return SceneCamera.fitting(framing, in: viewSize, verticalFOV: Self.verticalFOV)
    }

    private func place(_ placed: SceneCamera) {
        sceneCamera = placed
        camera.look(at: placed.target, from: placed.position, upVector: placed.up, relativeTo: nil)
    }

    private func advanceViewChange(by dt: Float) {
        let wanted = pose.blur
        blur += (wanted - blur) * (1 - exp(-dt * 5))
        guard var change = viewChange else {
            return
        }
        change.progress += dt / Self.viewChangeTime
        if change.progress >= 1 {
            viewChange = nil
            place(fittedCamera())
        } else {
            viewChange = change
            let t = change.progress
            let eased = t * t * (3 - 2 * t)
            place(.interpolate(from: change.from, to: fittedCamera(), progress: eased))
        }
    }

    // MARK: Theme

    /// Changes the theme or the lighting: a fade of the deck's finishes, the lamps and the studio's strength. The
    /// studio image, the record and the strobe dots stay as the scene was built, so they stay the same. The fade is
    /// the same with Reduce Motion: it is a crossfade of colour and light, not a movement.
    func show(_ newTheme: TurntableTheme, lighting newLighting: TurntableLighting, animated: Bool = true) {
        if animated, themeChange != nil {
            // Cutting the running fade would jump back to where it started, so the new look waits its turn.
            queuedLook = (newTheme, newLighting)
            return
        }
        queuedLook = nil
        guard newTheme != theme || newLighting != lighting else { return }
        let old = (theme, lighting)
        themeChange = animated ? (old.0, old.1, 0) : nil
        theme = newTheme
        lighting = newLighting
        if !animated { applyLook(from: nil, fromLighting: nil, progress: 1) }
    }

    private func advanceThemeChange(by dt: Float) {
        guard var change = themeChange else { return }
        let time = queuedLook == nil ? Self.themeChangeTime : Self.hurriedChangeTime
        change.progress = min(1, change.progress + dt / time)
        let t = change.progress
        applyLook(from: change.from, fromLighting: change.fromLighting, progress: t * t * (3 - 2 * t))
        themeChange = change.progress < 1 ? change : nil
        if themeChange == nil, let next = queuedLook {
            queuedLook = nil
            show(next.theme, lighting: next.lighting)
        }
    }

    private func loadSurfaces() async throws {
        var seen = Set<String>()
        for texture in TurntableTheme.all.flatMap(\.textures.values) where seen.insert(texture.name).inserted {
            func load(_ map: String, _ semantic: TextureResource.Semantic) async throws -> TextureResource {
                try await TextureResource(named: "surface-\(texture.name)-\(map)", in: .main, options: .init(semantic: semantic))
            }
            surfaceMaps[texture.name] = SurfaceMaps(
                normal: try await load("normal", .normal),
                roughness: try await load("roughness", .scalar),
                color: texture.hasColor ? try await load("color", .color) : nil
            )
        }
    }

    private func collectThemedParts() {
        let names = Set(TurntableTheme.all.flatMap { Array($0.parts.keys) + Array($0.textures.keys) })
        for name in names {
            for copy in [deck, mirrorCopy].compactMap({ $0 }) {
                guard let part = copy.findEntity(named: name) else { continue }
                func collect(_ entity: Entity) {
                    if let model = entity as? ModelEntity, let materials = model.model?.materials {
                        let overlay = ModelEntity()
                        overlay.name = Self.overlayName
                        overlay.model = model.model
                        overlay.components.set(ShadowOpt.none)
                        overlay.isEnabled = false
                        model.addChild(overlay)
                        themedParts[name, default: []].append((model, materials, overlay))
                    }
                    entity.children.filter { $0.name != Self.overlayName }.forEach(collect)
                }
                collect(part)
            }
        }
    }

    /// Shows the look part way from `from` to the current theme; nil or 1 is the current theme alone.
    private func applyLook(from: TurntableTheme?, fromLighting: TurntableLighting?, progress t: Float) {
        let to = theme, toLighting = lighting
        let from = t >= 1 ? nil : from
        let fromLighting = t >= 1 ? nil : fromLighting
        for (name, copies) in themedParts {
            let source = from?.parts[name], target = to.parts[name]
            let oldSurface = from?.textures[name], newSurface = to.textures[name]
            for (model, original, overlay) in copies {
                if from != nil, oldSurface != newSurface {
                    // The old look stays underneath, whole, and the new one fades in over it.
                    if !overlay.isEnabled { model.model?.materials = finished(original, source, source, 0, oldSurface) }
                    overlay.model?.materials = finished(original, target, target, 1, newSurface, opacity: t)
                    overlay.isEnabled = true
                } else {
                    model.model?.materials = finished(original, source, target, t, newSurface)
                    overlay.isEnabled = false
                }
            }
        }
        let gainFrom = from?.lightGain ?? to.lightGain
        let gain = gainFrom + (to.lightGain - gainFrom) * t
        let key = fromLighting.map { Self.mix($0.key, toLighting.key, t) } ?? toLighting.key
        let size = fromLighting.map { $0.keySize + (toLighting.keySize - $0.keySize) * t } ?? toLighting.keySize
        for (entity, offset) in keyLamps {
            var lamp = key
            lamp.position += offset * (size / keyLampSize)
            lamp.intensity *= gain / Float(keyLamps.count)
            aim(entity, as: lamp, at: Self.keyTarget)
        }
        var rim = fromLighting.map { Self.mix($0.rim, toLighting.rim, t) } ?? toLighting.rim
        rim.intensity *= gain
        aim(rimLamp, as: rim, at: rimTarget)
        let environment = (fromLighting.map { $0.environment + (toLighting.environment - $0.environment) * t } ?? toLighting.environment) * gain
        let tableStudio = from.map { $0.surface.studio + (to.surface.studio - $0.surface.studio) * t } ?? to.surface.studio
        setStrength(of: studio, environment)
        setStrength(of: groundStudio, environment * tableStudio)
    }

    private static let overlayName = "overlay"

    /// `original` refinished part way from `a` to `b`, with `surface` laid on it; see-through at `opacity`.
    private func finished(
        _ original: [any Material], _ a: TurntableTheme.PartFinish?, _ b: TurntableTheme.PartFinish?, _ t: Float,
        _ surface: TurntableTheme.PartTexture?, opacity: Float? = nil
    ) -> [any Material] {
        let maps = surface.flatMap { surfaceMaps[$0.name] }
        guard a != nil || b != nil || maps != nil || opacity != nil else { return original }
        return original.map { material in
            guard var refinished = material as? PhysicallyBasedMaterial else { return material }
            let own = (refinished.baseColor.tint, refinished.roughness.scale, refinished.metallic.scale)
            let a = a.map(Self.look) ?? own
            let b = b.map(Self.look) ?? own
            refinished.baseColor.tint = a.0.blended(withFraction: CGFloat(t), of: b.0) ?? b.0
            refinished.roughness.scale = a.1 + (b.1 - a.1) * t
            refinished.metallic.scale = a.2 + (b.2 - a.2) * t
            if let surface, let maps {
                refinished.normal = .init(texture: .init(maps.normal))
                refinished.roughness = .init(
                    scale: refinished.roughness.scale / TurntableTheme.PartTexture.roughnessMedian,
                    texture: .init(maps.roughness)
                )
                if let color = maps.color { refinished.baseColor.texture = .init(color) }
                let repeats = spec.surfaceUnit / surface.tile
                refinished.textureCoordinateTransform = .init(scale: [repeats, repeats])
            }
            if let opacity {
                refinished.blending = .transparent(opacity: .init(floatLiteral: opacity))
                // A see-through surface keeps its full shine, so the shine fades in with it.
                refinished.specular = .init(scale: refinished.specular.scale * opacity)
            }
            return refinished
        }
    }

    private func setStrength(of entity: Entity, _ strength: Float) {
        guard var light = entity.components[ImageBasedLightComponent.self] else { return }
        light.intensityExponent = log2(max(strength, 0.001))
        entity.components.set(light)
    }

    private static func look(_ finish: TurntableTheme.PartFinish) -> (NSColor, Float, Float) {
        let c = finish.color
        return (NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1), finish.roughness, finish.metallic)
    }

    private static func mix(_ a: TurntableLighting.Lamp, _ b: TurntableLighting.Lamp, _ t: Float) -> TurntableLighting.Lamp {
        TurntableLighting.Lamp(
            position: around(a.position, b.position, t),
            intensity: a.intensity + (b.intensity - a.intensity) * t,
            color: a.color + (b.color - a.color) * t,
            innerAngle: a.innerAngle + (b.innerAngle - a.innerAngle) * t,
            outerAngle: a.outerAngle + (b.outerAngle - a.outerAngle) * t
        )
    }

    /// A lamp moving to another place goes around the deck, keeping its distance and height, the shorter way. A
    /// straight line would pass over the record, which then mirrors the lamp and flashes white.
    private static func around(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        let flatA = simd_length(SIMD2(a.x, a.z)), flatB = simd_length(SIMD2(b.x, b.z))
        let turnA = atan2(a.x, a.z), turnB = atan2(b.x, b.z)
        var turn = turnB - turnA
        if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
        let angle = turnA + turn * t
        let flat = flatA + (flatB - flatA) * t
        return [sin(angle) * flat, a.y + (b.y - a.y) * t, cos(angle) * flat]
    }

    // MARK: Frame updates

    func update(deltaTime: Float, model: TurntableModel) {
        let dt = min(deltaTime, 0.1)

        let follow: Float = model.isDragging ? 28 : 7
        currentSwing += (model.targetSwing - currentSwing) * (1 - exp(-dt * follow))

        let arrived = abs(model.targetSwing - currentSwing) < 0.004
        let liftTarget: Float = (model.isNeedleDown && arrived && !model.isCueing) ? 0 : 1
        lift += (liftTarget - lift) * (1 - exp(-dt * 9))
        poseArm()
        advanceViewChange(by: dt)
        advanceThemeChange(by: dt)
        model.advance(needleOnRecord: model.isNeedleDown && arrived && lift < 0.15)

        for (control, entity) in buttons {
            let target: Float = model.pressedControl == control ? 1 : 0
            let travel = (buttonTravel[control] ?? 0) + (target - (buttonTravel[control] ?? 0)) * (1 - exp(-dt * 30))
            buttonTravel[control] = travel
            if let rest = buttonRest[control] {
                entity.setPosition(rest - [0, travel * 0.002, 0], relativeTo: root)
            }
        }
        if model.wantsSpin != strobeIsOn { setStrobe(on: model.wantsSpin) }

        platter.spinDownTime = model.change == nil ? PlatterMotion().spinDownTime : RecordChange.brakeTime
        platter.advance(by: dt, spinning: model.wantsSpin)
        // Records turn clockwise seen from above, which is a negative rotation about +y.
        let turn = simd_quatf(angle: -platter.angle, axis: [0, 1, 0])
        spinning.setOrientation(turn * spinBase, relativeTo: root)
        poseStrobeDots(deltaTime: dt)
        record.orientation = turn

        advanceRecordChange(by: dt, model: model)
        let artwork = model.nowPlayingArtwork
        // A new record's cover is on the label the moment it lands; a new song's crossfades.
        if artwork != labelArtwork || model.record?.id != labelRecordID {
            changeLabel(to: artwork, instant: model.record?.id != labelRecordID)
        }
        labelRecordID = model.record?.id
        prewarmLabels(for: model)
        advanceLabelFade(by: dt)
        #if DEBUG
        grass?.advance(by: Double(deltaTime))
        #endif
    }

    /// Nothing is moving and nothing is waiting to: the next frame would be the same picture.
    func isAtRest(for model: TurntableModel) -> Bool {
        guard !model.wantsSpin, !model.isDragging, model.change == nil, platter.speed == 0 else { return false }
        guard viewChange == nil, themeChange == nil, labelFade == nil, labelLoads.isEmpty, vinylBuild == nil
        else { return false }
        let arrived = abs(model.targetSwing - currentSwing) < 0.0002
        let liftTarget: Float = model.isNeedleDown && arrived && !model.isCueing ? 0 : 1
        guard arrived, abs(liftTarget - lift) < 0.002, abs(pose.blur - blur) < 0.002 else { return false }
        return buttons.keys.allSatisfy { control in
            abs((model.pressedControl == control ? 1 : 0) - (buttonTravel[control] ?? 0)) < 0.01
        }
    }

    /// Whether the only thing moving is the record turning at full speed, with the needle riding it. Nothing then
    /// moves fast, so the deck can be drawn less often.
    func isOnlySpinning(for model: TurntableModel) -> Bool {
        guard !model.isDragging, model.change == nil, model.pressedControl == nil else { return false }
        guard abs(platter.speed - PlatterMotion.fullSpeed) < 0.001 * PlatterMotion.fullSpeed else { return false }
        guard viewChange == nil, themeChange == nil, labelFade == nil, labelLoads.isEmpty, vinylBuild == nil
        else { return false }
        let liftTarget: Float = model.isNeedleDown && !model.isCueing ? 0 : 1
        guard abs(model.targetSwing - currentSwing) < 0.002, abs(liftTarget - lift) < 0.002,
              abs(pose.blur - blur) < 0.002 else { return false }
        return buttons.keys.allSatisfy { (buttonTravel[$0] ?? 0) < 0.01 }
    }

    // MARK: Record change

    /// Runs a record change: builds the grooves of the coming record, tells the model when the arm is home and the
    /// platter has stopped, and moves the record. The model swaps its record when the old one is fully off.
    private func advanceRecordChange(by dt: Float, model: TurntableModel) {
        if let starts = model.incomingTrackStarts, model.change != nil {
            prepareVinyl(for: starts)
        } else if model.change == nil, model.record != nil, model.trackStarts != drawnStarts {
            // A record placed with no change, such as one restored after launch.
            prepareVinyl(for: model.trackStarts)
        }
        let incomingStarts = model.incomingTrackStarts
        let coverReady = model.incomingArtwork.map { readyLabel(for: $0.id) != nil } ?? true
        let grooveReady = incomingStarts.map { $0 == drawnStarts || preparedVinyl?.starts == $0 } ?? true
        model.advanceChange(
            by: dt,
            armIsHome: abs(currentSwing - geometry.restSwing) < 0.01 && lift > 0.9,
            platterIsStopped: platter.speed < RecordChange.stoppedBelow * PlatterMotion.fullSpeed,
            incomingIsReady: coverReady && grooveReady
        )
        if let prepared = preparedVinyl, prepared.starts == model.trackStarts, model.record != nil {
            vinylSurface.model?.materials = [prepared.material]
            drawnStarts = prepared.starts
            preparedVinyl = nil
        }
        poseRecord(model)
    }

    /// Builds the grooves for a record that is coming, once, off the frame loop.
    private func prepareVinyl(for starts: [Float]) {
        guard starts != drawnStarts, preparedVinyl?.starts != starts, vinylBuild?.starts != starts else { return }
        vinylBuild?.task.cancel()
        let task = Task {
            guard let material = try? await vinylMaterial(trackStarts: starts), !Task.isCancelled else { return }
            preparedVinyl = (starts, material)
            vinylBuild = nil
        }
        vinylBuild = (starts, task)
    }

    /// Puts the record where the change has it: lifting away from the platter, or dropping onto it.
    private func poseRecord(_ model: TurntableModel) {
        var height: Float = 0
        var slide: Float = 0
        var opacity: Float = 1
        if let change = model.change {
            switch change.phase {
            case .waiting:
                break
            case .lifting:
                let away = RecordChange.liftEase(change.progress)
                height = away * spec.recordChange.lift
                slide = away * away * spec.recordChange.slide
                opacity = 1 - away
            case .dropping:
                height = RecordChange.dropHeight(change.progress) * spec.recordChange.dropHeight
                opacity = min(1, change.progress / 0.3)
            }
        }
        let visible = model.record != nil && opacity > 0.001
        record.isEnabled = visible
        guard visible else { return }
        let direction = spec.recordChange.slideDirection
        record.position = [
            geometry.spindle.x + direction.x * slide, height, geometry.spindle.y + direction.y * slide
        ]
        if opacity != recordOpacity {
            record.components.set(OpacityComponent(opacity: opacity))
            recordOpacity = opacity
        }
    }

    // MARK: Label

    private static var labelTextureOptions: TextureResource.CreateOptions {
        TextureResource.CreateOptions(semantic: .color, mipmapsMode: .allocateAndGenerateAll)
    }

    /// Fades in the new cover: at once when its texture is ready, otherwise once it has loaded.
    /// Nil fades back to the placeholder.
    /// With `instant`, a cover that is ready replaces the label at once, without a fade.
    private func changeLabel(to artwork: Artwork?, instant: Bool = false) {
        labelArtwork = artwork
        labelRequest += 1
        let request = labelRequest
        guard let artwork else {
            if instant { setLabel(placeholderLabel, id: nil) } else { fadeLabel(to: placeholderLabel, id: nil) }
            return
        }
        if let ready = readyLabel(for: artwork.id) {
            if instant {
                setLabel(ready, id: ready === placeholderLabel ? nil : artwork.id)
            } else {
                fadeLabel(to: ready, artwork: artwork)
            }
            return
        }
        let load = loadLabel(artwork)
        Task {
            let texture = await load.value
            guard request == labelRequest else { return }
            fadeLabel(to: texture, artwork: artwork)
        }
    }

    /// A cover that could not be loaded leaves the placeholder.
    private func fadeLabel(to texture: TextureResource, artwork: Artwork) {
        fadeLabel(to: texture, id: texture === placeholderLabel ? nil : artwork.id)
    }

    /// Builds label textures ahead of time, one at a time: the current track's cover, then the next and the
    /// previous one, so a track change only has to fade.
    private func prewarmLabels(for model: TurntableModel) {
        guard labelLoads.isEmpty else { return }
        let tracks = model.record?.tracks ?? []
        let neighbours = [model.currentTrack + 1, model.currentTrack - 1].filter(tracks.indices.contains)
        let wanted = [model.incomingArtwork, model.nowPlayingArtwork]
            + neighbours.map { tracks[$0].artwork ?? model.record?.artwork }
        for case let artwork? in wanted where !labelTextures.contains(where: { $0.id == artwork.id }) {
            _ = loadLabel(artwork)
            return
        }
    }

    /// The ready texture for an artwork id, marked as just used.
    private func readyLabel(for id: String) -> TextureResource? {
        guard let index = labelTextures.firstIndex(where: { $0.id == id }) else { return nil }
        let entry = labelTextures.remove(at: index)
        labelTextures.append(entry)
        return entry.texture
    }

    /// Builds the label texture for a cover and keeps it, or joins the build already running for it. The first
    /// texture comes from the quickest picture there is: the one already loaded for the search row or the player
    /// (no network), else a small fetch (`CoverStaging.previewPixels`). The sharp one is fetched after and swapped
    /// in smoothly, so a slow connection never holds the label back.
    private func loadLabel(_ artwork: Artwork) -> Task<TextureResource, Never> {
        if let running = labelLoads[artwork.id] { return running }
        let task = Task {
            let started = ContinuousClock.now
            let held = CoverPeek.shared.entry(id: artwork.id)
            var texture = placeholderLabel
            var source = "none"
            var builtPixels = 0
            if let held, let built = await labelTexture(from: held.image, size: min(held.pixels, Self.previewSize)) {
                texture = built
                source = "held"
                builtPixels = held.pixels
            } else if let first = CoverStaging.stages(sharp: Self.labelPixels, known: 0).first,
                      let image = await artwork.image(pixels: first),
                      let built = await labelTexture(from: image, size: first) {
                texture = built
                source = "network"
                builtPixels = first
            }
            Self.log.notice("label cover \(artwork.id, privacy: .public): \(source, privacy: .public) \(builtPixels) px ready after \(ContinuousClock.now - started, privacy: .public)")
            labelLoads[artwork.id] = nil
            labelTextures.removeAll { $0.id == artwork.id }
            labelTextures.append((artwork.id, texture))
            if labelTextures.count > Self.labelCacheSize { labelTextures.removeFirst() }
            if texture !== placeholderLabel { upgradeLabel(artwork, from: builtPixels, started: started) }
            return texture
        }
        labelLoads[artwork.id] = task
        return task
    }

    private static let log = Logger(subsystem: "com.amitka.recordplayer", category: "cover")
    /// The size of a label built from a cover that was already held.
    private static let previewSize = 1024

    /// Fetches the sharper covers after the first label is up, each swapped in with a short crossfade.
    private func upgradeLabel(_ artwork: Artwork, from known: Int, started: ContinuousClock.Instant) {
        let stages = CoverStaging.stages(sharp: Self.labelPixels, known: known)
        guard !stages.isEmpty else { return }
        Task {
            for size in stages {
                guard let image = await artwork.image(pixels: size),
                      let sharp = await labelTexture(from: image, size: size),
                      let index = labelTextures.firstIndex(where: { $0.id == artwork.id }) else { return }
                labelTextures[index].texture = sharp
                Self.log.notice("label cover \(artwork.id, privacy: .public): \(size) px after \(ContinuousClock.now - started, privacy: .public)")
                if labelFade != nil, incomingArtworkID == artwork.id {
                    incomingLabel.show(sharp)
                    incomingTexture = sharp
                } else if labelFade == nil, shownArtworkID == artwork.id {
                    fadeLabel(to: sharp, id: artwork.id)
                }
            }
        }
    }

    /// A label texture from a cover; the cropping runs away from the main actor.
    private func labelTexture(from cover: CGImage, size: Int) async -> TextureResource? {
        let image = await Task.detached { TurntableTextures.coverLabel(cover, size: size) }.value
        return try? await TextureResource(image: image, options: Self.labelTextureOptions)
    }

    /// Shows a label at once, dropping any fade in progress.
    private func setLabel(_ texture: TextureResource, id: String?) {
        label.show(texture)
        incomingLabel.entity.isEnabled = false
        incomingTexture = texture
        incomingArtworkID = id
        labelFade = nil
        shownArtworkID = id
    }

    private func fadeLabel(to texture: TextureResource, id: String?) {
        // A fade still running is cut short: its label becomes the printed one.
        if labelFade != nil {
            label.show(incomingTexture)
            shownArtworkID = incomingArtworkID
        }
        incomingLabel.show(texture)
        incomingLabel.entity.components.set(OpacityComponent(opacity: 0))
        incomingLabel.entity.isEnabled = true
        incomingTexture = texture
        incomingArtworkID = id
        labelFade = 0
    }

    private func advanceLabelFade(by dt: Float) {
        guard var fade = labelFade else { return }
        fade = min(1, fade + dt / Self.labelFadeTime)
        if fade < 1 {
            labelFade = fade
            incomingLabel.entity.components.set(OpacityComponent(opacity: fade * fade * (3 - 2 * fade)))
            return
        }
        label.show(incomingTexture)
        incomingLabel.entity.isEnabled = false
        labelFade = nil
        shownArtworkID = incomingArtworkID
    }

    /// The strobe lamp flashes many times a second, so the dots are seen where each flash catches them. A row
    /// whose dots advance exactly one spacing per flash stands still; the other rows creep. With the lamp off the
    /// dots simply turn with the platter.
    private func poseStrobeDots(deltaTime dt: Float) {
        strobeClock += Double(dt)
        let sinceFlash = strobeIsOn
            ? Float(strobeClock.truncatingRemainder(dividingBy: 1 / Double(spec.strobeFlashRate))) : 0
        let seen = platter.angle - platter.speed * sinceFlash
        for (row, ring) in zip(spec.strobeRows, strobeRings) {
            // A ring of dots looks the same after one spacing, so only the remainder is turned.
            let spacing = 2 * Float.pi / Float(row.count)
            ring.orientation = simd_quatf(angle: -seen.truncatingRemainder(dividingBy: spacing), axis: [0, 1, 0])
        }
    }

    private func buildStrobe() throws {
        // The model's own dots are one part and cannot creep row by row, so the rows are drawn here instead.
        root.findEntity(named: spec.strobeDotsPart)?.isEnabled = false
        let band = spec.strobeBand
        let slope = (band.inner.y - band.outer.y) / (band.outer.x - band.inner.x)
        for row in spec.strobeRows {
            let ring = ModelEntity(
                mesh: try TurntableMeshes.dotRing(
                    radius: row.radius, count: row.count, dotRadius: row.dotRadius, slope: slope
                ),
                materials: [material(theme.strobeDots)]
            )
            ring.position = [geometry.spindle.x, row.height + 0.00015, geometry.spindle.y]
            ring.components.set(ShadowOpt.none)
            root.addChild(ring)
            strobeRings.append(ring)
        }
    }

    /// The table mirrors the deck. The renderer cannot reflect objects, so a copy of the body stands upside down
    /// under the table. Only the plinth's sides and feet are ever seen in it, so the copy does not move.
    private func buildReflection() {
        #if DEBUG
        // `--no-mirror` (debug) leaves the reflected copy out, for measuring its cost.
        if CommandLine.arguments.contains("--no-mirror") { return }
        #endif
        let copy = deck.clone(recursive: true)
        trimToBody(copy)
        let mirror = Entity()
        mirror.scale = [1, -1, 1]
        mirror.position.y = 2 * spec.groundHeight
        mirror.addChild(copy)
        func prepare(_ entity: Entity) {
            entity.components.set(ShadowOpt.none)
            // Turning the copy upside down turns its faces inside out, so the other side of each is drawn.
            if let model = entity as? ModelEntity, let materials = model.model?.materials {
                model.model?.materials = materials.map { material in
                    guard var flipped = material as? PhysicallyBasedMaterial else { return material }
                    flipped.faceCulling = .front
                    return flipped
                }
            }
            entity.children.forEach(prepare)
        }
        prepare(mirror)
        root.addChild(mirror)
        mirrorCopy = copy
    }

    /// Takes out of the copy every part that sits wholly on top of the plinth and inside its outline: the platter,
    /// the arm, the buttons. Seen from above the table, the reflected plinth always hides them, so only the plinth's
    /// sides and feet are left to draw.
    private func trimToBody(_ copy: Entity) {
        let half = spec.plinthHalfSize
        let logger = Logger(subsystem: "com.amitka.recordplayer", category: "mirror")
        var removed = 0
        func sitsOnTop(_ entity: Entity) -> Bool {
            let bounds = entity.visualBounds(recursive: true, relativeTo: root)
            guard !bounds.isEmpty else { return false }
            return bounds.min.y >= -0.0005
                && bounds.min.x >= -half.x && bounds.max.x <= half.x
                && bounds.min.z >= -half.y && bounds.max.z <= half.y
        }
        func trim(_ entity: Entity) {
            for child in Array(entity.children) {
                if sitsOnTop(child) {
                    child.removeFromParent()
                    removed += 1
                } else {
                    trim(child)
                }
            }
        }
        trim(copy)
        logger.notice("mirror: left out \(removed, privacy: .public) parts that sit on the plinth")
    }

    private func poseArm() {
        arm.setPosition([geometry.pivot.x, spec.armPlayingHeight + lift * spec.armLiftTravel, geometry.pivot.y], relativeTo: root)
        let yaw = simd_quatf(angle: geometry.yaw(swing: currentSwing), axis: [0, 1, 0])
        arm.setOrientation(yaw * armBase, relativeTo: root)
    }

    // MARK: Building

    private func buildGround() {
        var metal = material(theme.surface.finish)
        metal.anisotropyLevel = .init(floatLiteral: theme.surface.brushed)
        // The table is partly see-through, so the upside-down copy of the deck under it shows as a reflection.
        // A see-through metal keeps its full shine, so the lamps and the studio still mirror in it.
        metal.blending = .transparent(opacity: .init(floatLiteral: 1 - theme.surface.mirror))
        ground = ModelEntity(mesh: .generatePlane(width: 8, depth: 8), materials: [metal])
        ground.position.y = spec.groundHeight
        ground.components.set(ShadowOpt.none)
        root.addChild(ground)
    }

    private func loadModel() async throws {
        guard let url = Bundle.main.url(forResource: spec.modelFile, withExtension: "usdz") else {
            throw TurntableSceneError.modelMissing
        }
        let model = try await Entity(contentsOf: url)
        root.addChild(model)
        deck = model

        func part(_ name: String) throws -> Entity {
            guard let entity = model.findEntity(named: name) else { throw TurntableSceneError.partMissing(name) }
            return entity
        }
        spinning = try part(spec.spinPart)
        arm = try part(spec.armPart)
        strobeLamp = try part(spec.strobeLampPart)
        for (control, shape) in spec.controls {
            let button = try part(shape.partName)
            buttons[control] = button
            buttonRest[control] = button.position(relativeTo: root)
        }
        spinBase = spinning.orientation(relativeTo: root)
        armBase = arm.orientation(relativeTo: root)
        record.position = [geometry.spindle.x, 0, geometry.spindle.y]
        root.addChild(record)

        strobeLight.components.set(PointLightComponent(
            color: NSColor(red: 0.25, green: 0.45, blue: 1, alpha: 1),
            intensity: theme.strobeLight,
            attenuationRadius: 0.15
        ))
        strobeLight.position = spec.strobeLightPosition
        root.addChild(strobeLight)
    }

    private func setStrobe(on: Bool) {
        strobeIsOn = on
        strobeLight.isEnabled = on
        var lamp = PhysicallyBasedMaterial()
        let blue = NSColor(red: 0.25, green: 0.45, blue: 1, alpha: 1)
        if on {
            lamp.baseColor = .init(tint: blue)
            lamp.emissiveColor = .init(color: blue)
            lamp.emissiveIntensity = 4
        } else {
            lamp.baseColor = .init(tint: NSColor(red: 0.03, green: 0.05, blue: 0.14, alpha: 1))
            lamp.roughness = 0.3
        }
        func apply(_ entity: Entity) {
            if let model = entity as? ModelEntity {
                model.model?.materials = Array(repeating: lamp, count: max(1, model.model?.materials.count ?? 1))
            }
            entity.children.forEach(apply)
        }
        apply(strobeLamp)
    }

    private func buildRecord() async throws {
        let radius = geometry.recordRadius
        let labelRadius = spec.labelRadius

        var edge = material(theme.vinyl)
        edge.roughness = .init(floatLiteral: theme.vinylSmooth)
        let body = ModelEntity(
            mesh: .generateCylinder(height: spec.recordTop - spec.platterTop, radius: radius), materials: [edge]
        )
        body.position.y = (spec.platterTop + spec.recordTop) / 2
        record.addChild(body)

        vinylSurface = ModelEntity(
            mesh: try TurntableMeshes.ring(inner: labelRadius * 0.9, outer: radius),
            materials: [try await vinylMaterial(trackStarts: drawnStarts)]
        )
        vinylSurface.position.y = spec.recordTop + 0.0002
        record.addChild(vinylSurface)

        label.show(placeholderLabel)
        label.entity.position.y = spec.recordTop + 0.0004
        record.addChild(label.entity)
        incomingLabel.entity.position.y = spec.recordTop + 0.0005
        incomingLabel.entity.components.set(ShadowOpt.none)
        incomingLabel.entity.isEnabled = false
        record.addChild(incomingLabel.entity)
    }

    /// The grooved surface for a record whose tracks start at `trackStarts`.
    private func vinylMaterial(trackStarts: [Float]) async throws -> PhysicallyBasedMaterial {
        let radius = geometry.recordRadius
        let leadIn = CGFloat(geometry.leadInRadius / radius)
        let leadOut = CGFloat(geometry.leadOutRadius / radius)
        let gaps = trackStarts.dropFirst().map { CGFloat($0) }
        let grooves = try await TextureResource(
            image: TurntableTextures.vinyl(
                base: theme.vinyl.white, leadInFraction: leadIn, leadOutFraction: leadOut, trackStarts: gaps
            ),
            options: .init(semantic: .color)
        )
        let roughness = try await TextureResource(
            image: TurntableTextures.vinylRoughness(
                grooves: CGFloat(theme.vinyl.roughness), smooth: CGFloat(theme.vinylSmooth),
                leadInFraction: leadIn, leadOutFraction: leadOut, trackStarts: gaps
            ),
            options: .init(semantic: .raw)
        )
        // The grooves run around the record, so they smear a lamp's reflection into a streak across them. The
        // streak comes from the lamps and the studio, so it stays put while the record turns and moves with the camera.
        var vinyl = PhysicallyBasedMaterial()
        vinyl.baseColor = .init(tint: .white, texture: .init(grooves))
        vinyl.roughness = .init(scale: 1, texture: .init(roughness))
        vinyl.metallic = 0.0
        vinyl.anisotropyLevel = .init(floatLiteral: theme.vinylStreak)
        return vinyl
    }

    private func buildLights() {
        let target = Self.keyTarget
        // A real lamp has a size, which is what makes shadow edges soft. A spot here is a point, so the key is
        // several spots spread over the lamp's face, each with its own shadow.
        let toDeck = simd_normalize(target - lighting.key.position)
        let across = simd_normalize(simd_cross(toDeck, [0, 1, 0]))
        let up = simd_cross(across, toDeck)
        var count = max(1, theme.keySamples)
        #if DEBUG
        // `--key-samples N` (debug) changes how many shadowed spots make the key, for measuring their cost.
        if let flag = CommandLine.arguments.firstIndex(of: "--key-samples"), CommandLine.arguments.count > flag + 1,
           let value = Int(CommandLine.arguments[flag + 1]) { count = max(1, value) }
        #endif
        for i in 0..<count {
            var offset = SIMD3<Float>.zero
            if i > 0 {
                let angle = Float(i - 1) / Float(count - 1) * 2 * .pi
                offset = (across * cos(angle) + up * sin(angle)) * keyLampSize
            }
            var lamp = lighting.key
            lamp.position += offset
            lamp.intensity /= Float(count)
            let entity = spot(lamp, at: target, shadow: true)
            root.addChild(entity)
            keyLamps.append((entity, offset))
        }
        rimLamp = spot(lighting.rim, at: rimTarget, shadow: false)
        root.addChild(rimLamp)
    }

    private static let keyTarget = SIMD3<Float>(0, 0, 0.02)
    private var rimTarget: SIMD3<Float> { [geometry.spindle.x, 0, geometry.spindle.y] }

    /// Points a spot built by `spot` at `lamp`'s position, colour and strength.
    private func aim(_ entity: Entity, as lamp: TurntableLighting.Lamp, at target: SIMD3<Float>) {
        guard var light = entity.components[SpotLightComponent.self] else { return }
        light.color = NSColor(
            red: CGFloat(lamp.color.x), green: CGFloat(lamp.color.y), blue: CGFloat(lamp.color.z), alpha: 1
        )
        light.intensity = lamp.intensity
        light.innerAngleInDegrees = lamp.innerAngle
        light.outerAngleInDegrees = lamp.outerAngle
        entity.components.set(light)
        entity.look(at: target, from: lamp.position, relativeTo: nil)
    }

    private func spot(_ lamp: TurntableLighting.Lamp, at target: SIMD3<Float>, shadow: Bool) -> Entity {
        let entity = Entity()
        entity.components.set(SpotLightComponent(
            color: NSColor(
                red: CGFloat(lamp.color.x), green: CGFloat(lamp.color.y), blue: CGFloat(lamp.color.z), alpha: 1
            ),
            intensity: lamp.intensity,
            innerAngleInDegrees: lamp.innerAngle,
            outerAngleInDegrees: lamp.outerAngle,
            attenuationRadius: 8
        ))
        if shadow { entity.components.set(SpotLightComponent.Shadow()) }
        entity.look(at: target, from: lamp.position, relativeTo: nil)
        return entity
    }

    private func applyEnvironment() async throws {
        // Read as floats, so lamps brighter than white keep their strength.
        guard let url = Bundle.main.url(forResource: theme.studio, withExtension: "hdr"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(
                  source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary
              ) else {
            throw TurntableSceneError.partMissing(theme.studio)
        }
        let environment = try await EnvironmentResource(
            equirectangular: TurntableTextures.turned(
                image, turn: theme.studioTurn, tilt: theme.studioTilt, lampLevel: theme.studioLampLevel
            )
        )
        func light(_ entity: Entity, strength: Float) {
            entity.components.set(ImageBasedLightComponent(
                source: .single(environment), intensityExponent: log2(max(strength, 0.001))
            ))
            root.addChild(entity)
        }
        light(studio, strength: lighting.environment)
        light(groundStudio, strength: lighting.environment * theme.surface.studio)
    }

    // MARK: Parts

    #if DEBUG
    /// The soft dark patch under the deck on a scanned floor, if there is one.
    private var contactShade: ModelEntity?

    /// Debug only: the grass test's lawn (GrassTest.swift), given with `--grass`.
    private(set) var grass: GrassLawn?

    /// Debug only: stands the deck in `lawn`. The metal table and the deck's mirrored copy leave the scene.
    func useGrass(_ lawn: GrassLawn) {
        ground.removeFromParent()
        mirrorCopy?.parent?.removeFromParent()
        root.addChild(lawn.root)
        grass = lawn
    }

    /// Debug only, for marketing stills: swaps the metal table for a matte stone slab `size` metres across,
    /// printed with `texture`. `mirror` is how faintly the deck still shows in it, 0...1.
    /// Takes the floor away, so a still shows the deck alone on a transparent background.
    func removeFloor() {
        ground.removeFromParent()
    }

    /// Debug only, for design test stills: stands the deck on a scanned surface `size` metres across. The maps repeat
    /// every `tile` metres. `mirror` (0...1) is how strongly the upside-down copy of the deck shows in it. The roughness
    /// map is scaled by `roughnessScale`; without a map `roughnessScale` is the roughness itself. The studio light stays
    /// on the floor only when `keepsStudioLight` is set, otherwise the lamps alone light it. `contact` (0...1) lays a soft
    /// dark patch under and around the plinth, the way the floor darkens in its shade; 0 leaves it out.
    func useScannedFloor(
        color: CGImage, normal: CGImage?, roughness: CGImage?, tile: Float, size: Float, mirror: Float,
        roughnessScale: Float, tint: NSColor, keepsStudioLight: Bool, contact: Float = 0, turn: Float = 0
    ) async throws {
        var surface = PhysicallyBasedMaterial()
        let colorMap = try await TextureResource(image: color, options: .init(semantic: .color))
        surface.baseColor = .init(tint: tint, texture: .init(colorMap))
        if let normal {
            let normalMap = try await TextureResource(image: normal, options: .init(semantic: .normal))
            surface.normal = .init(texture: .init(normalMap))
        }
        if let roughness {
            let roughnessMap = try await TextureResource(image: roughness, options: .init(semantic: .scalar))
            surface.roughness = .init(scale: roughnessScale, texture: .init(roughnessMap))
        } else {
            surface.roughness = .init(floatLiteral: roughnessScale)
        }
        surface.metallic = .init(floatLiteral: 0)
        let repeats = size / tile
        // `turn` (degrees) turns the maps on the floor, so a grain can run the other way.
        surface.textureCoordinateTransform = .init(scale: [repeats, repeats], rotation: turn * .pi / 180)
        if mirror > 0 {
            surface.blending = .transparent(opacity: .init(floatLiteral: 1 - mirror))
        }
        ground.model = ModelComponent(mesh: .generatePlane(width: size, depth: size), materials: [surface])
        if !keepsStudioLight {
            ground.components.remove(ImageBasedLightReceiverComponent.self)
        }
        contactShade?.removeFromParent()
        contactShade = nil
        guard contact > 0 else { return }
        let fade: Float = 0.06
        let half = spec.plinthHalfSize
        let width = half.x * 2 + fade * 2 * 2, depth = half.y * 2 + fade * 2 * 2
        let alpha = try await TextureResource(
            image: Self.contactMap(width: width, depth: depth, half: half, fade: fade, strength: contact),
            options: .init(semantic: .color)
        )
        var shade = UnlitMaterial(color: .white)
        shade.color = .init(tint: .white, texture: .init(alpha))
        shade.blending = .transparent(opacity: .init(floatLiteral: 1))
        let plane = ModelEntity(mesh: .generatePlane(width: width, depth: depth), materials: [shade])
        plane.position.y = spec.groundHeight + 0.0004
        plane.components.set(ShadowOpt.none)
        // The shade always draws after the floor, whether the floor is opaque or see-through.
        let group = ModelSortGroup(depthPass: nil)
        ground.components.set(ModelSortGroupComponent(group: group, order: 0))
        plane.components.set(ModelSortGroupComponent(group: group, order: 1))
        root.addChild(plane)
        contactShade = plane
    }

    /// The darkening under the plinth as a black picture whose alpha is the darkness: `strength` under the plinth's footprint, easing to 0
    /// over `fade` metres outside its rounded edge.
    private static func contactMap(width: Float, depth: Float, half: SIMD2<Float>, fade: Float, strength: Float) -> CGImage {
        let w = 512, h = max(1, Int((512 * depth / width).rounded()))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let radius: Float = 0.025
        let inner = SIMD2<Float>(half.x - radius, half.y - radius)
        for y in 0..<h {
            for x in 0..<w {
                let p = SIMD2<Float>((Float(x) + 0.5) / Float(w) - 0.5, (Float(y) + 0.5) / Float(h) - 0.5)
                    * SIMD2<Float>(width, depth)
                let q = SIMD2<Float>(abs(p.x) - inner.x, abs(p.y) - inner.y)
                let outside = SIMD2<Float>(max(q.x, 0), max(q.y, 0))
                let distance = (outside.x * outside.x + outside.y * outside.y).squareRoot() + min(max(q.x, q.y), 0) - radius
                // Already easing off at the edge, so the plinth's rim leaves no hard step.
                let t = min(max((distance + 0.03) / (fade + 0.03), 0), 1)
                let falloff = 1 - t * t * (3 - 2 * t)
                pixels[(y * w + x) * 4 + 3] = UInt8(min(max(strength * falloff, 0), 1) * 255)
            }
        }
        let data = Data(pixels) as CFData
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )!
    }

    /// Debug only: a plain matte floor of one colour, `size` metres across. It takes the same light as the stone and
    /// scanned floors, and `contact` (0...1) lays the soft dark patch under the plinth, 0 leaves it out.
    func useFlatFloor(color: NSColor, size: Float, contact: Float, keepsStudioLight: Bool) async throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let canvas = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw CocoaError(.featureUnsupported) }
        canvas.setFillColor(color.usingColorSpace(.sRGB)?.cgColor ?? color.cgColor)
        canvas.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        guard let image = canvas.makeImage() else { throw CocoaError(.featureUnsupported) }
        try await useScannedFloor(
            color: image, normal: nil, roughness: nil, tile: size, size: size, mirror: 0, roughnessScale: 1,
            tint: .white, keepsStudioLight: keepsStudioLight, contact: contact
        )
    }

    /// Debug only: hides the deck, the record, the arm, the reflected copy and the contact shade, leaving the floor.
    func hideDeck() {
        deck.isEnabled = false
        // The update loop switches the record on and off by itself, so it leaves the scene instead.
        record.removeFromParent()
        strobeRings.forEach { $0.isEnabled = false }
        mirrorCopy?.parent?.isEnabled = false
        contactShade?.isEnabled = false
    }

    /// Debug only: puts the camera on `pose` for the view it shows, through the same fitting as the app, and keeps it
    /// there while frames run.
    func usePose(_ pose: CameraPose) {
        adjustedPoses[cameraView] = pose
    }

    /// Debug only: the camera's position, axes (right, up, forward) and target in the world, as it is placed now.
    var cameraAxes: (position: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
        let m = camera.transformMatrix(relativeTo: nil)
        func axis(_ column: SIMD4<Float>) -> SIMD3<Float> { simd_normalize(SIMD3(column.x, column.y, column.z)) }
        return (camera.position(relativeTo: nil), axis(m.columns.0), axis(m.columns.1), -axis(m.columns.2))
    }

    /// The ground's height in the world.
    var groundHeight: Float { spec.groundHeight }

    /// Debug only: switches off the key lamps and the rim and lights the scene with one sun instead. `toSun` points
    /// from the deck toward the sun, in world axes. The sun casts a shadow that reaches `reach` metres.
    func useSun(toSun: SIMD3<Float>, intensity: Float, color: NSColor, reach: Float = 12, bias: Float = 0.5) {
        keyLamps.forEach { $0.entity.removeFromParent() }
        rimLamp.removeFromParent()
        let sun = Entity()
        sun.components.set(DirectionalLightComponent(color: color, intensity: intensity, isRealWorldProxy: false))
        sun.components.set(DirectionalLightComponent.Shadow(maximumDistance: reach, depthBias: bias))
        // A directional light shines along its own -z, so it looks from the sun at the deck.
        sun.look(at: [0, 0, 0], from: simd_normalize(toSun) * 4, relativeTo: nil)
        root.addChild(sun)
    }

    /// Debug only: replaces the studio on the deck and on the floor with an equirectangular image at `strength`. A
    /// positive `turn` (degrees) turns the image about the vertical axis clockwise seen from above: what was at the
    /// right (+x) moves toward the front camera (+z). Measured on renders, not derived.
    func useEnvironment(_ image: CGImage, strength: Float, turn: Float) async throws {
        let width = min(max(image.width, 512), 2048) / 2 * 2
        let environment = try await EnvironmentResource(
            equirectangular: TurntableTextures.turned(image, turn: turn, tilt: 0, lampLevel: 1e-6, width: width)
        )
        for entity in [studio, groundStudio] {
            entity.components.set(ImageBasedLightComponent(
                source: .single(environment), intensityExponent: log2(max(strength, 0.001))
            ))
        }
    }

    func useStoneFloor(texture: CGImage, size: Float = 4, mirror: Float = 0.08) async throws {
        var stone = PhysicallyBasedMaterial()
        let resource = try await TextureResource(image: texture, options: .init(semantic: .color))
        stone.baseColor = .init(tint: NSColor(white: 1, alpha: 1), texture: .init(resource))
        stone.roughness = .init(floatLiteral: 0.62)
        stone.metallic = .init(floatLiteral: 0)
        stone.blending = .transparent(opacity: .init(floatLiteral: 1 - mirror))
        ground.model = ModelComponent(mesh: .generatePlane(width: size, depth: size), materials: [stone])
        // Lit by the lamps alone, so the light pools under the key and falls off into darkness.
        ground.components.remove(ImageBasedLightReceiverComponent.self)
    }
    #endif

    private func material(_ finish: TurntableTheme.Finish) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: NSColor(white: finish.white, alpha: 1))
        material.roughness = .init(floatLiteral: finish.roughness)
        material.metallic = .init(floatLiteral: finish.metallic)
        return material
    }
}

/// A record label: printed paper, lit and shadowed by the scene like everything else on the deck.
@MainActor
private final class LabelDisc {
    let entity: ModelEntity
    private let finish: TurntableTheme.Finish

    init(mesh: MeshResource, finish: TurntableTheme.Finish) {
        entity = ModelEntity(mesh: mesh)
        self.finish = finish
    }

    func show(_ texture: TextureResource) {
        var print = PhysicallyBasedMaterial()
        print.baseColor = .init(tint: NSColor(white: finish.white, alpha: 1), texture: .init(texture))
        print.roughness = .init(floatLiteral: finish.roughness)
        print.metallic = .init(floatLiteral: finish.metallic)
        // Matte paper: no sheen of the studio on top, which greyed the cover's darks and paled its colours.
        print.specular = .init(floatLiteral: 0)
        entity.model?.materials = [print]
    }
}

private enum ShadowOpt {
    /// Overlays that must not cast a shadow.
    static var none: DynamicLightShadowComponent { DynamicLightShadowComponent(castsShadow: false) }
}