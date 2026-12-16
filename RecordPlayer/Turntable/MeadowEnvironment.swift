import AppKit
import ImageIO
import Metal
import RealityKit
import TurntableCore

/// First Light: the deck in a dawn meadow of real 3D grasses, clover and daisies.
///
/// The meadow is made in Blender by `Models/meadow.py`, which also bakes the dawn light into the colour of every
/// point of every plant and writes `meadow.bin` (its layout is described there, at `export`). The colours are final
/// display colours: the plants are drawn unlit and unchanged, so the meadow costs no lamps and no shadows.
/// Four million triangles of grass would cost the blur as much again, so it takes the grass for a soft roof instead.
@MainActor
final class MeadowEnvironment: DeckEnvironment {
    let root = Entity()
    /// The sky over the meadow, which the deck mirrors.
    let surroundings = Entity()

    /// How many grids (blades, leaflets, petals) and triangles the plants are.
    let plantCount: Int
    let triangleCount: Int

    private let spec: TurntableSpec
    private let theme: TurntableTheme
    private let header: Header
    private let sun = Entity()

    private struct Header: Decodable {
        /// `count` grids of `rows` x `cols` points. The numbers after `loose` are offsets into the file's arrays.
        struct Group: Decodable {
            var name: String
            /// "plants" sway, "ground" is drawn and never moves, "roof" is the height of the grass, for the blur.
            var role: String
            var count: Int
            var rows: Int
            var cols: Int
            /// Metres one step of a point's packed place covers.
            var scale: Float
            /// How far the grids sway in the breeze; 0 never moves.
            var loose: Float
            var low: [Float]
            var high: [Float]
            var roots: Int
            var heights: Int
            var positions: Int
            var colours: Int

            var points: Int { count * rows * cols }
            var indices: Int { count * (rows - 1) * (cols - 1) * 6 }
        }
        var groups: [Group]
        /// How many bytes the arrays are once unpacked.
        var length: Int
        /// From the deck toward the sun.
        var sunToward: [Float]
        var sunColour: [Float]
    }

    enum Failure: Error, CustomStringConvertible {
        case bad(String)
        var description: String { if case let .bad(text) = self { return text }; return "" }
    }

    init(spec: TurntableSpec, theme: TurntableTheme) async throws {
        self.spec = spec
        self.theme = theme
        guard let url = Bundle.main.url(forResource: "meadow", withExtension: "bin") else {
            throw Failure.bad("meadow.bin is missing")
        }
        let file = try Data(contentsOf: url, options: .mappedIfSafe)
        guard file.count >= 8, file.prefix(4) == Data("MDW2".utf8) else { throw Failure.bad("meadow.bin: no MDW2 header") }
        let headerLength = Int(file.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
        guard file.count >= 8 + headerLength else { throw Failure.bad("meadow.bin: cut short") }
        let header = try JSONDecoder().decode(Header.self, from: file.subdata(in: 8..<(8 + headerLength)))
        self.header = header
        let arrays = try (file.subdata(in: (8 + headerLength)..<file.count) as NSData).decompressed(using: .zlib) as Data
        guard arrays.count == header.length else { throw Failure.bad("meadow.bin: the arrays are cut short") }
        for group in header.groups {
            guard group.rows >= 2, group.cols >= 2, group.colours + group.points * 3 <= arrays.count,
                  group.positions + group.points * 6 <= arrays.count, group.roots + group.count * 12 <= arrays.count,
                  group.heights + group.count * 4 <= arrays.count else {
                throw Failure.bad("meadow.bin: \(group.name) does not fit the file")
            }
        }

        let plants = header.groups.filter { $0.role == "plants" }
        plantCount = plants.reduce(0) { $0 + $1.count }
        triangleCount = plants.reduce(0) { $0 + $1.indices / 3 }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure.bad("no Metal device")
        }
        let grass = try await Self.plants(plants, in: arrays, device: device, queue: queue)
        grass.components.set(DepthShapeComponent())
        root.addChild(grass)
        let roof = header.groups.first { $0.role == "roof" }.map { Self.shape(of: $0, in: arrays) }
        for group in header.groups where group.role == "ground" {
            let ground = try await Self.ground(group, in: arrays)
            if let roof { ground.components.set(DepthShapeComponent(positions: roof.positions, triangles: roof.triangles)) }
            root.addChild(ground)
        }
    }

