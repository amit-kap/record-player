import AppKit
import Metal
import QuartzCore
import RealityKit
import TurntableCore

/// Lava Veins: the deck on a plate of dark basalt at dusk, with lava running through the cracks beside it.
///
/// The ground is real shape with a picture laid on it through view 2's own camera (`Models/places`). Its colours are
/// final, so it costs no lamps and no shadows. The lava is worked out anew for every picture: a thick liquid that
/// drifts down the crack under broken plates of crust, each cooling and melting in its own time. What it gives off warms
/// the banks beside it and the deck.
@MainActor
final class LavaEnvironment: DeckEnvironment {
    let root = Entity()
    /// The dusk sky, the dark rock and the lava, as the deck sees them.
    var surroundings: Entity { dusk.surroundings }

    private let dusk: PlaceLight
    private let skin: TurntableSkin
    private let header: Header
    private let queue: any MTLCommandQueue
    private let kernels: [String: any MTLComputePipelineState]
    private let tables: Tables
    private let mesh: LowLevelMesh
    private let ribbon: LowLevelTexture
    private let warmth: [LowLevelTexture]
    private var sky: CGImage?

    struct Header: Decodable, Sendable {
        /// Metres one step of a point's place covers, across and up.
        var step: Float
        var rise: Float
        /// Height of the rock the deck stands on.
        var ground: Float
        /// The camera the picture is laid out through.
        struct Lens: Decodable, Sendable {
            var at: [Float]
            var ahead: [Float]
            var right: [Float]
            var up: [Float]
            var wide: Float
            var tall: Float
            var shift: [Float]
            var picture: [Float]
            var margin: [Float]
            var canvas: [Float]
        }
        var lens: Lens
        /// The parts of the canvas that glow, each a picture of its own, and the size of the map of its warmth.
        var crops: [[Float]]
        var heat: [[Int]]
        /// The glow pictures are this many times fainter than the glow, which leaves room for it to flare.
        var scale: Float
        /// The liquid's own picture: metres down the stream along it, from one bank to the other across it. The
        /// second stream starts at column `side`.
        var columns: Int
        var side: Int
        var rows: Int
        var bin: Int
        var rim: [Int]
        var hue: [Float]
        /// How bright the lava is on the whole.
        var usual: Float
    }

    init(spec: TurntableSpec, skin: TurntableSkin) async throws {
        self.skin = skin
        dusk = PlaceLight(
            sun: Light.sun, skyStrength: Light.skyStrength, understoreyShare: Light.understoreyShare, ground: spec.groundHeight
        )
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw PlacePackFailure.bad("no Metal device")
        }
        self.queue = queue
        let pack = try await Task.detached(priority: .userInitiated) { try Unpacked(device: device) }.value
        header = pack.header
        tables = pack.tables
        sky = pack.sky
        kernels = try await PlaceMetal.programs(["lay", "flow", "gather", "spread", "warm"], in: Self.kernelSource, on: device)

        // The ground: the rock everywhere, and over it, as light, the glow of the banks.
        mesh = try Self.mesh(pack)
        let descriptor = { (width: Int, height: Int, levels: Int) in
            LowLevelTexture.Descriptor(
                textureType: .type2D, pixelFormat: .rgba16Float, width: width, height: height,
                mipmapLevelCount: levels, textureUsage: [.shaderRead, .shaderWrite]
            )
        }
        warmth = try pack.header.heat.map { try LowLevelTexture(descriptor: descriptor($0[0], $0[1], 1)) }
        ribbon = try LowLevelTexture(descriptor: descriptor(pack.header.columns, pack.header.rows, Self.ribbonLevels))
        var surfaces: [any Material] = [
            FinalColour.surface(try await FinalColour.texture(pack.rock, mipmaps: true), mipmaps: true, sharpness: 8)
        ]
        var adding = UnlitMaterial.Program.Descriptor()
        adding.applyPostProcessToneMap = false
        adding.blendMode = .add
        let light = await UnlitMaterial.Program(descriptor: adding)
        for i in pack.header.crops.indices {
            var glow = UnlitMaterial(program: light)
            glow.color = .init(tint: .white, texture: .init(
                try await FinalColour.texture(pack.glows[i], mipmaps: true), sampler: FinalColour.sampler(mipmaps: true)
            ))
            glow.blending = .transparent(opacity: .init(scale: 1, texture: .init(
                try await TextureResource(from: warmth[i]), sampler: FinalColour.sampler(mipmaps: false)
            )))
            glow.faceCulling = .none
            glow.writesDepth = false
            surfaces.append(glow)
        }
        let ground = ModelEntity(mesh: try await MeshResource(from: mesh), materials: surfaces)
        ground.name = "lava ground"
        ground.components.set(ShadowOpt.none)
        root.addChild(ground)

