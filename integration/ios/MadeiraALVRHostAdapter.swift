// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import MadeiraVRHostCore

public struct MadeiraALVRClient: Codable, Hashable, Identifiable, Sendable {
    public let clientID: String
    public let protocolID: String
    public let hostname: String
    public let addresses: [String]

    public var id: String { clientID }

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case protocolID = "protocol_id"
        case hostname
        case addresses
    }
}

public enum MadeiraALVRAdapterError: Error, LocalizedError {
    case allocationFailed
    case clientNotApproved(String)
    case operationFailed(status: UInt32, detail: String)

    public var errorDescription: String? {
        switch self {
        case .allocationFailed:
            return "Could not allocate the Madeira ALVR host handle."
        case .clientNotApproved(let clientID):
            return "ALVR client \(clientID) has not been approved in Madeira's local trust store."
        case .operationFailed(let status, let detail):
            return "Madeira ALVR operation failed (\(status)): \(detail)"
        }
    }
}

/// Swift bridge for the pinned ALVR discovery, handshake, socket, control,
/// tracking and video APIs. Serialize all calls to an instance on one queue.
public final class MadeiraALVRHostAdapter {
    private var handle: OpaquePointer?
    private let trustStore: MadeiraALVRClientTrustStore

    public init(trustStore: MadeiraALVRClientTrustStore = MadeiraALVRClientTrustStore()) throws {
        self.trustStore = trustStore
        guard let created = madeira_vr_alvr_host_create() else {
            throw MadeiraALVRAdapterError.allocationFailed
        }
        handle = created
    }

    deinit {
        if let handle {
            madeira_vr_alvr_host_destroy(handle)
        }
    }

    public func discoverClients(timeout: TimeInterval = 3) throws -> [MadeiraALVRClient] {
        let handle = try requiredHandle()
        let json = try copyJSON { output, capacity, length in
            madeira_vr_alvr_discover(handle, milliseconds(timeout), output, capacity, length)
        }
        return try JSONDecoder().decode([MadeiraALVRClient].self, from: Data(json.utf8))
    }

    public var approvedClientIDs: Set<String> {
        trustStore.approvedClientIDs
    }

    public func approve(_ client: MadeiraALVRClient) {
        trustStore.approve(client.clientID)
    }

    public func revoke(_ client: MadeiraALVRClient) {
        trustStore.revoke(client.clientID)
    }

    public func connect(to client: MadeiraALVRClient) throws {
        guard trustStore.isApproved(client.clientID) else {
            throw MadeiraALVRAdapterError.clientNotApproved(client.clientID)
        }
        let handle = try requiredHandle()
        let encoded = try JSONEncoder().encode(client)
        guard let json = String(data: encoded, encoding: .utf8) else {
            throw MadeiraALVRAdapterError.operationFailed(status: UInt32(MADEIRA_VR_ALVR_INVALID_ARGUMENT), detail: "Client JSON was not UTF-8.")
        }
        let status = json.withCString { madeira_vr_alvr_connect(handle, $0) }
        try check(status, handle: handle)
    }

    public func sendKeepAlive() throws {
        try sendControl(kind: 0)
    }

    public func sendRestarting() throws {
        try sendControl(kind: 1)
    }

    public func sendDecoderConfiguration(codec: MadeiraALVRCodec, parameterSets: Data) throws {
        let handle = try requiredHandle()
        let status = parameterSets.withUnsafeBytes { bytes in
            madeira_vr_alvr_send_decoder_config(
                handle,
                codec.rawValue,
                bytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                UInt32(parameterSets.count)
            )
        }
        try check(status, handle: handle)
    }

    public func sendHaptics(json: String) throws {
        let handle = try requiredHandle()
        let status = json.withCString { madeira_vr_alvr_send_haptics(handle, $0) }
        try check(status, handle: handle)
    }

    /// `headerJSON` must represent ALVR 21.0.0-dev17's VideoPacketHeader.
    public func sendVideo(headerJSON: String, encodedAccessUnit: Data) throws {
        let handle = try requiredHandle()
        let status = headerJSON.withCString { header in
            encodedAccessUnit.withUnsafeBytes { payload in
                madeira_vr_alvr_send_video(
                    handle,
                    header,
                    payload.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    UInt32(encodedAccessUnit.count)
                )
            }
        }
        try check(status, handle: handle)
    }

    public func receiveControl(timeout: TimeInterval = 1) throws -> String {
        let handle = try requiredHandle()
        return try copyJSON { output, capacity, length in
            madeira_vr_alvr_receive_control(handle, milliseconds(timeout), output, capacity, length)
        }
    }

    public func receiveTracking(timeout: TimeInterval = 1) throws -> String {
        let handle = try requiredHandle()
        return try copyJSON { output, capacity, length in
            madeira_vr_alvr_receive_tracking(handle, milliseconds(timeout), output, capacity, length)
        }
    }

    public func disconnect() throws {
        let handle = try requiredHandle()
        try check(madeira_vr_alvr_disconnect(handle), handle: handle)
    }

    public func lastError() throws -> String {
        let handle = try requiredHandle()
        return try copyJSON { output, capacity, length in
            madeira_vr_alvr_last_error(handle, output, capacity, length)
        }
    }

    private func sendControl(kind: UInt32) throws {
        let handle = try requiredHandle()
        try check(madeira_vr_alvr_send_control(handle, kind), handle: handle)
    }

    private func requiredHandle() throws -> OpaquePointer {
        guard let handle else { throw MadeiraALVRAdapterError.allocationFailed }
        return handle
    }

    private func check(_ status: UInt32, handle: OpaquePointer) throws {
        guard status == UInt32(MADEIRA_VR_ALVR_OK) else {
            let detail = (try? copyJSON { output, capacity, length in
                madeira_vr_alvr_last_error(handle, output, capacity, length)
            }) ?? "No native error detail was returned."
            throw MadeiraALVRAdapterError.operationFailed(status: status, detail: detail)
        }
    }

    private func copyJSON(
        _ invoke: (UnsafeMutablePointer<CChar>?, UInt32, UnsafeMutablePointer<UInt32>) -> UInt32
    ) throws -> String {
        var required: UInt32 = 0
        let sizingStatus = invoke(nil, 0, &required)
        guard sizingStatus == UInt32(MADEIRA_VR_ALVR_BUFFER_TOO_SMALL) else {
            throw MadeiraALVRAdapterError.operationFailed(status: sizingStatus, detail: "Could not size native response.")
        }
        var output = [CChar](repeating: 0, count: Int(required) + 1)
        let status = output.withUnsafeMutableBufferPointer { buffer in
            invoke(buffer.baseAddress, UInt32(buffer.count), &required)
        }
        guard status == UInt32(MADEIRA_VR_ALVR_OK) else {
            throw MadeiraALVRAdapterError.operationFailed(status: status, detail: "Could not copy native response.")
        }
        return String(cString: output)
    }

    private func milliseconds(_ seconds: TimeInterval) -> UInt32 {
        UInt32(max(0, min(seconds * 1_000, Double(UInt32.max))))
    }
}

extension MadeiraALVRHostAdapter: MadeiraALVRVideoTransport {}