    // MARK: Unpacking

    /// A group's points as steps of `scale` from where each one's plant stands, three per point, written to `out`.
    /// The file holds them as differences, low bytes then high bytes (see `export` in `Models/meadow.py`).
    private static func unpackPlaces(of group: Header.Group, in arrays: Data, to out: UnsafeMutablePointer<Int16>) {
        let values = group.points * 3, row = group.cols * 3, grid = group.rows * row
        arrays.withUnsafeBytes { raw in
            let low = raw.baseAddress!.advanced(by: group.positions).assumingMemoryBound(to: UInt8.self)
            let high = low + values
            for i in 0..<values { out[i] = Int16(bitPattern: UInt16(low[i]) | UInt16(high[i]) << 8) }
        }
        for g in 0..<group.count {
            let v = out + g * grid
            // Rows back from their differences, twice over, then each point from the one before it across the row.
            for i in stride(from: 2 * row, to: grid, by: 1) { v[i] &+= v[i - row] }
            for i in stride(from: row, to: grid, by: 1) { v[i] &+= v[i - row] }
            for r in 0..<group.rows {
                let line = v + r * row
                for i in 3..<row { line[i] &+= line[i - 3] }
            }
        }
    }

    /// A group's colours, three bytes per point. The file holds each row's difference from the row before it, all
    /// the reds, then the greens, then the blues.
    private static func unpackColours(of group: Header.Group, in arrays: Data) -> [UInt8] {
        let points = group.points, row = group.cols, grid = group.rows * row
        var out = [UInt8](repeating: 0, count: points * 3)
        arrays.withUnsafeBytes { raw in
            let planes = raw.baseAddress!.advanced(by: group.colours).assumingMemoryBound(to: UInt8.self)
            out.withUnsafeMutableBufferPointer { out in
                for channel in 0..<3 {
                    let plane = planes + channel * points
                    for g in 0..<group.count {
                        let first = g * grid
                        for i in 0..<grid {
                            let above = i >= row ? out[(first + i - row) * 3 + channel] : 0
                            out[(first + i) * 3 + channel] = plane[first + i] &+ above
                        }
                    }
                }
            }
        }
        return out
    }

    /// A group as plain triangles, in the scene's own space.
    private static func shape(of group: Header.Group, in arrays: Data) -> (positions: [SIMD3<Float>], triangles: [UInt32]) {
        var steps = [Int16](repeating: 0, count: group.points * 3)
        steps.withUnsafeMutableBufferPointer { unpackPlaces(of: group, in: arrays, to: $0.baseAddress!) }
        var positions: [SIMD3<Float>] = [], triangles: [UInt32] = []
        positions.reserveCapacity(group.points)
        triangles.reserveCapacity(group.indices)
        arrays.withUnsafeBytes { raw in
            let roots = raw.baseAddress!.advanced(by: group.roots).assumingMemoryBound(to: Float.self)
            for i in 0..<group.count {
                let root = SIMD3<Float>(roots[i * 3], roots[i * 3 + 1], roots[i * 3 + 2])
                let first = UInt32(i * group.rows * group.cols)
                for p in Int(first)..<(Int(first) + group.rows * group.cols) {
                    positions.append(root + SIMD3(Float(steps[p * 3]), Float(steps[p * 3 + 1]), Float(steps[p * 3 + 2])) * group.scale)
                }
                for r in 0..<(group.rows - 1) {
                    for c in 0..<(group.cols - 1) {
                        let a = first + UInt32(r * group.cols + c), b = a + UInt32(group.cols)
                        triangles += [a, b, b + 1, a, b + 1, a + 1]
                    }
                }
            }
        }
        return (positions, triangles)
    }

