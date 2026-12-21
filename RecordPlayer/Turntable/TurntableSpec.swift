import simd
import TurntableCore

/// A physical button on the plinth.
enum TurntableControl: CaseIterable, Sendable {
    case startStop, previous, next
}

/// A camera angle the user can switch to.
enum TurntableCameraView: String, CaseIterable, Sendable {
    case top, side, tonearm, closeUp

    var title: String {
        switch self {
        case .top: "Top"
        case .side: "Side"
        case .tonearm: "Tonearm"
        case .closeUp: "Close-up"
        }
    }
}

/// Where the camera sits for one view, in terms a person can adjust: angles in degrees, sizes in metres.
struct CameraPose: Sendable, Codable, Equatable {
    /// Which side the camera looks from: 0 is the front, 90 the right, 180 the back.
    var yaw: Float
    /// How high the camera is: 0 is level with the deck, 90 straight above.
    var elevation: Float
    /// Turns the picture about the line of sight.
    var roll: Float = 0
    /// Half width and half height that stay visible around what the camera looks at.
    var halfExtent: SIMD2<Float>
    /// What the camera looks at: a point on the deck, or an offset from the middle of the grooves.
    var offset: SIMD3<Float> = .zero
    /// The view is centred where the needle rides halfway through a side, and holds still as the arm moves (Amit,
    /// 2026-12-13). The name is kept so poses saved before then still load.
    var followsStylus = false
    /// Depth-of-field blur away from what the camera looks at, 0 for none.
    var blur: Float = 0

    var framing: CameraFraming {
        let y = yaw * .pi / 180, e = elevation * .pi / 180, r = roll * .pi / 180
        let direction = SIMD3<Float>(sin(y) * cos(e), sin(e), cos(y) * cos(e))
        // Straight "up the picture" for this direction; it stays defined when looking straight down.
        let upright = SIMD3<Float>(-sin(y) * sin(e), cos(e), -cos(y) * sin(e))
        let up = upright * cos(r) + simd_cross(direction, upright) * sin(r)
        return CameraFraming(target: offset, direction: direction, up: up, halfExtent: halfExtent)
    }
}

/// Everything that is specific to one record player model. A new deck is a model file plus one of these;
/// no other code knows which deck it is drawing.
/// Positions are metres on the table plane (x right, y toward the viewer); heights are metres above the plinth top.
struct TurntableSpec: Sendable, Identifiable {
    struct Control: Sendable {
        /// Centre on the table plane.
        var centre: SIMD2<Float>
        /// Half width and half depth.
        var halfSize: SIMD2<Float>
        /// The part in the model file that travels when the button is pressed.
        var partName: String
    }

    /// The path of a record being changed, in metres.
    struct RecordChangeMotion: Sendable {
        /// How high the old record rises, and how far it slides sideways as it goes.
        var lift: Float
        var slide: Float
        /// Which way it slides on the table plane (x, z).
        var slideDirection: SIMD2<Float>
        /// How high above the platter the new record starts its drop.
        var dropHeight: Float
    }

    /// One ring of speed-check dots on the platter rim.
    struct StrobeRow: Sendable {
        /// Distance of the dots from the spindle, and their height.
        var radius: Float
        var height: Float
        /// How many dots the ring has. The ring looks frozen when one dot spacing passes per lamp flash.
        var count: Int
        var dotRadius: Float
    }

    var id: String
    var name: String
    /// The `.usdz` in the app's resources, without its extension.
    var modelFile: String
    var geometry: TurntableGeometry
    var controls: [TurntableControl: Control]

    // Parts of the model file that move or light up.
    var spinPart: String
    var armPart: String
    var strobeLampPart: String
    var strobeDotsPart: String
    var strobeLightPosition: SIMD3<Float>
    var strobeRows: [StrobeRow]
    /// Flashes of the strobe lamp per second: twice the mains frequency.
    var strobeFlashRate: Float
    /// The sloped band of the rim that carries the dots: inner and outer radius, and their heights.
    var strobeBand: (inner: SIMD2<Float>, outer: SIMD2<Float>)

    /// Height of the surface the deck stands on, below its feet.
    var groundHeight: Float
    /// Half width and half depth of the plinth, for the soft shadow under it.
    var plinthHalfSize: SIMD2<Float>
    var platterTop: Float
    var recordTop: Float
    var labelRadius: Float
    /// Height of the arm's pivot frame, which is level when the needle is in the groove. The arm tips on it, in
    /// radians: up this far when lifted, and down this far when it lies on its rest. Lifting also raises the pivot
    /// a little, so the tube clears its rest and the counterweight clears the base under it.
    var armPlayingHeight: Float
    var armLiftAngle: Float
    var armLiftRise: Float
    var armRestDroop: Float
    /// How the record moves when it is changed.
    var recordChange: RecordChangeMotion

