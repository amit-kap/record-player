import CoreGraphics
import Metal

/// What a place hands to the graphics processor, and how it runs its small programs there. The programs are compiled
/// as the place is built, from source it carries.
enum PlaceMetal {
    static func buffer<Value: BitwiseCopyable>(_ values: [Value], on device: any MTLDevice) throws -> any MTLBuffer {
        guard let made = device.makeBuffer(bytes: values, length: values.count * MemoryLayout<Value>.stride) else {
            throw PlacePackFailure.bad("cannot make buffers")
        }
        return made
    }

    static func buffer(length: Int, storage: MTLResourceOptions, on device: any MTLDevice) throws -> any MTLBuffer {
        guard let made = device.makeBuffer(length: length, options: storage) else { throw PlacePackFailure.bad("cannot make buffers") }
        return made
    }

    /// A texture that holds `values`, `texel` bytes to each, one slice after the other.
    static func texture<Value: BitwiseCopyable>(
        _ format: MTLPixelFormat, _ width: Int, _ height: Int, slices: Int = 1, levels: Int = 1, holding values: [Value],
        texel: Int, on device: any MTLDevice
    ) throws -> any MTLTexture {
        let made = try texture(format, width, height, slices: slices, levels: levels, usage: .shaderRead, storage: nil, on: device)
        guard values.count * MemoryLayout<Value>.stride >= width * height * slices * texel else { throw PlacePackFailure.bad("a texture is cut short") }
        values.withUnsafeBytes { raw in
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

    static func texture(
        _ format: MTLPixelFormat, _ width: Int, _ height: Int, slices: Int = 1, levels: Int = 1, usage: MTLTextureUsage,
        storage: MTLStorageMode?, on device: any MTLDevice
    ) throws -> any MTLTexture {
        let d = MTLTextureDescriptor()
        d.textureType = slices > 1 ? .type2DArray : .type2D
        d.pixelFormat = format
        (d.width, d.height, d.arrayLength) = (width, height, slices)
        d.mipmapLevelCount = levels
        d.usage = usage
        if let storage { d.storageMode = storage }
        guard let made = device.makeTexture(descriptor: d) else { throw PlacePackFailure.bad("cannot make textures") }
        return made
    }

    /// Fills in a texture's smaller sizes from its full one.
    static func shrink(_ texture: any MTLTexture, on queue: any MTLCommandQueue) {
        guard let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return }
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        commands.commit()
    }

    /// The picture's own bytes, four to a pixel, whatever colour space it says it is in.
    static func bytes(of image: CGImage) throws -> [UInt8] {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        let drawn = bytes.withUnsafeMutableBytes { raw in
            guard let canvas = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw PlacePackFailure.bad("cannot read a picture") }
        return bytes
    }

    static func programs(_ names: [String], in source: String, on device: any MTLDevice) async throws -> [String: any MTLComputePipelineState] {
        let library = try await device.makeLibrary(source: source, options: nil)
        var made: [String: any MTLComputePipelineState] = [:]
        for name in names {
            guard let function = library.makeFunction(name: name) else { throw PlacePackFailure.bad("no kernel \(name)") }
            made[name] = try await device.makeComputePipelineState(function: function)
        }
        return made
    }

    static func run(
        _ state: any MTLComputePipelineState, over width: Int, by height: Int = 1, deep depth: Int = 1,
        with encoder: any MTLComputeCommandEncoder
    ) {
        let across = height > 1 ? state.threadExecutionWidth : min(state.maxTotalThreadsPerThreadgroup, 256)
        encoder.dispatchThreads(
            MTLSize(width: width, height: height, depth: depth),
            threadsPerThreadgroup: MTLSize(
                width: across, height: height > 1 ? max(1, min(8, state.maxTotalThreadsPerThreadgroup / across)) : 1, depth: 1
            )
        )
    }
}
