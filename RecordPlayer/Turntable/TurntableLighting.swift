import simd

/// Where the lamps stand and how bright the room is: a choice of its own, apart from the theme, so any theme takes
/// any lighting. The lamp count and the shadow cost are the same in all of them; only positions, brightness and
/// colour differ, so changing one is a fade.
struct TurntableLighting: Sendable, Identifiable, Equatable {
    /// Saved as the user's choice, so it never changes once shipped.
    let id: String
    let title: String

    /// A lamp: where it stands, how bright it is in lumen, its colour, and its cone in degrees.
    struct Lamp: Sendable, Equatable {
        var position: SIMD3<Float>
        var intensity: Float
        var color: SIMD3<Float>
        var innerAngle: Float
        var outerAngle: Float
    }

    /// The lamp that throws the shadows.
    var key: Lamp
    /// A light from behind that draws the far edges. It throws no shadow.
    var rim: Lamp
    /// Strength of the studio's light on the deck.
    var environment: Float

    /// A studio product shot: one warm key lamp from the front left, a cool rim lamp from behind.
    static let studio = TurntableLighting(
        id: "studio",
        title: "Studio",
        key: Lamp(position: [-0.75, 1.15, 0.45], intensity: 46000, color: [1.0, 0.93, 0.84], innerAngle: 16, outerAngle: 42),
        rim: Lamp(position: [0.7, 0.55, -1.0], intensity: 13000, color: [0.82, 0.90, 1.0], innerAngle: 20, outerAngle: 50),
        environment: 1.8
    )

    /// A lamp low at the side, amber, with the room dim around it.
    static let evening = TurntableLighting(
        id: "evening",
        title: "Evening",
        key: Lamp(position: [-1.0, 0.75, 0.5], intensity: 38000, color: [1.0, 0.72, 0.45], innerAngle: 18, outerAngle: 46),
        rim: Lamp(position: [0.7, 0.5, -1.0], intensity: 9000, color: [1.0, 0.62, 0.40], innerAngle: 20, outerAngle: 50),
        environment: 1.0
    )

    /// A broad, high, cool light and a bright room, like a window on an overcast day.
    static let daylight = TurntableLighting(
        id: "daylight",
        title: "Daylight",
        key: Lamp(position: [-0.5, 1.35, 0.6], intensity: 52000, color: [0.92, 0.96, 1.0], innerAngle: 22, outerAngle: 58),
        rim: Lamp(position: [0.7, 0.6, -1.0], intensity: 16000, color: [0.88, 0.94, 1.0], innerAngle: 20, outerAngle: 50),
        environment: 2.6
    )

    /// One tight spot from above and a dark room, so the deck is a pool of light.
    static let spotlight = TurntableLighting(
        id: "spotlight",
        title: "Spotlight",
        key: Lamp(position: [-0.35, 1.25, 0.25], intensity: 70000, color: [1.0, 0.95, 0.88], innerAngle: 9, outerAngle: 26),
        rim: Lamp(position: [0.7, 0.55, -1.0], intensity: 6000, color: [0.82, 0.90, 1.0], innerAngle: 20, outerAngle: 50),
        environment: 0.55
    )

    /// The lightings the user can pick, in the order the panel shows them.
    static let all: [TurntableLighting] = [.studio, .evening, .daylight, .spotlight]

    static func named(_ id: String?) -> TurntableLighting? { all.first { $0.id == id } }
}
