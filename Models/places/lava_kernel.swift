// lava_kernel <LavaEnvironment.swift> <folder> : runs the app's own lava on its own and writes how it looks on the whole, evened out
// over a minute, as usual.f32. The folder holds the liquid's numbers as lava_liquid.py leaves them.
import Foundation
import Metal

struct Failure: Error { var why: String }

struct Head: Decodable { var columns: Int, side: Int, rows: Int }

/// As in LavaEnvironment.
struct Flow {
    var gone: Float, rounds: Int32
    var clock: Float
    var columns: UInt32, side: UInt32, rows: UInt32
    var creep: (Float, Float, Float, Float, Float)
    var bin: UInt32 = 8
    var drift = SIMD2<Float>()
    var usual: Float = 1, scale: Float = 1
    var hue = SIMD3<Float>()
}

let app = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let folder = URL(fileURLWithPath: CommandLine.arguments[2])
guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure(why: "no graphics") }
guard let start = app.range(of: "kernelSource = \"\"\""), let end = app.range(of: "\n    \"\"\"", range: start.upperBound..<app.endIndex) else {
    throw Failure(why: "no kernel in the app's file")
}
let library = try device.makeLibrary(source: String(app[start.upperBound..<end.lowerBound]), options: nil)
let state = try device.makeComputePipelineState(function: library.makeFunction(name: "flow")!)
let head = try JSONDecoder().decode(Head.self, from: Data(contentsOf: folder.appending(path: "liquid.json")))

func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int, _ slices: Int = 1, holding name: String? = nil, texel: Int = 0) throws -> any MTLTexture {
    let d = MTLTextureDescriptor()
    d.textureType = slices > 1 ? .type2DArray : .type2D
    d.pixelFormat = format
    (d.width, d.height, d.arrayLength) = (width, height, slices)
    d.usage = [.shaderRead, .shaderWrite]
    d.storageMode = .shared
    let made = device.makeTexture(descriptor: d)!
    guard let name else { return made }
    let data = try Data(contentsOf: folder.appending(path: name))
    data.withUnsafeBytes { raw in
        for slice in 0..<slices {
            made.replace(
                region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, slice: slice,
                withBytes: raw.baseAddress! + slice * width * height * texel, bytesPerRow: width * texel,
                bytesPerImage: width * height * texel
            )
        }
    }
    return made
}

let noise = try texture(.r8Snorm, 256, 256, 6, holding: "noise.i8", texel: 1)
let rim = try texture(.rgba32Float, head.columns, head.rows, holding: "rim.f32", texel: 16)
let lanes = try Data(contentsOf: folder.appending(path: "lanes.f32"))
let lanesBuffer = lanes.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: lanes.count)! }
let out = try texture(.rgba32Float, head.columns, head.rows)
var sum = [Float](repeating: 0, count: head.columns * head.rows * 4)
let moments = Array(stride(from: 2.0, to: 60, by: 7))
for t in moments {
    let gone = 0.018 * t, round = 6.72
    let creep = [1, 0.4, 0.6, 0.5, 0.3].map { Float((0.002 * $0 * t).truncatingRemainder(dividingBy: 0.064)) }
    var flow = Flow(
        gone: Float(gone.truncatingRemainder(dividingBy: round)), rounds: Int32(gone / round), clock: Float(t),
        columns: UInt32(head.columns), side: UInt32(head.side), rows: UInt32(head.rows),
        creep: (creep[0], creep[1], creep[2], creep[3], creep[4])
    )
    let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(state)
    encoder.setBytes(&flow, length: MemoryLayout<Flow>.stride, index: 0)
    encoder.setBuffer(lanesBuffer, offset: 0, index: 1)
    encoder.setTexture(out, index: 0)
    encoder.setTexture(noise, index: 1)
    encoder.setTexture(rim, index: 2)
    encoder.dispatchThreads(MTLSize(width: head.columns, height: head.rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 8, depth: 1))
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
    if let error = commands.error { throw error }
    var seen = sum
    seen.withUnsafeMutableBytes {
        out.getBytes($0.baseAddress!, bytesPerRow: head.columns * 16, from: MTLRegionMake2D(0, 0, head.columns, head.rows), mipmapLevel: 0)
    }
    for i in sum.indices { sum[i] += seen[i] / Float(moments.count) }
}
try sum.withUnsafeBytes { Data($0) }.write(to: folder.appending(path: "usual.f32"))
