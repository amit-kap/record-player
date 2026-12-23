import AppKit
import Metal
import QuartzCore
import RealityKit
import TurntableCore

/// Shallow Creek: the deck on a slab of pale granite that slopes into a shallow creek, in low morning sun under a tree.
///
/// The slab is real shape with its light painted on from straight above (`Models/places`), so it costs no lamps and no
/// shadows. What moves is worked out anew for every picture: the water, the light it gathers on the bed, and the
/// shade of the leaves above, on the stone, the water and the deck.
@MainActor
final class CreekEnvironment: DeckEnvironment {
    let root = Entity()
    /// The sky, the tree, the stone and the water, as the deck sees them.
    var surroundings: Entity { morning.surroundings }

    private let morning: PlaceLight
    private let skin: TurntableSkin
    private let header: Header
    private let queue: any MTLCommandQueue
    private let programs: [String: any MTLComputePipelineState]
    private let tables: Tables
    /// The water as it looks right now, in the stream's own places, and how much of the sun the leaves take where.
    private let water: LowLevelTexture
    private let shade: LowLevelTexture
    private var ripples: Ripples
    private var sky: CGImage?

    struct Header: Decodable, Sendable {
        /// Metres one step of a point's place covers, across and up.
        var step: Float
        var rise: Float
        /// Height of the slab the deck stands on, and of the water.
        var ground: Float
        var level: Float
        /// What is left of the stone's light once leaves take all of the sun.
        var tint: [Float]
        /// Size of the map of the leaves' shade, which is laid out as the slab's picture is.
        var mask: [Int]
        /// Size of the plants' own picture.
        var sheet: [Int]
        struct Leaves: Decodable, Sendable {
            /// The ground their shade is known for: from and to, across and then along.
            var box: [Float]
            var size: [Int]
        }
        var leaves: Leaves
        /// The water's picture: along the shore, and from the shore out.
        struct Stream: Decodable, Sendable {
            var columns: Int
            var rows: Int
            /// The guide along the shore has a place every so many columns.
            var coarse: Int
            /// Size of the map of the water's depth, and the metres one step of it is worth.
            var depth: [Int]
            var deep: Float
        }
        var stream: Stream
        /// From the deck toward the sun: right, away, up.
        var sun: [Float]
    }

    init(spec: TurntableSpec, skin: TurntableSkin) async throws {
        self.skin = skin
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw PlacePackFailure.bad("no Metal device")
        }
        self.queue = queue
        let pack = try await Task.detached(priority: .userInitiated) { try Unpacked(device: device) }.value
        header = pack.header
        tables = pack.tables
        sky = pack.sky
        ripples = Ripples()
        morning = PlaceLight(
            sun: .init(
                toward: [pack.header.sun[0], pack.header.sun[2], -pack.header.sun[1]], halfAngle: Light.sunHalfAngle,
                strength: Light.sunStrength, colour: Light.sunColour
            ),
            skyStrength: Light.skyStrength, understoreyShare: Light.understoreyShare, ground: spec.groundHeight
        )
        programs = try await PlaceMetal.programs(["swell", "shade", "paint"], in: Self.kernelSource, on: device)
        PlaceMetal.shrink(pack.tables.leaves, on: queue)

        let stream = pack.header.stream
        water = try LowLevelTexture(descriptor: .init(
            textureType: .type2D, pixelFormat: .rgba16Float, width: stream.columns, height: stream.rows,
            mipmapLevelCount: Self.waterLevels, textureUsage: [.shaderRead, .shaderWrite]
        ))
        shade = try LowLevelTexture(descriptor: .init(
            textureType: .type2D, pixelFormat: .rgba8Unorm, width: pack.header.mask[0], height: pack.header.mask[1],
            mipmapLevelCount: 1, textureUsage: [.shaderRead, .shaderWrite]
        ))

        // The slab in full sun, and over it the same stone as the leaves' shade leaves it.
        let stone = try await FinalColour.texture(pack.ground, mipmaps: true)
        let slab = try await MeshResource(from: [pack.slab.descriptor(named: "slab")])
        let sunny = ModelEntity(mesh: slab, materials: [FinalColour.surface(stone, mipmaps: true, sharpness: 8)])
        sunny.name = "creek slab"
        var dim = FinalColour.surface(stone, mipmaps: true, sharpness: 8)
        dim.color.tint = Self.tint(pack.header.tint)
        dim.blending = .transparent(opacity: .init(scale: 1, texture: .init(
            try await TextureResource(from: shade), sampler: FinalColour.sampler(mipmaps: false)
        )))
        dim.writesDepth = false
        let shaded = ModelEntity(mesh: slab, materials: [dim])
        shaded.name = "creek shade"

        var surface = FinalColour.surface(try await TextureResource(from: water), mipmaps: true, sharpness: 8)
        surface.blending = .transparent(opacity: .init(floatLiteral: 1))
        surface.writesDepth = false
        let flow = ModelEntity(
            mesh: try await MeshResource(from: [pack.water.descriptor(named: "water")]), materials: [surface]
        )
        flow.name = "creek water"

