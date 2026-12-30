// SPDX-License-Identifier: GPL-3.0-only

use super::*;

#[test]
fn discovery_pairing_transport_and_stream_lifecycle() {
    let mut host = HostCore::new();

    let started = host.dispatch(Event::StartDiscovery).unwrap();
    assert_eq!(host.state(), HostState::Discovering);
    assert_eq!(started, Effects::START_DISCOVERY);

    let discovered = host
        .dispatch(Event::ClientDiscovered { client_id: 7 })
        .unwrap();
    assert_eq!(host.state(), HostState::Pairing);
    assert_eq!(discovered, Effects::BEGIN_PAIRING);

    let accepted = host
        .dispatch(Event::PairingAccepted { client_id: 7 })
        .unwrap();
    assert_eq!(host.state(), HostState::Pairing);
    assert_eq!(accepted, Effects::AUTHENTICATE_CLIENT);

    let ready = host
        .dispatch(Event::TransportReady { client_id: 7 })
        .unwrap();
    assert_eq!(host.state(), HostState::Ready);
    assert_eq!(ready, Effects::START_TRANSPORT);

    host.dispatch(Event::GameSessionStarted {
        game_session_id: 99,
    })
    .unwrap();
    let streaming = host.dispatch(Event::StreamStarted).unwrap();
    assert_eq!(host.state(), HostState::Streaming);
    assert_eq!(streaming, Effects::START_STREAM);

    let stopping = host.dispatch(Event::StopRequested { reason: 3 }).unwrap();
    assert_eq!(host.state(), HostState::Stopping);
    assert_eq!(stopping, Effects::STOP_STREAM);

    let stopped = host.dispatch(Event::StopCompleted).unwrap();
    assert_eq!(host.state(), HostState::Idle);
    assert_eq!(stopped, Effects::CLEAR_SESSION);
}

#[test]
fn invalid_transition_does_not_mutate_state() {
    let mut host = HostCore::new();
    let error = host.dispatch(Event::StreamStarted).unwrap_err();

    assert_eq!(
        error,
        HostError::InvalidTransition {
            state: HostState::Idle,
            event: EventKind::StreamStarted,
        }
    );
    assert_eq!(host.state(), HostState::Idle);
}

#[test]
fn mismatched_client_cannot_advance_pairing() {
    let mut host = HostCore::new();
    host.dispatch(Event::StartDiscovery).unwrap();
    host.dispatch(Event::ClientDiscovered { client_id: 7 })
        .unwrap();

    let error = host
        .dispatch(Event::PairingAccepted { client_id: 8 })
        .unwrap_err();
    assert_eq!(error, HostError::WrongClient);
    assert_eq!(host.state(), HostState::Pairing);
}

#[test]
fn stream_disconnect_stops_frames_and_allows_explicit_retry() {
    let mut host = HostCore::new();
    host.dispatch(Event::StartDiscovery).unwrap();
    host.dispatch(Event::ClientDiscovered { client_id: 7 })
        .unwrap();
    host.dispatch(Event::PairingAccepted { client_id: 7 })
        .unwrap();
    host.dispatch(Event::TransportReady { client_id: 7 })
        .unwrap();
    host.dispatch(Event::GameSessionStarted {
        game_session_id: 99,
    })
    .unwrap();
    host.dispatch(Event::StreamStarted).unwrap();

    let effects = host
        .dispatch(Event::ClientDisconnected { reason: 42 })
        .unwrap();
    assert_eq!(host.state(), HostState::Failed);
    assert_eq!(effects, Effects::STOP_STREAM | Effects::CLEAR_SESSION);
    assert_eq!(
        host.failure(),
        Some(Failure {
            code: 42,
            retryable: true
        })
    );

    let retry = host.dispatch(Event::RetryRequested).unwrap();
    assert_eq!(host.state(), HostState::Discovering);
    assert_eq!(retry, Effects::RETRY_DISCOVERY);
    assert_eq!(host.failure(), None);
}

#[test]
fn terminal_failure_rejects_retry_without_changing_state() {
    let mut host = HostCore::new();
    host.dispatch(Event::StartDiscovery).unwrap();
    host.dispatch(Event::OperationFailed {
        code: 9001,
        retryable: false,
    })
    .unwrap();

    let error = host.dispatch(Event::RetryRequested).unwrap_err();
    assert_eq!(error, HostError::NotRetryable);
    assert_eq!(host.state(), HostState::Failed);
}

#[test]
fn zero_identifiers_are_rejected() {
    let mut host = HostCore::new();
    host.dispatch(Event::StartDiscovery).unwrap();

    assert_eq!(
        host.dispatch(Event::ClientDiscovered { client_id: 0 })
            .unwrap_err(),
        HostError::InvalidIdentifier,
    );
    assert_eq!(host.state(), HostState::Discovering);
}

#[test]
fn stream_cannot_start_before_a_game_session_exists() {
    let mut host = HostCore::new();
    host.dispatch(Event::StartDiscovery).unwrap();
    host.dispatch(Event::ClientDiscovered { client_id: 7 })
        .unwrap();
    host.dispatch(Event::PairingAccepted { client_id: 7 })
        .unwrap();
    host.dispatch(Event::TransportReady { client_id: 7 })
        .unwrap();

    assert_eq!(
        host.dispatch(Event::StreamStarted).unwrap_err(),
        HostError::MissingGameSession
    );
    assert_eq!(host.state(), HostState::Ready);
}

#[test]
fn c_abi_rejects_unknown_event_without_mutating_state() {
    let mut host = HostCore::new();
    let event = MadeiraVrHostEvent {
        kind: 999,
        value: 0,
        code: 0,
        flags: 0,
    };
    let (mut state, mut effects, mut error) = (u32::MAX, u32::MAX, u32::MAX);

    // SAFETY: host is a valid mutable object and all output pointers refer to writable locals.
    let status =
        unsafe { madeira_vr_host_dispatch(&mut host, event, &mut state, &mut effects, &mut error) };

    assert_eq!(status, 2);
    assert_eq!(state, HostState::Idle as u32);
    assert_eq!(effects, 0);
    assert_eq!(error, 2);
}

#[test]
fn disconnect_before_stream_does_not_request_stream_shutdown() {
    let mut host = HostCore::new();
    host.dispatch(Event::StartDiscovery).unwrap();
    host.dispatch(Event::ClientDiscovered { client_id: 7 })
        .unwrap();

    let effects = host
        .dispatch(Event::ClientDisconnected { reason: 17 })
        .unwrap();

    assert_eq!(host.state(), HostState::Failed);
    assert_eq!(effects, Effects::CLEAR_SESSION);
}

#[test]
fn c_abi_handle_can_be_created_queried_and_destroyed() {
    let host = madeira_vr_host_create();
    assert!(!host.is_null());
    let mut state = u32::MAX;

    // SAFETY: host was created by the matching constructor and state is writable storage.
    let status = unsafe { madeira_vr_host_state(host, &mut state) };
    assert_eq!(status, 0);
    assert_eq!(state, HostState::Idle as u32);

    // SAFETY: this handle has not previously been destroyed.
    unsafe { madeira_vr_host_destroy(host) };
}
