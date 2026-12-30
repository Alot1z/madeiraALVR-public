// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import MadeiraVRHostCore

public enum MadeiraVRHostState: UInt32 {
    case idle = 0
    case discovering = 1
    case pairing = 2
    case ready = 3
    case streaming = 4
    case stopping = 5
    case failed = 6
}

public enum MadeiraVRHostEvent {
    case startDiscovery
    case clientDiscovered(clientID: UInt64)
    case pairingAccepted(clientID: UInt64)
    case transportReady(clientID: UInt64)
    case gameSessionStarted(sessionID: UInt64)
    case streamStarted
    case clientDisconnected(reason: UInt32)
    case stopRequested(reason: UInt32)
    case stopCompleted
    case operationFailed(code: UInt32, retryable: Bool)
    case retryRequested

    fileprivate var cValue: MadeiraVrHostEvent {
        switch self {
        case .startDiscovery:
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_START_DISCOVERY), value: 0, code: 0, flags: 0)
        case .clientDiscovered(let id):
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_CLIENT_DISCOVERED), value: id, code: 0, flags: 0)
        case .pairingAccepted(let id):
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_PAIRING_ACCEPTED), value: id, code: 0, flags: 0)
        case .transportReady(let id):
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_TRANSPORT_READY), value: id, code: 0, flags: 0)
        case .gameSessionStarted(let id):
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_GAME_SESSION_STARTED), value: id, code: 0, flags: 0)
        case .streamStarted:
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_STREAM_STARTED), value: 0, code: 0, flags: 0)
        case .clientDisconnected(let reason):
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_CLIENT_DISCONNECTED), value: 0, code: reason, flags: 0)
        case .stopRequested(let reason):
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_STOP_REQUESTED), value: 0, code: reason, flags: 0)
        case .stopCompleted:
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_STOP_COMPLETED), value: 0, code: 0, flags: 0)
        case .operationFailed(let code, let retryable):
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_OPERATION_FAILED), value: 0, code: code, flags: retryable ? 1 : 0)
        case .retryRequested:
            return MadeiraVrHostEvent(kind: UInt32(MADEIRA_VR_EVENT_RETRY_REQUESTED), value: 0, code: 0, flags: 0)
        }
    }
}

public struct MadeiraVRHostTransition {
    public let state: MadeiraVRHostState
    public let effects: UInt32
}

public enum MadeiraVRHostAdapterError: Error {
    case allocationFailed
    case invalidState(UInt32)
    case dispatchFailed(status: UInt32, error: UInt32)
}

/// Owns the Rust host-core handle. Call this from the iOS app's main actor or a
/// serialized host queue; the C ABI handle is intentionally not internally synchronized.
public final class MadeiraVRHostAdapter {
    private var handle: OpaquePointer?

    public init() throws {
        guard let created = madeira_vr_host_create() else {
            throw MadeiraVRHostAdapterError.allocationFailed
        }
        handle = created
    }

    deinit {
        if let handle {
            madeira_vr_host_destroy(handle)
        }
    }

    public func currentState() throws -> MadeiraVRHostState {
        guard let handle else { throw MadeiraVRHostAdapterError.allocationFailed }
        var rawState: UInt32 = 0
        let status = madeira_vr_host_state(handle, &rawState)
        guard status == UInt32(MADEIRA_VR_HOST_OK), let state = MadeiraVRHostState(rawValue: rawState) else {
            throw MadeiraVRHostAdapterError.invalidState(rawState)
        }
        return state
    }

    @discardableResult
    public func dispatch(_ event: MadeiraVRHostEvent) throws -> MadeiraVRHostTransition {
        guard let handle else { throw MadeiraVRHostAdapterError.allocationFailed }
        var rawState: UInt32 = 0
        var effects: UInt32 = 0
        var error: UInt32 = 0
        let status = madeira_vr_host_dispatch(handle, event.cValue, &rawState, &effects, &error)
        guard status == UInt32(MADEIRA_VR_HOST_OK) else {
            throw MadeiraVRHostAdapterError.dispatchFailed(status: status, error: error)
        }
        guard let state = MadeiraVRHostState(rawValue: rawState) else {
            throw MadeiraVRHostAdapterError.invalidState(rawState)
        }
        return MadeiraVRHostTransition(state: state, effects: effects)
    }
}
