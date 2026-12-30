// SPDX-License-Identifier: GPL-3.0-only

import CoreMedia
import CoreVideo
import Dispatch
import Foundation

public struct MadeiraStereoFrame {
    public let leftEye: CVPixelBuffer
    public let rightEye: CVPixelBuffer
    public let presentationTime: CMTime
    /// Stream-relative monotonic timestamp; must equal presentationTime in ns.
    public let timestampNanoseconds: UInt64
    public let viewParams: [ALVRViewParams]

    public init(
        leftEye: CVPixelBuffer,
        rightEye: CVPixelBuffer,
        presentationTime: CMTime,
        timestampNanoseconds: UInt64,
        viewParams: [ALVRViewParams]
    ) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.presentationTime = presentationTime
        self.timestampNanoseconds = timestampNanoseconds
        self.viewParams = viewParams
    }
}

/// Adapter point for a future Madeira/OpenXR swapchain or game-render capture.
/// This repository does not yet contain a production implementation.
public protocol MadeiraStereoFrameSource: AnyObject {
    func start(
        onFrame: @escaping (MadeiraStereoFrame) -> Void,
        onFailure: @escaping (Error) -> Void
    ) throws
    func stop()
}

public protocol MadeiraALVRVideoTransport: AnyObject {
    func sendDecoderConfiguration(codec: MadeiraALVRCodec, parameterSets: Data) throws
    func sendVideo(headerJSON: String, encodedAccessUnit: Data) throws
}

public enum MadeiraALVRVideoPipelineError: Error, LocalizedError {
    case alreadyStarted
    case invalidViewParameters
    case invalidPresentationTimestamp
    case nonMonotonicTimestamp
    case frameDimensionsDoNotMatchEncoder
    case missingH264FormatDescription
    case missingH264ParameterSets
    case missingEncodedData
    case invalidParameterSetLength

    public var errorDescription: String? {
        switch self {
        case .alreadyStarted: return "A Madeira ALVR video pipeline instance can only be started once."
        case .invalidViewParameters: return "ALVR video frames require exactly two calibrated eye view parameters."
        case .invalidPresentationTimestamp: return "The encoded frame has an invalid or negative presentation timestamp."
        case .nonMonotonicTimestamp: return "Stereo frame presentation timestamps must increase strictly."
        case .frameDimensionsDoNotMatchEncoder: return "The side-by-side stereo dimensions do not match the VideoToolbox encoder configuration."
        case .missingH264FormatDescription: return "VideoToolbox did not attach an H.264 format description."
        case .missingH264ParameterSets: return "VideoToolbox did not provide H.264 SPS/PPS parameter sets."
        case .missingEncodedData: return "VideoToolbox returned an empty encoded access unit."
        case .invalidParameterSetLength: return "VideoToolbox returned an unsupported H.264 NAL length-field size."
        }
    }
}

/// Connects stereo source -> Metal compositor -> VideoToolbox -> ALVR 21 video
/// packet/control streams. All source, encoder callback and transport state is
/// serialized on one queue; this does not create an OpenXR frame source.
public final class MadeiraALVRVideoPipeline {
    private let compositor: MetalStereoCompositor
    private let encoder: VideoToolboxEncoder
    private let transport: MadeiraALVRVideoTransport
    private let queue = DispatchQueue(label: "madeira.alvr.video-pipeline")
    private let sourceControlQueue = DispatchQueue(label: "madeira.alvr.video-source-control")
    private let callbackQueue = DispatchQueue(label: "madeira.alvr.video-pipeline-callback")
    private let inFlightSlots = DispatchSemaphore(value: 3)
    private var source: MadeiraStereoFrameSource?
    private var pendingFrames: [UInt64: [ALVRViewParams]] = [:]
    private var lastDecoderConfiguration: Data?
    private var lastSubmittedTimestamp: UInt64?
    private var stopped = true
    private var acceptingFrames = false
    private var hasStarted = false
    public var onFailure: ((Error) -> Void)?
    public var onFrameDropped: (() -> Void)?

