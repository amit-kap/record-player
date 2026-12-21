import OSLog
import AppKit
import os
import RealityKit
import TurntableCore

enum TurntableSceneError: Error {
    case modelMissing
    case partMissing(String)
}

/// The 3D turntable: the body is loaded from `Turntable.usdz`; the record and camera are built in code. The place it
/// stands in, with its ground and light, is a `DeckEnvironment`.
/// Heights are metres above the top of the plinth.
@MainActor
final class TurntableScene {
    let root = Entity()
    let camera = PerspectiveCamera()

    /// The tonearm's swing as drawn right now. It trails the model's target.
    private(set) var currentSwing: Float

    private let spec: TurntableSpec
    private var geometry: TurntableGeometry { spec.geometry }
    private var skin: TurntableSkin
    private var lighting: TurntableLighting
    /// The skin and lighting being faded from, and how far the fade is, 0...1.
    private var skinChange: (from: TurntableSkin, fromLighting: TurntableLighting, progress: Float)?
    /// A change asked for while another fades: it starts when that one ends, which then hurries, so no fade is cut.
    private var queuedLook: (skin: TurntableSkin, lighting: TurntableLighting)?
    /// How long one skin takes to fade into the next, in seconds.
    private static let skinChangeTime: Float = 0.9
    /// The most a running fade takes once another change waits behind it.
    private static let hurriedChangeTime: Float = 0.2
    /// The parts of the deck that skins refinish, by name.
    private var skinnedParts: [String: [SkinnedPart]] = [:]

    /// A part a skin refinishes, with the materials it was loaded with. The overlay is a copy in the same place,
    /// drawn over the part while a new surface fades in, since one surface cannot be mixed into another.
    private struct SkinnedPart {
        let model: ModelEntity
        let original: [any Material]
        let overlay: ModelEntity
    }
    /// The skins' surface maps, by name, loaded with the scene so a skin change never waits for a file.
    private var surfaceMaps: [String: SurfaceMaps] = [:]

