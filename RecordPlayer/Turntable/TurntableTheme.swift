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
        var specular: Float = 0.5
    }

    /// Parts of the model file, by name, refinished for this theme. Parts not named keep the model's own finish.
    var parts: [String: PartFinish] = [:]

    /// A surface laid on a part, so it reads as a material rather than a colour (decision 92): the maps bundled as
    /// `surface-<name>-normal.png` and `-roughness.png`, and `-color.png` when `hasColor`. Made by
    /// `scripts/build-surfaces.sh`.
    struct PartTexture: Sendable, Equatable {
        var name: String
        /// Metres one repeat of the maps covers.
        var tile: Float
        /// The colour map multiplies the part's colour, which is then the brightest tone of the surface.
        var hasColor = false

        /// The roughness maps' median: the theme's roughness is divided by it, so the maps only add variation.
        static let roughnessMedian: Float = 0.4
    }

    /// Parts of the model file, by name, with a surface laid on them.
    var textures: [String: PartTexture] = [:]

    var surface: Surface
    var strobeDots: Finish
    var vinyl: Finish
    /// Roughness of the smooth bands between tracks and of the run-out.
    var vinylSmooth: Float
    /// How strongly the grooves stretch a highlight into a streak across the record, 0...1.
    var vinylStreak: Float
    var label: Finish

    /// The key lamp (see `TurntableLighting`) is drawn as this many lamps spread over a disc (the lighting's
    /// `keySize`), so shadow edges are soft.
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
    /// The exposure this finish is shot at: every lamp and the studio are scaled by it, so a white deck keeps its
    /// shape instead of clipping to flat white (decision 95).
    var lightGain: Float = 1

    /// The deck as modelled: a silver top plate on a black plinth.
    static let studio = TurntableTheme(
        id: "studio",
        title: "Studio",
        // Satin paint, as on the real deck: a grain so faint that the top mirrors a soft light as one broad sheen.
        textures: bodyTexture(PartTexture(name: "powder", tile: 0.066)),
        surface: Surface(finish: Finish(white: 0.30, roughness: 0.3, metallic: 1), brushed: 0.0, mirror: 0.7, studio: 1.0),
        strobeDots: Finish(white: 0.42, roughness: 0.5, metallic: 0),
        vinyl: Finish(white: 0.012, roughness: 0.38, metallic: 0),
        vinylSmooth: 0.16,
        vinylStreak: 0.85,
        label: Finish(white: 0.65, roughness: 0.6, metallic: 0),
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
        // Deep lacquer: a faint orange-peel ripple in the reflections and fine polishing swirls.
        theme.textures = bodyTexture(PartTexture(name: "lacquer", tile: 0.132))
        return theme
    }()

    /// A white plinth, satin, under the studio's silver top plate and dark table.
    static let arctic: TurntableTheme = {
        var theme = studio.retitled(id: "arctic", title: "Arctic White")
        let satin = PartFinish(color: [0.60, 0.60, 0.59], roughness: 0.40, metallic: 0)
        theme.lightGain = 0.88
        theme.parts["Static_Plinth"] = satin
        theme.parts["Plinth"] = satin
        // The body's printed text and markings turn charcoal, since white print vanishes on white.
        theme.parts["Static_Ink"] = PartFinish(color: [0.08, 0.08, 0.09], roughness: 0.5, metallic: 0)
        // Satin enamel: a soft eggshell grain and a gently clouded sheen.
        theme.textures = bodyTexture(PartTexture(name: "satin", tile: 0.066))
        return theme
    }()

    /// A plinth of oiled walnut. The table stays the dark polished metal (decision 19); only the deck is wood.
    static let walnut: TurntableTheme = {
        var theme = studio.retitled(id: "walnut", title: "Walnut")
        // The colour is the wood's lightest tone; the grain map darkens it (printed by build-surfaces.sh).
        let wood = PartFinish(color: [0.37, 0.24, 0.155], roughness: 0.42, metallic: 0)
        theme.parts["Static_Plinth"] = wood
        theme.parts["Plinth"] = wood
        // Oiled walnut, the grain running left to right: rings, fibre streaks and open pores.
        theme.textures = bodyTexture(PartTexture(name: "walnut", tile: 0.33, hasColor: true))
        return theme
    }()

    /// The themes the user can pick, in the order the panel shows them.
    static let all: [TurntableTheme] = [.studio, .midnight, .arctic, .walnut]

    static func named(_ id: String?) -> TurntableTheme? { all.first { $0.id == id } }

    /// The deck's body: the plinth kept apart for the reflection and the static parts joined under its material.
    private static func bodyTexture(_ texture: PartTexture) -> [String: PartTexture] {
        ["Static_Plinth": texture, "Plinth": texture]
    }

    private func retitled(id: String, title: String) -> TurntableTheme {
        TurntableTheme(
            id: id, title: title, parts: parts, textures: textures, surface: surface, strobeDots: strobeDots, vinyl: vinyl,
            vinylSmooth: vinylSmooth, vinylStreak: vinylStreak, label: label,
            keySamples: keySamples, studio: studio, studioTurn: studioTurn, studioTilt: studioTilt,
            studioLampLevel: studioLampLevel, strobeLight: strobeLight
        )
    }
}
