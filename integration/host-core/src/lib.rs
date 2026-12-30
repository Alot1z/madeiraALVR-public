// SPDX-License-Identifier: GPL-3.0-only

pub mod alvr_ffi;
pub mod alvr_host;
pub mod alvr_transport;
pub mod frame_pipeline;

use core::ops::BitOr;
use std::fmt;

#[repr(u32)]
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum HostState {
    Idle = 0,
    Discovering = 1,
    Pairing = 2,
    Ready = 3,
    Streaming = 4,
    Stopping = 5,
    Failed = 6,
}

#[repr(u32)]
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum EventKind {
    StartDiscovery = 1,
    ClientDiscovered = 2,
    PairingAccepted = 3,
    TransportReady = 4,
    GameSessionStarted = 5,
    StreamStarted = 6,
    ClientDisconnected = 7,
    StopRequested = 8,
    StopCompleted = 9,
    OperationFailed = 10,
    RetryRequested = 11,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Event {
    StartDiscovery,
    ClientDiscovered { client_id: u64 },
    PairingAccepted { client_id: u64 },
    TransportReady { client_id: u64 },
    GameSessionStarted { game_session_id: u64 },
    StreamStarted,
    ClientDisconnected { reason: u32 },
    StopRequested { reason: u32 },
    StopCompleted,
    OperationFailed { code: u32, retryable: bool },
    RetryRequested,
}

impl Event {
    pub const fn kind(self) -> EventKind {
        match self {
            Self::StartDiscovery => EventKind::StartDiscovery,
            Self::ClientDiscovered { .. } => EventKind::ClientDiscovered,
            Self::PairingAccepted { .. } => EventKind::PairingAccepted,
            Self::TransportReady { .. } => EventKind::TransportReady,
            Self::GameSessionStarted { .. } => EventKind::GameSessionStarted,
            Self::StreamStarted => EventKind::StreamStarted,
            Self::ClientDisconnected { .. } => EventKind::ClientDisconnected,
            Self::StopRequested { .. } => EventKind::StopRequested,
            Self::StopCompleted => EventKind::StopCompleted,
            Self::OperationFailed { .. } => EventKind::OperationFailed,
            Self::RetryRequested => EventKind::RetryRequested,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Effects(pub u32);

impl Effects {
    pub const NONE: Self = Self(0);
    pub const START_DISCOVERY: Self = Self(1 << 0);
    pub const BEGIN_PAIRING: Self = Self(1 << 1);
    pub const AUTHENTICATE_CLIENT: Self = Self(1 << 2);
    pub const START_TRANSPORT: Self = Self(1 << 3);
    pub const START_STREAM: Self = Self(1 << 4);
    pub const STOP_STREAM: Self = Self(1 << 5);
    pub const CLEAR_SESSION: Self = Self(1 << 6);
    pub const RETRY_DISCOVERY: Self = Self(1 << 7);
}

impl BitOr for Effects {
    type Output = Self;

    fn bitor(self, rhs: Self) -> Self::Output {
        Self(self.0 | rhs.0)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Failure {
    pub code: u32,
    pub retryable: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum HostError {
    InvalidTransition { state: HostState, event: EventKind },
    InvalidIdentifier,
    WrongClient,
    MissingGameSession,
    NotRetryable,
    UnknownEvent,
}

impl fmt::Display for HostError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}

impl std::error::Error for HostError {}

#[derive(Debug)]
pub struct HostCore {
    state: HostState,
    client_id: Option<u64>,
    pairing_accepted: bool,
    game_session_id: Option<u64>,
    failure: Option<Failure>,
}

impl Default for HostCore {
    fn default() -> Self {
        Self::new()
    }
}

impl HostCore {
    pub const fn new() -> Self {
        Self {
            state: HostState::Idle,
            client_id: None,
            pairing_accepted: false,
            game_session_id: None,
            failure: None,
        }
    }

    pub const fn state(&self) -> HostState {
        self.state
    }

    pub const fn failure(&self) -> Option<Failure> {
        self.failure
    }

    pub const fn client_id(&self) -> Option<u64> {
        self.client_id
    }

    pub const fn game_session_id(&self) -> Option<u64> {
        self.game_session_id
    }

    /// Validate first, then mutate, so every rejected event leaves state unchanged.
    pub fn dispatch(&mut self, event: Event) -> Result<Effects, HostError> {
        let next = match (self.state, event) {
            (HostState::Idle, Event::StartDiscovery) => Transition::new(
                HostState::Discovering,
                Effects::START_DISCOVERY,
                Mutation::ClearFailure,
            ),
            (HostState::Discovering, Event::ClientDiscovered { client_id }) => {
                if client_id == 0 {
                    return Err(HostError::InvalidIdentifier);
                }
                Transition::new(
                    HostState::Pairing,
                    Effects::BEGIN_PAIRING,
                    Mutation::SetClient(client_id),
                )
            }
            (HostState::Pairing, Event::PairingAccepted { client_id }) => {
                self.check_client(client_id)?;
                Transition::new(
                    HostState::Pairing,
                    Effects::AUTHENTICATE_CLIENT,
                    Mutation::AcceptPairing,
                )
            }
            (HostState::Pairing, Event::TransportReady { client_id }) => {
                self.check_client(client_id)?;
                if !self.pairing_accepted {
                    return Err(HostError::InvalidTransition {
                        state: self.state,
                        event: event.kind(),
                    });
                }
                Transition::new(HostState::Ready, Effects::START_TRANSPORT, Mutation::None)
            }
            (HostState::Ready, Event::GameSessionStarted { game_session_id }) => {
                if game_session_id == 0 {
                    return Err(HostError::InvalidIdentifier);
                }
                Transition::new(
                    HostState::Ready,
                    Effects::NONE,
                    Mutation::SetGameSession(game_session_id),
                )
            }
            (HostState::Ready, Event::StreamStarted) if self.game_session_id.is_some() => {
                Transition::new(HostState::Streaming, Effects::START_STREAM, Mutation::None)
            }
            (HostState::Ready, Event::StreamStarted) => return Err(HostError::MissingGameSession),
            (HostState::Ready | HostState::Streaming, Event::StopRequested { .. }) => {
                let effects = if self.state == HostState::Streaming {
                    Effects::STOP_STREAM
                } else {
                    Effects::NONE
                };
                Transition::new(HostState::Stopping, effects, Mutation::None)
            }
            (HostState::Stopping, Event::StopCompleted) => Transition::new(
                HostState::Idle,
                Effects::CLEAR_SESSION,
                Mutation::ClearSession,
            ),
            (
                HostState::Discovering
                | HostState::Pairing
                | HostState::Ready
                | HostState::Streaming,
                Event::ClientDisconnected { reason },
            ) => {
                let effects = if self.state == HostState::Streaming {
                    Effects::STOP_STREAM | Effects::CLEAR_SESSION
                } else {
                    Effects::CLEAR_SESSION
                };
                Transition::new(
                    HostState::Failed,
                    effects,
                    Mutation::Fail(Failure {
                        code: reason,
                        retryable: true,
                    }),
                )
            }
            (
                HostState::Discovering
                | HostState::Pairing
                | HostState::Ready
                | HostState::Streaming
                | HostState::Stopping,
                Event::OperationFailed { code, retryable },
            ) => {
                let effects = if self.state == HostState::Streaming {
                    Effects::STOP_STREAM | Effects::CLEAR_SESSION
                } else {
                    Effects::CLEAR_SESSION
                };
                Transition::new(
                    HostState::Failed,
                    effects,
                    Mutation::Fail(Failure { code, retryable }),
                )
            }
            (HostState::Failed, Event::RetryRequested) => {
                if !self.failure.is_some_and(|failure| failure.retryable) {
                    return Err(HostError::NotRetryable);
                }
                Transition::new(
                    HostState::Discovering,
                    Effects::RETRY_DISCOVERY,
                    Mutation::ClearSessionAndFailure,
                )
            }
            _ => {
                return Err(HostError::InvalidTransition {
                    state: self.state,
                    event: event.kind(),
                })
            }
        };

        self.state = next.state;
        match next.mutation {
            Mutation::None => {}
            Mutation::SetClient(client_id) => {
                self.client_id = Some(client_id);
                self.pairing_accepted = false;
            }
            Mutation::AcceptPairing => self.pairing_accepted = true,
            Mutation::SetGameSession(game_session_id) => {
                self.game_session_id = Some(game_session_id)
            }
            Mutation::ClearSession => self.clear_session(),
            Mutation::ClearFailure => self.failure = None,
            Mutation::ClearSessionAndFailure => {
                self.clear_session();
                self.failure = None;
            }
            Mutation::Fail(failure) => {
                self.clear_session();
                self.failure = Some(failure);
            }
        }
        Ok(next.effects)
    }

    fn check_client(&self, client_id: u64) -> Result<(), HostError> {
        if client_id == 0 {
            return Err(HostError::InvalidIdentifier);
        }
        if self.client_id != Some(client_id) {
            return Err(HostError::WrongClient);
        }
        Ok(())
    }

    fn clear_session(&mut self) {
        self.client_id = None;
        self.pairing_accepted = false;
        self.game_session_id = None;
    }
}

struct Transition {
    state: HostState,
    effects: Effects,
    mutation: Mutation,
}

impl Transition {
    const fn new(state: HostState, effects: Effects, mutation: Mutation) -> Self {
        Self {
            state,
            effects,
            mutation,
        }
    }
}

enum Mutation {
    None,
    SetClient(u64),
    AcceptPairing,
    SetGameSession(u64),
    ClearSession,
    ClearFailure,
    ClearSessionAndFailure,
    Fail(Failure),
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct MadeiraVrHostEvent {
    pub kind: u32,
    pub value: u64,
    pub code: u32,
    pub flags: u32,
}

impl TryFrom<MadeiraVrHostEvent> for Event {
    type Error = HostError;

    fn try_from(raw: MadeiraVrHostEvent) -> Result<Self, Self::Error> {
        Ok(match raw.kind {
            1 => Self::StartDiscovery,
            2 => Self::ClientDiscovered {
                client_id: raw.value,
            },
            3 => Self::PairingAccepted {
                client_id: raw.value,
            },
            4 => Self::TransportReady {
                client_id: raw.value,
            },
            5 => Self::GameSessionStarted {
                game_session_id: raw.value,
            },
            6 => Self::StreamStarted,
            7 => Self::ClientDisconnected { reason: raw.code },
            8 => Self::StopRequested { reason: raw.code },
            9 => Self::StopCompleted,
            10 => Self::OperationFailed {
                code: raw.code,
                retryable: raw.flags & 1 != 0,
            },
            11 => Self::RetryRequested,
            _ => return Err(HostError::UnknownEvent),
        })
    }
}

/// Create a new host-core handle. The caller must release it with `madeira_vr_host_destroy`.
#[no_mangle]
pub extern "C" fn madeira_vr_host_create() -> *mut HostCore {
    Box::into_raw(Box::new(HostCore::new()))
}

/// # Safety
/// `host` must be null or a live handle returned by `madeira_vr_host_create`, exactly once.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_host_destroy(host: *mut HostCore) {
    if !host.is_null() {
        // SAFETY: upheld by the caller contract above.
        drop(unsafe { Box::from_raw(host) });
    }
}

/// # Safety
/// `host` must be a live handle and `out_state` must point to writable `u32` storage.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_host_state(host: *const HostCore, out_state: *mut u32) -> u32 {
    if host.is_null() || out_state.is_null() {
        return 1;
    }
    // SAFETY: pointers are checked for null and validity is part of the caller contract.
    unsafe { *out_state = (*host).state as u32 };
    0
}

/// # Safety
/// `host` must be live. Each non-null output pointer must reference writable `u32` storage.
#[no_mangle]
pub unsafe extern "C" fn madeira_vr_host_dispatch(
    host: *mut HostCore,
    event: MadeiraVrHostEvent,
    out_state: *mut u32,
    out_effects: *mut u32,
    out_error: *mut u32,
) -> u32 {
    if host.is_null() || out_state.is_null() || out_effects.is_null() || out_error.is_null() {
        return 1;
    }
    // SAFETY: pointers are checked for null and validity is part of the caller contract.
    let host = unsafe { &mut *host };
    let result = Event::try_from(event).and_then(|event| host.dispatch(event));
    let (status, effects, error) = match result {
        Ok(effects) => (0, effects.0, 0),
        Err(error) => {
            let code = match error {
                HostError::InvalidTransition { .. } => 3,
                HostError::InvalidIdentifier => 4,
                HostError::WrongClient => 5,
                HostError::MissingGameSession => 6,
                HostError::NotRetryable => 7,
                HostError::UnknownEvent => 2,
            };
            (code, 0, code)
        }
    };
    // SAFETY: output pointers are checked for null and writable storage is caller-guaranteed.
    unsafe {
        *out_state = host.state as u32;
        *out_effects = effects;
        *out_error = error;
    }
    status
}

#[cfg(test)]
mod tests;
