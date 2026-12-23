import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Metal
import RealityKit

/// A place's data in one file, as its generator in `Models` packs it: a header in JSON that says where everything is,
/// the arrays deflated together, then the pictures as they were saved.
struct PlacePack<Header: Decodable & Sendable>: Sendable {
    let header: Header
    private let index: PlacePackIndex
    private let arrays: Data
    private let pictures: Data

    init(named name: String, magic: String) throws {
        guard let url = Bundle.main.url(forResource: name, withExtension: "bin") else {
            throw PlacePackFailure.bad("\(name).bin is missing")
        }
        let file = try Data(contentsOf: url, options: .mappedIfSafe)
        guard file.count >= 12, file.prefix(4) == Data(magic.utf8) else {
            throw PlacePackFailure.bad("\(name).bin: no \(magic) header")
        }
        let (headerLength, packedLength) = file.withUnsafeBytes {
            (Int($0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)), Int($0.loadUnaligned(fromByteOffset: 8, as: UInt32.self)))
        }
        let packed = 12 + headerLength
        guard file.count >= packed + packedLength else { throw PlacePackFailure.bad("\(name).bin: cut short") }
        let json = file.subdata(in: 12..<packed)
        header = try JSONDecoder().decode(Header.self, from: json)
        index = try JSONDecoder().decode(PlacePackIndex.self, from: json)
        arrays = try (file.subdata(in: packed..<(packed + packedLength)) as NSData).decompressed(using: .zlib) as Data
        pictures = file.subdata(in: (packed + packedLength)..<file.count)
        guard arrays.count == index.length else { throw PlacePackFailure.bad("\(name).bin: the arrays are cut short") }
    }

    /// An array as it is.
    func values<Value>(_ name: String, as type: Value.Type = Value.self) throws -> [Value] {
        let bytes = try bytes(name, of: Value.self)
        return [Value](unsafeUninitializedCapacity: bytes.count / MemoryLayout<Value>.size) { out, count in
            count = bytes.copyBytes(to: UnsafeMutableRawBufferPointer(out)) / MemoryLayout<Value>.size
        }
    }

    /// An array saved as planes: the first byte of every value, then the second, and so on.
    func planes<Value>(_ name: String, as type: Value.Type = Value.self) throws -> [Value] {
        let bytes = try bytes(name, of: Value.self), size = MemoryLayout<Value>.size, count = bytes.count / size
        return [Value](unsafeUninitializedCapacity: count) { out, made in
            let to = UnsafeMutableRawBufferPointer(out)
            bytes.withUnsafeBytes { from in
                for plane in 0..<size {
                    for i in 0..<count { to[i * size + plane] = from[plane * count + i] }
                }
            }
            made = count
        }
    }

    /// Points saved as steps from the one before, `columns` numbers to a point.
    func points(_ name: String, columns: Int) throws -> [Int16] {
        var out: [Int16] = try planes(name)
        for i in columns..<out.count { out[i] &+= out[i - columns] }
        return out
    }

    /// Triangle corners saved as steps from the corner before.
    func corners(_ name: String) throws -> [UInt32] {
        let steps: [Int32] = try planes(name)
        var last: Int32 = 0
        return steps.map { last &+= $0; return UInt32(last) }
    }

    func picture(_ name: String) throws -> CGImage {
        guard let span = index.pictures[name], span.at + span.length <= pictures.count,
              let source = CGImageSourceCreateWithData(pictures.subdata(in: span.at..<(span.at + span.length)) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw PlacePackFailure.bad("no picture \(name)") }
        return image
    }

    private func bytes<Value>(_ name: String, of type: Value.Type) throws -> Data {
        guard let span = index.arrays[name], span.at + span.count * MemoryLayout<Value>.size <= arrays.count else {
            throw PlacePackFailure.bad("no array \(name)")
        }
        return arrays.subdata(in: span.at..<(span.at + span.count * MemoryLayout<Value>.size))
    }
}

private struct PlacePackIndex: Decodable, Sendable {
    struct Span: Decodable, Sendable {
        var at: Int
        var count: Int
    }
    struct Picture: Decodable, Sendable {
        var at: Int
        var length: Int
    }
    var arrays: [String: Span]
    /// How many bytes the arrays are once unpacked.
    var length: Int
    var pictures: [String: Picture]
}

enum PlacePackFailure: Error, CustomStringConvertible {
    case bad(String)
    var description: String { if case let .bad(text) = self { return text }; return "" }
}

/// Pictures whose colours are final: they reach the screen as they are, neither lit nor tone-mapped.
enum FinalColour {
    /// The renderer converts a picture from its own colour space to Display P3; one that says it is in P3 already
    /// keeps its values.
    static func asIs(_ image: CGImage) -> CGImage {
        image.copy(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!) ?? image
    }

    static func sampler(mipmaps: Bool, sharpness: Int = 1) -> MaterialParameters.Texture.Sampler {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = mipmaps ? .linear : .notMipmapped
        d.maxAnisotropy = sharpness
        d.sAddressMode = .clampToEdge
        d.tAddressMode = .clampToEdge
        return .init(d)
    }

    @MainActor
    static func texture(_ image: CGImage, mipmaps: Bool) async throws -> TextureResource {
        try await TextureResource(
            image: asIs(image),
            options: .init(semantic: .color, compression: .none, mipmapsMode: mipmaps ? .allocateAndGenerateAll : .none)
        )
    }

    @MainActor
    static func surface(_ texture: TextureResource, mipmaps: Bool, sharpness: Int = 1) -> UnlitMaterial {
        var surface = UnlitMaterial(applyPostProcessToneMap: false)
        surface.color = .init(tint: .white, texture: .init(texture, sampler: sampler(mipmaps: mipmaps, sharpness: sharpness)))
        surface.faceCulling = .none
        return surface
    }
}

/// Half floats, kept as plain 16-bit numbers: Swift's `Float16` does not exist on Intel Macs.
enum HalfFloats {
    static func floats(_ halves: [UInt16]) -> [Float] {
        convert(halves, to: Float.self) { vImageConvert_Planar16FtoPlanarF($0, $1, 0) }
    }

    static func halves(_ floats: [Float]) -> [UInt16] {
        convert(floats, to: UInt16.self) { vImageConvert_PlanarFtoPlanar16F($0, $1, 0) }
    }

    private static func convert<From: BitwiseCopyable, To: BitwiseCopyable>(
        _ values: [From], to: To.Type, with work: (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>) -> vImage_Error
    ) -> [To] {
        [To](unsafeUninitializedCapacity: values.count) { out, count in
            values.withUnsafeBytes { from in
                let width = vImagePixelCount(from.count / MemoryLayout<From>.stride)
                var source = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: from.baseAddress), height: 1, width: width, rowBytes: from.count
                )
                var target = vImage_Buffer(
                    data: out.baseAddress, height: 1, width: width, rowBytes: Int(width) * MemoryLayout<To>.stride
                )
                count = work(&source, &target) == kvImageNoError ? Int(width) : 0
            }
        }
    }
}
