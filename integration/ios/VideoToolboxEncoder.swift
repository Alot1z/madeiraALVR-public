// SPDX-License-Identifier: GPL-3.0-only

import CoreMedia
import CoreVideo
import VideoToolbox

public enum VideoToolboxEncoderError: Error {
    case sessionCreationFailed(OSStatus)
    case propertySetFailed(OSStatus)
    case prepareFailed(OSStatus)
    case encodeFailed(OSStatus)
    case finishFailed(OSStatus)
}

/// Minimal H.264 VideoToolbox wrapper. The output callback receives compressed
/// CMSampleBuffers; `MadeiraALVRVideoPipeline` packetizes and forwards them.
public final class VideoToolboxEncoder {
    public let width: Int32
    public let height: Int32
    private var session: VTCompressionSession?
    private var outputHandler: ((CMSampleBuffer) -> Void)?
    private var failureHandler: ((VideoToolboxEncoderError) -> Void)?

    public init(
        width: Int32,
        height: Int32,
        expectedFrameRate: Int32 = 90,
        averageBitRate: Int = 30_000_000,
        outputHandler: @escaping (CMSampleBuffer) -> Void
    ) throws {
        self.width = width
        self.height = height
        self.outputHandler = outputHandler
        var createdSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferMetalCompatibilityKey as String: true
            ] as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: Self.compressionOutputCallback,
            refcon: Unmanaged.passUnretained(self).toOpaque(),
            compressionSessionOut: &createdSession
        )
        guard status == noErr, let createdSession else {
            throw VideoToolboxEncoderError.sessionCreationFailed(status)
        }
        self.session = createdSession

        let properties: [(CFString, CFTypeRef)] = [
            (kVTCompressionPropertyKey_RealTime, kCFBooleanTrue),
            (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse),
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel),
            (kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: expectedFrameRate) as CFNumber),
            (kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: averageBitRate) as CFNumber),
            (kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: expectedFrameRate * 2) as CFNumber)
        ]
        for (key, value) in properties {
            let propertyStatus = VTSessionSetProperty(createdSession, key: key, value: value)
            guard propertyStatus == noErr else {
                VTCompressionSessionInvalidate(createdSession)
                self.session = nil
                throw VideoToolboxEncoderError.propertySetFailed(propertyStatus)
            }
        }

        let prepareStatus = VTCompressionSessionPrepareToEncodeFrames(createdSession)
        guard prepareStatus == noErr else {
            VTCompressionSessionInvalidate(createdSession)
            self.session = nil
            throw VideoToolboxEncoderError.prepareFailed(prepareStatus)
        }
    }

    public func encode(_ pixelBuffer: CVPixelBuffer, presentationTimeStamp: CMTime) throws {
        guard let session else { throw VideoToolboxEncoderError.encodeFailed(kVTInvalidSessionErr) }
        var flags = VTEncodeInfoFlags()
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: presentationTimeStamp,
            duration: .invalid,
            frameProperties: nil,
            sourceFrameRefcon: nil,
            infoFlagsOut: &flags
        )
        guard status == noErr else { throw VideoToolboxEncoderError.encodeFailed(status) }
    }

    /// Install handlers before submitting frames. VideoToolbox invokes them on
    /// its encoder callback queue, not necessarily the caller's queue.
    public func setOutputHandlers(
        onOutput: @escaping (CMSampleBuffer) -> Void,
        onFailure: @escaping (VideoToolboxEncoderError) -> Void
    ) {
        outputHandler = onOutput
        failureHandler = onFailure
    }

    public func finish() throws {
        guard let session else { return }
        let status = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        self.session = nil
        guard status == noErr else { throw VideoToolboxEncoderError.finishFailed(status) }
    }

    deinit {
        if let session {
            VTCompressionSessionInvalidate(session)
        }
    }

    private static let compressionOutputCallback: VTCompressionOutputCallback = {
        refcon, _, status, _, sampleBuffer in
        guard let refcon else { return }
        let encoder = Unmanaged<VideoToolboxEncoder>.fromOpaque(refcon).takeUnretainedValue()
        guard status == noErr, let sampleBuffer else {
            encoder.failureHandler?(.encodeFailed(status))
            return
        }
        encoder.outputHandler?(sampleBuffer)
    }
}
