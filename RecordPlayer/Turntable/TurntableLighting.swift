import simd

/// Where the studio's lamps stand and how bright its room is. There is one setup: the user picks a theme and a camera
/// view, and the light belongs to the place the deck stands in (Amit, 2026-12-16).
struct TurntableLighting: Sendable, Equatable {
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

    /// A clean product shot: a warm key from the front left, a cool rim from behind, a dim room so shadows carry
    /// the shape.
    static let studio = TurntableLighting(
        key: Lamp(position: [-0.75, 1.15, 0.45], intensity: 46000, color: [1.0, 0.93, 0.84], innerAngle: 16, outerAngle: 42),
        rim: Lamp(position: [0.7, 0.55, -1.0], intensity: 16000, color: [0.75, 0.86, 1.0], innerAngle: 20, outerAngle: 50),
        environment: 1.4
    )
}
