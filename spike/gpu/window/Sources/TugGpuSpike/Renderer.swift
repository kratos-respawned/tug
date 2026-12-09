import CKrun
import Metal
import QuartzCore

final class Renderer {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    /// Two textures, so a new frame is copied into one while the other may still be read by the last draw.
    private var textures: [MTLTexture] = []
    private var readers: [MTLCommandBuffer?] = [nil, nil]
    private var current = 0
    private var texture: MTLTexture? { textures.isEmpty ? nil : textures[current] }

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;
    struct Out { float4 position [[position]]; float2 uv; };
    vertex Out corners(uint id [[vertex_id]]) {
        float2 corner = float2(id & 1, id >> 1);
        return { float4(corner.x * 2 - 1, 1 - corner.y * 2, 0, 1), corner };
    }
    fragment float4 picture(Out in [[stage_in]], texture2d<float> frame [[texture(0)]], sampler s [[sampler(0)]]) {
        return float4(frame.sample(s, in.uv).rgb, 1);
    }
    """

    init() {
        device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
        let library = try! device.makeLibrary(source: Renderer.shaders, options: nil)
        let description = MTLRenderPipelineDescriptor()
        description.vertexFunction = library.makeFunction(name: "corners")
        description.fragmentFunction = library.makeFunction(name: "picture")
        description.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try! device.makeRenderPipelineState(descriptor: description)
        let samplerDescription = MTLSamplerDescriptor()
        samplerDescription.minFilter = .linear
        samplerDescription.magFilter = .linear
        sampler = device.makeSamplerState(descriptor: samplerDescription)!
    }

    func configure(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.contentsScale = 2
    }

    static func layout(for format: UInt32) -> (MTLPixelFormat, MTLTextureSwizzleChannels)? {
        switch Int32(format) {
        case KRUN_DISPLAY_FORMAT_B8G8R8A8_UNORM, KRUN_DISPLAY_FORMAT_B8G8R8X8_UNORM:
            return (.bgra8Unorm, MTLTextureSwizzleChannels(red: .red, green: .green, blue: .blue, alpha: .one))
        case KRUN_DISPLAY_FORMAT_R8G8B8A8_UNORM, KRUN_DISPLAY_FORMAT_R8G8B8X8_UNORM:
            return (.rgba8Unorm, MTLTextureSwizzleChannels(red: .red, green: .green, blue: .blue, alpha: .one))
        case KRUN_DISPLAY_FORMAT_A8R8G8B8_UNORM, KRUN_DISPLAY_FORMAT_X8R8G8B8_UNORM:
            return (.rgba8Unorm, MTLTextureSwizzleChannels(red: .green, green: .blue, blue: .alpha, alpha: .one))
        case KRUN_DISPLAY_FORMAT_A8B8G8R8_UNORM, KRUN_DISPLAY_FORMAT_X8B8G8R8_UNORM:
            return (.rgba8Unorm, MTLTextureSwizzleChannels(red: .alpha, green: .blue, blue: .green, alpha: .one))
        default:
            return nil
        }
    }

    var pictureSize: CGSize? { texture.map { CGSize(width: $0.width, height: $0.height) } }

    func upload(_ frame: Frame) {
        if texture?.width != frame.width || texture?.height != frame.height || texture?.label != "\(frame.format)" {
            guard let (pixelFormat, swizzle) = Renderer.layout(for: frame.format) else { return }
            let description = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: pixelFormat, width: frame.width, height: frame.height, mipmapped: false)
            description.usage = .shaderRead
            description.storageMode = .shared
            description.swizzle = swizzle
            readers.forEach { $0?.waitUntilCompleted() }
            textures = (0..<2).compactMap { _ in device.makeTexture(descriptor: description) }
            textures.forEach { $0.label = "\(frame.format)" }
            readers = [nil, nil]
        }
        let next = (current + 1) % textures.count
        readers[next]?.waitUntilCompleted()
        textures[next].replace(region: MTLRegionMake2D(0, 0, frame.width, frame.height), mipmapLevel: 0,
                               withBytes: frame.pixels, bytesPerRow: frame.bytesPerRow)
        current = next
    }

    func draw(into drawable: CAMetalDrawable) {
        guard let texture, let commands = queue.makeCommandBuffer() else { return }
        let target = drawable.texture
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        let fit = Renderer.fit(CGSize(width: texture.width, height: texture.height),
                               in: CGSize(width: target.width, height: target.height))
        let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
        encoder.setViewport(MTLViewport(originX: fit.minX.rounded(), originY: fit.minY.rounded(),
                                        width: fit.width.rounded(), height: fit.height.rounded(), znear: 0, zfar: 1))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        readers[current] = commands
    }

    static func fit(_ content: CGSize, in bounds: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0 else { return CGRect(origin: .zero, size: bounds) }
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}
