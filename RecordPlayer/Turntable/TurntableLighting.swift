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
    /// How wide the key lamp is, in metres: wide gives soft shadow edges, narrow gives crisp ones.
    var keySize: Float = 0.07

    // Each mood moves the lamps, not only their colour: the polished table shows a lamp as a glow where it
    // mirrors it, so where the lamps stand is what makes one lighting look unlike another (decision 95).

    /// A clean product shot: a warm key from the front left, a cool rim from behind, a dim room so shadows carry
    /// the shape.
    static let studio = TurntableLighting(
        id: "studio",
        title: "Studio",
        key: Lamp(position: [-0.75, 1.15, 0.45], intensity: 46000, color: [1.0, 0.93, 0.84], innerAngle: 16, outerAngle: 42),
        rim: Lamp(position: [0.7, 0.55, -1.0], intensity: 16000, color: [0.75, 0.86, 1.0], innerAngle: 20, outerAngle: 50),
        environment: 1.4
    )

    /// A low amber lamp from the left with long shadows, and blue dusk on the far edges and in the table.
    static let evening = TurntableLighting(
        id: "evening",
        title: "Evening",
        key: Lamp(position: [-1.1, 0.7, 0.1], intensity: 55000, color: [1.0, 0.64, 0.34], innerAngle: 20, outerAngle: 50),
        rim: Lamp(position: [0.8, 0.3, -0.9], intensity: 9000, color: [0.5, 0.62, 1.0], innerAngle: 20, outerAngle: 50),
        environment: 0.65
    )

    /// A big cool window at the back right, soft shadows falling toward the viewer, and a warm bounce from the front.
    static let daylight = TurntableLighting(
        id: "daylight",
        title: "Daylight",
        key: Lamp(position: [0.8, 1.2, -0.7], intensity: 50000, color: [0.93, 0.97, 1.0], innerAngle: 30, outerAngle: 65),
        rim: Lamp(position: [-0.6, 0.5, 1.0], intensity: 12000, color: [1.0, 0.9, 0.78], innerAngle: 20, outerAngle: 50),
        environment: 2.0,
        keySize: 0.16
    )

    /// A hard stage spot in a dark room: a crisp arm shadow and a thin cool edge. Off the vertical, so it does not
    /// blow out the record seen from the top.
    static let spotlight = TurntableLighting(
        id: "spotlight",
        title: "Spotlight",
        key: Lamp(position: [-0.4, 1.45, 0.45], intensity: 100000, color: [1.0, 0.95, 0.88], innerAngle: 8, outerAngle: 20),
        rim: Lamp(position: [0.6, 0.4, -1.0], intensity: 9000, color: [0.6, 0.75, 1.0], innerAngle: 20, outerAngle: 50),
        environment: 0.35,
        keySize: 0.03
    )

    /// The lightings the user can pick, in the order the panel shows them.
    static let all: [TurntableLighting] = [.studio, .evening, .daylight, .spotlight]

    static func named(_ id: String?) -> TurntableLighting? { all.first { $0.id == id } }
}
