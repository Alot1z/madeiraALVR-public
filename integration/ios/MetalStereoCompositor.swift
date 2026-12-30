// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import CoreVideo
import Metal

public enum MetalStereoCompositorError: Error {
    case metalUnavailable
    case shaderUnavailable
    case textureCacheCreationFailed(OSStatus)
    case textureCreationFailed(OSStatus)
    case invalidPixelBufferDimensions
    case commandBufferCreationFailed
    case commandEncoderCreationFailed
    case commandBufferFailed
}

/// Minimal GPU compositor. It accepts two BGRA eye buffers and writes one
/// side-by-side BGRA buffer, which is the testable input surface for encoding.
public final class MetalStereoCompositor {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let textureCache: CVMetalTextureCache

    public init(device: MTLDevice? = MTLCreateSystemDefaultDevice(), library: MTLLibrary? = nil) throws {
        guard let device else { throw MetalStereoCompositorError.metalUnavailable }
        guard let commandQueue = device.makeCommandQueue() else {
            throw MetalStereoCompositorError.metalUnavailable
        }
        guard let shaderLibrary = library ?? device.makeDefaultLibrary(),
              let function = shaderLibrary.makeFunction(name: "stereo_sbs") else {
            throw MetalStereoCompositorError.shaderUnavailable
        }
        self.device = device
        self.commandQueue = commandQueue
        self.pipeline = try device.makeComputePipelineState(function: function)

        var cache: CVMetalTextureCache?
        let status = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        guard status == kCVReturnSuccess, let cache else {
            throw MetalStereoCompositorError.textureCacheCreationFailed(status)
        }
        self.textureCache = cache
    }

    public func compose(left: CVPixelBuffer, right: CVPixelBuffer, output: CVPixelBuffer) throws {
        let width = CVPixelBufferGetWidth(left)
        let height = CVPixelBufferGetHeight(left)
        guard width > 0, height > 0,
              CVPixelBufferGetWidth(right) == width,
              CVPixelBufferGetHeight(right) == height,
              CVPixelBufferGetWidth(output) == width * 2,
              CVPixelBufferGetHeight(output) == height,
              CVPixelBufferGetPixelFormatType(left) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(right) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(output) == kCVPixelFormatType_32BGRA else {
            throw MetalStereoCompositorError.invalidPixelBufferDimensions
        }

        let leftTexture = try makeTexture(from: left, width: width, height: height)
        let rightTexture = try makeTexture(from: right, width: width, height: height)
        let outputTexture = try makeTexture(from: output, width: width * 2, height: height)

        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw MetalStereoCompositorError.commandBufferCreationFailed
        }
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw MetalStereoCompositorError.commandEncoderCreationFailed
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(leftTexture, index: 0)
        encoder.setTexture(rightTexture, index: 1)
        encoder.setTexture(outputTexture, index: 2)

        let widthPerGroup = pipeline.threadExecutionWidth
        let heightPerGroup = max(1, pipeline.maxTotalThreadsPerThreadgroup / widthPerGroup)
        let threadsPerGroup = MTLSize(width: widthPerGroup, height: heightPerGroup, depth: 1)
        let threads = MTLSize(width: width * 2, height: height, depth: 1)
        encoder.dispatchThreads(threads, threadsPerThreadgroup: threadsPerGroup)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else {
            throw MetalStereoCompositorError.commandBufferFailed
        }
    }

    private func makeTexture(from pixelBuffer: CVPixelBuffer, width: Int, height: Int) throws -> MTLTexture {
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &cvTexture
        )
        guard status == kCVReturnSuccess, let cvTexture,
              let texture = CVMetalTextureGetTexture(cvTexture) else {
            throw MetalStereoCompositorError.textureCreationFailed(status)
        }
        return texture
    }
}
