# Madeira / ALVR integration contract

**Status:** interface proposal; implementation and wire compatibility are not yet verified.

## Ownership

| Component | Owns | Must not own |
|---|---|---|
| Madeira game host | Windows process compatibility, Wine/FEX execution, game lifetime | Quest transport protocol details |
| Windows VR runtime facade | OpenVR/OpenXR calls exposed to games, runtime discovery, spaces/actions | iOS sockets or UIKit lifecycle |
| Host core | Session state, client identity, validated events, recovery decisions | Metal objects, UIKit, sockets, encoder instances |
| iOS platform adapter | App lifecycle, permissions, Bonjour/Network.framework, Metal, VideoToolbox | Game-facing OpenVR/OpenXR semantics |
| ALVR transport adapter | Packet framing, negotiation and transport compatibility with the pinned ALVR revision | Runtime state ownership |
| Quest receiver | Decode/display, HMD pose, controller state, connection status | Windows game execution |

## Host lifecycle

The initial deterministic state model is:

`Idle → Discovering → Pairing → Ready → Streaming → Stopping → Idle`

Any active state may transition to `Failed` on an operation failure. A client disconnect transitions to `Failed`, clears the active client/game session, and requests stream shutdown. `Failed` may transition to `Discovering` only through an explicit retry event and only when the failure is marked retryable. `StopCompleted` is the explicit acknowledgement that returns `Stopping` to `Idle`.

The host core accepts events and returns a next state plus typed effects. Effects are executed by platform adapters after the transition has been validated. The core itself performs no I/O.

## Event contract

Implemented host-core event vocabulary (the Rust `Event` enum, C ABI event codes and Swift adapter currently agree on these payloads):

- `StartDiscovery`
- `ClientDiscovered(client_id)`
- `PairingAccepted(client_id)`
- `TransportReady(client_id)`
- `GameSessionStarted(game_session_id)`
- `StreamStarted`
- `ClientDisconnected(reason)`
- `StopRequested(reason)`
- `StopCompleted()`
- `OperationFailed(code, retryable)`
- `RetryRequested`

The earlier richer fields `capabilities`, `proof`, `transport_session` and `component` are **not implemented** in the current event payloads or C ABI. They remain possible future contract extensions and must not be used by an adapter until the Rust, C and Swift interfaces are changed together and tested. The current C ABI represents an event with `kind`, `value`, `code` and `flags`.

Events must be validated against the current state. Invalid transitions return a typed error and leave state unchanged. Client IDs and game-session IDs must be non-zero; pairing and transport events must match the discovered client. Streaming cannot start until a game session has been registered.

## Implemented host-core prototype

The initial deterministic core is in `integration/host-core/`. It exposes `HostCore::dispatch(Event)` and a stable C ABI declared in `integration/host-core/include/madeira_vr_host.h`. The C ABI uses integer event/state codes and an effect bitmask; it never exposes Rust-owned strings or heap buffers. The Swift shell in `integration/ios/MadeiraVRHostAdapter.swift` owns the opaque handle and translates typed app events to the C ABI.

The Rust handle is not internally synchronized. The iOS adapter must serialize all calls on one host queue/actor. The returned effects are instructions for a later platform-adapter layer; the prototype itself performs no side effects.

## Frame and tracking boundary

The runtime/compositor contract must carry, at minimum:

- monotonic frame sequence number;
- predicted display timestamp and host capture timestamp;
- eye index and per-eye dimensions;
- pixel format and color-space metadata;
- opaque platform texture/buffer handle (never a raw pointer across the network);
- HMD pose with timestamp and coordinate-space identifier;
- controller pose, buttons and axes with timestamp and device role.

Exact ALVR packet types must be selected from the pinned ALVR source after a compatibility audit. Do not invent a parallel wire protocol where an existing ALVR packet type is suitable.

## Transport and pairing

- Discovery is local-network only and must be permission-gated on iOS.
- Pairing must authenticate the Quest receiver before accepting pose or controller input.
- Session traffic must use the security properties of the selected ALVR transport implementation; if the reused transport does not provide sufficient authentication/confidentiality, add an explicit authenticated channel before streaming.
- No device identifiers, pairing secrets or credentials are written to source control or diagnostic logs.
- Reconnection must invalidate stale frame/input data and establish a fresh session epoch.

## Compatibility targets

- OpenXR and OpenVR are distinct game-facing API surfaces and need separate compatibility tests.
- A working OpenXR runtime does not automatically prove OpenVR compatibility, and vice versa.
- A compatible runtime surface does not prove Valve's complete SteamVR service/driver stack can run on iOS.
- The Quest receiver and host must negotiate protocol version, codec, refresh rate, eye dimensions, tracking capabilities and optional features before streaming.

## First prototype acceptance

The first host prototype is deliberately limited to:

1. deterministic host state machine;
2. stable C ABI for the iOS Swift adapter;
3. explicit typed errors and invalid-transition behavior;
4. unit tests for normal, failure, disconnect and retry paths;
5. iOS-target cross-compilation and Swift type-check in macOS CI (not yet run).

It does **not** implement OpenVR/OpenXR, rendering, encoding, networking or Quest streaming. Those remain later epics.
