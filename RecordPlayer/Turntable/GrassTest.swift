#if DEBUG
import AppKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Metal
import RealityKit
import UniformTypeIdentifiers

/// Debug only: a feasibility test, not a feature. A lawn of real 3D grass blades around the deck, swayed by a looping
/// wind that a Metal compute kernel writes into a `LowLevelMesh` on every drawn frame.
///
///     RecordPlayer --grass <dir> [--grass-wind 1] [--grass-wind-file wind.json] [--grass-log]   (live app)
///     RecordPlayer --snapshot out.png ... --grass <dir> [--grass-wind 1] [--grass-wind-file wind.json]
///         [--grass-time 0] [--grass-frames 120 --grass-fps 30] [--grass-probe 0,1,2]          (still tool)
///
/// The wind is gusts in a loop (`Wind2`): a gust front crosses the lawn along `wind.dir`, and between gusts every
/// blade sits exactly on its rest position. The live app's grass clock follows the wall clock; the view draws while a
/// gust is on the lawn and wakes itself once at the next gust (`DeckRenderer`). With Reduce Motion the lawn stands still.
///
/// `<dir>` holds `grass.bin` and `grass.json` (format in build/grass-test/tools/make_test_grass.py) and an optional
/// `soil.png`. The blades' colours are final display colours, drawn unlit and unchanged. With grass on, the metal
/// table and the deck's mirrored copy leave the scene; the deck stands in the lawn and keeps its own light.
@MainActor
final class GrassLawn {
    let root = Entity()
    /// The grass clock, in seconds. The still tool sets it or advances it by each frame's time; in the live app it
    /// follows the wall clock from `liveStart`.
    private(set) var time: Double = 0
    /// Set in the live app: the wall-clock moment the grass clock started.
    private var liveStart: CFTimeInterval?
    /// Whether the grass may move; the live app ties it to Reduce Motion.
    var allowsMotion: () -> Bool = { true }
    /// The wind in force: built-in defaults, then `wind2` in grass.json, then `--grass-wind-file`.
    let wind: Wind2
    /// The loop-time windows, [start, end) with end possibly past the loop, in which any blade moves.
    private(set) var windows: [(start: Double, end: Double)] = []
    /// Whether the mesh holds the rest pose, so nothing needs writing while the lawn is still.
    private var atRestPose = false
    private var aMin: Float = 0
    let bladeCount: Int
    let triangleCount: Int

    private let meta: Meta
    private let windScale: Float
    private let mesh: LowLevelMesh
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    private let rest: any MTLBuffer
    private let blades: any MTLBuffer
    private let rows: Int, across: Int
    private var lastDispatch: (any MTLCommandBuffer)?

    struct Meta: Decodable {
        /// Only the directions are read from the file's own wind; the rest of it belonged to the first wind test.
        struct Wind: Decodable {
            var dir: [Float]
            var perp: [Float]
        }
        struct Rect: Decodable { var minX: Float; var maxX: Float; var minZ: Float; var maxZ: Float }
        var blades: Int
        var rows: Int
        var across: Int
        var wind: Wind
        var groundY: Float
        var rect: Rect
        var soil: String?
        var soilColor: [Float]
        var wind2: Wind2.Override?
    }

    /// Gusts in a loop. Times in seconds, `speed` in metres a second.
    struct Wind2 {
        struct Gust: Decodable { var start: Float; var strength: Float }
        var loop: Float = 24
        var gusts: [Gust] = [.init(start: 1.0, strength: 1.0), .init(start: 14.5, strength: 0.65)]
        var speed: Float = 1.2
        var rise: Float = 0.5, hold: Float = 1.0, fall: Float = 1.8, tail: Float = 0.7
        var gust: Float = 0.10, flutter: Float = 0.02, wobble: Float = 0.2, profile: Float = 1.8
        var flutterCycleScale: Float = 3

        /// The same fields, each optional: what a file sets replaces the default.
        struct Override: Decodable {
            var loop: Float?
            var gusts: [Gust]?
            var speed: Float?
            var rise: Float?, hold: Float?, fall: Float?, tail: Float?
            var gust: Float?, flutter: Float?, wobble: Float?, profile: Float?
            var flutterCycleScale: Float?
        }

