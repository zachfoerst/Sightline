#if canImport(MetalKit) && (canImport(UIKit) || canImport(AppKit))
import CoreVideo
import Foundation
import MetalKit
import SightlineProtocol

private struct SendablePixelBuffer: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

@MainActor
public final class MetalVideoController: NSObject, ObservableObject, MTKViewDelegate {
    public let view: MTKView
    public var isAvailable: Bool { pipelineState != nil && textureCache != nil }

    private let device: MTLDevice?
    private let decoder = HEVCDecoder()
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?
    private var latestPixelBuffer: CVPixelBuffer?

    public override init() {
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        self.view = MTKView(frame: .zero, device: device)
        super.init()

        view.preferredFramesPerSecond = 120
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.framebufferOnly = true
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.delegate = self

        decoder.onFrame = { [weak self] pixelBuffer, _ in
            let box = SendablePixelBuffer(buffer: pixelBuffer)
            Task { @MainActor in
                self?.latestPixelBuffer = box.buffer
            }
        }

        configure()
    }

    public func enqueue(_ frame: EncodedVideoFrame) {
        decoder.decode(frame)
    }

    public func reset() {
        latestPixelBuffer = nil
        decoder.reset()
    }

    private func configure() {
        guard let device,
              let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
              let vertexFunction = library.makeFunction(name: "v_main"),
              let fragmentFunction = library.makeFunction(name: "f_main"),
              let commandQueue = device.makeCommandQueue() else {
            return
        }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat

        guard let pipelineState = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return
        }

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)

        self.commandQueue = commandQueue
        self.pipelineState = pipelineState
        self.textureCache = cache
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let pipelineState,
              let commandQueue,
              let textureCache,
              let pixelBuffer = latestPixelBuffer,
              let drawable = view.currentDrawable,
              let renderPassDescriptor = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }
        latestPixelBuffer = nil

        let lumaWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let lumaHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        guard lumaWidth > 0,
              lumaHeight > 0,
              view.drawableSize.width > 0,
              view.drawableSize.height > 0 else {
            commandBuffer.commit()
            return
        }

        let videoAspect = Float(lumaWidth) / Float(lumaHeight)
        let viewAspect = Float(view.drawableSize.width / view.drawableSize.height)
        var scale = SIMD2<Float>(1, 1)
        if videoAspect > viewAspect {
            scale = SIMD2<Float>(1, viewAspect / videoAspect)
        } else if videoAspect < viewAspect {
            scale = SIMD2<Float>(videoAspect / viewAspect, 1)
        }

        var lumaTextureRef: CVMetalTexture?
        var chromaTextureRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .r8Unorm,
            lumaWidth,
            lumaHeight,
            0,
            &lumaTextureRef
        )
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .rg8Unorm,
            chromaWidth,
            chromaHeight,
            1,
            &chromaTextureRef
        )

        guard let lumaTextureRef,
              let chromaTextureRef,
              let lumaTexture = CVMetalTextureGetTexture(lumaTextureRef),
              let chromaTexture = CVMetalTextureGetTexture(chromaTextureRef),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            commandBuffer.commit()
            return
        }

        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.setFragmentTexture(lumaTexture, index: 0)
        encoder.setFragmentTexture(chromaTexture, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VOut v_main(uint vertexID [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
        float2 positions[6] = {
            float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0),
            float2(-1.0, 1.0), float2(1.0, -1.0), float2(1.0, 1.0)
        };
        float2 uvs[6] = {
            float2(0.0, 1.0), float2(1.0, 1.0), float2(0.0, 0.0),
            float2(0.0, 0.0), float2(1.0, 1.0), float2(1.0, 0.0)
        };
        VOut out;
        out.position = float4(positions[vertexID] * scale, 0.0, 1.0);
        out.uv = uvs[vertexID];
        return out;
    }

    fragment float4 f_main(
        VOut in [[stage_in]],
        texture2d<float> lumaTexture [[texture(0)]],
        texture2d<float> chromaTexture [[texture(1)]]
    ) {
        constexpr sampler sampler2d(coord::normalized, filter::linear, address::clamp_to_edge);
        float luma = lumaTexture.sample(sampler2d, in.uv).r;
        float2 chroma = chromaTexture.sample(sampler2d, in.uv).rg;

        float y = (luma - 16.0 / 255.0) * 1.164384;
        float cb = (chroma.r - 128.0 / 255.0) * 1.138;
        float cr = (chroma.g - 128.0 / 255.0) * 1.138;

        float r = y + 1.5748 * cr;
        float g = y - 0.1873 * cb - 0.4681 * cr;
        float b = y + 1.8556 * cb;
        return float4(r, g, b, 1.0);
    }
    """
}
#endif