    func stand(_ deck: Entity) async throws {
        // One low sun, from where the meadow's own light was baked, so the deck's shadows fall the way the
        // grass's do.
        let toward = simd_normalize(SIMD3<Float>(header.sunToward[0], header.sunToward[1], header.sunToward[2]))
        let colour = header.sunColour
        sun.components.set(DirectionalLightComponent(
            color: NSColor(
                srgbRed: CGFloat(Self.encoded(colour[0])), green: CGFloat(Self.encoded(colour[1])),
                blue: CGFloat(Self.encoded(colour[2])), alpha: 1
            ),
            intensity: 55000, isRealWorldProxy: false
        ))
        sun.components.set(DirectionalLightComponent.Shadow(maximumDistance: 4.5, depthBias: 0.5))
        // A directional light shines along its own -z, so it looks from the sun at the deck.
        sun.look(at: .zero, from: toward * 4, relativeTo: nil)
        root.addChild(sun)

        surroundings.components.set(ImageBasedLightComponent(
            source: .single(try await StudioEnvironment.studioImage(for: theme)), intensityExponent: log2(0.25)
        ))
        root.addChild(surroundings)
    }

    func show(
        _ theme: TurntableTheme, lighting: TurntableLighting,
        from: (theme: TurntableTheme, lighting: TurntableLighting)?, progress: Float
    ) {}

