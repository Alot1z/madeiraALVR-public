// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import XCTest
import CoreMedia
import CoreVideo
import Metal
@testable import MadeiraVRPipeline

final class MadeiraVRPipelineContractTests: XCTestCase {
    func testH264AVCCAccessUnitConvertsEachNALToAnnexB() throws {
        let avcc = Data([0, 0, 0, 2, 0x65, 0x88, 0, 0, 0, 3, 0x41, 0x9a, 0xbc])
        XCTAssertEqual(
            try ALVRH264Bitstream.annexBAccessUnit(fromAVCC: avcc, nalLengthFieldBytes: 4),
            Data([0, 0, 0, 1, 0x65, 0x88, 0, 0, 0, 1, 0x41, 0x9a, 0xbc])
        )
    }

    func testH264AVCCRejectsTruncatedLengthAndPayload() {
        XCTAssertThrowsError(try ALVRH264Bitstream.annexBAccessUnit(fromAVCC: Data([0, 0]), nalLengthFieldBytes: 4))
        XCTAssertThrowsError(try ALVRH264Bitstream.annexBAccessUnit(fromAVCC: Data([0, 0, 0, 4, 0x65]), nalLengthFieldBytes: 4))
    }

    func testH264AVCCRejectsUnsupportedLengthFieldSize() {
        XCTAssertThrowsError(try ALVRH264Bitstream.annexBAccessUnit(fromAVCC: Data([0, 0, 0, 1]), nalLengthFieldBytes: 3))
    }

