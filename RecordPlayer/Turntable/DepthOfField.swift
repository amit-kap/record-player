import Metal
import RealityKit
import simd

/// The shape the blur takes an entity to have, in place of its own mesh: a simpler stand-in for a heavy one, or
/// nothing at all (no triangles), which leaves the entity out.
struct DepthShapeComponent: Component {
    var positions: [SIMD3<Float>] = []
    var triangles: [UInt32] = []
}

/// A shallow depth of field: what is nearer or further than the focus distance is blurred, more the further off it is.
/// RealityKit draws the picture but does not hand out how far away each pixel is. So the scene's shapes are drawn
/// once more here, as distances from the camera only, and the blur reads those.
@MainActor
final class DepthOfFieldPass {
    private let device: any MTLDevice
    private let distancePipeline: any MTLRenderPipelineState
    private let blurPipeline: any MTLRenderPipelineState
    private let nearestFirst: any MTLDepthStencilState
    private var shapes: [Shape] = []
    /// How far each pixel is from the camera, in metres, and the depth buffer used while drawing it.
    private var distance: (any MTLTexture)?
    private var depth: (any MTLTexture)?

    /// One entity's mesh, ready to draw.
    private struct Shape {
        let entity: Entity
        let vertices: any MTLBuffer
        let indices: any MTLBuffer
        let indexCount: Int
    }

    private struct ShapeUniforms {
        var clip: simd_float4x4
        var view: simd_float4x4
    }

    private struct BlurUniforms {
        var focusDistance: Float
        var blur: Float
        var texel: SIMD2<Float>
        var maxRadius: Float
        var padding: Float = 0
    }

    /// The camera's lens, which must be the one RealityKit draws the picture with.
    struct Lens {
        var verticalFOV: Float
        var near: Float
        var far: Float
    }

    /// Nil when the shaders cannot be built; the picture is then shown without blur.
    init?(device: any MTLDevice, target: MTLPixelFormat) {
        guard let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return nil }
        let layout = MTLVertexDescriptor()
        layout.attributes[0].format = .float3
        layout.layouts[0].stride = MemoryLayout<SIMD3<Float>>.stride

        let shape = MTLRenderPipelineDescriptor()
        shape.vertexFunction = library.makeFunction(name: "shapeVertex")
        shape.fragmentFunction = library.makeFunction(name: "shapeFragment")
        shape.vertexDescriptor = layout
        shape.colorAttachments[0].pixelFormat = .r32Float
        shape.depthAttachmentPixelFormat = .depth32Float