    /// A linear colour value as its sRGB one.
    private static func encoded(_ linear: Float) -> Float {
        linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    // MARK: Plants

    /// Every swaying group as one mesh: the points' places in buffer 0, written by the `place` kernel, and their
    /// coordinates in the colour atlas in buffer 1.
    private static func plants(
        _ groups: [Header.Group], in arrays: Data, device: any MTLDevice, queue: any MTLCommandQueue
    ) async throws -> ModelEntity {
        let points = groups.reduce(0) { $0 + $1.points }, indices = groups.reduce(0) { $0 + $1.indices }
        let items = groups.reduce(0) { $0 + $1.count }

        // The atlas: each grid a block of `cols` x `rows` texels, root row at the top, the groups one under another.
        let atlasWidth = 8190
        var bands: [(perLine: Int, top: Int)] = []
        var atlasHeight = 0
        for group in groups {
            let perLine = max(1, min(group.count, atlasWidth / group.cols))
            bands.append((perLine, atlasHeight))
            atlasHeight += (group.count + perLine - 1) / perLine * group.rows
        }
        var atlas = [UInt8](repeating: 255, count: atlasWidth * atlasHeight * 4)

        let descriptor = LowLevelMesh.Descriptor(
            vertexCapacity: points,
            vertexAttributes: [
                .init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
                .init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0),
            ],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: 12), .init(bufferIndex: 1, bufferStride: 8)],
            indexCapacity: indices, indexType: .uint32
        )
        let mesh = try LowLevelMesh(descriptor: descriptor)

        // Per grid, for the kernel: where its plant stands, and its height.
        var itemTable = [Float](repeating: 0, count: items * 4)
        guard let packed = device.makeBuffer(length: points * 6, options: .storageModeShared) else {
            throw Failure.bad("cannot make buffers")
        }
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        arrays.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            var firstPoint = 0, firstItem = 0, firstIndex = 0
            mesh.withUnsafeMutableBytes(bufferIndex: 1) { uvBytes in
                mesh.withUnsafeMutableIndices { indexBytes in
                    let uv = uvBytes.bindMemory(to: Float.self).baseAddress!
                    let index = indexBytes.bindMemory(to: UInt32.self).baseAddress!
                    atlas.withUnsafeMutableBufferPointer { texels in
                        for (group, band) in zip(groups, bands) {
                            let rows = group.rows, cols = group.cols
                            unpackPlaces(
                                of: group, in: arrays,
                                to: (packed.contents() + firstPoint * 6).assumingMemoryBound(to: Int16.self)
                            )
                            let roots = (base + group.roots).assumingMemoryBound(to: Float.self)
                            let heights = (base + group.heights).assumingMemoryBound(to: Float.self)
                            let colours = unpackColours(of: group, in: arrays)
                            for i in 0..<group.count {
                                let item = (firstItem + i) * 4
                                itemTable[item] = roots[i * 3]
                                itemTable[item + 1] = roots[i * 3 + 1]
                                itemTable[item + 2] = roots[i * 3 + 2]
                                itemTable[item + 3] = heights[i]
                                let x0 = i % band.perLine * cols, y0 = band.top + i / band.perLine * rows
                                var point = firstPoint + i * rows * cols
                                var source = (i * rows * cols) * 3
                                for r in 0..<rows {
                                    var texel = ((y0 + r) * atlasWidth + x0) * 4
                                    let v = 1 - (Float(y0 + r) + 0.5) / Float(atlasHeight)
                                    for c in 0..<cols {
                                        texels[texel] = colours[source]
                                        texels[texel + 1] = colours[source + 1]
                                        texels[texel + 2] = colours[source + 2]
                                        uv[point * 2] = (Float(x0 + c) + 0.5) / Float(atlasWidth)
                                        uv[point * 2 + 1] = v
                                        texel += 4
                                        source += 3
                                        point += 1
                                    }
                                }
                                // Each quad (r,c), (r+1,c), (r+1,c+1), (r,c+1) as two triangles.
                                let first = UInt32(firstPoint + i * rows * cols)
                                var at = firstIndex + i * (rows - 1) * (cols - 1) * 6
                                for r in 0..<(rows - 1) {
                                    for c in 0..<(cols - 1) {
                                        let a = first + UInt32(r * cols + c), b = a + UInt32(cols)
                                        index[at] = a
                                        index[at + 1] = b
                                        index[at + 2] = b + 1
                                        index[at + 3] = a
                                        index[at + 4] = b + 1
                                        index[at + 5] = a + 1
                                        at += 6
                                    }
                                }
                            }
                            low = simd_min(low, SIMD3(group.low[0], group.low[1], group.low[2]))
                            high = simd_max(high, SIMD3(group.high[0], group.high[1], group.high[2]))
                            firstPoint += group.points
                            firstItem += group.count
                            firstIndex += group.indices
                        }
                    }
                }
            }
        }
        mesh.parts.replaceAll([LowLevelMesh.Part(
            indexCount: indices, topology: .triangle, materialIndex: 0, bounds: BoundingBox(min: low, max: high)
        )])

        // The kernel unpacks every point's place into the mesh.
        let library = try await device.makeLibrary(source: kernelSource, options: nil)
        guard let function = library.makeFunction(name: "place"),
              let itemBuffer = device.makeBuffer(bytes: itemTable, length: itemTable.count * 4) else {
            throw Failure.bad("no place kernel")
        }
        let pipeline = try await device.makeComputePipelineState(function: function)
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            throw Failure.bad("cannot place the plants")
        }
        let target = mesh.replace(bufferIndex: 0, using: commands)
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(packed, offset: 0, index: 0)
        encoder.setBuffer(itemBuffer, offset: 0, index: 1)
        encoder.setBuffer(target, offset: 0, index: 2)
        var firstPoint = 0, firstItem = 0
        for group in groups {
            var g = KernelGroup(
                firstPoint: UInt32(firstPoint), firstItem: UInt32(firstItem), perItem: UInt32(group.rows * group.cols),
                count: UInt32(group.points), scale: group.scale
            )
            encoder.setBytes(&g, length: MemoryLayout<KernelGroup>.stride, index: 3)
            let width = min(pipeline.maxTotalThreadsPerThreadgroup, 256)
            encoder.dispatchThreads(
                MTLSize(width: group.points, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: width, height: 1, depth: 1)
            )
            firstPoint += group.points
            firstItem += group.count
        }
        encoder.endEncoding()
        commands.commit()

        let texture = try await TextureResource(
            image: tagged(try image(rgba: atlas, width: atlasWidth, height: atlasHeight)),
            options: .init(semantic: .color, compression: .none, mipmapsMode: .none)
        )
        var surface = UnlitMaterial(applyPostProcessToneMap: false)
        surface.color = .init(tint: .white, texture: .init(texture, sampler: sampler()))
        surface.faceCulling = .none
        let entity = ModelEntity(mesh: try await MeshResource(from: mesh), materials: [surface])
        entity.name = "meadow plants"
        entity.components.set(ShadowOpt.none)
        return entity
    }

    private struct KernelGroup {
        var firstPoint: UInt32
        var firstItem: UInt32
        var perItem: UInt32
        var count: UInt32
        var scale: Float
    }

    /// One thread per point: its place is where its plant stands plus its packed offset from there.
    private static let kernelSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Group {
        uint firstPoint;
        uint firstItem;
        uint perItem;
        uint count;
        float scale;
    };

    kernel void place(device const short *packed [[buffer(0)]],
                      device const float *items [[buffer(1)]],
                      device float *out [[buffer(2)]],
                      constant Group &g [[buffer(3)]],
                      uint i [[thread_position_in_grid]]) {
        if (i >= g.count) return;
        const uint v = (g.firstPoint + i) * 3;
        device const float *item = items + (g.firstItem + i / g.perItem) * 4;
        out[v] = item[0] + float(packed[v]) * g.scale;
        out[v + 1] = item[1] + float(packed[v + 1]) * g.scale;
        out[v + 2] = item[2] + float(packed[v + 2]) * g.scale;
    }
    """

    // MARK: Ground

    /// A group that never moves, as a plain mesh with its colours as a picture of its own.
    private static func ground(_ group: Header.Group, in arrays: Data) async throws -> ModelEntity {
        let rows = group.rows, cols = group.cols
        let shape = shape(of: group, in: arrays), colours = unpackColours(of: group, in: arrays)
        var pixels = [UInt8](repeating: 255, count: group.points * 4)
        var coordinates: [SIMD2<Float>] = []
        coordinates.reserveCapacity(group.points)
        // The grids stand one under another in the picture, a texel to a point.
        for p in 0..<group.points {
            pixels[p * 4] = colours[p * 3]
            pixels[p * 4 + 1] = colours[p * 3 + 1]
            pixels[p * 4 + 2] = colours[p * 3 + 2]
            coordinates.append([
                (Float(p % cols) + 0.5) / Float(cols), 1 - (Float(p / cols) + 0.5) / Float(rows * group.count),
            ])
        }
        var part = MeshDescriptor(name: group.name)
        part.positions = MeshBuffers.Positions(shape.positions)
        part.textureCoordinates = MeshBuffers.TextureCoordinates(coordinates)
        part.primitives = .triangles(shape.triangles)
        let texture = try await TextureResource(
            image: tagged(try image(rgba: pixels, width: cols, height: rows * group.count)),
            options: .init(semantic: .color, compression: .none, mipmapsMode: .none)
        )
        var surface = UnlitMaterial(applyPostProcessToneMap: false)
        surface.color = .init(tint: .white, texture: .init(texture, sampler: sampler()))
        surface.faceCulling = .none
        let entity = ModelEntity(mesh: try await MeshResource(from: [part]), materials: [surface])
        entity.name = group.name
        entity.components.set(ShadowOpt.none)
        return entity
    }

    // MARK: Pictures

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
        else { throw Failure.bad("cannot make a picture") }
        return image
    }
}
