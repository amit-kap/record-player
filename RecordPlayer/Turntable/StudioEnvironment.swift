import AppKit
import ImageIO
import OSLog
import RealityKit
import TurntableCore

/// The studio: a polished dark table that mirrors the deck, a key lamp and a rim lamp, and the studio's own light.
@MainActor
final class StudioEnvironment: DeckEnvironment {
    let root = Entity()
    /// The studio the deck mirrors.
    let surroundings = Entity()
    var deckCopies: [Entity] { mirrorCopy.map { [$0] } ?? [] }

    private let spec: TurntableSpec
    private var geometry: TurntableGeometry { spec.geometry }
    /// The skin and lighting the studio was built for. A later one only fades the lamps and the studio's strength.
    private let skin: TurntableSkin
    private let lighting: TurntableLighting
    private var ground = ModelEntity()
    /// The dimmer studio that only the table mirrors.
    private let groundStudio = Entity()
    /// The upside-down copy of the deck that the table mirrors.
    private var mirrorCopy: Entity?
    /// The spots that make up the key lamp, each with its offset on the lamp's face, and the rim.
    private var keyLamps: [(entity: Entity, offset: SIMD3<Float>)] = []
    private var rimLamp = Entity()
    /// The spread the key's spots were placed at; each lighting's own `keySize` scales it.
    private let keyLampSize: Float = 0.07

    init(spec: TurntableSpec, skin: TurntableSkin, lighting: TurntableLighting) {
        self.spec = spec
        self.skin = skin
        self.lighting = lighting
        buildGround()
    }

    func stand(_ body: Entity) async throws {
        buildReflection(of: body)
        buildLights()
        try await loadStudio()
    }

    func show(
        _ to: TurntableSkin, lighting toLighting: TurntableLighting,
        from: (skin: TurntableSkin, lighting: TurntableLighting)?, progress t: Float
    ) {
        let from = t >= 1 ? nil : from
        let gainFrom = from?.skin.lightGain ?? to.lightGain
        let gain = gainFrom + (to.lightGain - gainFrom) * t
        let key = from.map { Self.mix($0.lighting.key, toLighting.key, t) } ?? toLighting.key
        let size = from.map { $0.lighting.keySize + (toLighting.keySize - $0.lighting.keySize) * t } ?? toLighting.keySize
        for (entity, offset) in keyLamps {
            var lamp = key
            lamp.position += offset * (size / keyLampSize)
            lamp.intensity *= gain / Float(keyLamps.count)
            aim(entity, as: lamp, at: Self.keyTarget)
        }
        var rim = from.map { Self.mix($0.lighting.rim, toLighting.rim, t) } ?? toLighting.rim
        rim.intensity *= gain
        aim(rimLamp, as: rim, at: rimTarget)
        let environment = (from.map { $0.lighting.environment + (toLighting.environment - $0.lighting.environment) * t }
            ?? toLighting.environment) * gain
        let tableStudio = from.map { $0.skin.surface.studio + (to.surface.studio - $0.skin.surface.studio) * t }
            ?? to.surface.studio
        setStrength(of: surroundings, environment)
        setStrength(of: groundStudio, environment * tableStudio)
    }

    // MARK: Table

    private func buildGround() {
        var metal = PhysicallyBasedMaterial(skin.surface.finish)
        metal.anisotropyLevel = .init(floatLiteral: skin.surface.brushed)
        // The table is partly see-through, so the upside-down copy of the deck under it shows as a reflection.
        // A see-through metal keeps its full shine, so the lamps and the studio still mirror in it.
        metal.blending = .transparent(opacity: .init(floatLiteral: 1 - skin.surface.mirror))
        ground = ModelEntity(mesh: .generatePlane(width: 8, depth: 8), materials: [metal])
        ground.position.y = spec.groundHeight
        ground.components.set(ShadowOpt.none)
        // The table mirrors a dimmer studio than the deck does.
        ground.components.set(ImageBasedLightReceiverComponent(imageBasedLight: groundStudio))
        root.addChild(ground)
    }