        mutating func apply(_ o: Override?) {
            guard let o else { return }
            loop = o.loop ?? loop
            gusts = o.gusts.map { Array($0.prefix(4)) } ?? gusts
            speed = o.speed ?? speed
            rise = o.rise ?? rise
            hold = o.hold ?? hold
            fall = o.fall ?? fall
            tail = o.tail ?? tail
            gust = o.gust ?? gust
            flutter = o.flutter ?? flutter
            wobble = o.wobble ?? wobble
            profile = o.profile ?? profile
            flutterCycleScale = o.flutterCycleScale ?? flutterCycleScale
        }
    }

    enum Failure: Error, CustomStringConvertible {
        case bad(String)
        var description: String { if case let .bad(text) = self { return text }; return "" }
    }

    // MARK: Launch flags

    /// `--grass <dir>`, if given: the lawn, loaded. Prints why it could not be.
    static func fromLaunchFlags() async -> GrassLawn? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--grass"), args.count > index + 1 else { return nil }
        let scale = args.firstIndex(of: "--grass-wind").flatMap { args.count > $0 + 1 ? Float(args[$0 + 1]) : nil } ?? 1
        do {
            let clock = ContinuousClock(), start = clock.now
            let lawn = try await GrassLawn(folder: URL(fileURLWithPath: args[index + 1], isDirectory: true), windScale: scale)
            print("GRASS loaded \(lawn.bladeCount) blades, \(lawn.triangleCount) triangles in \(clock.now - start), "
                + "motion: LowLevelMesh + Metal compute")
            print(lawn.windowsDescription)
            return lawn
        } catch {
            print("GRASS cannot load \(args[index + 1]): \(error)")
            return nil
        }
    }

    // MARK: Building

    init(folder: URL, windScale: Float) async throws {
        self.windScale = windScale
        let json = try Data(contentsOf: folder.appendingPathComponent("grass.json"))
        let meta = try JSONDecoder().decode(Meta.self, from: json)
        self.meta = meta
        var wind = Wind2()
        wind.apply(meta.wind2)
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--grass-wind-file"), args.count > index + 1 {
            let file = try Data(contentsOf: URL(fileURLWithPath: args[index + 1]))
            wind.apply(try JSONDecoder().decode(Wind2.Override.self, from: file))
        }
        self.wind = wind

        let data = try Data(contentsOf: folder.appendingPathComponent("grass.bin"), options: .mappedIfSafe)
        guard data.count >= 16, data.prefix(4) == Data("GRS1".utf8) else { throw Failure.bad("grass.bin: no GRS1 header") }
        func u32(_ at: Int) -> Int { Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }) }
        let n = u32(4), rows = u32(8), across = u32(12)
        let vertices = n * rows * across
        let positionBytes = vertices * 12, colourBytes = vertices * 4, bladeBytes = n * 48
        guard rows >= 2, across >= 2, data.count == 16 + positionBytes + colourBytes + bladeBytes else {
            throw Failure.bad("grass.bin: size \(data.count) does not match \(n) x \(rows) x \(across)")
        }
        bladeCount = n
        self.rows = rows
        self.across = across
        let indicesPerBlade = (rows - 1) * (across - 1) * 6
        triangleCount = n * indicesPerBlade / 3

        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure.bad("no Metal device")
        }
        self.queue = queue
        let library = try await device.makeLibrary(source: Self.kernelSource, options: nil)
        guard let function = library.makeFunction(name: "sway") else { throw Failure.bad("no sway kernel") }
        pipeline = try await device.makeComputePipelineState(function: function)
        guard
            let rest = data.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress! + 16, length: positionBytes) }),
            let blades = data.withUnsafeBytes({
                device.makeBuffer(bytes: $0.baseAddress! + 16 + positionBytes + colourBytes, length: bladeBytes)
            })
        else { throw Failure.bad("cannot make buffers") }
        self.rest = rest
        self.blades = blades

        // The colour atlas: each blade a block of `across` x `rows` texels, root row at the top of its block.
        let perLine = max(1, min(n, 8190 / across))
        let atlasWidth = perLine * across, atlasHeight = (n + perLine - 1) / perLine * rows
        var atlas = [UInt8](repeating: 255, count: atlasWidth * atlasHeight * 4)
        data.withUnsafeBytes { raw in
            let colours = raw.baseAddress!.advanced(by: 16 + positionBytes).assumingMemoryBound(to: UInt8.self)
            for b in 0..<n {
                let x0 = b % perLine * across, y0 = b / perLine * rows
                for r in 0..<rows {
                    let source = colours + (b * rows + r) * across * 4
                    atlas.withUnsafeMutableBytes { target in
                        (target.baseAddress! + ((y0 + r) * atlasWidth + x0) * 4).copyMemory(from: source, byteCount: across * 4)
                    }
                }
            }
        }
        let atlasImage = try Self.image(rgba: atlas, width: atlasWidth, height: atlasHeight)

        // The mesh: positions (rewritten every frame by the kernel) in buffer 0, atlas coordinates in buffer 1.
        let descriptor = LowLevelMesh.Descriptor(
            vertexCapacity: vertices,
            vertexAttributes: [
                .init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
                .init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0),
            ],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: 12), .init(bufferIndex: 1, bufferStride: 8)],
            indexCapacity: n * indicesPerBlade, indexType: .uint32
        )
        mesh = try LowLevelMesh(descriptor: descriptor)
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        data.withUnsafeBytes { raw in
            let points = raw.baseAddress!.advanced(by: 16).assumingMemoryBound(to: Float.self)
            mesh.withUnsafeMutableBytes(bufferIndex: 0) { target in
                target.baseAddress!.copyMemory(from: points, byteCount: positionBytes)
            }
            for v in 0..<vertices {
                let p = SIMD3<Float>(points[v * 3], points[v * 3 + 1], points[v * 3 + 2])
                low = simd_min(low, p)
                high = simd_max(high, p)
            }
        }
        mesh.withUnsafeMutableBytes(bufferIndex: 1) { target in
            let uv = target.bindMemory(to: SIMD2<Float>.self)
            for b in 0..<n {
                let x0 = b % perLine * across, y0 = b / perLine * rows
                for r in 0..<rows {
                    for a in 0..<across {
                        uv[(b * rows + r) * across + a] = Self.uv(
                            x: x0 + a, y: y0 + r, width: atlasWidth, height: atlasHeight
                        )
                    }
                }
            }
        }
        mesh.withUnsafeMutableIndices { target in
            let index = target.bindMemory(to: UInt32.self)
            var i = 0
            for b in 0..<n {
                for r in 0..<(rows - 1) {
                    for a in 0..<(across - 1) {
                        func v(_ r: Int, _ a: Int) -> UInt32 { UInt32((b * rows + r) * across + a) }
                        // The quad (r,a), (r+1,a), (r+1,a+1), (r,a+1), as two triangles.
                        for corner in [v(r, a), v(r + 1, a), v(r + 1, a + 1), v(r, a), v(r + 1, a + 1), v(r, a + 1)] {
                            index[i] = corner
                            i += 1
                        }
                    }
                }
            }
        }
        // The farthest any tip can move, so the bounds never cut swaying blades off, and the spread of the blades
        // along the wind, which sets when the gust front reaches each.
        var reach: Float = 0, aMin = Float.infinity, aMax = -Float.infinity
        let dir = meta.wind.dir
        blades.contents().withMemoryRebound(to: Float.self, capacity: n * 12) { b in
            for i in 0..<n {
                reach = max(reach, abs(b[i * 12 + 3]))
                let a = b[i * 12] * dir[0] + b[i * 12 + 1] * dir[1]
                aMin = min(aMin, a)
                aMax = max(aMax, a)
            }
        }
        self.aMin = aMin
        let strongest = wind.gusts.map { abs($0.strength) }.reduce(0, +)
        reach = reach * strongest * (wind.gust * (1 + wind.wobble) + wind.flutter) * max(abs(windScale), 1) + 0.01
        // Gust j moves something only from its start until its front has crossed the lawn and the last blade has
        // settled: arrival is at most (aMax - aMin) / speed + 0.43 + 0.43 (front) + 0.35 (jitter).
        let length = Double((aMax - aMin) / wind.speed) + 0.86 + 0.35
            + Double(wind.rise + wind.hold + wind.fall + wind.tail)
        windows = windScale == 0 ? [] : wind.gusts.map { gust in
            let start = Self.wrap(Double(gust.start), Double(wind.loop))
            return (start, start + length)
        }
        mesh.parts.replaceAll([LowLevelMesh.Part(
            indexCount: n * indicesPerBlade, topology: .triangle, materialIndex: 0,
            bounds: BoundingBox(min: low - [reach, reach, reach], max: high + [reach, reach, reach])
        )])

        let sampler = Self.sampler()
        let atlasTexture = try await TextureResource(
            image: Self.tagged(atlasImage), options: .init(semantic: .color, compression: .none, mipmapsMode: .none)
        )
        var grassSurface = UnlitMaterial(applyPostProcessToneMap: false)
        grassSurface.color = .init(tint: .white, texture: .init(atlasTexture, sampler: sampler))
        grassSurface.faceCulling = .none
        let grass = ModelEntity(mesh: try await MeshResource(from: mesh), materials: [grassSurface])
        grass.name = "grass"
        grass.components.set(DynamicLightShadowComponent(castsShadow: false))
        root.addChild(grass)

        // The soil: one quad over `rect`, the picture's top row at minZ.
        let r = meta.rect
        var soilSurface = UnlitMaterial(applyPostProcessToneMap: false)
        let soilImage: CGImage
        if let soil = meta.soil,
           let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(soil) as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            soilImage = image
        } else {
            let c = meta.soilColor.map { UInt8(min(max($0, 0), 1) * 255 + 0.5) }
            soilImage = try Self.image(rgba: [UInt8](repeating: 0, count: 16 * 4).enumerated().map {
                $0.offset % 4 == 3 ? 255 : c[$0.offset % 4]
            }, width: 4, height: 4)
        }
        let soilTexture = try await TextureResource(
            image: Self.tagged(soilImage), options: .init(semantic: .color, compression: .none, mipmapsMode: .allocateAndGenerateAll)
        )
        soilSurface.color = .init(tint: .white, texture: .init(soilTexture))
        var quad = MeshDescriptor(name: "soil")
        quad.positions = MeshBuffers.Positions([
            [r.minX, 0, r.minZ], [r.maxX, 0, r.minZ], [r.maxX, 0, r.maxZ], [r.minX, 0, r.maxZ],
        ])
        quad.textureCoordinates = MeshBuffers.TextureCoordinates([[0, 1], [1, 1], [1, 0], [0, 0]])
        // Counter-clockwise seen from above.
        quad.primitives = .triangles([0, 3, 2, 0, 2, 1])
        let soilEntity = ModelEntity(mesh: try MeshResource.generate(from: [quad]), materials: [soilSurface])
        soilEntity.name = "soil"
        // A fraction of a millimetre under the roots, so the roots never fight the soil for the same depth.
        soilEntity.position.y = meta.groundY - 0.0003
        soilEntity.components.set(DynamicLightShadowComponent(castsShadow: false))
        root.addChild(soilEntity)

        setTime(0)
    }

    /// Texture coordinates of the centre of texel (x, y) of a picture whose row 0 is its top.
    private static func uv(x: Int, y: Int, width: Int, height: Int) -> SIMD2<Float> {
        [(Float(x) + 0.5) / Float(width), 1 - (Float(y) + 0.5) / Float(height)]
    }

    /// RealityKit turns a picture's colours into Display P3 when it loads it and writes P3 values into the target
    /// unchanged, whatever the target's colour space. Measured: sRGB (128, 64, 32) came out as (120, 67, 38). So the
    /// sRGB bytes are tagged as P3, which makes the load an identity and the bytes reach the sRGB picture as they are.
    private static func tagged(_ image: CGImage) -> CGImage {
        image.copy(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!) ?? image
    }

    private static func sampler() -> MaterialParameters.Texture.Sampler {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = .notMipmapped
        d.sAddressMode = .clampToEdge
        d.tAddressMode = .clampToEdge
        return .init(d)
    }

    private static func image(rgba: [UInt8], width: Int, height: Int) throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { throw Failure.bad("cannot make an image") }
        return image
    }

    // MARK: Wind

    private static func wrap(_ t: Double, _ loop: Double) -> Double { t - loop * (t / loop).rounded(.down) }

    /// The grass clock wrapped into the loop.
    var loopTime: Double { Self.wrap(time, Double(wind.loop)) }

    /// Whether any blade moves at loop time `t`.
    func isMoving(at t: Double) -> Bool {
        let loop = Double(wind.loop), t = Self.wrap(t, loop)
        return windows.contains { t >= $0.start && t < $0.end || t + loop >= $0.start && t + loop < $0.end }
    }

    /// Seconds from loop time `t` until a window starts; 0 inside one, nil when none ever does.
    func secondsUntilMoving(at t: Double) -> Double? {
        if isMoving(at: t) { return 0 }
        let loop = Double(wind.loop), t = Self.wrap(t, loop)
        return windows.map { Self.wrap($0.start - t, loop) }.min()
    }

    func setTime(_ seconds: Double) {
        time = seconds
        dispatch()
    }

    /// Moves the clock on by a frame's time, or in the live app to the wall clock, and writes the blades only when
    /// they move, or once more to put them back on their rest pose.
    func advance(by seconds: Double) {
        if let liveStart {
            time = Self.wrap(CACurrentMediaTime() - liveStart, Double(wind.loop))
        } else {
            time += seconds
        }
        if allowsMotion() && isMoving(at: time) || !atRestPose { dispatch() }
    }

    /// Live app: the grass clock follows the wall clock from now on.
    func followWallClock() {
        liveStart = CACurrentMediaTime()
        time = 0
    }

    /// Whether the lawn needs frames drawn now: it moves, or it still has to be put back on its rest pose.
    var wantsFrames: Bool {
        if let liveStart { time = Self.wrap(CACurrentMediaTime() - liveStart, Double(wind.loop)) }
        return allowsMotion() && isMoving(at: time) || !atRestPose
    }

    /// One compute dispatch that writes every vertex for the current time into the mesh's position buffer. Outside the
    /// windows, or when the grass may not move, every blade is written exactly on its rest position.
    private func dispatch() {
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return }
        let w = wind
        let still = !allowsMotion() || !isMoving(at: time)
        var p = [Float](repeating: 0, count: 28)
        p[0] = Float(loopTime)
        p[1] = w.loop
        p[2] = w.speed
        p[3] = aMin
        p[4] = w.rise
        p[5] = w.hold
        p[6] = w.fall
        p[7] = w.tail
        p[8] = w.gust
        p[9] = w.flutter
        p[10] = w.wobble
        p[11] = w.profile
        p[12] = w.flutterCycleScale
        p[13] = still ? 0 : windScale
        p[14] = meta.wind.dir[0]
        p[15] = meta.wind.dir[1]
        p[16] = meta.wind.perp[0]
        p[17] = meta.wind.perp[1]
        p[18] = Float(min(w.gusts.count, 4))
        for (j, gust) in w.gusts.prefix(4).enumerated() {
            p[20 + j] = gust.start
            p[24 + j] = gust.strength
        }
        var dims = SIMD4<UInt32>(UInt32(bladeCount), UInt32(rows), UInt32(across), 0)
        let target = mesh.replace(bufferIndex: 0, using: commands)
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(rest, offset: 0, index: 0)
        encoder.setBuffer(blades, offset: 0, index: 1)
        encoder.setBuffer(target, offset: 0, index: 2)
        encoder.setBytes(&p, length: p.count * 4, index: 3)
        encoder.setBytes(&dims, length: 16, index: 4)
        let group = min(pipeline.maxTotalThreadsPerThreadgroup, 256)
        encoder.dispatchThreads(
            MTLSize(width: bladeCount, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: group, height: 1, depth: 1)
        )
        encoder.endEncoding()
        commands.commit()
        lastDispatch = commands
        atRestPose = still
    }

    // MARK: Live pacing

    private var wakeItem: DispatchWorkItem?
    private var paceFrames = 0
    private var paceSince: CFTimeInterval?
    private let logsPace = CommandLine.arguments.contains("--grass-log")

    /// After the view stops drawing: one one-shot wake-up at the start of the next gust, if the lawn may move.
    func scheduleWake(_ wake: @escaping @MainActor () -> Void) {
        wakeItem?.cancel()
        wakeItem = nil
        flushPace()
        _ = wantsFrames  // brings the live clock up to now
        guard allowsMotion(), let delay = secondsUntilMoving(at: time) else {
            if logsPace { print(String(format: "GRASS_PACE stop t=%.3f no wake (still lawn or Reduce Motion)", loopTime)) }
            return
        }
        // Inside a window the view is not stopped for the grass; this only happens with the window covered.
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.logsPace {
                    _ = self.wantsFrames
                    print(String(format: "GRASS_PACE wake t=%.3f", self.loopTime))
                }
                wake()
            }
        }
        wakeItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, 0.001), execute: item)
        if logsPace { print(String(format: "GRASS_PACE stop t=%.3f still, wake in %.3f s", loopTime, delay)) }
    }

    func cancelWake() {
        wakeItem?.cancel()
        wakeItem = nil
    }

    /// Counts a drawn frame; with `--grass-log`, prints the frames drawn in each second.
    func noteFrameDrawn() {
        guard logsPace else { return }
        let now = CACurrentMediaTime()
        paceFrames += 1
        guard let since = paceSince else { paceSince = now; return }
        if now - since >= 1 {
            print(String(format: "GRASS_PACE drawn=%d moving=%@ t=%.3f", paceFrames, isMoving(at: time) ? "true" : "false", loopTime))
            paceFrames = 0
            paceSince = now
        }
    }

    private func flushPace() {
        guard logsPace, let since = paceSince else { return }
        print(String(
            format: "GRASS_PACE drawn=%d moving=%@ t=%.3f (last %.2f s)", paceFrames,
            isMoving(at: time) ? "true" : "false", loopTime, CACurrentMediaTime() - since
        ))
        paceFrames = 0
        paceSince = nil
    }

    /// The windows as text, and the seconds of stillness in one loop.
    var windowsDescription: String {
        let loop = Double(wind.loop)
        let moving = windows.reduce(0.0) { $0 + min($1.end - $1.start, loop) }
        let list = windows.map { String(format: "[%.3f, %.3f)", $0.start, $0.end) + ($0.end > loop ? " wraps" : "") }
        return "GRASS windows \(list.joined(separator: " ")) loop \(wind.loop) s, still "
            + String(format: "%.3f", max(loop - moving, 0)) + " s per loop"
    }

    /// Debug check: the centre vertex of the top row of `blade`s, as the GPU last wrote them.
    func tips(of list: [Int]) -> [(Int, SIMD3<Float>)] {
        lastDispatch?.waitUntilCompleted()
        guard let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder(),
              let copy = queue.device.makeBuffer(length: bladeCount * rows * across * 12, options: .storageModeShared)
        else { return [] }
        let source = mesh.read(bufferIndex: 0, using: commands)
        blit.copy(from: source, sourceOffset: 0, to: copy, destinationOffset: 0, size: copy.length)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let f = copy.contents().assumingMemoryBound(to: Float.self)
        return list.filter { $0 >= 0 && $0 < bladeCount }.map { b in
            let v = ((b * rows + rows - 1) * across + across / 2) * 3
            return (b, SIMD3(f[v], f[v + 1], f[v + 2]))
        }
    }

    /// GPU milliseconds of one dispatch, measured on its own.
    func measureDispatchGPU() -> Double {
        lastDispatch?.waitUntilCompleted()
        dispatch()
        guard let commands = lastDispatch else { return 0 }
        commands.waitUntilCompleted()
        return (commands.gpuEndTime - commands.gpuStartTime) * 1000
    }

    /// Per blade: rootX, rootZ, h, k, sp0..sp3 (unused), pa, pb, ma, mb. Parameters `p`: 0 loop time t, 1 loop,
    /// 2 speed, 3 aMin, 4 rise, 5 hold, 6 fall, 7 tail, 8 gust, 9 flutter, 10 wobble, 11 profile, 12 flutterCycleScale,
    /// 13 scale, 14-15 dir, 16-17 perp, 18 gust count, 20-23 gust starts, 24-27 gust strengths.
    private static let kernelSource = """
    #include <metal_stdlib>
    using namespace metal;

    static inline float ss(float e0, float e1, float x) {
        const float t = clamp((x - e0) / (e1 - e0), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }

    kernel void sway(device const float *rest [[buffer(0)]],
                     device const float *blades [[buffer(1)]],
                     device float *out [[buffer(2)]],
                     constant float *p [[buffer(3)]],
                     constant uint4 &dims [[buffer(4)]],
                     uint i [[thread_position_in_grid]]) {
        if (i >= dims.x) return;
        const uint R = dims.y, A = dims.z;
        const uint base = i * R * A;
        device const float *b = blades + i * 12;
        const float t = p[0], loop = p[1], speed = p[2], aMin = p[3];
        const float rise = p[4], hold = p[5], fall = p[6], tail = p[7];
        const float gust = p[8], flutter = p[9], wobble = p[10], profile = p[11], fcs = p[12], scale = p[13];
        const float2 dir = float2(p[14], p[15]), perp = float2(p[16], p[17]);
        const uint count = uint(p[18]);
        const float rx = b[0], rz = b[1], h = b[2], k = b[3], pa = b[8], pb = b[9], ma = b[10], mb = b[11];
        float2 D = float2(0);
        if (scale != 0 && k != 0) {
            const float twoPi = 6.28318530718f;
            const float a = rx * dir.x + rz * dir.y;
            const float front = 0.25f * sin(3.1f * rx + 1.7f * rz) + 0.18f * sin(-2.3f * rx + 4.1f * rz + 1.3f);
            const float jitter = 0.35f * fract(pa * 7.13f);
            const float arrive = (a - aMin) / speed + 0.43f + front + jitter;
            const float fw = 0.9f + 0.5f * fract(pb * 3.7f);
            // sin(2 pi x) == sin(2 pi fract(x)): the same value, with a small argument.
            const float fa = sin(twoPi * fract(fcs * ma * t / loop) + pa);
            const float fb = sin(twoPi * fract(fcs * mb * t / loop) + pb);
            float along = 0, across = 0;
            for (uint j = 0; j < count; j++) {
                const float x = t - p[20 + j] - arrive;
                const float tau = x - loop * floor(x / loop);
                const float Aj = ss(0.0f, rise, tau) * (1.0f - ss(rise + hold, rise + hold + fall, tau));
                const float Sj = sin(twoPi * fw * (tau - rise - hold)) * ss(rise + hold, rise + hold + 0.4f, tau)
                    * (1.0f - ss(rise + hold + 0.4f, rise + hold + fall + tail, tau));
                const float strength = p[24 + j];
                along += strength * (gust * Aj + wobble * gust * Sj + flutter * Aj * fa);
                across += strength * flutter * 0.7f * Aj * fb;
            }
            D = k * (along * dir + across * perp) * scale;
        }
        if (D.x == 0 && D.y == 0) {
            // Still: exactly the rest position.
            for (uint v = base * 3; v < (base + R * A) * 3; v++) out[v] = rest[v];
            return;
        }
        for (uint r = 0; r < R; r++) {
            const float s = float(r) / float(R - 1);
            const float2 o = r == 0 ? float2(0) : D * pow(s, profile);
            const float oy = -0.5f * dot(o, o) / max(s * h, 1e-4f);
            for (uint a = 0; a < A; a++) {
                const uint v = (base + r * A + a) * 3;
                out[v] = rest[v] + o.x;
                out[v + 1] = rest[v + 1] + oy;
                out[v + 2] = rest[v + 2] + o.y;
            }
        }
    }
    """
}