        let banks = ModelEntity(
            mesh: try await MeshResource(from: [pack.banks.descriptor(named: "banks")]),
            materials: [FinalColour.surface(try await FinalColour.texture(pack.bank, mipmaps: false), mipmaps: false)]
        )
        banks.name = "lava banks"
        banks.components.set(ShadowOpt.none)
        root.addChild(banks)

        let lava = ModelEntity(
            mesh: try await MeshResource(from: [pack.lava.descriptor(named: "lava")]),
            materials: [FinalColour.surface(try await TextureResource(from: ribbon), mipmaps: Self.ribbonLevels > 1, sharpness: 8)]
        )
        lava.name = "lava"
        lava.components.set(ShadowOpt.none)
        root.addChild(lava)

        lay(glide: 1)
        run()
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
        /// Per point of the ground: its place, and 1 if it lies inside a crack, plus 2 for the points that carry the
        /// first picture of the glow, 4 for those that carry the second.
        let ground: [SIMD4<Float>]
        let corners: [UInt32]
        /// The corners in three runs: all of the ground, and what either glow falls on.
        let parts: [Range<Int>]
        let banks: Shape
        let lava: Shape
        let rock: CGImage
        let bank: CGImage
        let glows: [CGImage]
        let sky: CGImage
        let tables: Tables