        let blur = MTLRenderPipelineDescriptor()
        blur.vertexFunction = library.makeFunction(name: "blurVertex")
        blur.fragmentFunction = library.makeFunction(name: "blurFragment")
        blur.colorAttachments[0].pixelFormat = target

        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .less
        test.isDepthWriteEnabled = true
        guard let distancePipeline = try? device.makeRenderPipelineState(descriptor: shape),
              let blurPipeline = try? device.makeRenderPipelineState(descriptor: blur),
              let nearestFirst = device.makeDepthStencilState(descriptor: test) else { return nil }
        self.device = device
        self.distancePipeline = distancePipeline
        self.blurPipeline = blurPipeline
        self.nearestFirst = nearestFirst
    }

    /// Reads the shapes of everything under `root`.
    func collect(from root: Entity) {
        shapes = []
        func visit(_ entity: Entity) {
            if let stand = entity.components[DepthShapeComponent.self] {
                if !stand.triangles.isEmpty,
                   let vertices = device.makeBuffer(
                       bytes: stand.positions, length: stand.positions.count * MemoryLayout<SIMD3<Float>>.stride
                   ),
                   let indices = device.makeBuffer(
                       bytes: stand.triangles, length: stand.triangles.count * MemoryLayout<UInt32>.stride
                   ) {
                    shapes.append(Shape(
                        entity: entity, vertices: vertices, indices: indices, indexCount: stand.triangles.count
                    ))
                }
            // Every entity gets buffers of its own. RealityKit hands out a new object each time a mesh is asked
            // for, so meshes cannot be told apart by identity and shared.
            } else if let mesh = entity.components[ModelComponent.self]?.mesh, let ready = buffers(for: mesh) {
                shapes.append(Shape(
                    entity: entity, vertices: ready.vertices, indices: ready.indices, indexCount: ready.count
                ))
            }
            entity.children.forEach(visit)
        }
        visit(root)
    }

    /// A mesh's triangles as one vertex and one index buffer, with the places of its parts already applied.
    private func buffers(for mesh: MeshResource) -> (vertices: any MTLBuffer, indices: any MTLBuffer, count: Int)? {
        let contents = mesh.contents
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        func add(_ model: MeshResource.Model, at transform: simd_float4x4) {
            for part in model.parts {
                let first = UInt32(positions.count)
                let points = part.positions.elements
                positions += points.map { point in
                    let placed = transform * SIMD4<Float>(point, 1)
                    return [placed.x, placed.y, placed.z]
                }
                if let triangles = part.triangleIndices?.elements {
                    indices += triangles.map { $0 + first }
                } else {
                    indices += (0..<UInt32(points.count)).map { $0 + first }
                }
            }
        }
        let instances = Array(contents.instances)
        if instances.isEmpty {
            for model in contents.models { add(model, at: matrix_identity_float4x4) }
        } else {
            for instance in instances {
                if let model = contents.models[instance.model] { add(model, at: instance.transform) }
            }
        }
        guard !positions.isEmpty, !indices.isEmpty,
              let vertices = device.makeBuffer(
                  bytes: positions, length: positions.count * MemoryLayout<SIMD3<Float>>.stride
              ),
              let indexBuffer = device.makeBuffer(
                  bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride
              ) else { return nil }
        return (vertices, indexBuffer, indices.count)
    }

    /// Draws `colour` into `target`, blurred away from `focusDistance` metres. `blur` is 0 for none, 1 for the
    /// full effect.
    func encode(
        into commands: any MTLCommandBuffer, colour: any MTLTexture, target: any MTLTexture,
        camera: Entity, lens: Lens, focusDistance: Float, blur: Float
    ) {
        guard let distance = sized(like: colour) else { return }
        if blur >= Self.leastBlur { encodeDistance(into: commands, camera: camera, lens: lens) }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = BlurUniforms(
            focusDistance: max(focusDistance, 0.01),
            blur: blur,
            texel: [1 / Float(colour.width), 1 / Float(colour.height)],
            // The widest blur disc, as a share of the image height.
            maxRadius: 0.024 * Float(colour.height)
        )
        encoder.setRenderPipelineState(blurPipeline)
        encoder.setFragmentTexture(colour, index: 0)
        encoder.setFragmentTexture(distance, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<BlurUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Below this the picture is passed through untouched. The shader uses the same limit.
    private static let leastBlur: Float = 0.004

    /// The distance and depth images, remade when the picture changes size.
    private func sized(like colour: any MTLTexture) -> (any MTLTexture)? {
        if let distance, distance.width == colour.width, distance.height == colour.height { return distance }
        func image(_ format: MTLPixelFormat, read: Bool) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: colour.width, height: colour.height, mipmapped: false
            )
            descriptor.usage = read ? [.renderTarget, .shaderRead] : .renderTarget
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        distance = image(.r32Float, read: true)
        depth = image(.depth32Float, read: false)
        return distance
    }

    private func encodeDistance(into commands: any MTLCommandBuffer, camera: Entity, lens: Lens) {
        guard let distance, let depth else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = distance
        pass.colorAttachments[0].loadAction = .clear
        // Where nothing is drawn, the picture is as far away as the camera sees.
        pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(lens.far), green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(distancePipeline)
        encoder.setDepthStencilState(nearestFirst)
        // The mirrored copy under the table is inside out, so both sides of every face are drawn.
        encoder.setCullMode(.none)

        let view = camera.transformMatrix(relativeTo: nil).inverse
        let y = 1 / tan(lens.verticalFOV / 2)
        let x = y * Float(distance.height) / Float(distance.width)
        let range = lens.near - lens.far
        let projection = simd_float4x4(columns: (
            [x, 0, 0, 0], [0, y, 0, 0], [0, 0, lens.far / range, -1], [0, 0, lens.near * lens.far / range, 0]
        ))
        for shape in shapes where shape.entity.isEnabledInHierarchy {
            let placed = view * shape.entity.transformMatrix(relativeTo: nil)
            var uniforms = ShapeUniforms(clip: projection * placed, view: placed)
            encoder.setVertexBuffer(shape.vertices, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<ShapeUniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: shape.indexCount, indexType: .uint32,
                indexBuffer: shape.indices, indexBufferOffset: 0
            )
        }
        encoder.endEncoding()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct ShapeUniforms {
        float4x4 clip;
        float4x4 view;
    };

    struct ShapeIn {
        float3 position [[attribute(0)]];
    };

    struct ShapeVaryings {
        float4 position [[position]];
        float distance;
    };

    vertex ShapeVaryings shapeVertex(ShapeIn in [[stage_in]], constant ShapeUniforms &u [[buffer(1)]]) {
        ShapeVaryings out;
        float4 point = float4(in.position, 1.0);
        out.position = u.clip * point;
        // The camera looks down -z, so this is metres in front of it.
        out.distance = -(u.view * point).z;
        return out;
    }

    fragment float4 shapeFragment(ShapeVaryings in [[stage_in]]) {
        return float4(in.distance, 0.0, 0.0, 0.0);
    }

    struct BlurUniforms {
        float focusDistance;
        float blur;
        float2 texel;
        float maxRadius;
        float padding;
    };

    struct BlurVaryings {
        float4 position [[position]];
        float2 uv;
    };

    vertex BlurVaryings blurVertex(uint id [[vertex_id]]) {
        BlurVaryings out;
        float2 corner = float2((id << 1) & 2, id & 2);
        out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(corner.x, 1.0 - corner.y);
        return out;
    }

    // The radius, in pixels, of the blur disc for a point this far from the camera.
    static float discRadius(float distance, constant BlurUniforms &u) {
        float off = abs(distance - u.focusDistance) / u.focusDistance;
        return clamp((off - 0.028) * 14.0, 0.0, 1.0) * u.maxRadius * u.blur;
    }

    fragment float4 blurFragment(
        BlurVaryings in [[stage_in]],
        texture2d<float> colour [[texture(0)]],
        texture2d<float> distance [[texture(1)]],
        constant BlurUniforms &u [[buffer(0)]]
    ) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        constexpr sampler nearest(filter::nearest, address::clamp_to_edge);

        float4 sharp = colour.sample(smooth, in.uv);
        if (u.blur < 0.004) { return sharp; }
        float radius = discRadius(distance.sample(nearest, in.uv).r, u);
        if (radius < 0.5) { return sharp; }

        // Gather over a disc on a golden-angle spiral. A sample only counts if its own blur reaches this pixel,
        // so sharp things do not smear into the blur around them.
        // The spiral is turned by a different amount at each pixel, which hides its pattern.
        const int taps = 48;
        float turn = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715)))) * 6.2831853;
        float4 sum = sharp;
        float weight = 1.0;
        for (int i = 0; i < taps; i++) {
            float r = sqrt((float(i) + 0.5) / float(taps)) * radius;
            float a = float(i) * 2.39996323 + turn;
            float2 uv = in.uv + float2(cos(a), sin(a)) * r * u.texel;
            // Nothing is known past the frame's edge, so it adds nothing.
            if (any(uv < 0.0) || any(uv > 1.0)) { continue; }
            float reach = discRadius(distance.sample(nearest, uv).r, u);
            float w = clamp(reach - r + 1.0, 0.0, 1.0);
            sum += colour.sample(smooth, uv) * w;
            weight += w;
        }
        return sum / weight;
    }
    """
}