    private struct SurfaceMaps {
        var normal: TextureResource
        var roughness: TextureResource
        var color: TextureResource?
    }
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
    /// A place built and ready to be shown, with the skinned parts of the copies of the deck it draws.
    private struct Stand {
        let place: DeckPlace
        let environment: any DeckEnvironment
        var skinned: [String: [SkinnedPart]] = [:]
    }
    /// The place the deck stands in: its ground, its light and what moves there.
    private var here: Stand
    /// The place the deck is moving to, once it is built. Both are then in the scene, and each picture shows one.
    private var next: Stand?
    /// How far `next` has faded in, 0...1, before easing.
    private var placeProgress: Float = 0
    /// How many pictures of `next` have been asked for. The first ones are slow, so the fade waits for them.
    private var placePictures = 0
    private static let placeWarmUp = 4
    /// The place asked for last.
    private var wantedPlace: DeckPlace
    /// The next place being built, away from the frames.
    private var placeBuild: Task<Void, Never>?
    private var followsWallClock = false
    /// The deck's body as loaded.
    private var deck = Entity()
    /// An untouched copy of the body, for places that draw one of their own.
    private var unskinnedDeck = Entity()
    /// Every entity of the deck, with how high it reaches, which decides the light it takes from a place.
    private var litParts: [(entity: Entity, top: Float)] = []
    private var spinning = Entity()
    private var arm = Entity()
    private var platter = PlatterMotion()
    /// 0 = needle on the record, 1 = arm raised.
    private var lift: Float = 1
    /// 1 = the raised arm is laid down on its rest, 0 = held clear of it.
    private var parked: Float = 1
    /// How far the arm tips up from level right now, in radians; below zero on its rest.
    private var armPitch: Float { lift * spec.armLiftAngle * (1 - parked) - spec.armRestDroop * parked }
    /// How far its pivot is raised right now.
    private var armRise: Float { lift * spec.armLiftRise * (1 - parked) }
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
    /// Label images are this many pixels on a side: sharp in a large window, with mipmaps for the spin.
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
        spec: TurntableSpec, skin: TurntableSkin, lighting: TurntableLighting = .studio,
        place: DeckPlace = .initial, trackStarts: [Float], progress: @MainActor (Double) -> Void = { _ in }
    ) async throws {
        self.spec = spec
        self.skin = skin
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
        self.label = LabelDisc(mesh: labelMesh, finish: skin.label)
        self.incomingLabel = LabelDisc(mesh: labelMesh, finish: skin.label)
        self.wantedPlace = place
        self.here = Stand(place: place, environment: try await place.environment(spec: spec, skin: skin, lighting: lighting))

        progress(0.05)
        root.addChild(here.environment.root)
        try await loadModel()
        progress(0.45)
        try await buildRecord()
        progress(0.6)
        try buildStrobe()
        progress(0.65)
        unskinnedDeck = deck.clone(recursive: true)
        try await here.environment.stand(unskinnedDeck)
        try await loadSurfaces()
        progress(0.8)
        skinnedParts = collectSkinnedParts(in: [deck])
        here.skinned = collectSkinnedParts(in: here.environment.deckCopies)
        applyLook()

        camera.camera.fieldOfViewInDegrees = Self.verticalFOV * 180 / .pi
        camera.camera.near = 0.05
        camera.camera.far = 20
        root.addChild(camera)
        self.place(sceneCamera)
        collectLitParts()
        light(here.environment.root, by: here.environment)
        light(from: here.environment)
        setStrobe(on: false)
        poseArm()
    }

    // Loaded entities do not reliably inherit the image-based light, so every one is given its light.

    /// Lights a place's own parts with its surroundings, but for those it has given a light of their own.
    private func light(_ entity: Entity, by environment: any DeckEnvironment) {
        if !entity.components.has(ImageBasedLightReceiverComponent.self) {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: environment.surroundings))
        }
        for child in entity.children { light(child, by: environment) }
    }

    /// Lights the whole deck from a place.
    private func light(from environment: any DeckEnvironment) {
        for (entity, top) in litParts {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: environment.light(forPartReaching: top)))
        }
    }

    /// Everything in the scene that is not the place's.
    private func collectLitParts() {
        func collect(_ entity: Entity) {
            if entity === here.environment.root { return }
            // What is hidden right now, such as a skin's overlay, has no bounds.
            let bounds = entity.visualBounds(relativeTo: root)
            let top = entity.components.has(ModelComponent.self) && !bounds.isEmpty ? bounds.max.y : 0
            litParts.append((entity, top))
            entity.children.forEach(collect)
        }
        root.children.forEach(collect)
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

    private func fittedCamera() -> SceneCamera {
        SceneCamera.fitting(pose.framing, in: viewSize, verticalFOV: Self.verticalFOV)
    }

    private func place(_ placed: SceneCamera) {
        sceneCamera = placed
        camera.look(at: placed.target, from: placed.position, upVector: placed.up, relativeTo: nil)
    }

    private func advanceViewChange(by dt: Float) {
        guard var change = viewChange else { return }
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

    // MARK: Place

    /// Which of two places a picture shows while the deck moves from one to the other.
    enum PlaceSide { case leaving, arriving }

    /// How far the arriving place has faded in, 0...1; nil while there is one place to draw.
    var placeFade: Float? {
        next == nil ? nil : placeProgress * placeProgress * (3 - 2 * placeProgress)
    }

    /// Moves the deck to another place. The place is built away from the frames, so the deck keeps playing in the old
    /// one, and then the picture crossfades. A pick made meanwhile waits its turn, so no fade is cut.
    func show(_ place: DeckPlace) {
        wantedPlace = place
        startPlaceChange()
    }

    private func startPlaceChange() {
        guard placeBuild == nil, next == nil, wantedPlace != here.place else { return }
        let place = wantedPlace
        placeBuild = Task {
            let started = ContinuousClock.now
            do {
                let environment = try await place.environment(spec: spec, skin: skin, lighting: lighting)
                try await environment.stand(unskinnedDeck)
                placeBuild = nil
                // Picked again while it was being built.
                guard place == wantedPlace else { return startPlaceChange() }
                environment.mayMove = here.environment.mayMove
                if followsWallClock { environment.followWallClock() }
                light(environment.root, by: environment)
                environment.root.isEnabled = false
                root.addChild(environment.root)
                next = Stand(place: place, environment: environment, skinned: collectSkinnedParts(in: environment.deckCopies))
                placeProgress = 0
                placePictures = 0
                applyLook()
                Self.log.notice("place \(place.rawValue, privacy: .public): built in \(ContinuousClock.now - started, privacy: .public)")
            } catch {
                // The deck stays where it is.
                placeBuild = nil
                wantedPlace = here.place
                Self.log.error("place \(place.rawValue, privacy: .public): \(error, privacy: .public)")
            }
        }
    }

    /// Sets the scene for a picture of one of the two places. Only needed while `placeFade` is not nil.
    func setScene(for side: PlaceSide) {
        guard let next else { return }
        let shown = side == .leaving ? here : next, hidden = side == .leaving ? next : here
        hidden.environment.root.isEnabled = false
        shown.environment.root.isEnabled = true
        light(from: shown.environment)
        if side == .arriving { placePictures += 1 }
    }

    private func advancePlaceChange(by dt: Float) {
        // Without a window nothing draws the new place, so nothing is waited for.
        guard let next, placePictures >= Self.placeWarmUp || !isDrawn else { return }
        placeProgress = min(1, placeProgress + dt / Self.skinChangeTime)
        guard placeProgress >= 1 else { return }
        here.environment.root.removeFromParent()
        here = next
        self.next = nil
        here.environment.root.isEnabled = true
        light(from: here.environment)
        startPlaceChange()
    }

    /// Whether the scene's pictures reach a window. The view sets it false while the window cannot be seen.
    var isDrawn = true

    // MARK: Skin

    /// Changes the skin or the lighting: a fade of the deck's finishes and of the light of the place it stands in.
    /// The record and the strobe dots stay as the scene was built, so they stay the same. The fade is the same with
    /// Reduce Motion: it is a crossfade of colour and light, not a movement.
    func show(_ newSkin: TurntableSkin, lighting newLighting: TurntableLighting, animated: Bool = true) {
        if animated, skinChange != nil {
            // Cutting the running fade would jump back to where it started, so the new look waits its turn.
            queuedLook = (newSkin, newLighting)
            return
        }
        queuedLook = nil
        guard newSkin != skin || newLighting != lighting else { return }
        let old = (skin, lighting)
        skinChange = animated ? (old.0, old.1, 0) : nil
        skin = newSkin
        lighting = newLighting
        if !animated { applyLook() }
    }

    /// Shows the look as it is right now, part way through a fade or whole.
    private func applyLook() {
        let t = skinChange?.progress ?? 1
        applyLook(from: skinChange?.from, fromLighting: skinChange?.fromLighting, progress: t * t * (3 - 2 * t))
    }

    private func advanceSkinChange(by dt: Float) {
        guard var change = skinChange else { return }
        let time = queuedLook == nil ? Self.skinChangeTime : Self.hurriedChangeTime
        change.progress = min(1, change.progress + dt / time)
        skinChange = change
        applyLook()
        if change.progress >= 1 { skinChange = nil }
        if skinChange == nil, let next = queuedLook {
            queuedLook = nil
            show(next.skin, lighting: next.lighting)
        }
    }

    private func loadSurfaces() async throws {
        var seen = Set<String>()
        for texture in TurntableSkin.all.flatMap(\.textures.values) where seen.insert(texture.name).inserted {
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

    /// The parts that skins refinish in `copies` of the deck, each given its overlay.
    private func collectSkinnedParts(in copies: [Entity]) -> [String: [SkinnedPart]] {
        var parts: [String: [SkinnedPart]] = [:]
        let names = Set(TurntableSkin.all.flatMap { Array($0.parts.keys) + Array($0.textures.keys) })
        for name in names {
            for copy in copies {
                guard let part = copy.findEntity(named: name) else { continue }
                func collect(_ entity: Entity) {
                    if let model = entity as? ModelEntity, let materials = model.model?.materials {
                        let overlay = ModelEntity()
                        overlay.name = Self.overlayName
                        overlay.model = model.model
                        overlay.components.set(ShadowOpt.none)
                        overlay.isEnabled = false
                        model.addChild(overlay)
                        parts[name, default: []].append(SkinnedPart(model: model, original: materials, overlay: overlay))
                    }
                    entity.children.filter { $0.name != Self.overlayName }.forEach(collect)
                }
                collect(part)
            }
        }
        return parts
    }

    /// Shows the look part way from `from` to the current skin; nil or 1 is the current skin alone.
    private func applyLook(from: TurntableSkin?, fromLighting: TurntableLighting?, progress t: Float) {
        let to = skin, toLighting = lighting
        let from = t >= 1 ? nil : from
        let fromLighting = t >= 1 ? nil : fromLighting
        for (name, copies) in [skinnedParts, here.skinned, next?.skinned ?? [:]].joined() {
            let source = from?.parts[name], target = to.parts[name]
            let oldSurface = from?.textures[name], newSurface = to.textures[name]
            for part in copies {
                let (model, original, overlay) = (part.model, part.original, part.overlay)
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
        let before = from.flatMap { skin in fromLighting.map { (skin: skin, lighting: $0) } }
        for environment in environments { environment.show(to, lighting: toLighting, from: before, progress: t) }
    }

    private static let overlayName = "overlay"

    /// `original` refinished part way from `a` to `b`, with `surface` laid on it; see-through at `opacity`.
    private func finished(
        _ original: [any Material], _ a: TurntableSkin.PartFinish?, _ b: TurntableSkin.PartFinish?, _ t: Float,
        _ surface: TurntableSkin.PartTexture?, opacity: Float? = nil
    ) -> [any Material] {
        let maps = surface.flatMap { surfaceMaps[$0.name] }
        guard a != nil || b != nil || maps != nil || opacity != nil else { return original }
        return original.map { material in
            guard var refinished = material as? PhysicallyBasedMaterial else { return material }
            let own = (refinished.baseColor.tint, refinished.roughness.scale, refinished.metallic.scale, refinished.specular.scale)
            let a = a.map(Self.look) ?? own
            let b = b.map(Self.look) ?? own
            refinished.baseColor.tint = a.0.blended(withFraction: CGFloat(t), of: b.0) ?? b.0
            refinished.roughness.scale = a.1 + (b.1 - a.1) * t
            refinished.metallic.scale = a.2 + (b.2 - a.2) * t
            refinished.specular.scale = a.3 + (b.3 - a.3) * t
            if let surface, let maps {
                refinished.normal = .init(texture: .init(maps.normal))
                refinished.roughness = .init(
                    scale: refinished.roughness.scale / TurntableSkin.PartTexture.roughnessMedian,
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

    private static func look(_ finish: TurntableSkin.PartFinish) -> (NSColor, Float, Float, Float) {
        let c = finish.color
        return (NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1), finish.roughness, finish.metallic, finish.specular)
    }

    // MARK: Frame updates

    func update(deltaTime: Float, model: TurntableModel) {
        let dt = min(deltaTime, 0.1)

        // The arm rises off its rest before it swings, so the tube does not pass through the rest's side.
        parked += (parkedTarget(for: model) - parked) * (1 - exp(-dt * 12))
        let isFree = 1 - simd_smoothstep(0.05, 0.25, parked)
        let follow: Float = (model.isDragging ? 28 : 7) * (parkedTarget(for: model) == 1 ? 1 : isFree)
        currentSwing += (model.targetSwing - currentSwing) * (1 - exp(-dt * follow))

        let arrived = abs(model.targetSwing - currentSwing) < 0.004
        let liftTarget: Float = (model.isNeedleDown && arrived && !model.isCueing) ? 0 : 1
        lift += (liftTarget - lift) * (1 - exp(-dt * 9))
        poseArm()
        advanceViewChange(by: dt)
        advanceSkinChange(by: dt)
        advancePlaceChange(by: dt)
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
        for environment in environments { environment.advance(by: dt) }
    }

    /// The place the deck stands in, and the one it is moving to.
    private var environments: [any DeckEnvironment] { [here.environment] + (next.map { [$0.environment] } ?? []) }

    /// Whether the place the deck stands in moves right now. It is then drawn even while the deck rests.
    var placeIsMoving: Bool { environments.contains(where: \.isMoving) }
    /// Seconds until the place next moves by itself; nil when it stays still.
    var untilPlaceMoves: TimeInterval? { here.environment.untilNextMove }
    /// Whether the place may move by itself. The view sets it false with Reduce Motion.
    var placeMayMove: Bool {
        get { here.environment.mayMove }
        set { for environment in environments where environment.mayMove != newValue { environment.mayMove = newValue } }
    }
    /// The app's window calls this once: the place then keeps time by the wall clock, through the app's rests.
    func placeFollowsWallClock() {
        followsWallClock = true
        environments.forEach { $0.followWallClock() }
    }

    /// Nothing is moving and nothing is waiting to: the next frame would be the same picture.
    func isAtRest(for model: TurntableModel) -> Bool {
        guard !model.wantsSpin, !model.isDragging, model.change == nil, platter.speed == 0 else { return false }
        guard placeBuild == nil, next == nil else { return false }
        guard viewChange == nil, skinChange == nil, labelFade == nil, labelLoads.isEmpty, vinylBuild == nil
        else { return false }
        let arrived = abs(model.targetSwing - currentSwing) < 0.0002
        let liftTarget: Float = model.isNeedleDown && arrived && !model.isCueing ? 0 : 1
        guard arrived, abs(liftTarget - lift) < 0.002, abs(parkedTarget(for: model) - parked) < 0.002
        else { return false }
        return buttons.keys.allSatisfy { control in
            abs((model.pressedControl == control ? 1 : 0) - (buttonTravel[control] ?? 0)) < 0.01
        }
    }

    /// Whether the only thing moving is the record turning at full speed, with the needle riding it. Nothing then
    /// moves fast, so the deck can be drawn less often.
    func isOnlySpinning(for model: TurntableModel) -> Bool {
        guard !model.isDragging, model.change == nil, model.pressedControl == nil, next == nil else { return false }
        guard abs(platter.speed - PlatterMotion.fullSpeed) < 0.001 * PlatterMotion.fullSpeed else { return false }
        guard viewChange == nil, skinChange == nil, labelFade == nil, labelLoads.isEmpty, vinylBuild == nil
        else { return false }
        let liftTarget: Float = model.isNeedleDown && !model.isCueing ? 0 : 1
        guard abs(model.targetSwing - currentSwing) < 0.002, abs(liftTarget - lift) < 0.002,
              abs(parkedTarget(for: model) - parked) < 0.002 else { return false }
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
        deck.findEntity(named: spec.strobeDotsPart)?.isEnabled = false
        let band = spec.strobeBand
        let slope = (band.inner.y - band.outer.y) / (band.outer.x - band.inner.x)
        for row in spec.strobeRows {
            let ring = ModelEntity(
                mesh: try TurntableMeshes.dotRing(
                    radius: row.radius, count: row.count, dotRadius: row.dotRadius, slope: slope
                ),
                materials: [PhysicallyBasedMaterial(skin.strobeDots)]
            )
            ring.position = [geometry.spindle.x, row.height + 0.00015, geometry.spindle.y]
            ring.components.set(ShadowOpt.none)
            root.addChild(ring)
            strobeRings.append(ring)
        }
    }

    /// The arm lies down once it is home, and rises off its rest as soon as it is picked up or sent out.
    private func parkedTarget(for model: TurntableModel) -> Float {
        let goingHome = !model.isDragging && model.targetSwing > geometry.restSwing - 0.0005
        return goingHome && abs(model.targetSwing - currentSwing) < 0.008 ? 1 : 0
    }

    private func poseArm() {
        arm.setPosition([geometry.pivot.x, spec.armPlayingHeight + armRise, geometry.pivot.y], relativeTo: root)
        let yaw = simd_quatf(angle: geometry.yaw(swing: currentSwing), axis: [0, 1, 0])
        // The arm is modelled along +z, so turning it back about x tips its front up.
        let pitch = simd_quatf(angle: -armPitch, axis: [1, 0, 0])
        arm.setOrientation(yaw * pitch * armBase, relativeTo: root)
    }

    // MARK: Building

    /// Gives each material the mirror strength it was modelled with (see `TurntableSpec.specular`).
    private func applySpecular(to entity: Entity) {
        if let part = entity as? ModelEntity {
            part.model?.materials = (part.model?.materials ?? []).map { material in
                guard var finish = material as? PhysicallyBasedMaterial,
                      let specular = finish.name.flatMap({ spec.specular[$0] }) else { return material }
                finish.specular = .init(scale: specular)
                return finish
            }
        }
        entity.children.forEach(applySpecular)
    }

    private func loadModel() async throws {
        guard let url = Bundle.main.url(forResource: spec.modelFile, withExtension: "usdz") else {
            throw TurntableSceneError.modelMissing
        }
        let model = try await Entity(contentsOf: url)
        applySpecular(to: model)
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
            intensity: skin.strobeLight,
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
            // Set to nothing outright: a glow left unset keeps the lit lamp's, and the window stays blue.
            lamp.emissiveColor = .init(color: .black)
            lamp.emissiveIntensity = 0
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

        var edge = PhysicallyBasedMaterial(skin.vinyl)
        edge.roughness = .init(floatLiteral: skin.vinylSmooth)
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
                base: skin.vinyl.white, leadInFraction: leadIn, leadOutFraction: leadOut, trackStarts: gaps
            ),
            options: .init(semantic: .color)
        )
        let roughness = try await TextureResource(
            image: TurntableTextures.vinylRoughness(
                grooves: CGFloat(skin.vinyl.roughness), smooth: CGFloat(skin.vinylSmooth),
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
        vinyl.anisotropyLevel = .init(floatLiteral: skin.vinylStreak)
        return vinyl
    }

    #if DEBUG
    /// Debug only: the studio, for stills that change its floor.
    var studio: StudioEnvironment? { here.environment as? StudioEnvironment }
    #endif
}

/// A record label: printed paper, lit and shadowed by the scene like everything else on the deck.
@MainActor
private final class LabelDisc {
    let entity: ModelEntity
    private let finish: TurntableSkin.Finish

    init(mesh: MeshResource, finish: TurntableSkin.Finish) {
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
