import CoreGraphics
import simd

/// Every colour and finish of the turntable; where its lamps stand and how bright they are is `TurntableLighting`,
/// a separate choice, so any theme takes any lighting. A new theme is a new value, not new code.
///
/// The deck is lit the way a dark, glossy product is photographed: a studio around it that shows up as
/// reflections, one lamp that throws the shadows (the key), and a thin light from behind that draws the edges
/// (the rim).
struct TurntableTheme: Sendable, Identifiable, Equatable {
    /// Saved as the user's choice, so it never changes once shipped.
    let id: String
    let title: String

    struct Finish: Sendable, Equatable {
        var white: CGFloat
        var roughness: Float
        var metallic: Float
    }

    /// The table the deck stands on: dark brushed metal that mirrors the lamps and the studio.
    struct Surface: Sendable, Equatable {
        var finish: Finish
        /// How strongly the brushing stretches reflections into streaks, 0...1.
        var brushed: Float
        /// How clearly the deck is mirrored in the table, 0...1.
        var mirror: Float
        /// How much of the studio the table mirrors, 0...1. Low, so the deck's reflection reads against a dark
        /// table.
        var studio: Float
    }

    /// A coloured finish for a part of the model file, in place of the one it was modelled with.
    struct PartFinish: Sendable, Equatable {
        var color: SIMD3<Float>
        var roughness: Float
        var metallic: Float
    }

    /// Parts of the model file, by name, refinished for this theme. Parts not named keep the model's own finish.
    var parts: [String: PartFinish] = [:]

    var surface: Surface
    var strobeDots: Finish
    var vinyl: Finish
    /// Roughness of the smooth bands between tracks and of the run-out.
    var vinylSmooth: Float
    /// How strongly the grooves stretch a highlight into a streak across the record, 0...1.
    var vinylStreak: Float
    var label: Finish

    /// The key lamp (see `TurntableLighting`) is drawn as this many lamps spread over a disc of `keySize` metres, so shadow edges are soft.
    var keySize: Float
    var keySamples: Int

    /// The studio around the deck, mirrored in the metal and the vinyl: a photographed 360° image in the app's
    /// resources, without its extension. It is turned about the deck and then tipped forward, in degrees, so its
    /// lamps stand high behind the deck where the table and the record mirror them.
    var studio: String
    var studioTurn: Float
    var studioTilt: Float
    /// The room in the image is darkened below this brightness, so mostly its lamps are mirrored.
    var studioLampLevel: Float
    /// Intensity of the small blue light the strobe lamp casts while the platter spins.
    var strobeLight: Float

    /// The deck as modelled: a silver top plate on a black plinth.
    static let studio = TurntableTheme(
        id: "studio",
        title: "Studio",
        surface: Surface(finish: Finish(white: 0.30, roughness: 0.3, metallic: 1), brushed: 0.0, mirror: 0.7, studio: 1.0),
        strobeDots: Finish(white: 0.42, roughness: 0.5, metallic: 0),
        vinyl: Finish(white: 0.012, roughness: 0.38, metallic: 0),
        vinylSmooth: 0.16,
        vinylStreak: 0.85,
        label: Finish(white: 0.65, roughness: 0.6, metallic: 0),
        keySize: 0.07,
        keySamples: 5,
        studio: "studio",
        studioTurn: 90,
        studioTilt: 75,
        studioLampLevel: 4,
        strobeLight: 350
    )

    /// A glossy black top plate, like the app icon. Everything else is the studio's.
    static let midnight: TurntableTheme = {
        var theme = studio.retitled(id: "midnight", title: "Midnight")
        let gloss = PartFinish(color: [0.02, 0.02, 0.022], roughness: 0.18, metallic: 0)
        theme.parts["Static_Plinth"] = gloss
        theme.parts["Plinth"] = gloss
        return theme
    }()

    /// A white plinth, satin, under the studio's silver top plate and dark table.
    static let arctic: TurntableTheme = {
        var theme = studio.retitled(id: "arctic", title: "Arctic White")
        let satin = PartFinish(color: [0.82, 0.82, 0.81], roughness: 0.32, metallic: 0)
        theme.parts["Static_Plinth"] = satin
        theme.parts["Plinth"] = satin
        return theme
    }()

    /// A plinth of oiled walnut. The table stays the dark polished metal (decision 19); only the deck is wood.
    static let walnut: TurntableTheme = {
        var theme = studio.retitled(id: "walnut", title: "Walnut")
        let wood = PartFinish(color: [0.24, 0.12, 0.055], roughness: 0.42, metallic: 0)
        theme.parts["Static_Plinth"] = wood
        theme.parts["Plinth"] = wood
        return theme
    }()

    /// The themes the user can pick, in the order the panel shows them.
    static let all: [TurntableTheme] = [.studio, .midnight, .arctic, .walnut]

    static func named(_ id: String?) -> TurntableTheme? { all.first { $0.id == id } }

    private func retitled(id: String, title: String) -> TurntableTheme {
        TurntableTheme(
            id: id, title: title, parts: parts, surface: surface, strobeDots: strobeDots, vinyl: vinyl,
            vinylSmooth: vinylSmooth, vinylStreak: vinylStreak, label: label, keySize: keySize,
            keySamples: keySamples, studio: studio, studioTurn: studioTurn, studioTilt: studioTilt,
            studioLampLevel: studioLampLevel, strobeLight: strobeLight
        )
    }
}
