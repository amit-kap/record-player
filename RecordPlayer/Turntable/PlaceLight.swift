import AppKit
import RealityKit
import TurntableCore

/// The light a place outdoors throws on the deck: a low sun that casts the deck's own shadows, and everything around
/// as a picture of light.
@MainActor
final class PlaceLight {
    struct Sun {
        /// From the deck toward the sun, and how wide its light comes from.
        var toward: SIMD3<Float>
        var halfAngle: Float
        var strength: Float
        var colour: NSColor
        /// The sun's width comes from this many lamps around its middle.
        var spots = 4
        var distance: Float = 6
    }

    let surroundings = Entity()
    /// The surroundings with the plinth over them, for the feet.
    private let understorey = Entity()
    private let sun: Sun
    private let skyStrength: Float
    private let understoreyShare: Float
    private let understoreyTop: Float
    private var lamps: [Entity] = []

    /// The light for the skin on the deck, 1 being the place as it is.
    private(set) var gain: Float = 1
    /// How much of the sun reaches the deck right now, 1 being usual.
    var sunShare: Float = 1 { didSet { if sunShare != oldValue { lightSun() } } }

    /// `ground` is the height of what the deck stands on: what lies wholly in the lower half of the way down to it
    /// has the plinth over it, and takes `understoreyShare` of the sky.
    init(sun: Sun, skyStrength: Float, understoreyShare: Float, ground: Float) {
        self.sun = sun
        self.skyStrength = skyStrength
        self.understoreyShare = understoreyShare
        understoreyTop = ground / 2
    }

    /// Hangs the light in the place. `sky` is all that the deck sees around it, but for the sun.
    func stand(in root: Entity, sky: CGImage) async throws {
        let toward = simd_normalize(sun.toward)
        let across = simd_normalize(simd_cross(toward, [0, 1, 0])), up = simd_cross(across, toward)
        let radius = sun.distance * tan(sun.halfAngle)
        for i in 0..<sun.spots {
            var offset = SIMD3<Float>.zero
            if i > 0 {
                let angle = Float(i - 1) / Float(sun.spots - 1) * 2 * .pi
                offset = (across * cos(angle) + up * sin(angle)) * radius
            }
            let lamp = Entity()
            lamp.components.set(SpotLightComponent(
                color: sun.colour, intensity: 0, innerAngleInDegrees: 5, outerAngleInDegrees: 6.5,
                attenuationRadius: sun.distance * 2
            ))
            lamp.components.set(SpotLightComponent.Shadow())
            lamp.look(at: .zero, from: toward * sun.distance + offset, relativeTo: nil)
            root.addChild(lamp)
            lamps.append(lamp)
        }
        let light = try await EnvironmentResource(equirectangular: sky)
        for entity in [surroundings, understorey] {
            entity.components.set(ImageBasedLightComponent(source: .single(light)))
            root.addChild(entity)
        }
    }

    func light(forPartReaching top: Float) -> Entity { top < understoreyTop ? understorey : surroundings }

    func show(_ skin: TurntableSkin, from: TurntableSkin?, progress: Float) {
        let before = from?.lightGain ?? skin.lightGain
        gain = before + (skin.lightGain - before) * progress
        lightSun()
        for (light, share) in [(surroundings, Float(1)), (understorey, understoreyShare)] {
            guard var sky = light.components[ImageBasedLightComponent.self] else { continue }
            sky.intensityExponent = log2(skyStrength * share * gain)
            light.components.set(sky)
        }
    }

    private func lightSun() {
        for lamp in lamps {
            guard var light = lamp.components[SpotLightComponent.self] else { continue }
            light.intensity = sun.strength * gain * sunShare / Float(lamps.count)
            lamp.components.set(light)
        }
    }

    /// A picture of light, `halves` three to a pixel.
    nonisolated static func picture(of halves: [UInt16], width: Int, height: Int) throws -> CGImage {
        let values = HalfFloats.floats(halves)
        let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        guard values.count == width * height * 3, let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: width * 16,
            space: space, bitmapInfo: info
        ) else { throw PlacePackFailure.bad("cannot make a picture") }
        let pixels = canvas.data!.bindMemory(to: SIMD4<Float>.self, capacity: width * height)
        for i in 0..<(width * height) {
            pixels[i] = SIMD4(values[i * 3], values[i * 3 + 1], values[i * 3 + 2], 1)
        }
        guard let image = canvas.makeImage() else { throw PlacePackFailure.bad("cannot make a picture") }
        return image
    }
}
