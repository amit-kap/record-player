import AppKit
import ImageIO
import RealityKit
import TurntableCore

/// The studio: the deck on a matte dark sweep that fades to black behind it, under one large soft light. Nothing in
/// it mirrors and nothing moves.
///
/// The sweep and the deck's shadow on it are one picture (`scripts/build-studio.sh`). The deck is lit by a sky drawn
/// here, which holds the light and a card that opens the deck's front, and by a few spots that stand where the light
/// does, for the shadows the arm and the controls throw on the deck.
@MainActor
final class StudioEnvironment: DeckEnvironment {
    let root = Entity()
    let surroundings = Entity()
    /// The sky as it reaches the feet, under the plinth.
    private let understorey = Entity()
    private let spec: TurntableSpec
    private let skin: TurntableSkin
    private var floor = ModelEntity()
    private var lamps: [Entity] = []

    /// Metres the floor's picture covers (`FLOOR` in Models/studio_floor.py). Past it, the picture's edge runs on.
    private static let floorSize: Float = 4
    private static let floorReach: Float = 16

    /// A soft-edged round light in the sky: where it stands, seen from the deck, its half width and the width of its
    /// edge, in degrees, and how bright it is.
    private struct Panel: Sendable {
        var azimuth: Float
        var elevation: Float
        var half: Float
        var edge: Float
        var level: Float
        var color = SIMD3<Float>(1, 1, 1)
    }

    private nonisolated static let lightColor = SIMD3<Float>(1.0, 0.985, 0.96)
    /// The large light, behind the deck's left shoulder and low enough that the record does not mirror it upward.
    private nonisolated static let light = Panel(azimuth: -104, elevation: 46, half: 16, edge: 16, level: 11, color: lightColor)
    /// A white card on the floor in front of the deck, out of the picture. Without it the deck's front is black.
    private nonisolated static let card = Panel(azimuth: 0, elevation: -26, half: 18, edge: 36, level: 1.1)
    /// The room's own light, from above and from below.
    private nonisolated static let roomAbove: Float = 0.12
    private nonisolated static let roomBelow: Float = 0.05
    /// How much of the sky reaches the feet.
    private static let understoreyShare: Float = 0.4

    /// The spots that stand where the light does: together `lampStrength`, spread over a face `lampSize` metres in
    /// radius, so the shadows they throw have soft edges.
    private static let lampCount = 7
    private static let lampStrength: Float = 6500
    private static let lampSize: Float = 0.30
    private static let lampDistance: Float = 1.5
    private static let lampElevation: Float = 54

    init(spec: TurntableSpec, skin: TurntableSkin) {
        self.spec = spec
        self.skin = skin
    }

    func stand() async throws {
        try await buildFloor()
        buildLamps()
        let picture = await Task.detached(priority: .userInitiated) { Self.sky() }.value
        let sky = try await EnvironmentResource(equirectangular: picture)
        for entity in [surroundings, understorey] {
            entity.components.set(ImageBasedLightComponent(source: .single(sky)))
            root.addChild(entity)
        }
        show(skin, from: nil, progress: 1)
    }

    /// The feet stand in the shadow under the plinth, so they take only a part of the sky.
    func light(forPartReaching top: Float) -> Entity {
        top < spec.groundHeight / 2 ? understorey : surroundings
    }

    /// The studio has one light; a skin only scales it, so a white deck keeps its shape. The floor stays as it is.
    func show(_ skin: TurntableSkin, from: TurntableSkin?, progress: Float) {
        let before = from?.lightGain ?? skin.lightGain
        let gain = before + (skin.lightGain - before) * progress
        for lamp in lamps {
            guard var light = lamp.components[SpotLightComponent.self] else { continue }
            light.intensity = Self.lampStrength * gain / Float(lamps.count)
            lamp.components.set(light)
        }
        for (entity, share) in [(surroundings, 1), (understorey, Self.understoreyShare)] {
            guard var light = entity.components[ImageBasedLightComponent.self] else { continue }
            light.intensityExponent = log2(share * gain)
            entity.components.set(light)
        }
    }

    // MARK: Floor

