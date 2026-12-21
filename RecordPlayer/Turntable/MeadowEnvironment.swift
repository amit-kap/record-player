import AppKit
import ImageIO
import Metal
import QuartzCore
import RealityKit
import TurntableCore

/// First Light: the deck in a dawn meadow of real 3D grasses, clover and daisies.
///
/// The meadow is made in Blender by `Models/meadow.py`, which also bakes the dawn light into the colour of every
/// point of every plant and writes `meadow.bin` (its layout is described there, at `export`). The colours are final
/// display colours: the plants are drawn unlit and unchanged, so the meadow costs no lamps and no shadows.
@MainActor
final class MeadowEnvironment: DeckEnvironment {
    let root = Entity()
    /// The sky over the meadow, which the deck mirrors.
    let surroundings = Entity()

    /// How many grids (blades, leaflets, petals) and triangles the plants are.
    let plantCount: Int
    let triangleCount: Int

    private let spec: TurntableSpec
    private let skin: TurntableSkin
    private let header: Header
    /// The file's arrays, kept only until the deck stands in the meadow.
    private var arrays: Data?

    private struct Header: Decodable, Sendable {
        /// `count` grids of `rows` x `cols` points. The numbers after `loose` are offsets into the file's arrays.
        struct Group: Decodable, Sendable {
            var name: String
            /// "plants" sway, "ground" is drawn and never moves, "shade" is the leaves between the sun and
            /// the deck. "roof", the height of the grass, is not used.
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

    init(spec: TurntableSpec, skin: TurntableSkin) async throws {
        self.spec = spec
        self.skin = skin
        guard let url = Bundle.main.url(forResource: "meadow", withExtension: "bin") else {
            throw Failure.bad("meadow.bin is missing")
        }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure.bad("no Metal device")
        }
        // Reading the file and unpacking its four million points takes a while, so it is done away from the main
        // actor: the deck may be playing in another place meanwhile.
        let (header, arrays, plants) = try await Task.detached(priority: .userInitiated) {
            let (header, arrays) = try Self.read(url)
            return (header, arrays, try Self.unpackPlants(header.groups.filter { $0.role == "plants" }, in: arrays, device: device))
        }.value
        self.header = header
        self.arrays = arrays
        plantCount = plants.itemCount
        triangleCount = plants.indices.count / 3
        self.plants = try await Self.plants(plants, device: device, queue: queue)
        root.addChild(self.plants.entity)
        write(moving: false)
        for group in header.groups where group.role == "ground" {
            root.addChild(try await Self.ground(group, in: arrays))
        }
    }