    /// The table mirrors the deck. The renderer cannot reflect objects, so a copy of the body stands upside down
    /// under the table. Only the plinth's sides and feet are ever seen in it, so the copy does not move.
    private func buildReflection(of deck: Entity) {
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

    /// Takes out of the copy every part that sits on top of the plinth, or is sunk a few millimetres into it, and
    /// lies inside its outline: the platter, the arm, the buttons, the fader's tray. Seen from above the table, the
    /// reflected plinth always hides them, so only the plinth's sides and feet are left to draw.
    private func trimToBody(_ copy: Entity) {
        let half = spec.plinthHalfSize
        let logger = Logger(subsystem: "com.amitka.recordplayer", category: "mirror")
        var removed = 0
        func sitsOnTop(_ entity: Entity) -> Bool {
            let bounds = entity.visualBounds(recursive: true, relativeTo: root)
            guard !bounds.isEmpty else { return false }
            return bounds.min.y >= -0.006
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
        var kept: [String] = []
        func list(_ entity: Entity) {
            if entity is ModelEntity { kept.append(entity.name) }
            entity.children.forEach(list)
        }
        list(copy)
        logger.notice("mirror: left out \(removed, privacy: .public) parts that sit on the plinth, kept \(kept.joined(separator: " "), privacy: .public)")
    }

    // MARK: Lamps

    private func buildLights() {
        let target = Self.keyTarget
        // A real lamp has a size, which is what makes shadow edges soft. A spot here is a point, so the key is
        // several spots spread over the lamp's face, each with its own shadow.
        let toDeck = simd_normalize(target - lighting.key.position)
        let across = simd_normalize(simd_cross(toDeck, [0, 1, 0]))
        let up = simd_cross(across, toDeck)
        var count = max(1, skin.keySamples)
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

    // MARK: Studio light

    /// The studio's picture for `skin`, as a light.
    static func studioImage(for skin: TurntableSkin) async throws -> EnvironmentResource {
        guard let url = Bundle.main.url(forResource: skin.studio, withExtension: "hdr") else {
            throw TurntableSceneError.partMissing(skin.studio)
        }
        // Away from the main actor: the deck may be playing in another place meanwhile.
        let picture: CGImage? = await Task.detached(priority: .userInitiated) {
            // Read as floats, so lamps brighter than white keep their strength.
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(
                      source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary
                  ) else { return nil }
            return TurntableTextures.turned(
                image, turn: skin.studioTurn, tilt: skin.studioTilt, lampLevel: skin.studioLampLevel
            )
        }.value
        guard let picture else { throw TurntableSceneError.partMissing(skin.studio) }
        return try await EnvironmentResource(equirectangular: picture)
    }

    private func loadStudio() async throws {
        let environment = try await Self.studioImage(for: skin)
        func light(_ entity: Entity, strength: Float) {
            entity.components.set(ImageBasedLightComponent(
                source: .single(environment), intensityExponent: log2(max(strength, 0.001))
            ))
            root.addChild(entity)
        }
        light(surroundings, strength: lighting.environment)
        light(groundStudio, strength: lighting.environment * skin.surface.studio)
    }

    private func setStrength(of entity: Entity, _ strength: Float) {
        guard var light = entity.components[ImageBasedLightComponent.self] else { return }
        light.intensityExponent = log2(max(strength, 0.001))
        entity.components.set(light)
    }

    // MARK: Stills

    #if DEBUG
    /// Debug only: takes the floor away, so a still shows the deck alone on a transparent background.
    func removeFloor() {
        ground.removeFromParent()
    }

    /// Debug only, for marketing stills: swaps the metal table for a matte stone slab `size` metres across,
    /// printed with `texture`. `mirror` is how faintly the deck still shows in it, 0...1.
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
}