    public init(
        compositor: MetalStereoCompositor,
        encoder: VideoToolboxEncoder,
        transport: MadeiraALVRVideoTransport
    ) {
        self.compositor = compositor
        self.encoder = encoder
        self.transport = transport
        encoder.setOutputHandlers(
            onOutput: { [weak self] sample in self?.queue.async { self?.consume(sample) } },
            onFailure: { [weak self] error in
                self?.inFlightSlots.signal()
                self?.queue.async { self?.fail(error) }
            }
        )
    }

    public func start(source: MadeiraStereoFrameSource) throws {
        try queue.sync {
            guard !hasStarted else { throw MadeiraALVRVideoPipelineError.alreadyStarted }
            hasStarted = true
            stopped = false
            acceptingFrames = true
            self.source = source
        }
        do {
            try source.start(
                onFrame: { [weak self] frame in self?.submit(frame) },
                onFailure: { [weak self] error in self?.queue.async { self?.fail(error) } }
            )
        } catch {
            queue.sync {
                stopped = true
                acceptingFrames = false
                hasStarted = false
                self.source = nil
            }
            source.stop()
            throw error
        }
    }

    public func submit(_ frame: MadeiraStereoFrame) {
        guard inFlightSlots.wait(timeout: .now()) == .success else {
            onFrameDropped?()
            return
        }
        // The semaphore bounds queued + encoding frames to three while keeping
        // the render/source callback non-blocking.
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.stopped, self.acceptingFrames else {
                self.inFlightSlots.signal()
                return
            }
            do {
                guard frame.viewParams.count == 2 else {
                    throw MadeiraALVRVideoPipelineError.invalidViewParameters
                }
                guard frame.presentationTime.isValid,
                      frame.presentationTime.isNumeric,
                      frame.presentationTime.value >= 0 else {
                    throw MadeiraALVRVideoPipelineError.invalidPresentationTimestamp
                }
                let sourceTimestamp = CMTimeConvertScale(
                    frame.presentationTime,
                    timescale: 1_000_000_000,
                    method: .default
                )
                guard sourceTimestamp.isValid,
                      sourceTimestamp.isNumeric,
                      sourceTimestamp.value >= 0,
                      UInt64(sourceTimestamp.value) == frame.timestampNanoseconds else {
                    throw MadeiraALVRVideoPipelineError.invalidPresentationTimestamp
                }
                if let previous = self.lastSubmittedTimestamp, frame.timestampNanoseconds <= previous {
                    throw MadeiraALVRVideoPipelineError.nonMonotonicTimestamp
                }
                let width = CVPixelBufferGetWidth(frame.leftEye)
                let height = CVPixelBufferGetHeight(frame.leftEye)
                guard width <= Int(Int32.max) / 2,
                      height <= Int(Int32.max),
                      Int32(width * 2) == self.encoder.width,
                      Int32(height) == self.encoder.height else {
                    throw MadeiraALVRVideoPipelineError.frameDimensionsDoNotMatchEncoder
                }
                var output: CVPixelBuffer?
                let status = CVPixelBufferCreate(
                    kCFAllocatorDefault,
                    width * 2,
                    height,
                    kCVPixelFormatType_32BGRA,
                    [
                        kCVPixelBufferMetalCompatibilityKey as String: true,
                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                    ] as CFDictionary,
                    &output
                )
                guard status == kCVReturnSuccess, let output else {
                    throw VideoToolboxEncoderError.encodeFailed(status)
                }
                try self.compositor.compose(left: frame.leftEye, right: frame.rightEye, output: output)
                self.pendingFrames[frame.timestampNanoseconds] = frame.viewParams
                self.lastSubmittedTimestamp = frame.timestampNanoseconds
                try self.encoder.encode(output, presentationTimeStamp: frame.presentationTime)
            } catch {
                self.inFlightSlots.signal()
                self.fail(error)
            }
        }
    }

    public func stop() throws {
        let currentSource = queue.sync { () -> MadeiraStereoFrameSource? in
            guard !stopped else { return nil }
            acceptingFrames = false
            let current = source
            source = nil
            return current
        }
        guard currentSource != nil else { return }
        currentSource?.stop()
        // Drain already accepted source callbacks before flushing VideoToolbox.
        queue.sync {}
        do {
            try encoder.finish()
            queue.sync {
                stopped = true
                pendingFrames.removeAll()
            }
        } catch {
            queue.sync {
                stopped = true
                pendingFrames.removeAll()
            }
            throw error
        }
    }

    private func consume(_ sample: CMSampleBuffer) {
        defer { inFlightSlots.signal() }
        guard !stopped else { return }
        do {
            guard let format = CMSampleBufferGetFormatDescription(sample) else {
                throw MadeiraALVRVideoPipelineError.missingH264FormatDescription
            }
            let (parameterSets, lengthFieldBytes) = try extractParameterSets(from: format)
            let decoderConfig = ALVRH264Bitstream.annexBParameterSets(parameterSets)
            if decoderConfig != lastDecoderConfiguration {
                try transport.sendDecoderConfiguration(codec: .h264, parameterSets: decoderConfig)
                lastDecoderConfiguration = decoderConfig
            }

            guard let block = CMSampleBufferGetDataBuffer(sample) else {
                throw MadeiraALVRVideoPipelineError.missingEncodedData
            }
            let byteCount = CMBlockBufferGetDataLength(block)
            guard byteCount > 0 else { throw MadeiraALVRVideoPipelineError.missingEncodedData }
            var avcc = Data(count: byteCount)
            let copyStatus = avcc.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteCount, destination: bytes.baseAddress!)
            }
            guard copyStatus == kCMBlockBufferNoErr else {
                throw VideoToolboxEncoderError.encodeFailed(copyStatus)
            }
            let accessUnit = try ALVRH264Bitstream.annexBAccessUnit(
                fromAVCC: avcc,
                nalLengthFieldBytes: lengthFieldBytes
            )
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            let nanoseconds = CMTimeConvertScale(pts, timescale: 1_000_000_000, method: .default)
            guard nanoseconds.isValid, nanoseconds.isNumeric, nanoseconds.value >= 0 else {
                throw MadeiraALVRVideoPipelineError.invalidPresentationTimestamp
            }
            let timestamp = UInt64(nanoseconds.value)
            guard let viewParams = pendingFrames.removeValue(forKey: timestamp) else {
                throw MadeiraALVRVideoPipelineError.invalidViewParameters
            }
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
            let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
            let header = ALVRVideoPacketHeader(
                timestampNanoseconds: timestamp,
                globalViewParams: viewParams,
                isIDR: !notSync
            )
            let json = try JSONEncoder().encode(header)
            guard let headerJSON = String(data: json, encoding: .utf8) else {
                throw MadeiraALVRVideoPipelineError.invalidViewParameters
            }
            try transport.sendVideo(headerJSON: headerJSON, encodedAccessUnit: accessUnit)
        } catch {
            fail(error)
        }
    }

    private func extractParameterSets(from format: CMFormatDescription) throws -> ([Data], Int) {
        var count = 0
        var lengthFieldBytes = 0
        let firstStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format,
            parameterSetIndex: 0,
            parameterSetPointerOut: nil,
            parameterSetSizeOut: nil,
            parameterSetCountOut: &count,
            nalUnitHeaderLengthOut: &lengthFieldBytes
        )
        guard firstStatus == noErr, count >= 2 else {
            throw MadeiraALVRVideoPipelineError.missingH264ParameterSets
        }
        guard [1, 2, 4].contains(lengthFieldBytes) else {
            throw MadeiraALVRVideoPipelineError.invalidParameterSetLength
        }
        var result: [Data] = []
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format,
                parameterSetIndex: index,
                parameterSetPointerOut: &pointer,
                parameterSetSizeOut: &size,
                parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: nil
            )
            guard status == noErr, let pointer, size > 0 else {
                throw MadeiraALVRVideoPipelineError.missingH264ParameterSets
            }
            result.append(Data(bytes: pointer, count: size))
        }
        return (result, lengthFieldBytes)
    }

    private func fail(_ error: Error) {
        guard !stopped else { return }
        stopped = true
        acceptingFrames = false
        let failedSource = source
        source = nil
        pendingFrames.removeAll()
        if let failedSource {
            sourceControlQueue.async { failedSource.stop() }
        }
        try? encoder.finish()
        callbackQueue.async { [weak self] in self?.onFailure?(error) }
    }
}
