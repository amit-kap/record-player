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
    /// Copies of the deck's body that the place draws, such as a reflection. Themes refinish them with the deck.
    var deckCopies: [Entity] { get }

    /// Builds what needs the deck: called once, when the deck's body is loaded and stands in the scene.
    func stand(_ deck: Entity) async throws

    /// Lights the place for `theme` and `lighting`, `progress` of the way from `from`: 0 is `from` alone, and 1 or
    /// no `from` is the new look alone.
    func show(
        _ theme: TurntableTheme, lighting: TurntableLighting,
        from: (theme: TurntableTheme, lighting: TurntableLighting)?, progress: Float
    )

    /// Moves the place on by `dt` seconds.
    func advance(by dt: Float)
    /// How long the place's movement takes to come round again, in seconds; nil when it never moves.
    var loop: TimeInterval? { get }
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

/// The places the deck can stand in.
enum DeckPlace: String, CaseIterable, Sendable {
    case meadow
    case studio

    /// The place the app shows. A debug build takes another with `--place <name>`.
    static var shown: DeckPlace {
        #if DEBUG
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--place"), arguments.count > flag + 1,
           let place = DeckPlace(rawValue: arguments[flag + 1]) { return place }
        #endif
        return .meadow
    }

    @MainActor
    func environment(spec: TurntableSpec, theme: TurntableTheme, lighting: TurntableLighting) async throws -> any DeckEnvironment {
        switch self {
        case .meadow: try await MeadowEnvironment(spec: spec, theme: theme)
        case .studio: StudioEnvironment(spec: spec, theme: theme, lighting: lighting)
        }
    }
}

/// A place where nothing moves and nothing copies the deck needs none of these.
extension DeckEnvironment {
    var deckCopies: [Entity] { [] }
    func advance(by dt: Float) {}
    var isMoving: Bool { false }
    var untilNextMove: TimeInterval? { nil }
    var loop: TimeInterval? { nil }
    var mayMove: Bool {
        get { true }
        set {}
    }
    func followWallClock() {}
}

extension PhysicallyBasedMaterial {
    /// A plain surface with `finish`.
    init(_ finish: TurntableTheme.Finish) {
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
