import CoreGraphics
import simd

/// Every colour and finish of the turntable; its light belongs to the place it stands in (`DeckEnvironment`).
/// A new skin is a new value, not new code.
struct TurntableSkin: Sendable, Identifiable, Equatable {
    /// Saved as the user's choice, so it never changes once shipped.
    let id: String
    let title: String

    struct Finish: Sendable, Equatable {
        var white: CGFloat
        var roughness: Float
        var metallic: Float
    }

    /// A coloured finish for a part of the model file, in place of the one it was modelled with.
    struct PartFinish: Sendable, Equatable {
        var color: SIMD3<Float>
        var roughness: Float
        var metallic: Float
        var specular: Float = 0.5
    }

    /// Parts of the model file, by name, refinished for this skin. Parts not named keep the model's own finish.
    var parts: [String: PartFinish] = [:]
    /// Finishes that hold only in one place, over `parts`, for a skin that needs help to read in that place's light.
    var partsInPlace: [DeckPlace: [String: PartFinish]] = [:]

    func finish(of part: String, in place: DeckPlace) -> PartFinish? { partsInPlace[place]?[part] ?? parts[part] }

    /// A surface laid on a part, so it reads as a material rather than a colour (decision 92): the maps bundled as
    /// `surface-<name>-normal.png` and `-roughness.png`, and `-color.png` when `hasColor`. Made by
    /// `scripts/build-surfaces.sh`.
    struct PartTexture: Sendable, Equatable {
        var name: String
        /// Metres one repeat of the maps covers.
        var tile: Float
        /// The colour map multiplies the part's colour, which is then the brightest tone of the surface.
        var hasColor = false

        /// The roughness maps' median: the skin's roughness is divided by it, so the maps only add variation.
        static let roughnessMedian: Float = 0.4
    }

    /// Parts of the model file, by name, with a surface laid on them.
    var textures: [String: PartTexture] = [:]

    var strobeDots: Finish
    var vinyl: Finish
    /// Roughness of the smooth bands between tracks and of the run-out.
    var vinylSmooth: Float
    /// How strongly the grooves stretch a highlight into a streak across the record, 0...1.
    var vinylStreak: Float
    var label: Finish

    /// Intensity of the small blue light the strobe lamp casts while the platter spins.
    var strobeLight: Float
    /// The exposure this finish is shot at: every lamp and the studio are scaled by it, so a white deck keeps its
    /// shape instead of clipping to flat white (decision 95).
    var lightGain: Float = 1

    /// The deck as modelled, black. The studio is as dark as the deck, so there its body has a broader sheen that
    /// lifts it to charcoal, off the floor behind it.
    static let studio = TurntableSkin(
        id: "studio",
        title: "Black",
        partsInPlace: [.studio: body(PartFinish(color: [0.05, 0.05, 0.051], roughness: 0.5, metallic: 0))],
        // Satin paint, as on the real deck: a grain so faint that the top mirrors a soft light as one broad sheen.
        textures: body(PartTexture(name: "powder", tile: 0.066)),
        strobeDots: Finish(white: 0.42, roughness: 0.5, metallic: 0),
        vinyl: Finish(white: 0.012, roughness: 0.38, metallic: 0),
        vinylSmooth: 0.16,
        vinylStreak: 0.85,
        label: Finish(white: 0.65, roughness: 0.6, metallic: 0),
        strobeLight: 350
    )

    /// A glossy black top plate, like the app icon. Everything else is the studio's.
    static let midnight: TurntableSkin = {
        var skin = studio.retitled(id: "midnight", title: "Midnight")
        let gloss = PartFinish(color: [0.02, 0.02, 0.022], roughness: 0.18, metallic: 0)
        skin.parts = body(gloss)
        // Deep lacquer, polished flat, with fine polishing swirls.
        skin.textures = body(PartTexture(name: "lacquer", tile: 0.132))
        return skin
    }()

    /// A white plinth, satin, under the studio's silver top plate and dark table.
    static let arctic: TurntableSkin = {
        var skin = studio.retitled(id: "arctic", title: "Arctic White")
        let satin = PartFinish(color: [0.60, 0.60, 0.59], roughness: 0.40, metallic: 0)
        skin.lightGain = 0.88
        skin.parts = body(satin)
        // The body's printed text and markings turn charcoal, since white print vanishes on white.
        skin.parts["Static_Ink"] = PartFinish(color: [0.08, 0.08, 0.09], roughness: 0.5, metallic: 0)
        // Satin enamel: a soft eggshell grain and a gently clouded sheen.
        skin.textures = body(PartTexture(name: "satin", tile: 0.066))
        return skin
    }()

    /// A plinth of oiled walnut. The table stays the dark polished metal (decision 19); only the deck is wood.
    static let walnut: TurntableSkin = {
        var skin = studio.retitled(id: "walnut", title: "Walnut")
        // The colour is the wood's lightest tone; the grain map darkens it (printed by build-surfaces.sh).
        let wood = PartFinish(color: [0.37, 0.24, 0.155], roughness: 0.42, metallic: 0)
        skin.parts = body(wood)
        // Oiled walnut, the grain running left to right: rings, fibre streaks and open pores.
        skin.textures = body(PartTexture(name: "walnut", tile: 0.33, hasColor: true))
        return skin
    }()

    /// The skins the user can pick, in the order the panel shows them.
    static let all: [TurntableSkin] = [.studio, .midnight, .arctic, .walnut]

    static func named(_ id: String?) -> TurntableSkin? { all.first { $0.id == id } }

    /// The same finish or texture on the whole of the deck's body, which the model holds as two parts.
    private static func body<Value>(_ value: Value) -> [String: Value] { ["Static_Plinth": value, "Plinth": value] }

    private func retitled(id: String, title: String) -> TurntableSkin {
        TurntableSkin(
            id: id, title: title, parts: parts, textures: textures, strobeDots: strobeDots, vinyl: vinyl,
            vinylSmooth: vinylSmooth, vinylStreak: vinylStreak, label: label,
            strobeLight: strobeLight
        )
    }
}