extension TurntableScene {
    /// Debug only: puts the lawn of `--grass <dir>` around the deck, if the flag is given. Nothing otherwise. `live`
    /// (the app's window): the grass clock follows the wall clock, and Reduce Motion keeps the lawn still.
    func useGrassFromLaunchFlags(live: Bool = false) async {
        guard let lawn = await GrassLawn.fromLaunchFlags() else { return }
        if live {
            lawn.followWallClock()
            lawn.allowsMotion = { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        }
        useGrass(lawn)
    }

    /// Debug only, live app: lights the deck with the lawn's own sun and sky (`sunToward` and `env` in grass.json),
    /// the way the still tool does with `--sun` and `--ibl`. `--grass-sun <lux>` and `--grass-sky <strength>` set
    /// the strengths; the defaults were matched by eye to the Blender still.
    func useGrassLightFromLaunchFlags() async {
        let args = CommandLine.arguments
        guard grass != nil, let index = args.firstIndex(of: "--grass"), args.count > index + 1 else { return }
        func value(_ flag: String) -> Float? {
            args.firstIndex(of: flag).flatMap { args.count > $0 + 1 ? Float(args[$0 + 1]) : nil }
        }
        struct Light: Decodable { var sunToward: [Float]?; var env: String? }
        let folder = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("grass.json")),
              let light = try? JSONDecoder().decode(Light.self, from: data) else { return }
        if let toSun = light.sunToward, toSun.count == 3 {
            useSun(
                toSun: [toSun[0], toSun[1], toSun[2]], intensity: value("--grass-sun") ?? 55000,
                color: NSColor(srgbRed: 1, green: 0xD9 / 255.0, blue: 0xB0 / 255.0, alpha: 1), reach: 4.5
            )
        }
        if let env = light.env,
           let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(env) as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary) {
            try? await useEnvironment(image, strength: value("--grass-sky") ?? 0.25, turn: 0)
        }
    }
}

