// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public enum ALVRStreamID: UInt16, CaseIterable, Sendable {
    case control = 0
    case video = 1
    case audio = 2
    case tracking = 3
    case haptics = 4
    case statistics = 5
}

public enum ALVRTransport: Equatable, Sendable {
    case tcp
    case udp
}

public func alvrSelectedTransport(preferred: ALVRTransport, udpAvailable: Bool) -> ALVRTransport {
    preferred == .udp && !udpAvailable ? .tcp : preferred
}

public enum ALVRShardHeaderError: Error, Equatable {
    case truncated
    case truncatedTCP
    case invalidShardRange
}

/// ALVR's imported socket layer writes a 14-byte little-endian prefix:
/// stream id (u16), packet index (u32), shard count (u32), shard index (u32).
public struct ALVRShardHeader: Equatable, Sendable {
    public static let byteCount = 14

    public let streamID: UInt16
    public let packetIndex: UInt32
    public let shardsCount: UInt32
    public let shardIndex: UInt32

    public init(streamID: UInt16, packetIndex: UInt32, shardsCount: UInt32, shardIndex: UInt32) {
        self.streamID = streamID
        self.packetIndex = packetIndex
        self.shardsCount = shardsCount
        self.shardIndex = shardIndex
    }

    public func encode() throws -> Data {
        guard shardsCount > 0, shardIndex < shardsCount else {
            throw ALVRShardHeaderError.invalidShardRange
        }
        var data = Data()
        appendLittleEndian(streamID, to: &data)
        appendLittleEndian(packetIndex, to: &data)
        appendLittleEndian(shardsCount, to: &data)
        appendLittleEndian(shardIndex, to: &data)
        return data
    }

    public static func decode(_ data: Data) throws -> ALVRShardHeader {
        guard data.count >= byteCount else { throw ALVRShardHeaderError.truncated }
        let header = ALVRShardHeader(
            streamID: readLittleEndian(UInt16.self, from: data, at: 0),
            packetIndex: readLittleEndian(UInt32.self, from: data, at: 2),
            shardsCount: readLittleEndian(UInt32.self, from: data, at: 6),
            shardIndex: readLittleEndian(UInt32.self, from: data, at: 10)
        )
        guard header.shardsCount > 0, header.shardIndex < header.shardsCount else {
            throw ALVRShardHeaderError.invalidShardRange
        }
        return header
    }
}

/// ALVR's TCP shard framing appends a little-endian u32 payload length to the
/// 14-byte common prefix. UDP uses `ALVRShardHeader` without this field.
public struct ALVRTCPShardHeader: Equatable, Sendable {
    public static let byteCount = ALVRShardHeader.byteCount + MemoryLayout<UInt32>.size

    public let common: ALVRShardHeader
    public let shardPayloadSize: UInt32

    public init(common: ALVRShardHeader, shardPayloadSize: UInt32) {
        self.common = common
        self.shardPayloadSize = shardPayloadSize
    }

    public func encode() throws -> Data {
        var data = try common.encode()
        appendLittleEndian(shardPayloadSize, to: &data)
        return data
    }

    public static func decode(_ data: Data) throws -> ALVRTCPShardHeader {
        guard data.count >= byteCount else { throw ALVRShardHeaderError.truncatedTCP }
        return ALVRTCPShardHeader(
            common: try ALVRShardHeader.decode(data),
            shardPayloadSize: readLittleEndian(UInt32.self, from: data, at: ALVRShardHeader.byteCount)
        )
    }
}

private func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
    var littleEndian = value.littleEndian
    withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
}

private func readLittleEndian<T: FixedWidthInteger>(_ type: T.Type, from data: Data, at offset: Int) -> T {
    var value: T = 0
    withUnsafeMutableBytes(of: &value) { destination in
        data.copyBytes(to: destination, from: offset..<(offset + MemoryLayout<T>.size))
    }
    return T(littleEndian: value)
}