    func testALVRVideoHeaderUsesPinnedSerdeFieldNamesAndDurationShape() throws {
        let header = ALVRVideoPacketHeader(
            timestampNanoseconds: 1_234_567_890,
            globalViewParams: [.dummy, .dummy],
            isIDR: true
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(header)) as? [String: Any])
        XCTAssertEqual(object["timestamp"] as? [String: UInt64], ["secs": 1, "nanos": 234_567_890])
        let views = try XCTUnwrap(object["global_view_params"] as? [[String: Any]])
        let pose = try XCTUnwrap(views.first?["pose"] as? [String: Any])
        XCTAssertEqual(pose["orientation"] as? [Float], [0, 0, 0, 1])
        XCTAssertEqual(pose["position"] as? [Float], [0, 0, 0])
        let fov = try XCTUnwrap(views.first?["fov"] as? [String: Float])
        XCTAssertEqual(fov["left"], -1)
        XCTAssertTrue(object["foveation_center_shifts"] is NSNull)
        XCTAssertEqual(object["is_idr"] as? Bool, true)
    }

    func testStereoDescriptorProducesSideBySideDimensions() throws {
        let left = try EyePlaneDescriptor(width: 1280, height: 720, bytesPerRow: 5120, byteCount: 5120 * 720)
        let right = try EyePlaneDescriptor(width: 1280, height: 720, bytesPerRow: 5120, byteCount: 5120 * 720)
        let frame = try StereoFrameDescriptor(sequence: 4, presentationTimeNanoseconds: 99, left: left, right: right)
        XCTAssertEqual(frame.outputWidth, 2560)
        XCTAssertEqual(frame.outputHeight, 720)
        XCTAssertEqual(frame.outputBytesPerRow, 10240)
        XCTAssertEqual(frame.sequence, 4)
    }

    func testStereoDescriptorRejectsMismatchedEyes() throws {
        let left = try EyePlaneDescriptor(width: 10, height: 10, bytesPerRow: 40, byteCount: 400)
        let right = try EyePlaneDescriptor(width: 11, height: 10, bytesPerRow: 44, byteCount: 440)
        XCTAssertThrowsError(try StereoFrameDescriptor(sequence: 1, presentationTimeNanoseconds: 0, left: left, right: right)) {
            XCTAssertEqual($0 as? StereoFrameContractError, .eyeDimensionsMismatch)
        }
    }

    func testEyePlaneRejectsShortStride() {
        XCTAssertThrowsError(try EyePlaneDescriptor(width: 2, height: 1, bytesPerRow: 7, byteCount: 7)) {
            XCTAssertEqual($0 as? StereoFrameContractError, .rowStrideTooSmall)
        }
    }

    func testEyePlaneRejectsShortBuffer() {
        XCTAssertThrowsError(try EyePlaneDescriptor(width: 2, height: 2, bytesPerRow: 8, byteCount: 15)) {
            XCTAssertEqual($0 as? StereoFrameContractError, .bufferTooSmall)
        }
    }

    func testALVRStreamIDsMatchPinnedPacketContract() {
        XCTAssertEqual(ALVRStreamID.allCases.map(\.rawValue), [0, 1, 2, 3, 4, 5])
    }

    func testALVRShardHeaderRoundTripsExactLittleEndianBytes() throws {
        let header = ALVRShardHeader(streamID: 1, packetIndex: 0x0403_0201, shardsCount: 2, shardIndex: 1)
        let encoded = try header.encode()
        XCTAssertEqual(Array(encoded), [1, 0, 1, 2, 3, 4, 2, 0, 0, 0, 1, 0, 0, 0])
        XCTAssertEqual(try ALVRShardHeader.decode(encoded), header)
    }

    func testALVRShardHeaderRejectsTruncationAndInvalidShardIndex() throws {
        XCTAssertThrowsError(try ALVRShardHeader.decode(Data(repeating: 0, count: 13))) {
            XCTAssertEqual($0 as? ALVRShardHeaderError, .truncated)
        }
        let invalid = ALVRShardHeader(streamID: 1, packetIndex: 0, shardsCount: 1, shardIndex: 1)
        XCTAssertThrowsError(try invalid.encode()) {
            XCTAssertEqual($0 as? ALVRShardHeaderError, .invalidShardRange)
        }
    }

    func testALVRTCPShardHeaderIncludesLittleEndianPayloadLength() throws {
        let common = ALVRShardHeader(streamID: 1, packetIndex: 0x0403_0201, shardsCount: 2, shardIndex: 1)
        let header = ALVRTCPShardHeader(common: common, shardPayloadSize: 4)
        let encoded = try header.encode()
        XCTAssertEqual(Array(encoded), [1, 0, 1, 2, 3, 4, 2, 0, 0, 0, 1, 0, 0, 0, 4, 0, 0, 0])
        XCTAssertEqual(try ALVRTCPShardHeader.decode(encoded), header)
        XCTAssertThrowsError(try ALVRTCPShardHeader.decode(Data(repeating: 0, count: 17))) {
            XCTAssertEqual($0 as? ALVRShardHeaderError, .truncatedTCP)
        }
    }

    func testUDPPreferenceFallsBackToTCPWhenUnavailable() {
        XCTAssertEqual(alvrSelectedTransport(preferred: .udp, udpAvailable: false), .tcp)
        XCTAssertEqual(alvrSelectedTransport(preferred: .udp, udpAvailable: true), .udp)
        XCTAssertEqual(alvrSelectedTransport(preferred: .tcp, udpAvailable: false), .tcp)
    }

    func testMetalCompositorWritesLeftAndRightEyePixelsWithoutHeadset() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable on this CI runner")
        }
        let compositor = try makeCompositor(device: device)
        let left = try makeBGRA(width: 2, height: 1, color: [10, 20, 30, 255])
        let right = try makeBGRA(width: 2, height: 1, color: [40, 50, 60, 255])
        let output = try makeBGRA(width: 4, height: 1, color: [0, 0, 0, 0])

        try compositor.compose(left: left, right: right, output: output)
        CVPixelBufferLockBaseAddress(output, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(output)).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: bytes, count: 16)), [
            10, 20, 30, 255, 10, 20, 30, 255,
            40, 50, 60, 255, 40, 50, 60, 255
        ])
    }

    func testVideoToolboxEncoderProducesCompressedSampleWithoutHeadset() throws {
        let encoded = expectation(description: "VideoToolbox emitted a compressed frame")
        let encoder = try VideoToolboxEncoder(
            width: 64,
            height: 64,
            expectedFrameRate: 30,
            averageBitRate: 250_000
        ) { sampleBuffer in
            if CMSampleBufferDataIsReady(sampleBuffer) {
                encoded.fulfill()
            }
        }
        let frame = try makeBGRA(width: 64, height: 64, color: [0, 0, 0, 255])
        try encoder.encode(frame, presentationTimeStamp: CMTime(value: 0, timescale: 30))
        try encoder.finish()
        wait(for: [encoded], timeout: 10)
    }

    func testStereoFramePathComposesThenEncodesWithoutHeadset() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable on this CI runner")
        }
        let compositor = try makeCompositor(device: device)
        let left = try makeBGRA(width: 64, height: 64, color: [0, 0, 255, 255])
        let right = try makeBGRA(width: 64, height: 64, color: [255, 0, 0, 255])
        let sideBySide = try makeBGRA(width: 128, height: 64, color: [0, 0, 0, 255])
        try compositor.compose(left: left, right: right, output: sideBySide)

        let encoded = expectation(description: "composited stereo frame encoded")
        let encoder = try VideoToolboxEncoder(width: 128, height: 64, expectedFrameRate: 30, averageBitRate: 500_000) { sampleBuffer in
            if CMSampleBufferDataIsReady(sampleBuffer) { encoded.fulfill() }
        }
        try encoder.encode(sideBySide, presentationTimeStamp: CMTime(value: 0, timescale: 30))
        try encoder.finish()
        wait(for: [encoded], timeout: 10)
    }

    func testALVRVideoPipelineSendsEncodedStereoFrameToTransportWithoutHeadset() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable on this CI runner")
        }
        let left = try makeBGRA(width: 64, height: 64, color: [0, 0, 255, 255])
        let right = try makeBGRA(width: 64, height: 64, color: [255, 0, 0, 255])
        let frame = MadeiraStereoFrame(
            leftEye: left,
            rightEye: right,
            presentationTime: CMTime(value: 0, timescale: 30),
            timestampNanoseconds: 0,
            viewParams: [.dummy, .dummy]
        )
        let sent = expectation(description: "encoded frame delivered to ALVR transport adapter")
        let transport = RecordingALVRVideoTransport(onVideo: { sent.fulfill() })
        let encoder = try VideoToolboxEncoder(width: 128, height: 64, expectedFrameRate: 30, averageBitRate: 500_000) { _ in }
        let pipeline = MadeiraALVRVideoPipeline(
            compositor: try makeCompositor(device: device),
            encoder: encoder,
            transport: transport
        )
        pipeline.onFailure = { error in XCTFail("Video pipeline failed: \(error)") }

        try pipeline.start(source: SingleFrameStereoSource(frame: frame))
        wait(for: [sent], timeout: 10)
        try pipeline.stop()

        let packet = transport.snapshot
        XCTAssertFalse(packet.decoderConfiguration.isEmpty)
        XCTAssertEqual(Array(packet.decoderConfiguration.prefix(4)), [0, 0, 0, 1])
        XCTAssertEqual(Array(packet.accessUnit.prefix(4)), [0, 0, 0, 1])
        let header = try JSONDecoder().decode(ALVRVideoPacketHeader.self, from: Data(packet.headerJSON.utf8))
        XCTAssertEqual(header.timestamp, ALVRDuration(nanoseconds: 0))
        XCTAssertEqual(header.globalViewParams, [.dummy, .dummy])
    }

    private func makeCompositor(device: MTLDevice) throws -> MetalStereoCompositor {
        let shader = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void stereo_sbs(
            texture2d<half, access::read> leftEye [[texture(0)]],
            texture2d<half, access::read> rightEye [[texture(1)]],
            texture2d<half, access::write> output [[texture(2)]],
            uint2 position [[thread_position_in_grid]]) {
            if (position.x >= output.get_width() || position.y >= output.get_height()) return;
            const uint eyeWidth = leftEye.get_width();
            const half4 pixel = position.x < eyeWidth
                ? leftEye.read(position)
                : rightEye.read(uint2(position.x - eyeWidth, position.y));
            output.write(pixel, position);
        }
        """
        let library = try device.makeLibrary(source: shader, options: nil)
        return try MetalStereoCompositor(device: device, library: library)
    }

    private func makeBGRA(width: Int, height: Int, color: [UInt8]) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * rowBytes + x * 4
                base[offset] = color[0]
                base[offset + 1] = color[1]
                base[offset + 2] = color[2]
                base[offset + 3] = color[3]
            }
        }
        return buffer
    }

    func testALVRClientTrustStorePersistsApprovalAcrossInstances() {
        let suiteName = "MadeiraALVRTrustStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        MadeiraALVRClientTrustStore(defaults: defaults).approve("quest-3")
        let reopenedStore = MadeiraALVRClientTrustStore(defaults: defaults)

        XCTAssertTrue(reopenedStore.isApproved("quest-3"))
        XCTAssertEqual(reopenedStore.approvedClientIDs, Set(["quest-3"]))
    }

    func testALVRClientTrustStoreRevokesApprovalAndIgnoresEmptyIDs() {
        let suiteName = "MadeiraALVRTrustStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = MadeiraALVRClientTrustStore(defaults: defaults)

        store.approve("")
        store.approve("quest-3")
        store.revoke("quest-3")

        XCTAssertFalse(store.isApproved("quest-3"))
        XCTAssertTrue(store.approvedClientIDs.isEmpty)
    }
}

private final class SingleFrameStereoSource: MadeiraStereoFrameSource {
    private let frame: MadeiraStereoFrame

    init(frame: MadeiraStereoFrame) {
        self.frame = frame
    }

    func start(onFrame: @escaping (MadeiraStereoFrame) -> Void, onFailure: @escaping (Error) -> Void) throws {
        onFrame(frame)
    }

    func stop() {}
}

private final class RecordingALVRVideoTransport: MadeiraALVRVideoTransport {
    private let lock = NSLock()
    private let onVideo: () -> Void
    private var decoderConfiguration = Data()
    private var headerJSON = ""
    private var accessUnit = Data()

    init(onVideo: @escaping () -> Void) {
        self.onVideo = onVideo
    }

    func sendDecoderConfiguration(codec: MadeiraALVRCodec, parameterSets: Data) throws {
        lock.lock()
        decoderConfiguration = parameterSets
        lock.unlock()
    }

    func sendVideo(headerJSON: String, encodedAccessUnit: Data) throws {
        lock.lock()
        self.headerJSON = headerJSON
        accessUnit = encodedAccessUnit
        lock.unlock()
        onVideo()
    }

    var snapshot: (decoderConfiguration: Data, headerJSON: String, accessUnit: Data) {
        lock.lock()
        defer { lock.unlock() }
        return (decoderConfiguration, headerJSON, accessUnit)
    }
}