    /// Height at which a press is read as being on the arm, and on a button.
    var armGrabHeight: Float
    var buttonHeight: Float
    /// How close to the arm, on the table plane, a press must be to grab it.
    var armGrabDistance: Float
    /// Metres one unit of the model's surface coordinates covers (`GRAIN_TILE` in the model script), so a theme's
    /// surface is laid at its real size.
    var surfaceUnit: Float
    /// How much each material of the model mirrors, by its name in the model file: `specular` in the model script.
    /// RealityKit reads a material's other values from the file but gives every one the default 0.5 here, which
    /// turns the deck's blacks grey.
    var specular: [String: Float]

    var views: [TurntableCameraView: CameraPose]

    /// The button under a point on the table plane.
    func control(at point: SIMD2<Float>) -> TurntableControl? {
        TurntableControl.allCases.first { contains(point, in: $0) }
    }

    func contains(_ point: SIMD2<Float>, in control: TurntableControl) -> Bool {
        guard let shape = controls[control] else { return false }
        let offset = simd_abs(point - shape.centre)
        return offset.x <= shape.halfSize.x + 0.003 && offset.y <= shape.halfSize.y + 0.003
    }

    func pose(for view: TurntableCameraView) -> CameraPose {
        views[view] ?? views[.top] ?? CameraPose(yaw: 0, elevation: 90, halfExtent: [0.25, 0.2])
    }
}

extension TurntableSpec {
    /// Every deck the app knows. The first is the default.
    static let all: [TurntableSpec] = [.atLP140XP]

    /// Modelled on the Audio-Technica AT-LP140XP (`Models/turntable.py`), without branding.
    static let atLP140XP = TurntableSpec(
        id: "at-lp140xp",
        name: "Direct drive",
        modelFile: "Turntable",
        geometry: .standard,
        controls: [
            .startStop: Control(centre: [-0.1959, 0.1478], halfSize: [0.015, 0.015], partName: "BtnStart"),
            .previous: Control(centre: [-0.1521, 0.1597], halfSize: [0.0081, 0.005], partName: "BtnPrev"),
            .next: Control(centre: [-0.1299, 0.1597], halfSize: [0.0081, 0.005], partName: "BtnNext"),
        ],
        spinPart: "Spin",
        armPart: "Arm",
        strobeLampPart: "StrobeLamp",
        strobeDotsPart: "StrobeDots",
        strobeLightPosition: [-0.1815, 0.010, 0.1002],
        // 180 dots pass the lamp 100 times a second at exactly 33⅓ rpm; the other rows are for other speeds
        // and mains frequencies, so at 33⅓ they creep.
        strobeRows: [
            StrobeRow(radius: 0.1623, height: 0.00558, count: 180, dotRadius: 0.00103),
            StrobeRow(radius: 0.1591, height: 0.00792, count: 176, dotRadius: 0.00165),
            StrobeRow(radius: 0.1562, height: 0.01003, count: 172, dotRadius: 0.00105),
            StrobeRow(radius: 0.1533, height: 0.01214, count: 168, dotRadius: 0.00108),
        ],
        strobeFlashRate: 100,
        strobeBand: (inner: [0.1513, 0.0136], outer: [0.1642, 0.0042]),
        groundHeight: -0.090,
        plinthHalfSize: [0.226, 0.176],
        platterTop: 0.0166,
        recordTop: 0.0186,
        labelRadius: 0.05,
        armPlayingHeight: 0.0334,
        armLiftAngle: 1.6 * .pi / 180,
        armLiftRise: 0.001,
        armRestDroop: 1.15 * .pi / 180,
        recordChange: RecordChangeMotion(lift: 0.06, slide: 0.10, slideDirection: [-0.7, -0.7], dropHeight: 0.08),
        armGrabHeight: 0.033,
        buttonHeight: 0.004,
        armGrabDistance: 0.040,  // the tube bows up to 32 mm off the pivot-to-stylus line
        surfaceUnit: 0.022,
        specular: [
            "Plinth": 0.22, "Felt": 0.12, "Rubber": 0.25, "FootRubber": 0.35, "Speckle": 0.18, "PadBlack": 0.35,
            "PaletteMatte": 0.08, "PaletteSatin": 0.22,
        ],
        views: [
            .top: CameraPose(yaw: 0, elevation: 90, halfExtent: [0.230, 0.180]),
            // The product three-quarter shot (ref/AT-LP140XP/side-view.png), feet included.
            .side: CameraPose(yaw: 25, elevation: 45, halfExtent: [0.290, 0.225], offset: [0, -0.045, 0]),
            // A close-up on the headshell, held still over the middle of the grooves: from the front left and low,
            // so the arm comes toward the camera and the record falls away softly (Amit's view, 2026-12-13).
            .tonearm: CameraPose(
                yaw: -27.68, elevation: 29.21, roll: 1.0, halfExtent: [0.1290, 0.0803],
                offset: [-0.0577, 0.0189, -0.0396], followsStylus: true, blur: 0.24
            ),
            // The label up close, from the front and above, with the grooves falling away out of focus.
            .closeUp: CameraPose(
                yaw: 15, elevation: 42, halfExtent: [0.105, 0.066], offset: [-0.0452, 0.0186, -0.0006], blur: 0.30
            ),
        ]
    )
}
