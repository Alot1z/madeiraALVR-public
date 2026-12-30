# Security and privacy requirements

## Threat surface

- A local-network Quest receiver can send pose, controller and session-control messages to the iPhone host.
- The host executes Windows game code through Wine/FEX and translates graphics work through Metal.
- Pairing, discovery, transport negotiation and reconnection are exposed to untrusted local-network peers.
- Runtime discovery and compatibility shims can be abused to load unintended runtime components.

## Required controls

- Authenticate the Quest receiver before accepting input or session-control messages.
- Bind each transport session to a fresh session identifier/epoch; reject stale frames and input after disconnect.
- Validate packet lengths, enum values, timestamps, sequence numbers and negotiated capabilities before use.
- Do not trust game-provided paths, runtime manifests or device identifiers.
- Keep secrets, pairing keys, signing assets and device-specific identifiers out of source control and logs.
- Keep diagnostic records privacy-minimal and redact local filesystem paths.
- Use explicit iOS Local Network permission and narrow service discovery; do not expose a general-purpose listener.
- Review ALVR transport security at the pinned revision before reusing its network stack.
- Serialize access to the Rust host-core handle on one iOS actor/queue; the current C ABI does not provide internal locking.
- Treat C ABI pointers as trusted in-process call arguments only; keep the interface opaque and do not pass borrowed Rust buffers or pointers across the network.

## Release blockers

- The Wine license conflict in `LICENSES/README.md` must be resolved before redistribution.
- The nested FEX/DXMT dependency closure and licenses must be reviewed before a complete release build.
- The transport/pairing design must be approved and tested before any Quest input path is enabled.