    private func buildFloor() async throws {
        guard let url = Bundle.main.url(forResource: "studio-floor", withExtension: "png") else {
            throw TurntableSceneError.partMissing("studio-floor")
        }
        // Away from the main actor: the deck may be playing in another place meanwhile.
        let picture: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(
                      source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                  ) else { return nil }
            // Tagged as P3 so its bytes reach the picture as they are (measured for the meadow's pictures).
            return image.copy(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!)
        }.value
        guard let picture else { throw TurntableSceneError.partMissing("studio-floor") }
        let texture = try await TextureResource(
            image: picture, options: .init(semantic: .color, compression: .none, mipmapsMode: .none)
        )
        let sampler = MTLSamplerDescriptor()
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.sAddressMode = .clampToEdge
        sampler.tAddressMode = .clampToEdge
        var sweep = UnlitMaterial(applyPostProcessToneMap: false)
        sweep.color = .init(tint: .white, texture: .init(texture, sampler: .init(sampler)))
        // The floor runs on past its picture, so its end is out of sight in a window of any shape.
        let repeats = Self.floorReach / Self.floorSize
        sweep.textureCoordinateTransform = .init(offset: SIMD2(repeating: (1 - repeats) / 2), scale: [repeats, repeats])
        floor = ModelEntity(mesh: .generatePlane(width: Self.floorReach, depth: Self.floorReach), materials: [sweep])
        floor.position.y = spec.groundHeight
        floor.components.set(ShadowOpt.none)
        root.addChild(floor)
    }

    // MARK: Light

    private func buildLamps() {
        let position = Self.direction(Self.light.azimuth, Self.lampElevation) * Self.lampDistance
        let toDeck = simd_normalize(-position)
        let across = simd_normalize(simd_cross(toDeck, [0, 1, 0])), up = simd_cross(across, toDeck)
        let color = NSColor(
            red: CGFloat(Self.lightColor.x), green: CGFloat(Self.lightColor.y), blue: CGFloat(Self.lightColor.z), alpha: 1
        )
        for i in 0..<Self.lampCount {
            var offset = SIMD3<Float>.zero
            if i > 0 {
                let angle = Float(i - 1) / Float(Self.lampCount - 1) * 2 * .pi
                offset = (across * cos(angle) + up * sin(angle)) * Self.lampSize
            }
            let lamp = Entity()
            lamp.components.set(SpotLightComponent(
                color: color, intensity: 0, innerAngleInDegrees: 16, outerAngleInDegrees: 40, attenuationRadius: 8
            ))
            lamp.components.set(SpotLightComponent.Shadow())
            lamp.look(at: .zero, from: position + offset, relativeTo: nil)
            root.addChild(lamp)
            lamps.append(lamp)
        }
    }

    /// Toward a point seen from the deck, in degrees: 0 is toward the viewer and 90 to the right; up is positive.
    private nonisolated static func direction(_ azimuth: Float, _ elevation: Float) -> SIMD3<Float> {
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        return [sin(a) * cos(e), sin(e), cos(a) * cos(e)]
    }

    private nonisolated static func smooth(_ t: Float) -> Float {
        let t = min(1, max(0, t))
        return t * t * (3 - 2 * t)
    }

    /// The studio around the deck as a 360 degree picture. The renderer puts its middle at -z (decision 104).
    private nonisolated static func sky() -> CGImage {
        let width = 512, height = 256
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: width * 16,
            space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: info
        )!
        let pixels = canvas.data!.bindMemory(to: SIMD4<Float>.self, capacity: width * height)
        let panels = [light, card].map { (toward: direction($0.azimuth, $0.elevation), panel: $0) }
        for y in 0..<height {
            let latitude = (0.5 - (Float(y) + 0.5) / Float(height)) * .pi
            for x in 0..<width {
                let longitude = ((Float(x) + 0.5) / Float(width) - 0.5) * 2 * .pi
                let looking = SIMD3<Float>(cos(latitude) * sin(longitude), sin(latitude), -cos(latitude) * cos(longitude))
                var color = SIMD3<Float>(repeating: roomBelow + (roomAbove - roomBelow) * smooth(looking.y * 2 + 0.5))
                for (toward, panel) in panels {
                    let away = acos(min(1, max(-1, simd_dot(looking, toward)))) * 180 / .pi
                    color += panel.color * panel.level * smooth((panel.half + panel.edge - away) / panel.edge)
                }
                pixels[y * width + x] = SIMD4(color, 1)
            }
        }
        return canvas.makeImage()!
    }

    // MARK: Stills

    #if DEBUG
    /// Debug only: takes the floor away, so a still shows the deck alone on a transparent background.
    func removeFloor() {
        floor.removeFromParent()
    }
    #endif
}