/// The still tool's part of the grass test.
@MainActor
enum GrassStills {
    private static func value(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: flag), args.count > index + 1 else { return nil }
        return args[index + 1]
    }

    /// Before a still is drawn: sets the grass clock to `--grass-time` (default 0) and prints `--grass-probe` tips.
    static func prepare(_ scene: TurntableScene) {
        guard let grass = scene.grass else { return }
        grass.setTime(value("--grass-time").flatMap(Double.init) ?? 0)
        if let probe = value("--grass-probe") {
            for (blade, tip) in grass.tips(of: probe.split(separator: ",").compactMap { Int($0) }) {
                print("GRASS_TIP \(blade) \(tip.x) \(tip.y) \(tip.z)")
            }
        }
    }

    /// `--grass-frames n --grass-fps f`: draws n frames at times start + i / f through the scene's own update, writes
    /// `<name>_0000.png` and on next to `url`, and prints each frame's milliseconds from the start of its update to the
    /// renderer's completion handler. Returns false when the flag is not given, so the still is drawn as usual.
    static func renderFrames(
        scene: TurntableScene, model: TurntableModel, renderer: RealityRenderer, texture: any MTLTexture,
        output: RealityRenderer.CameraOutput, to url: URL
    ) async throws -> Bool {
        guard let count = value("--grass-frames").flatMap(Int.init), count > 0 else { return false }
        let fps = value("--grass-fps").flatMap(Double.init) ?? 30
        let step = 1 / fps
        let start = value("--grass-time").flatMap(Double.init) ?? 0
        // One frame early, so the first frame's update lands on `start`.
        scene.grass?.setTime(start - step)
        // Warm up: the first frames build pipelines and upload textures.
        for _ in 0..<3 { _ = await draw(renderer, output, step) }
        let clock = ContinuousClock()
        var totals: [Double] = [], cpus: [Double] = [], processes: [Double] = []
        let base = url.deletingPathExtension().path
        for i in 0..<count {
            let begin = clock.now
            let cpuBegin = threadCPU(), processBegin = processCPU()
            scene.update(deltaTime: Float(step), model: model)
            let (end, cpu) = await draw(renderer, output, step, cpuBegin: cpuBegin)
            let process = processCPU() - processBegin
            processes.append(process)
            let total = Double((end - begin).components.attoseconds) / 1e15 + Double((end - begin).components.seconds) * 1000
            totals.append(total)
            cpus.append(cpu)
            print(String(
                format: "GRASS_FRAME %04d t=%.4f total_ms=%.3f main_cpu_ms=%.3f process_cpu_ms=%.3f",
                i, scene.grass?.time ?? 0, total, cpu, process
            ))
            let name = URL(fileURLWithPath: base + String(format: "_%04d.png", i))
            try save(texture, to: name)
        }
        let mean = totals.reduce(0, +) / Double(count), cpuMean = cpus.reduce(0, +) / Double(count)
        let gpu = scene.grass?.measureDispatchGPU() ?? 0
        print(String(
            format: "GRASS_SUMMARY frames=%d blades=%d triangles=%d mean_ms=%.3f max_ms=%.3f main_cpu_mean_ms=%.3f "
                + "main_cpu_max_ms=%.3f process_cpu_mean_ms=%.3f kernel_gpu_ms=%.3f route=%@",
            count, scene.grass?.bladeCount ?? 0, scene.grass?.triangleCount ?? 0, mean, totals.max() ?? 0, cpuMean,
            cpus.max() ?? 0, processes.reduce(0, +) / Double(count), gpu, scene.grass == nil ? "none (no --grass)" : "LowLevelMesh + Metal compute"
        ))
        return true
    }

    /// Draws one frame; returns when the renderer's completion handler ran, with the main thread's CPU time since
    /// `cpuBegin` up to the moment the frame was handed to the renderer.
    private static func draw(
        _ renderer: RealityRenderer, _ output: RealityRenderer.CameraOutput, _ step: Double, cpuBegin: Double = 0
    ) async -> (ContinuousClock.Instant, Double) {
        var cpu = 0.0
        let end = await withCheckedContinuation { (done: CheckedContinuation<ContinuousClock.Instant, Never>) in
            do {
                try renderer.updateAndRender(deltaTime: step, cameraOutput: output, onComplete: { _ in
                    done.resume(returning: ContinuousClock.now)
                })
                cpu = threadCPU() - cpuBegin
            } catch {
                done.resume(returning: ContinuousClock.now)
            }
        }
        return (end, cpu)
    }

    /// CPU time of every thread of the process, in milliseconds: RealityKit's own threads included.
    private static func processCPU() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
    }

    private static func threadCPU() -> Double {
        var t = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1e6
    }

    private static func save(_ texture: any MTLTexture, to url: URL) throws {
        let width = texture.width, height = texture.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}
#endif
