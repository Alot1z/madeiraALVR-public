// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public enum ALVRH264BitstreamError: Error, Equatable {
    case invalidNALLengthFieldSize
    case truncatedNALLength
    case emptyNALUnit
    case truncatedNALPayload
}

public enum MadeiraALVRCodec: UInt32, Sendable {
    case h264 = 0
    case hevc = 1
    case av1 = 2
}

/// Converts VideoToolbox's length-prefixed H.264 sample representation into
/// the Annex-B NAL representation consumed by ALVR's video stream.
public enum ALVRH264Bitstream {
    private static let startCode: [UInt8] = [0, 0, 0, 1]

    public static func annexBAccessUnit(fromAVCC data: Data, nalLengthFieldBytes: Int) throws -> Data {
        guard [1, 2, 4].contains(nalLengthFieldBytes) else {
            throw ALVRH264BitstreamError.invalidNALLengthFieldSize
        }

        var result = Data()
        var offset = 0
        while offset < data.count {
            guard data.count - offset >= nalLengthFieldBytes else {
                throw ALVRH264BitstreamError.truncatedNALLength
            }
            var nalLength = 0
            for byte in data[offset..<(offset + nalLengthFieldBytes)] {
                nalLength = (nalLength << 8) | Int(byte)
            }
            offset += nalLengthFieldBytes
            guard nalLength > 0 else { throw ALVRH264BitstreamError.emptyNALUnit }
            guard nalLength <= data.count - offset else {
                throw ALVRH264BitstreamError.truncatedNALPayload
            }
            result.append(contentsOf: startCode)
            result.append(data[offset..<(offset + nalLength)])
            offset += nalLength
        }
        return result
    }

    public static func annexBParameterSets(_ parameterSets: [Data]) -> Data {
        var result = Data()
        for parameterSet in parameterSets where !parameterSet.isEmpty {
            result.append(contentsOf: startCode)
            result.append(parameterSet)
        }
        return result
    }
}

public struct ALVRDuration: Codable, Equatable, Sendable {
    public let secs: UInt64
    public let nanos: UInt32

    public init(nanoseconds: UInt64) {
        secs = nanoseconds / 1_000_000_000
        nanos = UInt32(nanoseconds % 1_000_000_000)
    }
}

public struct ALVRVector3: Codable, Equatable, Sendable {
    public let x: Float
    public let y: Float
    public let z: Float

    public init(x: Float, y: Float, z: Float) {
        self.x = x
        self.y = y
        self.z = z
    }

    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        x = try values.decode(Float.self)
        y = try values.decode(Float.self)
        z = try values.decode(Float.self)
        guard values.isAtEnd else { throw DecodingError.dataCorruptedError(in: values, debugDescription: "Expected three vector components") }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(x)
        try values.encode(y)
        try values.encode(z)
    }
}

public struct ALVRQuaternion: Codable, Equatable, Sendable {
    public let x: Float
    public let y: Float
    public let z: Float
    public let w: Float

    public init(x: Float, y: Float, z: Float, w: Float) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        x = try values.decode(Float.self)
        y = try values.decode(Float.self)
        z = try values.decode(Float.self)
        w = try values.decode(Float.self)
        guard values.isAtEnd else { throw DecodingError.dataCorruptedError(in: values, debugDescription: "Expected four quaternion components") }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(x)
        try values.encode(y)
        try values.encode(z)
        try values.encode(w)
    }
}

public struct ALVRPose: Codable, Equatable, Sendable {
    public let orientation: ALVRQuaternion
    public let position: ALVRVector3

    public init(orientation: ALVRQuaternion, position: ALVRVector3) {
        self.orientation = orientation
        self.position = position
    }
}

public struct ALVRFov: Codable, Equatable, Sendable {
    public let left: Float
    public let right: Float
    public let up: Float
    public let down: Float

    public init(left: Float, right: Float, up: Float, down: Float) {
        self.left = left
        self.right = right
        self.up = up
        self.down = down
    }
}

public struct ALVRViewParams: Codable, Equatable, Sendable {
    public let pose: ALVRPose
    public let fov: ALVRFov

    public init(pose: ALVRPose, fov: ALVRFov) {
        self.pose = pose
        self.fov = fov
    }

    /// Explicit placeholder for synthetic tests only; production frame sources
    /// must supply calibrated per-eye poses and FOV values.
    public static let dummy = ALVRViewParams(
        pose: ALVRPose(
            orientation: ALVRQuaternion(x: 0, y: 0, z: 0, w: 1),
            position: ALVRVector3(x: 0, y: 0, z: 0)
        ),
        fov: ALVRFov(left: -1, right: 1, up: 1, down: -1)
    )
}

/// Codable shape matching the pinned ALVR 21.0.0-dev17 `VideoPacketHeader`
/// and Rust `std::time::Duration` serde representation.
public struct ALVRVideoPacketHeader: Codable, Equatable, Sendable {
    public let timestamp: ALVRDuration
    public let globalViewParams: [ALVRViewParams]
    public let foveationCenterShifts: [[Float]]?
    public let isIDR: Bool

    public init(timestampNanoseconds: UInt64, globalViewParams: [ALVRViewParams], isIDR: Bool) {
        timestamp = ALVRDuration(nanoseconds: timestampNanoseconds)
        self.globalViewParams = globalViewParams
        foveationCenterShifts = nil
        self.isIDR = isIDR
    }

    enum CodingKeys: String, CodingKey {
        case timestamp
        case globalViewParams = "global_view_params"
        case foveationCenterShifts = "foveation_center_shifts"
        case isIDR = "is_idr"
    }
}
