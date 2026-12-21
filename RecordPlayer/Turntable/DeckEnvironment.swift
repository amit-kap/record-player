import AppKit
import RealityKit

/// The place the deck stands in: its ground, its light and whatever moves there. The scene builds the deck and talks
/// to the place only through this, so a new place is a new type, not a change to the scene.
@MainActor
protocol DeckEnvironment: AnyObject {
    /// Everything the place adds to the scene.
    var root: Entity { get }
    /// The surroundings as a light. Every part of the deck takes it, and so does each part of the place that has
    /// not picked a light of its own.
    var surroundings: Entity { get }
    /// Copies of the deck's body that the place draws, such as a reflection. Skins refinish them with the deck.
    var deckCopies: [Entity] { get }

    /// Builds what needs the deck: called once, before the place is shown. `body` is the deck as modelled, where it
    /// stands; the place may copy it but does not change it.
    func stand(_ body: Entity) async throws

    /// The light a part of the deck takes from the place, given how high the part reaches: `surroundings`, unless
    /// the place knows better.
    func light(forPartReaching top: Float) -> Entity

    /// Lights the place for `skin` and `lighting`, `progress` of the way from `from`: 0 is `from` alone, and 1 or
    /// no `from` is the new look alone.
    func show(
        _ skin: TurntableSkin, lighting: TurntableLighting,
        from: (skin: TurntableSkin, lighting: TurntableLighting)?, progress: Float
    )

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

    var title: String {
        switch self {
        case .studio: "Black Studio"
        case .meadow: "Meadow"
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
    func environment(spec: TurntableSpec, skin: TurntableSkin, lighting: TurntableLighting) async throws -> any DeckEnvironment {
        switch self {
        case .meadow: try await MeadowEnvironment(spec: spec, skin: skin)
        case .studio: StudioEnvironment(spec: spec, skin: skin, lighting: lighting)
        }
    }
}

/// A place where nothing moves, nothing copies the deck and one light does for all of it needs none of these.
extension DeckEnvironment {
    var deckCopies: [Entity] { [] }
    func light(forPartReaching top: Float) -> Entity { surroundings }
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
