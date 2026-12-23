import AppKit
import RealityKit
import TurntableCore

/// The place the deck stands in: its ground, its light and whatever moves there. The scene builds the deck and talks
/// to the place only through this, so a new place is a new type, not a change to the scene.
@MainActor
protocol DeckEnvironment: AnyObject {
    /// Everything the place adds to the scene.
    var root: Entity { get }
    /// The surroundings as a light. Every part of the deck takes it, and so does each part of the place that has
    /// not picked a light of its own.
    var surroundings: Entity { get }

    /// Builds the place: called once, before it is shown.
    func stand() async throws

    /// The light a part of the deck takes from the place, given how high the part reaches: `surroundings`, unless
    /// the place knows better.
    func light(forPartReaching top: Float) -> Entity

    /// Lights the place for `skin`, `progress` of the way from `from`: 0 is `from` alone, and 1 or no `from` is the
    /// new skin alone.
    func show(_ skin: TurntableSkin, from: TurntableSkin?, progress: Float)

    /// Tells the place where it is seen from, each time the camera moves.
    func look(from camera: SceneCamera)

    /// Moves the place on by `dt` seconds.
    func advance(by dt: Float)
    /// Whether the place may move by itself; false with Reduce Motion.
    var mayMove: Bool { get set }
    /// From now on the place keeps time by the wall clock, as the app needs: it rests between frames, and the
    /// place's movement must be where it would be had it never stopped. Without this it keeps time by its frames.
    func followWallClock()
    /// Whether the place moves right now. It is then drawn even while the deck rests.
    var isMoving: Bool { get }
    /// Seconds until the place next moves by itself; nil when it stays still.
    var untilNextMove: TimeInterval? { get }
}

/// The places the deck can stand in: the panel's themes, in the order it shows them. The first is the default. Each
/// name is saved as the user's choice, so it never changes once shipped.
enum DeckPlace: String, CaseIterable, Sendable {
    case studio
    case meadow
    case creek
    case lava

    var title: String {
        switch self {
        case .studio: "Studio"
        case .meadow: "Meadow"
        case .creek: "Shallow Creek"
        case .lava: "Lava Veins"
        }
    }

    /// The place a scene is built in when none is asked for. A debug build takes another with `--place <name>`.
    static var initial: DeckPlace { flagged ?? .studio }

    /// `--place <name>` (debug) starts in that place, whatever is saved.
    static var flagged: DeckPlace? {
        #if DEBUG
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--place"), arguments.count > flag + 1,
           let place = DeckPlace(rawValue: arguments[flag + 1]) { return place }
        #endif
        return nil
    }

    @MainActor
    func environment(spec: TurntableSpec, skin: TurntableSkin) async throws -> any DeckEnvironment {
        switch self {
        case .meadow: try await MeadowEnvironment(spec: spec, skin: skin)
        case .creek: try await CreekEnvironment(spec: spec, skin: skin)
        case .lava: try await LavaEnvironment(spec: spec, skin: skin)
        case .studio: StudioEnvironment(spec: spec, skin: skin)
        }
    }
}

/// A place where nothing moves and one light does for all of the deck needs none of these.
extension DeckEnvironment {
    func light(forPartReaching top: Float) -> Entity { surroundings }
    func look(from camera: SceneCamera) {}
    func advance(by dt: Float) {}
    var isMoving: Bool { false }
    var untilNextMove: TimeInterval? { nil }
    var mayMove: Bool {
        get { true }
        set {}
    }
    func followWallClock() {}
}

extension PhysicallyBasedMaterial {
    /// A plain surface with `finish`.
    init(_ finish: TurntableSkin.Finish) {
        self.init()
        baseColor = .init(tint: NSColor(white: finish.white, alpha: 1))
        roughness = .init(floatLiteral: finish.roughness)
        metallic = .init(floatLiteral: finish.metallic)
    }
}

enum ShadowOpt {
    /// Overlays that must not cast a shadow.
    static var none: DynamicLightShadowComponent { DynamicLightShadowComponent(castsShadow: false) }
}