        init(device: any MTLDevice) throws {
            let pack = try PlacePack<Header>(named: "lava", magic: "LAV1")
            let header = pack.header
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
            let open: [UInt8] = try pack.values("ground.open")
            var ground = zip(try places("ground"), open).map { SIMD4($0, $1 == 0 ? 0 : 1) }
            var corners = try pack.corners("ground.corners")
            let lit: [UInt8] = try pack.values("ground.glow")
            let all = corners.count
            var parts = [0..<all]
            for i in header.crops.indices {
                let first = corners.count
                var own = [UInt32](repeating: .max, count: open.count)
                for (t, bits) in lit.enumerated() where bits >> UInt8(i) & 1 == 1 {
                    for place in (t * 3)..<(t * 3 + 3) {
                        let corner = Int(corners[place])
                        if own[corner] == .max {
                            own[corner] = UInt32(ground.count)
                            ground.append(ground[corner] + [0, 0, 0, Float(2 * (i + 1))])
                        }
                        corners.append(own[corner])
                    }
                }
                parts.append(first..<corners.count)
            }
            (self.ground, self.corners, self.parts) = (ground, corners, parts)
            let bankPlaces: [UInt16] = try pack.planes("bank.places")
            banks = Shape(
                positions: try places("bank"),
                places: (0..<(bankPlaces.count / 2)).map {
                    SIMD2(Float(bankPlaces[$0 * 2]) / 65535, 1 - Float(bankPlaces[$0 * 2 + 1]) / 65535)
                },
                corners: try pack.corners("bank.corners")
            )
            let lavaPlaces: [Float] = try pack.planes("lava.places")
            lava = Shape(
                positions: try places("lava"),
                places: (0..<(lavaPlaces.count / 2)).map { SIMD2(lavaPlaces[$0 * 2], 1 - lavaPlaces[$0 * 2 + 1]) },
                corners: try pack.corners("lava.corners")
            )
            rock = try pack.picture("rock")
            bank = try pack.picture("bank")
            glows = try header.crops.indices.map { try pack.picture("glow\($0)") }
            sky = try PlaceLight.picture(of: try pack.values("sky"), width: 256, height: 128)
            tables = try Tables(pack, ground: ground, device: device)
        }
    }

    /// What the kernels read.
    private struct Tables: @unchecked Sendable {
        let ground: any MTLBuffer
        /// Per column of the liquid's picture: how far down the stream it lies, how wide the stream is there, and how
        /// much the plates on it are drawn together.
        let lanes: any MTLBuffer
        /// How hot the liquid is on the whole at every place, how far into the dusk that is, and the haze over it.
        let rim: any MTLTexture
        let noise: any MTLTexture
        /// Per place on a map of the glow's warmth: the stretch of lava nearest to it, how much that alone counts,
        /// and where the place is.
        let heat: [any MTLBuffer]
        /// How much liquid each stretch holds.
        let share: any MTLBuffer
        /// How bright each stretch is right now, and the same evened out over its neighbours, near and wide.
        let bright: any MTLBuffer
        let even: any MTLBuffer
        /// How much each stretch lights the deck.
        let beside: [Float]

        init(_ pack: PlacePack<Header>, ground points: [SIMD4<Float>], device: any MTLDevice) throws {
            let header = pack.header
            func buffer<Value: BitwiseCopyable>(_ values: [Value]) throws -> any MTLBuffer { try PlaceMetal.buffer(values, on: device) }
            ground = try buffer(points)
            lanes = try buffer(pack.planes("lanes", as: Float.self))
            rim = try PlaceMetal.texture(.rgba8Unorm, header.rim[0], header.rim[1], holding: pack.values("rim", as: UInt8.self), texel: 4, on: device)
            noise = try PlaceMetal.texture(.r8Snorm, 256, 256, slices: 6, holding: pack.values("noise", as: UInt8.self), texel: 1, on: device)
            heat = try header.heat.indices.map { try buffer(pack.planes("heat\($0)", as: Float.self)) }
            share = try buffer(pack.values("share", as: Float.self))
            beside = try pack.values("beside")
            let bins = header.columns / header.bin
            bright = try PlaceMetal.buffer(length: bins * 4, storage: .storageModeShared, on: device)
            even = try PlaceMetal.buffer(length: bins * 8, storage: .storageModePrivate, on: device)
        }
    }

    private static func mesh(_ pack: Unpacked) throws -> LowLevelMesh {
        let corners = pack.corners
        let mesh = try LowLevelMesh(descriptor: .init(
            vertexCapacity: pack.ground.count,
            vertexAttributes: [
                .init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
                .init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0),
            ],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: 16), .init(bufferIndex: 1, bufferStride: 8)],
            indexCapacity: corners.count, indexType: .uint32
        ))
        pack.ground.withUnsafeBytes { from in mesh.withUnsafeMutableBytes(bufferIndex: 0) { $0.copyMemory(from: from) } }
        corners.withUnsafeBytes { from in mesh.withUnsafeMutableIndices { $0.copyMemory(from: from) } }
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for p in pack.ground {
            low = simd_min(low, SIMD3(p.x, p.y, p.z))
            high = simd_max(high, SIMD3(p.x, p.y, p.z))
        }
        mesh.parts.replaceAll(pack.parts.enumerated().map { i, part in
            LowLevelMesh.Part(
                indexOffset: part.lowerBound * 4, indexCount: part.count, topology: .triangle, materialIndex: i,
                bounds: BoundingBox(min: low, max: high)
            )
        })
        return mesh
    }

    // MARK: Light

    private enum Light {
        /// The low sun behind the clouds.
        static let sun = PlaceLight.Sun(
            toward: [-0.6824, 0.5, -0.5332], halfAngle: 6 * .pi / 180, strength: 450_000,
            colour: NSColor(srgbRed: 1, green: 0.968, blue: 0.935, alpha: 1)
        )
        static let skyStrength: Float = 1.7
        static let understoreyShare: Float = 0.45
        /// The lava's light on the deck: where it comes from, and how strong it is.
        static let lamps: [(at: SIMD3<Float>, strength: Float)] = [
            ([-0.256, -0.082, 0.234], 0.45), ([-0.171, -0.082, 0.313], 0.30), ([-0.328, -0.082, 0.118], 0.25),
        ]
        static let lampStrength: Float = 190
        static let lampColour = NSColor(srgbRed: 1, green: 0.37, blue: 0.11, alpha: 1)
    }
    private var lavaLamps: [Entity] = []
    /// How bright the lava beside the deck is, 1 being usual, as the lamps show it now.
    private var shownHeat: Float = 1

    func stand() async throws {
        for place in Light.lamps {
            let lamp = Entity()
            lamp.components.set(PointLightComponent(color: Light.lampColour, intensity: 0, attenuationRadius: 0.6))
            lamp.position = place.at
            root.addChild(lamp)
            lavaLamps.append(lamp)
        }
        if let sky { try await dusk.stand(in: root, sky: sky) }
        sky = nil
        show(skin, from: nil, progress: 1)
    }

    func light(forPartReaching top: Float) -> Entity { dusk.light(forPartReaching: top) }

    func show(_ skin: TurntableSkin, from: TurntableSkin?, progress: Float) {
        dusk.show(skin, from: from, progress: progress)
        lightLava()
    }

    private func lightLava() {
        for (lamp, place) in zip(lavaLamps, Light.lamps) {
            guard var light = lamp.components[PointLightComponent.self] else { continue }
            light.intensity = Light.lampStrength * place.strength * dusk.gain * shownHeat
            lamp.components.set(light)
        }
    }

    // MARK: Movement

    /// How the lava moves (Amit, 2026-12-22: "we need to see the lava flowing in the viens"). The liquid drifts down
    /// the crack in one piece, a little quicker where the crack is narrow, and bends slowly as it goes; the plates
    /// of crust on it cool and melt again.
    private enum Current {
        /// Metres a second where the crack is as wide as it mostly is.
        static let speed = 0.018
        /// The current swells a little: how much, and over how many seconds.
        static let swells: [(share: Double, time: Double)] = [(0.13, 5.3), (0.07, 2.9)]
        /// How fast the liquid bends out of true, in metres a second, and the paces the kernel uses.
        static let creep = 0.0020, paces = [1.0, 0.4, 0.6, 0.5, 0.3]
        /// Metres after which every pattern the kernel draws along the stream is back where it started: a whole
        /// number of the noise's tiles and of the plates' cells.
        static let round = 6.72
        static let tile = 0.064, wideTile = 0.32
        /// Seconds after which every plate is back at the same point of cooling and melting.
        static let plates = 240.0
    }

    /// Whether the lava may move at all; with Reduce Motion it stands still.
    var mayMove = true
    /// The frames' own time, in seconds, for when the wall clock is not followed (stills).
    private var time: Double = 0
    /// Set in the app: the wall-clock moment the lava's clock started.
    private var liveStart: CFTimeInterval?
    /// How far the camera has gone from view 2 up to straight above, 0...1, as the picture is laid for it.
    private var laidGlide: Float = -1

    private var now: Double { liveStart.map { CACurrentMediaTime() - $0 } ?? time }

    func followWallClock() { liveStart = CACurrentMediaTime() - time }

    func advance(by dt: Float) {
        time += Double(dt)
        if mayMove { run() }
    }

    var isMoving: Bool { mayMove }
    var untilNextMove: TimeInterval? { mayMove ? 0 : nil }

    /// The picture is true from view 2, 45 degrees up. From straight above, what stands out of the ground would be
    /// smeared by as much as it is high, so there the picture lies as on flat ground. In between it slides.
    func look(from camera: SceneCamera) {
        let up = simd_normalize(camera.position - camera.target).y
        let elevation = asin(min(max(up, -1), 1)) * 180 / .pi
        let glide = min(max((elevation - 45) / 45, 0), 1)
        if abs(glide - laidGlide) > 0.0005 { lay(glide: glide) }
    }

    private struct LensTable {
        var at: SIMD4<Float>, ahead: SIMD4<Float>, right: SIMD4<Float>, up: SIMD4<Float>
        /// The parts of the canvas the two pictures of the glow hold.
        var glow: (SIMD4<Float>, SIMD4<Float>)
        var scale: SIMD2<Float>, shift: SIMD2<Float>, picture: SIMD2<Float>, margin: SIMD2<Float>, canvas: SIMD2<Float>
        var ground: Float, glide: Float
    }

    private func lay(glide: Float) {
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return }
        let lens = header.lens
        let four = { (v: [Float]) in SIMD4(v[0], v[1], v[2], 0) }, two = { (v: [Float]) in SIMD2(v[0], v[1]) }
        var table = LensTable(
            at: four(lens.at), ahead: four(lens.ahead), right: four(lens.right), up: four(lens.up),
            glow: (SIMD4(header.crops[0]), SIMD4(header.crops[1])),
            scale: [lens.wide, lens.tall], shift: two(lens.shift), picture: two(lens.picture), margin: two(lens.margin),
            canvas: two(lens.canvas), ground: header.ground, glide: glide
        )
        encoder.setComputePipelineState(kernels["lay"]!)
        encoder.setBuffer(tables.ground, offset: 0, index: 0)
        encoder.setBuffer(mesh.replace(bufferIndex: 1, using: commands), offset: 0, index: 1)
        encoder.setBytes(&table, length: MemoryLayout<LensTable>.stride, index: 2)
        PlaceMetal.run(kernels["lay"]!, over: tables.ground.length / 16, with: encoder)
        encoder.endEncoding()
        commands.commit()
        laidGlide = glide
    }

    private struct FlowTable {
        /// How far the liquid has come, less whole rounds, and how many of those there were.
        var gone: Float, rounds: Int32
        /// Seconds, for the plates' cooling.
        var clock: Float
        var columns: UInt32, side: UInt32, rows: UInt32
        var creep: (Float, Float, Float, Float, Float)
        var bin: UInt32
        /// How the patches of warmth drift over the banks.
        var drift: SIMD2<Float>
        var usual: Float, scale: Float
        var hue: SIMD3<Float>
    }

    private static let ribbonLevels = 3

    /// Works out the lava as it is right now, and what it gives off.
    private func run() {
        warmDeck()
        guard let commands = queue.makeCommandBuffer() else { return }
        let t = now, turn = 2 * Double.pi
        let rest = { (x: Double, by: Double) in x - by * (x / by).rounded(.down) }
        let swell = Current.swells.reduce(0) { $0 + $1.share * $1.time / turn * (1 - cos(turn * t / $1.time)) }
        let gone = Current.speed * (t + swell), rounds = (gone / Current.round).rounded(.down)
        let creep = Current.paces.map { Float(rest(Current.creep * $0 * t, Current.tile)) }
        var table = FlowTable(
            gone: Float(gone - rounds * Current.round), rounds: Int32(truncatingIfNeeded: Int(rounds)),
            clock: Float(rest(t, Current.plates)),
            columns: UInt32(header.columns), side: UInt32(header.side), rows: UInt32(header.rows),
            creep: (creep[0], creep[1], creep[2], creep[3], creep[4]), bin: UInt32(header.bin),
            drift: [Float(rest(0.012 * t, Current.wideTile)), Float(rest(0.016 * t, Current.wideTile))],
            usual: header.usual, scale: header.scale, hue: [header.hue[0], header.hue[1], header.hue[2]]
        )
        let size = MemoryLayout<FlowTable>.stride, bins = header.columns / header.bin
        let liquid = ribbon.replace(using: commands)
        func pass(_ name: String, over width: Int, by height: Int = 1, _ body: (any MTLComputeCommandEncoder) -> Void) {
            guard let state = kernels[name], let encoder = commands.makeComputeCommandEncoder() else { return }
            encoder.setComputePipelineState(state)
            encoder.setBytes(&table, length: size, index: 0)
            body(encoder)
            PlaceMetal.run(state, over: width, by: height, with: encoder)
            encoder.endEncoding()
        }
        pass("flow", over: header.columns, by: header.rows) { encoder in
            encoder.setBuffer(tables.lanes, offset: 0, index: 1)
            encoder.setTexture(liquid, index: 0)
            encoder.setTexture(tables.noise, index: 1)
            encoder.setTexture(tables.rim, index: 2)
        }
        pass("gather", over: bins) { encoder in
            encoder.setTexture(liquid, index: 0)
            encoder.setBuffer(tables.bright, offset: 0, index: 1)
        }
        pass("spread", over: bins) { encoder in
            encoder.setBuffer(tables.bright, offset: 0, index: 1)
            encoder.setBuffer(tables.share, offset: 0, index: 2)
            encoder.setBuffer(tables.even, offset: 0, index: 3)
        }
        for (i, map) in warmth.enumerated() {
            let target = map.replace(using: commands)
            pass("warm", over: header.heat[i][0], by: header.heat[i][1]) { encoder in
                encoder.setTexture(target, index: 0)
                encoder.setTexture(tables.noise, index: 1)
                encoder.setBuffer(tables.even, offset: 0, index: 1)
                encoder.setBuffer(tables.heat[i], offset: 0, index: 2)
            }
        }
        if Self.ribbonLevels > 1, let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: liquid)
            blit.endEncoding()
        }
        commands.commit()
    }

    /// Lights the deck by the lava as it was a picture ago, which the kernels have left in `bright`.
    private func warmDeck() {
        let bright = tables.bright.contents().assumingMemoryBound(to: Float.self)
        var heat: Float = 0
        for (i, weight) in tables.beside.enumerated() { heat += weight * bright[i] }
        guard heat > 0 else { return }
        heat = min(max(heat / header.usual, 0.6), 1.4)
        guard abs(heat - shownHeat) > 0.004 else { return }
        shownHeat = heat
        lightLava()
    }

    // MARK: Kernels

    /// `lay`, one thread per point of the ground: where on the canvas it is seen by the picture's own camera.
    /// `flow`, one thread per texel of the liquid's picture: how hot it is there. The picture says how hot each reach
    /// of the stream is on the whole; over that drift plates of dark crust with bright seams between them.
    /// `gather` and `spread`: how bright each stretch is, and that evened out over a short and a long reach.
    /// `warm`: how bright the glow is at every place on the banks, by the lava beside it.
    private nonisolated static let kernelSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Lens { float4 at, ahead, right, up, glow[2]; float2 scale, shift, picture, margin, canvas; float ground, glide; };

    static float2 seen(float3 p, constant Lens &l) {
        const float3 d = float3(p.x, -p.z, p.y) - l.at.xyz;
        const float far = dot(d, l.ahead.xyz);
        const float2 at = float2(dot(d, l.right.xyz), dot(d, l.up.xyz)) / far * l.scale + l.shift;
        return (float2(at.x, 1.0f - at.y) * l.picture + l.margin) / l.canvas;
    }

    kernel void lay(device const float4 *points [[buffer(0)]], device packed_float2 *places [[buffer(1)]],
                    constant Lens &l [[buffer(2)]], uint i [[thread_position_in_grid]]) {
        const float4 p = points[i];
        const uint kind = uint(p.w + 0.5f), part = kind >> 1;
        const float2 true45 = seen(p.xyz, l), flat = seen(float3(p.x, (kind & 1) == 1 ? p.y : l.ground, p.z), l);
        float2 at = mix(true45, flat, l.glide);
        if (part > 0) {
            const float4 own = l.glow[part - 1];
            at = (at * l.canvas - own.xy) / (own.zw - own.xy);
        }
        places[i] = float2(at.x, 1.0f - at.y);
    }

    struct Flow {
        float gone;
        int rounds;
        float clock;
        uint columns, side, rows;
        float creep[5];
        uint bin;
        float2 drift;
        float usual, scale;
        float3 hue;
    };

    enum Noise { bend, bend2, melt, slow, fine, wander };

    static float ss(float a, float b, float x) {
        const float t = clamp((x - a) / (b - a), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }

    static float pick(texture2d_array<float> noise, Noise which, float2 at, float span) {
        constexpr sampler tiles(address::repeat, filter::linear);
        return noise.sample(tiles, at / span + 0.5f / 256.0f, uint(which)).r * 4.0f;
    }

    static float4 chance(int2 c, uint salt) {
        uint a = uint(c.x) * 0x9E3779B9u ^ uint(c.y) * 0x85EBCA6Bu ^ salt * 0xC2B2AE35u;
        a ^= a >> 15; a *= 0x2C1B3C6Du; a ^= a >> 12; a *= 0x297A2D39u; a ^= a >> 15;
        const uint b = a * 1664525u + 1013904223u, d = b * 1664525u + 1013904223u, e = d * 1664525u + 1013904223u;
        return float4(a >> 8, b >> 8, d >> 8, e >> 8) / 16777216.0f;
    }

    /// The colours of glowing lava by how hot it is, as they are in the picture.
    static float3 glow(float h) {
        const float3 c[9] = { float3(0.010f, 0.0005f, 0.0003f), float3(0.080f, 0.0030f, 0.0010f), float3(0.30f, 0.0120f, 0.0025f),
            float3(0.60f, 0.043f, 0.0050f), float3(0.84f, 0.115f, 0.0080f), float3(0.96f, 0.240f, 0.0150f), float3(1.0f, 0.40f, 0.030f),
            float3(1.0f, 0.60f, 0.065f), float3(1.0f, 0.82f, 0.20f) };
        const float x = clamp(h, 0.0f, 1.0f) * 8.0f; const int i = min(int(x), 7);
        return mix(c[i], c[i + 1], x - float(i));
    }

    /// The plates of crust that ride on the liquid: how far in from the nearest seam between two of them a spot lies, in
    /// metres, and which one it is on.
    struct Plate { float in; float4 who; };

    static Plate plate(float2 p, float2 size, int rounds, uint salt) {
        const int2 home = int2(floor(p / size));
        float2 to[9], own = 0.0f;
        float near = 1e9f;
        int2 mine = 0;
        for (int k = 0; k < 9; k++) {
            const int2 at = home + int2(k % 3 - 1, k / 3 - 1);
            to[k] = (float2(at) + 0.5f + (chance(at - int2(rounds, 0), salt).xy - 0.5f) * 0.95f) * size - p;
            if (length_squared(to[k]) < near) { near = length_squared(to[k]); own = to[k]; mine = at; }
        }
        float in = 1e9f;
        for (int k = 0; k < 9; k++) {
            const float2 across = to[k] - own;
            if (length_squared(across) > 1e-10f) in = min(in, dot(0.5f * (to[k] + own), normalize(across)));
        }
        return { in, chance(mine - int2(rounds, 0), salt + 11u) };
    }

    kernel void flow(constant Flow &f [[buffer(0)]], device const float4 *lanes [[buffer(1)]], texture2d<float, access::write> out [[texture(0)]],
                     texture2d_array<float> noise [[texture(1)]], texture2d<float> rim [[texture(2)]], uint2 at [[thread_position_in_grid]]) {
        const float4 lane = lanes[at.x];
        const float n = float(at.y) / float(f.rows - 1) * 2.0f - 1.0f, wide = lane.y;
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        const float4 fixed = rim.sample(s, (float2(at) + 0.5f) / float2(f.columns, f.rows));
        const float bank = min((1.0f - abs(n)) * wide * 0.5f, fixed.a * 0.006f);  // metres to the nearer bank
        const float2 here = float2(lane.x, n * wide * 0.5f);                    // where this is, standing still
        const float2 p = float2(lane.x - f.gone, here.y * lane.z);              // where it is on the skin that drifts by
        // the skin gives: it is bent slowly as it goes
        const float2 way = float2(
            pick(noise, bend, p + float2(f.creep[0], f.creep[1]), 0.064f) + 0.7f * pick(noise, bend2, p + float2(-f.creep[0], 0.020f), 0.064f),
            pick(noise, bend2, p + float2(f.creep[2], 0.041f), 0.064f) + 0.7f * pick(noise, bend, p + float2(-f.creep[3], 0.013f - f.creep[4]), 0.064f)
        );
        const float small = pick(noise, fine, p, 0.064f), blot = pick(noise, melt, p, 0.064f), broad = pick(noise, slow, p, 0.32f);
        const float2 q = p + 0.0010f * way + 0.00022f * small;
        // large plates with smaller ones broken off between them
        const Plate big = plate(q, float2(0.0210f, 0.0140f), f.rounds * 320, 1u);
        const Plate bit = plate(q + 0.0004f * way.yx, float2(0.0070f, 0.0052f), f.rounds * 960, 2u);
        // every plate cools and melts again, each in its own time
        const float beat = sin(6.28318530718f * (f.clock / 240.0f * (7.0f + floor(big.who.x * 7.0f)) + big.who.y));
        const float cool = ss(-0.75f, 0.75f, 0.45f * beat + 1.7f * (big.who.z - 0.42f)) * mix(0.55f, 1.0f, ss(0.006f, 0.016f, wide));
        const float gap = 0.0004f + 0.0013f * ss(-0.6f, 1.6f, blot) + 0.0012f * (1.0f - cool);   // half as wide as the seam
        const float crust = ss(gap, gap + 0.0019f, big.in);
        const float shard = ss(0.0002f, 0.0009f, bit.in) * step(0.35f, bit.who.x);

        const float heart = fixed.r + 0.10f + 0.05f * broad;                       // how hot the liquid is between them
        float h = heart + 0.12f + 0.035f * small + 0.05f * blot;
        h = mix(h, heart - 0.12f - 0.10f * bit.who.w + 0.04f * small, 0.45f * shard * (1.0f - crust));
        const float inner = heart - 0.17f - 0.25f * cool + 0.045f * small + 0.06f * blot + 0.06f * (1.0f - ss(0.0f, 0.0011f, bit.in));
        h = mix(h, inner, crust);
        h += 0.05f * exp(-pow((big.in - gap * 0.6f) / 0.0005f, 2.0f));
        const float ragged = bank + 0.0006f * pick(noise, bend, here, 0.064f) + 0.0004f * pick(noise, fine, here, 0.064f);
        // it cools to a deep red where it touches the rock
        h = mix(min(h, 0.33f), h, ss(-0.0003f, min(0.0052f, 0.33f * wide), ragged));
        h = max(h, 0.17f + 0.02f * small);
        float3 colour = glow(h);
        // the coolest have a skin that shows the dusk more than the heat
        const float solid = cool * ss(0.0010f, 0.0030f, big.in - gap) * ss(0.0010f, 0.0040f, bank);
        const float3 skin = mix(float3(0.085f, 0.020f, 0.012f), float3(0.105f, 0.045f, 0.036f), big.who.w) * (0.90f + 0.22f * small + 0.12f * blot);
        colour = mix(colour, max(skin, 0.0f), 0.55f * solid);
        out.write(float4(colour * fixed.g + f.hue * fixed.b / 8.0f, 1.0f), at);
    }

    kernel void gather(constant Flow &f [[buffer(0)]], device float *bright [[buffer(1)]],
                       texture2d<float, access::read> liquid [[texture(0)]], uint i [[thread_position_in_grid]]) {
        float sum = 0.0f, count = 0.0f;
        for (uint x = i * f.bin + 1; x < (i + 1) * f.bin; x += 3) {
            for (uint y = 2; y < f.rows; y += 5) {
                sum += dot(liquid.read(uint2(x, y)).rgb, float3(0.5f, 0.4f, 0.1f));
                count += 1.0f;
            }
        }
        bright[i] = sum / count;
    }

    kernel void spread(constant Flow &f [[buffer(0)]], device const float *bright [[buffer(1)]],
                       device const float *share [[buffer(2)]], device float2 *even [[buffer(3)]],
                       uint i [[thread_position_in_grid]]) {
        const int split = int(f.side / f.bin), all = int(f.columns / f.bin), here = int(i);
        const int first = here < split ? 0 : split, last = here < split ? split : all;
        float2 sum = 0.0f, weight = 1e-6f;
        for (int j = max(first, here - 60); j < min(last, here + 61); j++) {
            const float d = float(j - here);
            const float2 w = float2(exp(-d * d / 40.0f), exp(-d * d / 1250.0f)) * share[j];
            sum += w * bright[j];
            weight += w;
        }
        even[i] = sum / weight / f.usual;
    }

    kernel void warm(constant Flow &f [[buffer(0)]], device const float2 *even [[buffer(1)]],
                     device const float4 *places [[buffer(2)]], texture2d<float, access::write> out [[texture(0)]],
                     texture2d_array<float> noise [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
        const float4 p = places[at.y * out.get_width() + at.x];
        const uint i = uint(p.x);
        const float2 around = mix(even[i], even[min(i + 1, f.columns / f.bin - 1)], fract(p.x));
        const float heat = pow(clamp(mix(around.y, around.x, p.y), 0.35f, 1.8f), 0.8f);
        const float wander_ = clamp(pick(noise, wander, float2(p.z - f.drift.x, f.drift.y - p.w), 0.32f), -2.0f, 2.0f);
        out.write(float4(min(heat * (1.0f + 0.10f * wander_) / f.scale, 1.0f)), at);
    }
    """
}
