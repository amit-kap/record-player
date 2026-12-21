import Metal

/// Fades one picture into another, for the deck's move from one place to the next. Each place has its own light, so
/// the deck is drawn once in each and the two pictures are mixed; the record keeps turning in both.
@MainActor
final class PlaceFadePass {
    private let pipeline: any MTLRenderPipelineState

    /// Nil when the shaders cannot be built; the deck then changes place without a fade.
    init?(device: any MTLDevice, target: MTLPixelFormat) {
        guard let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fadeVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "fadeFragment")
        descriptor.colorAttachments[0].pixelFormat = target
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.pipeline = pipeline
    }

    /// Draws `from` into `target` with `to` faded in over it by `amount`, 0...1. All three are the same size.
    func encode(
        into commands: any MTLCommandBuffer, from: any MTLTexture, to: any MTLTexture, amount: Float,
        target: any MTLTexture
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var amount = amount
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(from, index: 0)
        encoder.setFragmentTexture(to, index: 1)
        encoder.setFragmentBytes(&amount, length: MemoryLayout<Float>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    vertex float4 fadeVertex(uint id [[vertex_id]]) {
        float2 corner = float2((id << 1) & 2, id & 2);
        return float4(corner * 2.0 - 1.0, 0.0, 1.0);
    }

    // The textures read as light, in which a dark place would jump to a bright one early in the fade. Mixed by
    // their square roots, close to how bright they look, the fade is even.
    fragment float4 fadeFragment(
        float4 at [[position]], texture2d<float> from [[texture(0)]], texture2d<float> to [[texture(1)]],
        constant float &amount [[buffer(0)]]
    ) {
        uint2 pixel = uint2(at.xy);
        float3 a = sqrt(max(from.read(pixel).rgb, 0.0)), b = sqrt(max(to.read(pixel).rgb, 0.0));
        float3 mixed = mix(a, b, amount);
        return float4(mixed * mixed, 1.0);
    }
    """
}