        let plants = ModelEntity(
            mesh: try await MeshResource(from: [pack.plants.descriptor(named: "plants")]),
            materials: [FinalColour.surface(try await FinalColour.texture(pack.sheet, mipmaps: false), mipmaps: false)]
        )
        plants.name = "creek plants"

        let order = ModelSortGroup()
        for (i, part) in [sunny, shaded, flow, plants].enumerated() {
            part.components.set(ShadowOpt.none)
            part.components.set(ModelSortGroupComponent(group: order, order: Int32(i)))
            root.addChild(part)
        }
        run()
    }

    /// A share of light as a colour that multiplies a picture of final colours.
    private static func tint(_ share: [Float]) -> NSColor {
        let encoded = share.map { CGFloat($0 <= 0.0031308 ? $0 * 12.92 : 1.055 * pow($0, 1 / 2.4) - 0.055) }
        return NSColor(displayP3Red: encoded[0], green: encoded[1], blue: encoded[2], alpha: 1)
    }

    // MARK: Unpacking

    private struct Shape: Sendable {
        var positions: [SIMD3<Float>]
        var places: [SIMD2<Float>]
        var corners: [UInt32]

        func descriptor(named name: String) -> MeshDescriptor {
            var part = MeshDescriptor(name: name)
            part.positions = MeshBuffers.Positions(positions)
            part.textureCoordinates = MeshBuffers.TextureCoordinates(places)
            part.primitives = .triangles(corners)
            return part
        }
    }

    /// Everything the file holds, ready for the renderer.
    private struct Unpacked: @unchecked Sendable {
        let header: Header
        let slab: Shape
        let water: Shape
        let plants: Shape
        let ground: CGImage
        let sheet: CGImage
        let sky: CGImage
        let tables: Tables

        init(device: any MTLDevice) throws {
            let pack = try PlacePack<Header>(named: "creek", magic: "CRK1")
            let header = pack.header, stream = header.stream
            self.header = header
            func places(_ name: String) throws -> [SIMD3<Float>] {
                let steps = try pack.points(name + ".points", columns: 3)
                return (0..<(steps.count / 3)).map { i in
                    SIMD3(
                        Float(steps[i * 3]) * header.step, Float(steps[i * 3 + 1]) * header.rise + header.ground,
                        Float(steps[i * 3 + 2]) * header.step
                    )
                }
            }
            // The slab's picture is drawn finer where the views look, evenly along each side.
            let across: [Float] = try pack.planes("mask.x"), along: [Float] = try pack.planes("mask.y")
            func texel(_ place: Float, in centres: [Float], rising: Bool) -> Float {
                var low = 0, high = centres.count - 1
                while high - low > 1 {
                    let middle = (low + high) / 2
                    if (centres[middle] <= place) == rising { low = middle } else { high = middle }
                }
                let share = (place - centres[low]) / (centres[high] - centres[low])
                return (Float(low) + share + 0.5) / Float(centres.count)
            }
            let points = try places("ground")
            slab = Shape(
                positions: points,
                places: points.map { SIMD2(texel($0.x, in: across, rising: true), 1 - texel(-$0.z, in: along, rising: false)) },
                corners: try pack.corners("ground.corners")
            )
            let seats: [UInt8] = try pack.values("plants.places")
            plants = Shape(
                positions: try places("plants"),
                places: (0..<(seats.count / 2)).map {
                    SIMD2((Float(seats[$0 * 2]) + 0.5) / Float(header.sheet[0]), 1 - (Float(seats[$0 * 2 + 1]) + 0.5) / Float(header.sheet[1]))
                },
                corners: try pack.corners("plants.corners")
            )
            ground = try pack.picture("ground")
            sheet = try pack.picture("plants")
            sky = try PlaceLight.picture(of: try pack.values("sky"), width: 256, height: 128)

            let guide: [Float] = try pack.planes("guide")
            var depth: [Float] = []
            let steps: [Int16] = try pack.planes("depth")
            depth.reserveCapacity(steps.count)
            for row in 0..<stream.depth[1] {
                var sum: Int32 = 0
                for column in 0..<stream.depth[0] {
                    sum += Int32(steps[row * stream.depth[0] + column])
                    depth.append(Float(sum) * stream.deep)
                }
            }
            let down: [Float] = try pack.planes("stream.down"), out: [Float] = try pack.planes("stream.out")
            water = Self.sheet(over: depth, along: guide, out: out, header)
            tables = try Tables(
                pack, guide: guide.withUnsafeBytes { Array($0.bindMemory(to: SIMD4<Float>.self)) }, depth: depth,
                down: down, out: out, across: across, along: along, device: device
            )
        }

        /// The water's surface: level, but for a film that lies on the stone just above it, where it laps.
        private static func sheet(over depth: [Float], along guide: [Float], out: [Float], _ header: Header) -> Shape {
            let stream = header.stream, wide = stream.depth[0], tall = stream.depth[1]
            func height(_ column: Float, _ row: Float) -> Float {
                let x = min(max(column / Float(stream.columns) * Float(wide) - 0.5, 0), Float(wide - 1) - 0.001)
                let y = min(max(row / Float(stream.rows) * Float(tall) - 0.5, 0), Float(tall - 1) - 0.001)
                let i = Int(x), j = Int(y), a = x - Float(i), b = y - Float(j), at = j * wide + i
                let near = depth[at] * (1 - a) + depth[at + 1] * a, far = depth[at + wide] * (1 - a) + depth[at + wide + 1] * a
                return max(0, 0.0010 - (near * (1 - b) + far * b))
            }
            // Rows close together at the shore, where the film follows the stone, and further apart out in the water.
            var rows = [0]
            while rows.last! < stream.rows {
                let from = out[rows.last!], next = from + (abs(from) < 0.030 ? 0.002 : from < 0 ? 0.006 : 0.016)
                rows.append(max(rows.last! + 1, out.firstIndex { $0 >= next } ?? stream.rows))
            }
            let columns = stride(from: Float(0), through: Float(stream.columns), by: 6).map { $0 }
            var shape = Shape(positions: [], places: [], corners: [])
            for row in rows {
                for column in columns {
                    let u = min(column / Float(stream.coarse), Float(guide.count / 4 - 1) - 0.001), i = Int(u), share = u - Float(i)
                    let at = (0..<4).map { guide[i * 4 + $0] * (1 - share) + guide[(i + 1) * 4 + $0] * share }
                    let length = (at[2] * at[2] + at[3] * at[3]).squareRoot(), far = out[row] / length
                    shape.positions.append([at[0] + at[2] * far, header.level + height(column, Float(row)), -(at[1] + at[3] * far)])
                    shape.places.append([column / Float(stream.columns), 1 - Float(row) / Float(stream.rows)])
                }
            }
            let across = UInt32(columns.count)
            for j in 0..<UInt32(rows.count - 1) {
                for i in 0..<(across - 1) {
                    let a = j * across + i
                    shape.corners += [a, a + across, a + 1, a + 1, a + across, a + across + 1]
                }
            }
            return shape
        }
    }

    /// What the kernels read, and what they hand each other.
    private struct Tables: @unchecked Sendable {
        /// Places along the guide, and the way out into the water from each.
        let guide: any MTLBuffer
        /// The edges of the columns, down the stream, and of the rows, out from the shore.
        let down: any MTLBuffer
        let out: any MTLBuffer
        let depth: any MTLTexture
        let bed: any MTLTexture
        /// How much of the sun four groups of leaves let through, each a channel.
        let leaves: any MTLTexture
        let leafLight: [UInt8]
        /// Where the sun would fall on the slab, and the places of that map's columns and rows.
        let lit: any MTLTexture
        let across: any MTLBuffer
        let along: any MTLBuffer
        /// Three sheets of ripples: how high they stand and how they lean, and how they bend.
        let rise: any MTLTexture
        let bend: any MTLTexture

        init(
            _ pack: PlacePack<Header>, guide places: [SIMD4<Float>], depth deep: [Float], down: [Float], out: [Float],
            across: [Float], along: [Float], device: any MTLDevice
        ) throws {
            let header = pack.header, size = header.leaves.size
            guide = try PlaceMetal.buffer(places, on: device)
            self.down = try PlaceMetal.buffer(down, on: device)
            self.out = try PlaceMetal.buffer(out, on: device)
            depth = try PlaceMetal.texture(
                .r16Float, header.stream.depth[0], header.stream.depth[1], holding: HalfFloats.halves(deep), texel: 2, on: device
            )
            let bed = try pack.picture("bed"), lit = try pack.picture("lit")
            self.bed = try PlaceMetal.texture(.rgba8Unorm_srgb, bed.width, bed.height, holding: PlaceMetal.bytes(of: bed), texel: 4, on: device)
            self.lit = try PlaceMetal.texture(.rgba8Unorm, lit.width, lit.height, holding: PlaceMetal.bytes(of: lit), texel: 4, on: device)
            let planes: [UInt8] = try pack.values("leaves"), count = size[0] * size[1]
            leafLight = planes
            leaves = try PlaceMetal.texture(.rgba8Unorm, size[0], size[1], levels: 6, holding: planes, texel: 4, on: device)
            guard planes.count == count * 4 else { throw PlacePackFailure.bad("the leaves are cut short") }
            self.across = try PlaceMetal.buffer(across, on: device)
            self.along = try PlaceMetal.buffer(along, on: device)
            let sheet = { try PlaceMetal.texture(
                .rgba16Float, Ripples.texels, Ripples.texels, slices: Ripples.sheets.count, usage: [.shaderRead, .shaderWrite],
                storage: .private, on: device
            ) }
            rise = try sheet()
            bend = try sheet()
        }
    }

    // MARK: Light

    private enum Light {
        static let sunHalfAngle: Float = 0.8 * .pi / 180
        static let sunStrength: Float = 1_250_000
        static let sunColour = NSColor(srgbRed: 1, green: 0.95, blue: 0.88, alpha: 1)
        static let skyStrength: Float = 1.0
        static let understoreyShare: Float = 0.9
    }

    func stand() async throws {
        if let sky { try await morning.stand(in: root, sky: sky) }
        sky = nil
        show(skin, from: nil, progress: 1)
    }

    func light(forPartReaching top: Float) -> Entity { morning.light(forPartReaching: top) }

    func show(_ skin: TurntableSkin, from: TurntableSkin?, progress: Float) {
        morning.show(skin, from: from, progress: progress)
    }

    // MARK: Movement

    /// Whether the water and the leaves may move at all; with Reduce Motion they stand still.
    var mayMove = true
    /// The frames' own time, in seconds, for when the wall clock is not followed (stills).
    private var time: Double = 0
    /// Set in the app: the wall-clock moment the creek's clock started.
    private var liveStart: CFTimeInterval?
    /// Where the water is seen from: right, away, up.
    private var eye = SIMD3<Float>(0, 0, 1.2)

    private var now: Double { liveStart.map { CACurrentMediaTime() - $0 } ?? time }

    func followWallClock() { liveStart = CACurrentMediaTime() - time }

    func advance(by dt: Float) {
        time += Double(dt)
        if mayMove { run() }
    }

    var isMoving: Bool { mayMove }
    var untilNextMove: TimeInterval? { mayMove ? 0 : nil }

    /// What the water mirrors, and how its bed shifts under it, depend on where it is seen from.
    func look(from camera: SceneCamera) {
        let seen = SIMD3(camera.position.x, -camera.position.z, camera.position.y)
        guard simd_distance(seen, eye) > 0.0005 else { return }
        eye = seen
        if !mayMove { run() }
    }

    /// The ripples: many plain waves, each going its own way at its own pace, so the water never repeats itself. Most
    /// of them drift down with the current; some stand over the bed, as they do where a creek runs over stone.
    private struct Ripples {
        /// One wave of a sheet: whole cycles along the stream and across it, where in its cycle it is, and its height.
        struct Wave {
            var cycles: SIMD2<Float>
            var phase: Float
            var size: Float
        }
        struct Sheet {
            /// Metres after which the sheet repeats.
            var tile: Double
            var cycles: ClosedRange<Double>
            /// The way the waves face, in degrees from the current: near 90 they lie along it.
            var turn: ClosedRange<Double>
            /// Metres a second the current carries them, the share that stands still, and how fast they run themselves.
            var drift: Double
            var standing: Double
            var pace: Double
        }
        static let sheets = [
            Sheet(tile: 0.47, cycles: 4...11, turn: 64...89, drift: 0.036, standing: 0.40, pace: 0.0033),
            Sheet(tile: 0.29, cycles: 7...18, turn: 60...87, drift: 0.046, standing: 0.20, pace: 0.0050),
            Sheet(tile: 0.17, cycles: 11...24, turn: 45...85, drift: 0.052, standing: 0.0, pace: 0.0070),
        ]
        static let count = 44, texels = 256

        var waves: [Wave] = []
        private var starts: [Double] = [], speeds: [Double] = []

        init() {
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
            func chance() -> Double {
                seed &+= 0x9E37_79B9_7F4A_7C15
                var z = seed
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
            }
            for sheet in Self.sheets {
                var sizes = 0.0
                let first = waves.count
                for i in 0..<Self.count {
                    let length = sheet.cycles.lowerBound * pow(sheet.cycles.upperBound / sheet.cycles.lowerBound, (Double(i) + chance()) / Double(Self.count))
                    let turn = (sheet.turn.lowerBound + chance() * (sheet.turn.upperBound - sheet.turn.lowerBound)) * .pi / 180
                    let side = chance() < 0.5 ? 1.0 : -1.0
                    let cycles = SIMD2((length * cos(turn)).rounded(), side * (length * sin(turn)).rounded())
                    // Long waves stand higher than short ones.
                    let size = pow(sheet.cycles.lowerBound / length, 1.2) * (0.6 + 0.8 * chance())
                    sizes += size * size / 2
                    let drift = chance() < sheet.standing ? 0.12 : 0.85 + 0.3 * chance()
                    let around = (cycles.x * cycles.x + cycles.y * cycles.y).squareRoot()
                    speeds.append(-2 * .pi * (cycles.x * sheet.drift * drift + (chance() < 0.5 ? 1 : -1) * around * sheet.pace) / sheet.tile)
                    starts.append(2 * .pi * chance())
                    waves.append(Wave(cycles: SIMD2<Float>(cycles), phase: 0, size: Float(size)))
                }
                for i in first..<waves.count { waves[i].size /= Float(sizes.squareRoot()) }
            }
        }

        mutating func move(to time: Double) {
            for i in waves.indices { waves[i].phase = Float((starts[i] + speeds[i] * time).truncatingRemainder(dividingBy: 2 * .pi)) }
        }
    }

    /// How the leaves sway: four groups, each in its own time, more when a breath of wind comes.
    private enum Sway {
        /// How far each group moves, in metres on the ground: the higher branches throw their shade further.
        static let reach: [Double] = [0.011, 0.012, 0.018, 0.020]
        static let periods: [(Double, Double)] = [(5.3, 3.7), (6.1, 4.3), (7.3, 5.1), (6.7, 4.7)]

        static func offsets(at time: Double) -> [SIMD4<Float>] {
            let turn = 2 * Double.pi
            let breath = 0.55 + 0.30 * sin(turn * time / 19) + 0.15 * sin(turn * time / 11.3 + 2)
            return (0..<4).map { i in
                let (a, b) = periods[i], own = Double(i) * 1.9
                let x = sin(turn * time / a + own) + 0.35 * sin(turn * time / (b * 0.41) + own * 2)
                let y = sin(turn * time / b + own * 1.3) + 0.35 * sin(turn * time / (a * 0.37) + own)
                // The rest is where the leaves' own flutter is read.
                let drift = (time * 0.021 * (1 + 0.13 * Double(i))).truncatingRemainder(dividingBy: 1)
                return SIMD4(Float(reach[i] * breath * x), Float(reach[i] * breath * 0.7 * y), Float(drift), Float(own))
            }
        }
    }

    private struct Now {
        var eye: SIMD4<Float>
        /// From the ground toward the sun: right, away, up.
        var sun: SIMD4<Float>
        var tint: SIMD4<Float>
        /// The ground the leaves' shade is known for: its corner, and one over its size.
        var leaves: SIMD4<Float>
        var sway: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        /// One over the size of each sheet of ripples.
        var sheets: SIMD4<Float>
        var level: Float
        var columns: UInt32, rows: UInt32, coarse: UInt32, waves: UInt32
        /// How far the water has risen at the shore, how far slow changes have drifted down the stream, and the time.
        var lap: Float, drift: Float, time: Float
    }

    private static let waterLevels = 4

    /// Works out the water and the shade as they are right now.
    private func run() {
        let t = now, turn = 2 * Double.pi, stream = header.stream, box = header.leaves.box
        let sway = Sway.offsets(at: t)
        lightDeck(sway)
        guard let commands = queue.makeCommandBuffer() else { return }
        ripples.move(to: t)
        var table = Now(
            eye: SIMD4(eye, 0), sun: SIMD4(header.sun[0], header.sun[1], header.sun[2], 0),
            tint: SIMD4(header.tint[0], header.tint[1], header.tint[2], 0),
            leaves: [box[0], box[2], 1 / (box[1] - box[0]), 1 / (box[3] - box[2])],
            sway: (sway[0], sway[1], sway[2], sway[3]),
            sheets: SIMD4(Float(1 / Ripples.sheets[0].tile), Float(1 / Ripples.sheets[1].tile), Float(1 / Ripples.sheets[2].tile), 0),
            level: header.level,
            columns: UInt32(stream.columns), rows: UInt32(stream.rows), coarse: UInt32(stream.coarse), waves: UInt32(Ripples.count),
            lap: Float(0.00022 * sin(turn * t / 4.3) + 0.00014 * sin(turn * t / 2.9 + 1)),
            drift: Float((t * 0.018).truncatingRemainder(dividingBy: Ripples.sheets[0].tile * 100)), time: Float(t.truncatingRemainder(dividingBy: 3600))
        )
        func pass(_ name: String, over width: Int, by height: Int, deep: Int = 1, _ body: (any MTLComputeCommandEncoder) -> Void) {
            guard let state = programs[name], let encoder = commands.makeComputeCommandEncoder() else { return }
            encoder.setComputePipelineState(state)
            encoder.setBytes(&table, length: MemoryLayout<Now>.stride, index: 0)
            body(encoder)
            PlaceMetal.run(state, over: width, by: height, deep: deep, with: encoder)
            encoder.endEncoding()
        }
        pass("swell", over: Ripples.texels, by: Ripples.texels, deep: Ripples.sheets.count) { encoder in
            encoder.setBytes(ripples.waves, length: ripples.waves.count * MemoryLayout<Ripples.Wave>.stride, index: 1)
            encoder.setTexture(tables.rise, index: 0)
            encoder.setTexture(tables.bend, index: 1)
        }
        let dim = shade.replace(using: commands), wet = water.replace(using: commands)
        pass("shade", over: header.mask[0], by: header.mask[1]) { encoder in
            encoder.setBuffer(tables.across, offset: 0, index: 1)
            encoder.setBuffer(tables.along, offset: 0, index: 2)
            for (i, texture) in [dim, tables.lit, tables.leaves, tables.rise].enumerated() { encoder.setTexture(texture, index: i) }
        }
        pass("paint", over: stream.columns, by: stream.rows) { encoder in
            for (i, buffer) in [tables.guide, tables.down, tables.out].enumerated() { encoder.setBuffer(buffer, offset: 0, index: i + 1) }
            for (i, texture) in [wet, tables.bed, tables.depth, tables.leaves, tables.rise, tables.bend].enumerated() {
                encoder.setTexture(texture, index: i)
            }
        }
        if let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: wet)
            blit.endEncoding()
        }
        commands.commit()
    }

    /// The sun on the deck comes through the same leaves as the sun beside it.
    private func lightDeck(_ sway: [SIMD4<Float>]) {
        let size = header.leaves.size, box = header.leaves.box, sun = header.sun
        // The ray that lights the deck's top at a place would reach the ground this much further on.
        let on = SIMD2(sun[0], sun[1]) * (header.ground / sun[2])
        var sum: Float = 0, usual: Float = 0
        for x: Float in [-0.17, -0.06, 0.06, 0.17] {
            for y: Float in [-0.12, 0, 0.12] {
                for (moved, still) in [(true, false), (false, true)] {
                    var light: Float = 1
                    for group in 0..<4 {
                        let at = SIMD2(x, y) + on + (moved ? SIMD2(sway[group].x, sway[group].y) : .zero)
                        let i = Int((at.x - box[0]) / (box[1] - box[0]) * Float(size[0])), j = Int((at.y - box[2]) / (box[3] - box[2]) * Float(size[1]))
                        guard (0..<size[0]).contains(i), (0..<size[1]).contains(j) else { continue }
                        light *= Float(tables.leafLight[(j * size[0] + i) * 4 + group]) / 255
                    }
                    if still { usual += light } else { sum += light }
                }
            }
        }
        guard usual > 0 else { return }
        let share = min(max(1 + 0.6 * (sum / usual - 1), 0.7), 1.3)
        if abs(share - morning.sunShare) > 0.004 { morning.sunShare = share }
    }

    // MARK: Kernels

    /// `swell`, one thread per texel of a sheet: how high the ripples stand there, how they lean and how they bend.
    /// `shade`, one thread per texel of the slab's map: how much of the sun the leaves take there.
    /// `paint`, one thread per texel of the stream: the bed as it is seen through the water, the light the ripples
    /// gather on it, and what the water mirrors.
    private nonisolated static let kernelSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Wave { float2 cycles; float phase, size; };
    struct Now {
        float4 eye, sun, tint, leaves, sway[4], sheets;
        float level;
        uint columns, rows, coarse, waves;
        float lap, drift, time;
    };

    constant float TURN = 6.28318530718f;

    static float ss(float a, float b, float x) {
        const float t = clamp((x - a) / (b - a), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }

    kernel void swell(constant Now &c [[buffer(0)]], constant Wave *waves [[buffer(1)]], texture2d_array<float, access::write> rise [[texture(0)]],
                      texture2d_array<float, access::write> bend [[texture(1)]], uint3 at [[thread_position_in_grid]]) {
        const float2 p = (float2(at.xy) + 0.5f) / float(rise.get_width()) * TURN;
        float h = 0.0f; float2 lean = 0.0f; float3 curve = 0.0f;
        for (uint i = 0; i < c.waves; i++) {
            const Wave w = waves[at.z * c.waves + i];
            float up; const float side = sincos(dot(w.cycles, p) + w.phase, up);
            h += w.size * up;
            lean -= w.size * side * w.cycles;
            curve -= w.size * up * float3(w.cycles.x * w.cycles.x, w.cycles.x * w.cycles.y, w.cycles.y * w.cycles.y);
        }
        rise.write(float4(h, lean, 0.0f), at.xy, at.z);
        bend.write(float4(curve, 0.0f), at.xy, at.z);
    }

    /// How much of the sun comes through the leaves to a place on the ground.
    static float through(texture2d<float> leaves, texture2d_array<float> rise, float2 p, constant Now &c) {
        constexpr sampler s(address::clamp_to_edge, filter::linear), tiles(address::repeat, filter::linear);
        float light = 1.0f;
        for (uint g = 0; g < 4; g++) {
            const float2 flutter = rise.sample(tiles, p * 0.9f + float2(c.sway[g].z, c.sway[g].w), 0).xy * float2(1.0f, 0.12f);
            light *= leaves.sample(s, (p + c.sway[g].xy + 0.0035f * flutter - c.leaves.xy) * c.leaves.zw)[g];
        }
        return light;
    }

    kernel void shade(constant Now &c [[buffer(0)]], constant float *across [[buffer(1)]], constant float *along [[buffer(2)]],
                      texture2d<float, access::write> out [[texture(0)]], texture2d<float, access::read> lit [[texture(1)]],
                      texture2d<float> leaves [[texture(2)]], texture2d_array<float> rise [[texture(3)]], uint2 at [[thread_position_in_grid]]) {
        const float sunny = lit.read(at).r;
        const float dark = sunny < 0.004f ? 0.0f : sunny * (1.0f - through(leaves, rise, float2(across[at.x], along[at.y]), c));
        out.write(float4(dark), at);
    }

    struct Water { float height; float2 lean; };
    constant float3 TALL = float3(0.00058f, 0.00015f, 0.000026f);    // metres the three sheets of ripples stand high

    static float3 calm(float2 here, float still, constant Now &c, texture2d_array<float> rise) {
        constexpr sampler tiles(address::repeat, filter::linear);
        const float slow = rise.sample(tiles, float2(here.x * 0.7f - c.drift, here.y * 0.9f) * c.sheets.x * 0.31f, 0).r;
        const float shallow = ss(0.0f, 0.02f, still);
        return TALL * float3(0.35f + 0.65f * shallow, 0.45f + 0.55f * shallow, 1.0f)
            * float3(1.0f, clamp(0.85f + 0.4f * slow, 0.25f, 1.6f), clamp(0.8f + 0.8f * slow, 0.0f, 2.2f));
    }

    static float2 bent(float2 here, constant Now &c, texture2d_array<float> rise) {
        constexpr sampler tiles(address::repeat, filter::linear);
        return here + 0.006f * float2(0.0f, rise.sample(tiles, float2(here.x - c.drift, here.y) * c.sheets.x * 0.43f + 0.37f, 0).r);
    }

    static Water surface(float2 q, float3 tall, constant Now &c, texture2d_array<float> rise) {
        constexpr sampler tiles(address::repeat, filter::linear);
        Water w = { 0.0f, 0.0f };
        for (uint i = 0; i < 3; i++) {
            const float3 r = rise.sample(tiles, q * c.sheets[i], i).xyz * tall[i];
            w.height += r.x;
            w.lean += r.yz * TURN * c.sheets[i];
        }
        return w;
    }

    /// How the water's slope changes from place to place: along the stream, askew, and across it.
    static float3 turning(float2 q, float3 tall, constant Now &c, texture2d_array<float> bend) {
        constexpr sampler tiles(address::repeat, filter::linear);
        float3 k = 0.0f;
        for (uint i = 0; i < 3; i++) k += bend.sample(tiles, q * c.sheets[i], i).xyz * tall[i] * TURN * TURN * c.sheets[i] * c.sheets[i];
        return k;
    }

    /// How much the ripples gather the sunlight at a place on the bed: 1 is the light as it comes. `push` is how far they
    /// send it aside there, in metres for each unit of slope.
    static float gathered(float2 here, float3 tall, float push, constant Now &c, texture2d_array<float> rise, texture2d_array<float> bend) {
        float2 q = here;
        for (uint i = 0; i < 3; i++) q = here + push * surface(q, tall, c, rise).lean;
        const float3 k = push * turning(q, tall, c, bend);
        const float spread = (1.0f - k.x) * (1.0f - k.z) - k.y * k.y;
        return 1.0f / max(abs(spread), 0.34f);
    }

    constant float REACH = 0.55f;    // metres up to the boughs the water mirrors

    /// What the water mirrors: the tree above it, dark, and the pale sky in the gaps between its boughs. `way` is how far
    /// aside a ray goes for every metre it rises, `along` and `across` how far what it meets moves from one texel to the next.
    static float3 above(float2 p, float2 way, float2 along, float2 across, texture2d<float> leaves, constant Now &c) {
        constexpr sampler s(address::mirrored_repeat, filter::linear, mip_filter::linear, max_anisotropy(4));
        const float2 q = p + float2(-0.30f, 0.20f) + REACH * way - c.leaves.xy;             // where boughs and sky are most mingled
        const gradient2d wide(3.2f * along * c.leaves.zw, 3.2f * across * c.leaves.zw);
        float open = 1.0f;
        for (uint g = 0; g < 4; g++) open *= leaves.sample(s, (q + 1.6f * c.sway[g].xy) * c.leaves.zw, wide)[g];
        const float gap = ss(0.22f, 1.0f, open);
        return float3(0.011f, 0.013f, 0.010f) + gap * mix(float3(0.40f, 0.56f, 0.78f), float3(0.96f, 1.0f, 1.02f), gap * gap) * 11.5f;
    }

    kernel void paint(constant Now &c [[buffer(0)]], constant float4 *guide [[buffer(1)]], constant float *down [[buffer(2)]],
                      constant float *far [[buffer(3)]], texture2d<float, access::write> out [[texture(0)]],
                      texture2d<float> bed [[texture(1)]], texture2d<float> depth [[texture(2)]], texture2d<float> leaves [[texture(3)]],
                      texture2d_array<float> rise [[texture(4)]], texture2d_array<float> bend [[texture(5)]], uint2 at [[thread_position_in_grid]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear), tiles(address::repeat, filter::linear);
        const float2 size = float2(c.columns, c.rows), uv = (float2(at) + 0.5f) / size;
        const float2 low = float2(down[at.x], far[at.y]), high = float2(down[at.x + 1], far[at.y + 1]), step = high - low;
        const float2 here = (low + high) * 0.5f;                                            // metres down the stream, and out from the shore
        const float still = depth.sample(s, uv).r;                                           // how deep it is; below 0 the stone stands out
        if (still < -0.004f) { out.write(float4(0.0f), at); return; }

        const float u = (float(at.x) + 0.5f) / float(c.coarse);
        const float4 g = mix(guide[uint(u)], guide[uint(u) + 1], fract(u));
        const float2 n = normalize(g.zw), t = float2(-n.y, n.x), p = g.xy + n * here.y;

        const float3 tall = calm(here, still, c, rise);
        const Water w = surface(bent(here, c, rise), tall, c, rise);
        const float live = still + 0.8f * w.height + c.lap;
        // how far in from the water's edge this is, by how steep the stone goes down
        const float2 tick = 2.5f / size;
        const float2 slope = float2(depth.sample(s, uv + float2(tick.x, 0.0f)).r - depth.sample(s, uv - float2(tick.x, 0.0f)).r,
                                    depth.sample(s, uv + float2(0.0f, tick.y)).r - depth.sample(s, uv - float2(0.0f, tick.y)).r) / (5.0f * step);
        const float rim = live / max(length(slope), 0.05f);
        if (rim < -0.0025f) { out.write(float4(0.0f), at); return; }
        const float deep = max(live, 0.0f);

        // the bed, shifted as the water bends the view
        const float3 v = normalize(c.eye.xyz - float3(p, c.level));
        const float2 lean = w.lean.x * t + w.lean.y * n, slant = v.xy / 1.33f;
        const float2 push = deep * (0.3f * lean - slant / sqrt(1.0f - dot(slant, slant)));
        const float2 moved = float2(dot(push, t), dot(push, n));
        const float3 stone = bed.sample(s, uv + moved / (step * size)).rgb;

        // the light that reaches it: through the leaves, gathered by the ripples it came in by
        const float2 flat = c.sun.xy / 1.33f, in = deep * flat / sqrt(1.0f - dot(flat, flat));
        const float sun = through(leaves, rise, p + push, c);
        const float2 door = here + moved + float2(dot(in, t), dot(in, n));
        const float net = gathered(bent(door, c, rise), tall, deep * 1.0f, c, rise, bend);
        const float clear = exp(-deep / 0.12f);
        const float3 dim = mix(float3(0.39f, 0.47f, 0.58f), float3(0.26f, 0.34f, 0.4f), ss(0.0f, 0.045f, deep));
        // clear at the edge, dark a finger deep
        const float3 murk = mix(mix(float3(1.0f), float3(0.47f, 0.44f, 0.37f), ss(0.0f, 0.012f, deep)), float3(0.34f, 0.38f, 0.35f), ss(0.0f, 0.045f, deep));
        float3 colour = stone * murk * mix(dim, 1.0f + (net - 1.0f) * mix(0.25f, 1.0f, clear), sun);

        // what it mirrors
        const float3 up = normalize(float3(-lean, 1.0f));
        const float facing = clamp(dot(up, v), 0.0f, 1.0f), share = 0.02f + 0.98f * pow(1.0f - facing, 5.0f);
        const float3 r = reflect(-v, up);
        const float2 q = bent(here, c, rise);
        const float3 soft = tall * float3(0.8f, 1.0f, 0.42f);
        const Water glint = surface(q, soft, c, rise);
        const float3 facet = normalize(float3(-(glint.lean.x * t + glint.lean.y * n), 1.0f)), m = reflect(-v, facet);
        const float3 k = 2.0f * REACH * turning(q, soft, c, bend);
        float3 seen = above(p, m.xy / max(m.z, 0.25f), step.x * ((1.0f - k.x) * t - k.y * n), step.y * ((1.0f - k.z) * n - k.y * t), leaves, c);
        // the deck stands over the water at the front, and hides what is behind it
        const float3 from = float3(p, c.level), a = (float3(-0.226f, -0.176f, -0.066f) - from) / r, b = (float3(0.226f, 0.176f, 0.004f) - from) / r;
        const float3 lo = min(a, b), hi = max(a, b);
        const float enter = max(max(lo.x, lo.y), lo.z), leave = min(min(hi.x, hi.y), hi.z);
        seen = mix(seen, float3(0.01f), ss(0.0f, 0.05f, leave - max(enter, 0.0f)));
        colour = mix(colour, seen, share);

        // the bright line where the water ends on the stone: thin, and broken as the light finds it
        const float broken = rise.sample(tiles, float2(here.x * 2.3f - 0.015f * c.time, 0.21f), 1).r
            + 0.6f * rise.sample(tiles, float2(here.x * 7.9f - 0.03f * c.time, 0.57f), 1).r;
        const float line = exp(-pow((rim - 0.0011f) / 0.0008f, 2.0f)) * ss(-0.2f, 1.7f, broken);
        colour += float3(0.42f, 0.44f, 0.43f) * line * mix(0.35f, 1.0f, sun);

        const float cover = max(ss(0.0f, 0.0024f, live), line);
        out.write(float4(max(colour, 0.0f), cover), at);
    }
    """
}