    /// The file's header and its arrays, unpacked and checked.
    private nonisolated static func read(_ url: URL) throws -> (Header, Data) {
        let file = try Data(contentsOf: url, options: .mappedIfSafe)
        guard file.count >= 8, file.prefix(4) == Data("MDW2".utf8) else { throw Failure.bad("meadow.bin: no MDW2 header") }
        let headerLength = Int(file.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
        guard file.count >= 8 + headerLength else { throw Failure.bad("meadow.bin: cut short") }
        let header = try JSONDecoder().decode(Header.self, from: file.subdata(in: 8..<(8 + headerLength)))
        let arrays = try (file.subdata(in: (8 + headerLength)..<file.count) as NSData).decompressed(using: .zlib) as Data
        guard arrays.count == header.length else { throw Failure.bad("meadow.bin: the arrays are cut short") }
        for group in header.groups {
            guard group.rows >= 2, group.cols >= 2, group.colours + group.points * 3 <= arrays.count,
                  group.positions + group.points * 6 <= arrays.count, group.roots + group.count * 12 <= arrays.count,
                  group.heights + group.count * 4 <= arrays.count else {
                throw Failure.bad("meadow.bin: \(group.name) does not fit the file")
            }
        }
        return (header, arrays)
    }

    // MARK: Unpacking

    /// A group's points as steps of `scale` from where each one's plant stands, three per point, written to `out`.
    /// The file holds them as differences, low bytes then high bytes (see `export` in `Models/meadow.py`).
    private nonisolated static func unpackPlaces(of group: Header.Group, in arrays: Data, to out: UnsafeMutablePointer<Int16>) {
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
    private nonisolated static func unpackColours(of group: Header.Group, in arrays: Data) -> [UInt8] {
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
    private nonisolated static func shape(of group: Header.Group, in arrays: Data) -> (positions: [SIMD3<Float>], triangles: [UInt32]) {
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

    // MARK: Light

    /// The sun stands this far off, as spots: far enough that its rays are all but parallel over the deck.
    private static let sunDistance: Float = 6
    /// Half the sun's width in the sky as First Light draws it (1.65 degrees across), which sets how soft shadows get.
    private static let sunHalfAngle: Float = 0.825 * .pi / 180
    /// How strong the sun and the sky are before a skin's own gain.
    private static let sunStrength: Float = 3_200_000
    private static let skyStrength: Float = 3
    /// How much of the sky reaches what stands under the plinth, down in the grass.
    private static let understoreyShare: Float = 0.12
    private var sunLamps: [Entity] = []
    private let understorey = Entity()

    private let plants: Plants
    /// Whether the plants may move at all; with Reduce Motion they stand still.
    var mayMove = true
    /// The frames' own time, in seconds, for when the wall clock is not followed (stills).
    private var time: Double = 0
    /// Set in the app: the wall-clock moment the meadow's clock started.
    private var liveStart: CFTimeInterval?
    /// Whether the mesh holds every plant exactly upright, so nothing needs writing while the meadow is still.
    private var isUpright = false

    func stand(_ body: Entity) async throws {
        // The meadow's own light is baked into its colours; these lamps light only the deck. A real sun has a
        // size, which is what softens a shadow as it falls further from what casts it, so the sun is five spots
        // spread over its face, each with its own shadow (as the studio's key lamp is).
        let toward = simd_normalize(SIMD3<Float>(header.sunToward[0], header.sunToward[1], header.sunToward[2]))
        let across = simd_normalize(simd_cross(toward, [0, 1, 0])), up = simd_cross(across, toward)
        let radius = Self.sunDistance * tan(Self.sunHalfAngle)
        let colour = NSColor(
            srgbRed: CGFloat(Self.encoded(header.sunColour[0])), green: CGFloat(Self.encoded(header.sunColour[1])),
            blue: CGFloat(Self.encoded(header.sunColour[2])), alpha: 1
        )
        let count = max(1, skin.keySamples)
        for i in 0..<count {
            var offset = SIMD3<Float>.zero
            if i > 0 {
                let angle = Float(i - 1) / Float(count - 1) * 2 * .pi
                offset = (across * cos(angle) + up * sin(angle)) * radius
            }
            let lamp = Entity()
            // A narrow cone: the deck and the leaves that shade it, so the shadow's detail is spent on them.
            lamp.components.set(SpotLightComponent(
                color: colour, intensity: 0, innerAngleInDegrees: 5, outerAngleInDegrees: 6.5,
                attenuationRadius: Self.sunDistance * 2
            ))
            lamp.components.set(SpotLightComponent.Shadow())
            lamp.look(at: .zero, from: toward * Self.sunDistance + offset, relativeTo: nil)
            root.addChild(lamp)
            sunLamps.append(lamp)
        }
        if let arrays, let leaves = header.groups.first(where: { $0.role == "shade" }) {
            root.addChild(try await Self.shade(leaves, in: arrays, toward: toward))
        }
        arrays = nil

        let picture = await Task.detached { Self.sky(sunToward: toward) }.value
        let sky = try await EnvironmentResource(equirectangular: picture)
        surroundings.components.set(ImageBasedLightComponent(source: .single(sky)))
        root.addChild(surroundings)
        understorey.components.set(ImageBasedLightComponent(source: .single(sky)))
        root.addChild(understorey)
        show(skin, lighting: .studio, from: nil, progress: 1)
    }

    /// The sky's light has no shadows of its own. What stands wholly in the lower half of the way down to the ground,
    /// the feet, is down among the grass under the plinth, so it takes only a little of the sky.
    func light(forPartReaching top: Float) -> Entity {
        top < spec.groundHeight / 2 ? understorey : surroundings
    }

    /// The meadow has one light, its own; a skin only scales it, so a white deck keeps its shape.
    func show(
        _ skin: TurntableSkin, lighting: TurntableLighting,
        from: (skin: TurntableSkin, lighting: TurntableLighting)?, progress: Float
    ) {
        let before = from?.skin.lightGain ?? skin.lightGain
        let gain = before + (skin.lightGain - before) * progress
        for lamp in sunLamps {
            guard var light = lamp.components[SpotLightComponent.self] else { continue }
            light.intensity = Self.sunStrength * gain / Float(sunLamps.count)
            lamp.components.set(light)
        }
        for (light, share) in [(surroundings, Float(1)), (understorey, Self.understoreyShare)] {
            guard var sky = light.components[ImageBasedLightComponent.self] else { continue }
            sky.intensityExponent = log2(Self.skyStrength * share * gain)
            light.components.set(sky)
        }
    }

    /// The alder leaves that hang, out of frame, between the sun and the deck: they break the sun on the deck into
    /// the same patches that are baked into the grass around it. In First Light the sun's rays are parallel; here
    /// they fan out from spots, so each leaf is drawn in toward the sun's line by as much as the rays spread on
    /// their way to the deck.
    private static func shade(_ group: Header.Group, in arrays: Data, toward: SIMD3<Float>) async throws -> ModelEntity {
        let shape = shape(of: group, in: arrays)
        let positions = shape.positions.map { point in
            let along = simd_dot(point, toward)
            return toward * along + (point - toward * along) * (sunDistance - along) / sunDistance
        }
        var part = MeshDescriptor(name: group.name)
        // Both faces, so a leaf casts whichever way it was wound.
        var triangles = shape.triangles
        for t in stride(from: 0, to: shape.triangles.count, by: 3) {
            triangles += [shape.triangles[t], shape.triangles[t + 2], shape.triangles[t + 1]]
        }
        // What the camera cannot see is not drawn, and then casts nothing. One point inside the plinth stretches
        // the leaves' bounds into every view, so they are always drawn, out of frame, and always cast.
        triangles += [UInt32(positions.count), UInt32(positions.count), UInt32(positions.count)]
        part.positions = MeshBuffers.Positions(positions + [[0, -0.03, 0]])
        part.primitives = .triangles(triangles)
        // A lit material: an unlit one casts no shadow.
        var leaf = PhysicallyBasedMaterial()
        leaf.baseColor = .init(tint: .black)
        leaf.roughness = 1.0
        leaf.faceCulling = .none
        let entity = ModelEntity(mesh: try await MeshResource(from: [part]), materials: [leaf])
        entity.name = group.name
        entity.components.set(DynamicLightShadowComponent(castsShadow: true))
        return entity
    }

    /// The sky over the meadow at dawn, as the deck mirrors it: First Light's cool open sky, paler toward the
    /// horizon and warm around the low sun, over the dark green of the grass.
    private nonisolated static func sky(sunToward sun: SIMD3<Float>) -> CGImage {
        let width = 256, height = 128
        let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: width * 16,
            space: space, bitmapInfo: info
        )!
        let pixels = canvas.data!.bindMemory(to: SIMD4<Float>.self, capacity: width * height)
        // First Light's world: (0.52, 0.72, 0.94) at strength 0.61.
        let zenith = SIMD3<Float>(0.317, 0.439, 0.573)
        let haze = SIMD3<Float>(0.50, 0.54, 0.56)
        let glow = SIMD3<Float>(1.0, 0.728, 0.369)
        let grass = SIMD3<Float>(0.030, 0.052, 0.016)
        // First Light's "Low sky bounce": a wide, cool, soft light low in front of the deck, which opens its near faces.
        let bounce = SIMD3<Float>(0.86, 0.91, 1.0), bounceFrom = simd_normalize(SIMD3<Float>(0.18, 0.29, 0.67))
        for y in 0..<height {
            let latitude = (0.5 - (Float(y) + 0.5) / Float(height)) * .pi
            for x in 0..<width {
                let longitude = ((Float(x) + 0.5) / Float(width) - 0.5) * 2 * .pi
                // The renderer looks at the middle of the picture away from the viewer, toward -z.
                let direction = SIMD3<Float>(cos(latitude) * sin(longitude), sin(latitude), -cos(latitude) * cos(longitude))
                let near = max(0, simd_dot(direction, sun))
                let low = pow(1 - abs(direction.y), 3)
                var colour = zenith + (haze - zenith) * low + glow * (0.25 * pow(near, 5) + 4 * pow(near, 48))
                    + bounce * 0.9 * pow(max(0, simd_dot(direction, bounceFrom)), 3)
                if direction.y < 0 {
                    // The horizon is soft: the sky's colour sinks into the grass over a few degrees.
                    let sunk = min(1, -direction.y / 0.12)
                    colour += (grass * (1 + 1.2 * pow(near, 2)) - colour) * sunk
                }
                pixels[y * width + x] = SIMD4(colour, 1)
            }
        }
        return canvas.makeImage()!
    }

    /// A linear colour value as its sRGB one.
    private nonisolated static func encoded(_ linear: Float) -> Float {
        linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    // MARK: Plants

    /// The plants' arrays, ready to be handed to the renderer.
    private struct PlantArrays: @unchecked Sendable {
        let groups: [Header.Group]
        let points: Int
        let itemCount: Int
        /// Each point's place from where its plant stands, as the file holds it.
        let packed: any MTLBuffer
        /// Per grid, for the kernel: where its plant stands, and its height.
        let items: any MTLBuffer
        /// Each point's coordinates in the colour atlas.
        let coordinates: [Float]
        let indices: [UInt32]
        let atlas: CGImage
        let bounds: BoundingBox
        let along: ClosedRange<Float>
    }

    private nonisolated static func unpackPlants(
        _ groups: [Header.Group], in arrays: Data, device: any MTLDevice
    ) throws -> PlantArrays {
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

        var coordinates = [Float](repeating: 0, count: points * 2)
        var triangles = [UInt32](repeating: 0, count: indices)

        // Per grid, for the kernel: where its plant stands, and its height.
        var itemTable = [Float](repeating: 0, count: items * 4)
        guard let packed = device.makeBuffer(length: points * 6, options: .storageModeShared) else {
            throw Failure.bad("cannot make buffers")
        }
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        arrays.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            var firstPoint = 0, firstItem = 0, firstIndex = 0
            coordinates.withUnsafeMutableBufferPointer { uv in
                triangles.withUnsafeMutableBufferPointer { index in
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
        // Where the plants stand along the wind, which sets when a gust's front reaches each, and how far a tip can
        // be carried, so the bounds never cut a leaning plant off.
        var along: ClosedRange<Float> = 0...0, reach: Float = 0
        for i in 0..<items {
            let a = itemTable[i * 4] * Wind.direction.x + itemTable[i * 4 + 2] * Wind.direction.y
            along = i == 0 ? a...a : min(along.lowerBound, a)...max(along.upperBound, a)
            reach = max(reach, Wind.furthest(forHeight: itemTable[i * 4 + 3]))
        }
        reach *= groups.map(\.loose).max() ?? 1
        guard let itemBuffer = device.makeBuffer(bytes: itemTable, length: itemTable.count * 4) else {
            throw Failure.bad("cannot make buffers")
        }
        return PlantArrays(
            groups: groups, points: points, itemCount: items, packed: packed, items: itemBuffer,
            coordinates: coordinates, indices: triangles,
            atlas: tagged(try image(rgba: atlas, width: atlasWidth, height: atlasHeight)),
            bounds: BoundingBox(min: low - SIMD3(repeating: reach), max: high + SIMD3(repeating: reach)), along: along
        )
    }

    /// Every swaying group as one mesh: the points' places in buffer 0, written by the `place` kernel, and their
    /// coordinates in the colour atlas in buffer 1.
    private static func plants(
        _ arrays: PlantArrays, device: any MTLDevice, queue: any MTLCommandQueue
    ) async throws -> Plants {
        let descriptor = LowLevelMesh.Descriptor(
            vertexCapacity: arrays.points,
            vertexAttributes: [
                .init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
                .init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0),
            ],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: 12), .init(bufferIndex: 1, bufferStride: 8)],
            indexCapacity: arrays.indices.count, indexType: .uint32
        )
        let mesh = try LowLevelMesh(descriptor: descriptor)
        arrays.coordinates.withUnsafeBytes { from in mesh.withUnsafeMutableBytes(bufferIndex: 1) { $0.copyMemory(from: from) } }
        arrays.indices.withUnsafeBytes { from in mesh.withUnsafeMutableIndices { $0.copyMemory(from: from) } }
        mesh.parts.replaceAll([LowLevelMesh.Part(
            indexCount: arrays.indices.count, topology: .triangle, materialIndex: 0, bounds: arrays.bounds
        )])

        let library = try await device.makeLibrary(source: kernelSource, options: nil)
        guard let place = library.makeFunction(name: "place"), let lean = library.makeFunction(name: "lean"),
              let leanBuffer = device.makeBuffer(length: arrays.itemCount * 8, options: .storageModePrivate) else {
            throw Failure.bad("no kernels for the plants")
        }

        let texture = try await TextureResource(
            image: arrays.atlas,
            options: .init(semantic: .color, compression: .none, mipmapsMode: .none)
        )
        var surface = UnlitMaterial(applyPostProcessToneMap: false)
        surface.color = .init(tint: .white, texture: .init(texture, sampler: sampler()))
        surface.faceCulling = .none
        let entity = ModelEntity(mesh: try await MeshResource(from: mesh), materials: [surface])
        entity.name = "meadow plants"
        entity.components.set(ShadowOpt.none)

        var parts: [KernelGroup] = []
        var firstPoint = 0, firstItem = 0
        for group in arrays.groups {
            parts.append(KernelGroup(
                firstPoint: UInt32(firstPoint), firstItem: UInt32(firstItem), perItem: UInt32(group.rows * group.cols),
                count: UInt32(group.points), scale: group.scale, loose: group.loose, profile: Wind.profile
            ))
            firstPoint += group.points
            firstItem += group.count
        }
        return Plants(
            entity: entity, mesh: mesh, queue: queue,
            place: try await device.makeComputePipelineState(function: place),
            lean: try await device.makeComputePipelineState(function: lean),
            packed: arrays.packed, items: arrays.items, leans: leanBuffer, itemCount: arrays.itemCount, groups: parts,
            along: arrays.along
        )
    }

    /// The plants as drawn, and what the kernels need to move them.
    private struct Plants {
        let entity: ModelEntity
        let mesh: LowLevelMesh
        let queue: any MTLCommandQueue
        let place: any MTLComputePipelineState
        let lean: any MTLComputePipelineState
        /// Each point's place from where its plant stands, as the file holds it.
        let packed: any MTLBuffer
        /// Per grid: where its plant stands, and the plant's height.
        let items: any MTLBuffer
        /// Per grid: how far the breeze carries its plant's top, across and toward the viewer.
        let leans: any MTLBuffer
        let itemCount: Int
        let groups: [KernelGroup]
        /// The least and most any plant stands along the wind.
        let along: ClosedRange<Float>
    }

    private struct KernelGroup {
        var firstPoint: UInt32
        var firstItem: UInt32
        var perItem: UInt32
        var count: UInt32
        var scale: Float
        var loose: Float
        var profile: Float
        var padding: Float = 0
    }

    // MARK: Breeze

    /// The wind (Amit, 2026-12-16: "the grass should contantly move slightly very subtle movemnt - every so and so a
    /// wind gust arrives"). Light air never stops: a slow swell drifts across the meadow and every plant sways a
    /// little in it at its own pace. Twice in the loop a gust crosses from one side at `speed`: each plant is pushed
    /// over as the front reaches it, shakes while it is held, and then comes back as the wind dies away, with a
    /// slight wobble of its own, into the light air. No plant ever stops, and no two come back alike. Every term
    /// repeats exactly after `loop`, so the loop has no seam.
    private enum Wind {
        static let loop: Float = 24
        /// When each gust sets off, in seconds into the loop, and how strong it is.
        static let gusts: [(start: Float, strength: Float)] = [(1.0, 1.0), (14.5, 0.65)]
        /// Where the wind blows to, across the frame (x) and toward the viewer (z), and the direction across it.
        static let direction = SIMD2<Float>(0.9659258, -0.2588190)
        static let across = SIMD2<Float>(-0.2588190, -0.9659258)
        static let speed: Float = 1.2
        /// Seconds a gust takes to push a plant over, and about how long it holds it there.
        static let rise: Float = 0.5, hold: Float = 1.0
        /// How far a gust leans a plant, how much the plant shakes while held, and its quick flutter, all as a
        /// share of the plant's own give (`stiffness`).
        static let gust: Float = 0.10, turbulence: Float = 0.10, flutter: Float = 0.02
        static let flutterCycles: Float = 3
        /// The light air: the swell every plant shares with its neighbours, and each plant's own sway.
        static let air: Float = 0.015, ownAir: Float = 0.006
        /// How a plant comes back: the seconds the wind takes to die away on it, the rate it wobbles at (Hz) and
        /// how quickly the wobble is damped. The kernel draws each plant's own from these ranges.
        static let dying: ClosedRange<Float> = 0.55...1.0
        static let spring: ClosedRange<Float> = 0.60...0.90
        static let damping: ClosedRange<Float> = 0.25...0.40
        /// How much a plant gives for its height, from the stiffest to the loosest.
        static let stiffness: ClosedRange<Float> = 0.08...0.14
        static let profile: Float = 1.8

        /// How far, at most, the top of a plant this tall is carried.
        static func furthest(forHeight height: Float) -> Float {
            let gusts = (gust * (1 + turbulence) * 1.2 + flutter) * gusts.map { abs($0.strength) }.reduce(0, +)
            return stiffness.upperBound * height / 0.05 * (gusts + air * 1.5 + ownAir)
        }
    }

    private static func wrapped(_ t: Double) -> Double {
        let loop = Double(Wind.loop)
        return t - loop * (t / loop).rounded(.down)
    }

    /// The meadow's clock, wrapped into the loop: the wall clock in the app, the frames' own time elsewhere.
    private var now: Double {
        if let liveStart { return Self.wrapped(CACurrentMediaTime() - liveStart) }
        return Self.wrapped(time)
    }

    func followWallClock() {
        liveStart = CACurrentMediaTime()
    }

    var loop: TimeInterval? { TimeInterval(Wind.loop) }

    func advance(by dt: Float) {
        time += Double(dt)
        if mayMove || !isUpright { write(moving: mayMove) }
    }

    /// The meadow always moves, so it always needs frames; with Reduce Motion it needs one, to stand upright.
    var isMoving: Bool { mayMove || !isUpright }

    var untilNextMove: TimeInterval? { mayMove ? 0 : nil }

    /// Writes every point of every plant into the mesh: leaning in the wind, or exactly upright.
    private func write(moving: Bool) {
        let plants = self.plants
        guard let commands = plants.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return }
        let width = { (pipeline: any MTLComputePipelineState) in
            MTLSize(width: min(pipeline.maxTotalThreadsPerThreadgroup, 256), height: 1, depth: 1)
        }
        if moving {
            var p = [Float](repeating: 0, count: 34)
            p[0] = Float(now)
            p[1] = Wind.loop
            p[2] = Wind.speed
            p[3] = plants.along.lowerBound
            p[4] = Wind.rise
            p[5] = Wind.hold
            p[6] = Wind.turbulence
            p[7] = Wind.air
            p[8] = Wind.gust
            p[9] = Wind.flutter
            p[10] = Wind.ownAir
            p[11] = Wind.stiffness.lowerBound
            p[12] = Wind.flutterCycles
            p[13] = Wind.stiffness.upperBound - Wind.stiffness.lowerBound
            p[14] = Wind.direction.x
            p[15] = Wind.direction.y
            p[16] = Wind.across.x
            p[17] = Wind.across.y
            p[18] = Float(Wind.gusts.count)
            for (j, gust) in Wind.gusts.prefix(4).enumerated() {
                p[20 + j] = gust.start
                p[24 + j] = gust.strength
            }
            p[28] = Wind.spring.lowerBound
            p[29] = Wind.spring.upperBound - Wind.spring.lowerBound
            p[30] = Wind.damping.lowerBound
            p[31] = Wind.damping.upperBound - Wind.damping.lowerBound
            p[32] = Wind.dying.lowerBound
            p[33] = Wind.dying.upperBound - Wind.dying.lowerBound
            var count = UInt32(plants.itemCount)
            encoder.setComputePipelineState(plants.lean)
            encoder.setBuffer(plants.items, offset: 0, index: 0)
            encoder.setBuffer(plants.leans, offset: 0, index: 1)
            encoder.setBytes(&p, length: p.count * 4, index: 2)
            encoder.setBytes(&count, length: 4, index: 3)
            encoder.dispatchThreads(
                MTLSize(width: plants.itemCount, height: 1, depth: 1), threadsPerThreadgroup: width(plants.lean)
            )
        }
        let target = plants.mesh.replace(bufferIndex: 0, using: commands)
        encoder.setComputePipelineState(plants.place)
        encoder.setBuffer(plants.packed, offset: 0, index: 0)
        encoder.setBuffer(plants.items, offset: 0, index: 1)
        encoder.setBuffer(target, offset: 0, index: 2)
        encoder.setBuffer(plants.leans, offset: 0, index: 4)
        for var group in plants.groups {
            if !moving { group.loose = 0 }
            encoder.setBytes(&group, length: MemoryLayout<KernelGroup>.stride, index: 3)
            encoder.dispatchThreads(
                MTLSize(width: Int(group.count), height: 1, depth: 1), threadsPerThreadgroup: width(plants.place)
            )
        }
        encoder.endEncoding()
        commands.commit()
        isUpright = !moving
    }

    /// `lean`, one thread per grid: how far the wind carries the top of its plant right now. Every grid of one plant
    /// stands on the same root, and everything a plant has of its own (how much it gives, how it sways and how it
    /// comes back from a gust) is drawn from where that root is, so a daisy's stem, petals and disc lean as one.
    /// A gust lets a plant go the way a damped spring follows a force that dies away: with the force as
    /// exp(-y / dying), the plant is at C exp(-y / dying) plus a wobble that fades, never a fixed ease.
    /// Parameters `p`: 0 loop time, 1 loop, 2 front speed, 3 the least any plant stands along the wind, 4 rise,
    /// 5 hold, 6 turbulence, 7 air, 8 gust, 9 flutter, 10 own air, 11 least stiffness, 12 flutter cycles,
    /// 13 stiffness range, 14-15 wind direction, 16-17 across it, 18 gust count, 20-23 gust starts, 24-27 gust
    /// strengths, 28-29 spring rate and range, 30-31 damping and range, 32-33 dying and range.
    ///
    /// `place`, one thread per point: where its plant stands, plus its own place from there, carried by the plant's
    /// lean in proportion to how high up the plant it is, and dipped so the plant keeps its length.
    private static let kernelSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Group {
        uint firstPoint;
        uint firstItem;
        uint perItem;
        uint count;
        float scale;
        float loose;
        float profile;
        float padding;
    };

    static inline float ss(float e0, float e1, float x) {
        const float t = clamp((x - e0) / (e1 - e0), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    }

    static inline float chance(float2 at, float2 by) {
        return fract(sin(dot(at, by)) * 43758.5453f);
    }

    // sin(2 pi m u + phase) with a whole m: the same after every loop, and a small argument for sin.
    static inline float wave(float m, float u, float phase) {
        return sin(6.28318530718f * fract(m * u) + phase);
    }

    kernel void lean(device const float *items [[buffer(0)]],
                     device float *leans [[buffer(1)]],
                     constant float *p [[buffer(2)]],
                     constant uint &count [[buffer(3)]],
                     uint i [[thread_position_in_grid]]) {
        if (i >= count) return;
        device const float *b = items + i * 4;
        const float rx = b[0], rz = b[2], h = b[3];
        const float t = p[0], loop = p[1], speed = p[2], aMin = p[3];
        const float rise = p[4], turbulence = p[6], air = p[7], gust = p[8], flutter = p[9], ownAir = p[10];
        const float2 dir = float2(p[14], p[15]), perp = float2(p[16], p[17]);
        const uint gusts = uint(p[18]);
        const float twoPi = 6.28318530718f;
        const float u = t / loop;
        const float2 root = float2(rx, rz) * 100.0f;
        const float r1 = chance(root, float2(12.9898f, 78.233f));
        const float r2 = chance(root, float2(39.3468f, 11.135f));
        const float r3 = chance(root, float2(73.156f, 52.235f));
        const float r4 = chance(root, float2(27.619f, 91.417f));
        const float r5 = chance(root, float2(63.727f, 17.823f));
        const float pa = twoPi * r1, pb = twoPi * r2;
        const float k = (p[11] + p[13] * r5) * h / 0.05f;
        const float a = rx * dir.x + rz * dir.y, c = rx * perp.x + rz * perp.y;

        // Light air, always: a swell that comes and goes, two ripples drifting with the wind that neighbours
        // share, and the plant's own small sway.
        const float swell = 0.65f + 0.35f * wave(2.0f, u, -2.1f * a + 1.3f * c);
        const float s1 = wave(6.0f, u, -7.0f * a + 2.0f * c + 0.9f * sin(3.0f * c) + (r1 - 0.5f) * 1.6f);
        const float s2 = wave(9.0f, u, -11.0f * a - 4.0f * c + (r2 - 0.5f) * 2.2f);
        const float s3 = wave(7.0f, u, -5.0f * a + 6.0f * c + (r3 - 0.5f) * 1.6f);
        float along = air * swell * (s1 + 0.5f * s2) + ownAir * wave(10.0f + floor(5.0f * r3), u, pa);
        float across = air * 0.5f * swell * s3 + ownAir * 0.8f * wave(11.0f + floor(5.0f * r4), u, pb);

        // Gusts. The front is not a straight line, and each plant meets it a little early or late.
        const float front = 0.25f * sin(3.1f * rx + 1.7f * rz) + 0.18f * sin(-2.3f * rx + 4.1f * rz + 1.3f);
        const float arrive = (a - aMin) / speed + 0.43f + front + 0.35f * fract(pa * 7.13f);
        const float hold = p[5] * (0.75f + 0.5f * r3);
        const float w0 = twoPi * (p[28] + p[29] * r4), zeta = p[30] + p[31] * r2;
        const float sigma = zeta * w0, wd = w0 * sqrt(1.0f - zeta * zeta);
        const float lambda = 1.0f / (p[32] + p[33] * r1);
        const float C = w0 * w0 / (lambda * lambda - 2.0f * sigma * lambda + w0 * w0);
        const float B = (lambda * C + sigma * (1.0f - C)) / wd;
        const float fa = wave(p[12] * (5.0f + floor(3.0f * r3)), u, pa);
        const float fb = wave(p[12] * (4.0f + floor(3.0f * r4)), u, pb);
        for (uint j = 0; j < gusts; j++) {
            const float x = t - p[20 + j] - arrive;
            const float tau = x - loop * floor(x / loop);
            const float push = ss(0.0f, rise, tau);
            float g, e;
            if (tau <= rise + hold) {
                // Pushed over and held, shaking a little.
                e = push;
                g = push * (1.0f + turbulence * sin(twoPi * 0.8f * tau + pa) * push
                    * (1.0f - ss(rise + hold - 0.35f, rise + hold, tau)));
            } else {
                // Let go: the wind dies away and the plant follows it back, wobbling.
                const float y = tau - rise - hold;
                e = exp(-lambda * y);
                g = C * e + exp(-sigma * y) * ((1.0f - C) * cos(wd * y) + B * sin(wd * y));
            }
            const float strength = p[24 + j];
            along += strength * (gust * g + flutter * e * fa);
            across += strength * flutter * 0.7f * e * fb;
        }
        const float2 D = k * (along * dir + across * perp);
        leans[i * 2] = D.x;
        leans[i * 2 + 1] = D.y;
    }

    kernel void place(device const short *packed [[buffer(0)]],
                      device const float *items [[buffer(1)]],
                      device float *out [[buffer(2)]],
                      constant Group &g [[buffer(3)]],
                      device const float *leans [[buffer(4)]],
                      uint i [[thread_position_in_grid]]) {
        if (i >= g.count) return;
        const uint v = (g.firstPoint + i) * 3;
        const uint grid = g.firstItem + i / g.perItem;
        device const float *item = items + grid * 4;
        float3 from = float3(float(packed[v]), float(packed[v + 1]), float(packed[v + 2])) * g.scale;
        if (g.loose != 0.0f) {
            const float2 D = float2(leans[grid * 2], leans[grid * 2 + 1]) * g.loose;
            const float s = clamp(from.y / item[3], 0.0f, 1.0f);
            const float2 o = D * pow(s, g.profile);
            from.x += o.x;
            from.z += o.y;
            from.y -= 0.5f * dot(o, o) / max(s * item[3], 1e-4f);
        }
        out[v] = item[0] + from.x;
        out[v + 1] = item[1] + from.y;
        out[v + 2] = item[2] + from.z;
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
    private nonisolated static func tagged(_ image: CGImage) -> CGImage {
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

    private nonisolated static func image(rgba: [UInt8], width: Int, height: Int) throws -> CGImage {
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
