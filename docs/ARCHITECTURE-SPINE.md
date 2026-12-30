# Architecture spine

**Status:** proposed architecture baseline; the major runtime and rendering choices still require review in the project's architecture workspace. No VR runtime is implemented by this document.

## System boundary

```text
Windows VR game
  ├─ OpenXR API ─┐
  └─ OpenVR API ─┴─ Madeira Windows compatibility layer
                       Wine + FEX + DXMT / D3D12-to-Metal
                                  │
                                  ▼
                     iOS VR host (single process)
                       ├─ runtime facade
                       ├─ session state machine
                       ├─ stereo compositor / Metal surfaces
                       ├─ VideoToolbox encoder
                       └─ ALVR-compatible transport adapter
                                  ⇅ Wi-Fi
                     Meta Quest 3 receiver (Android)
                       ├─ video decode / display
                       ├─ HMD pose
                       └─ controller input
```

## Architecture decisions already established

1. **No separate Windows PC.** The iPhone is the game host; Quest 3 is the headset/receiver.
2. **Reuse, do not transplant blindly.** Madeira provides Windows game execution and Metal translation. ALVR provides protocol/client/server reference code. The existing ALVR PC server is not an iOS host and must not be treated as one.
3. **In-process iOS host.** iOS process restrictions mean the VR host, runtime facade and Madeira integration must operate within the app process. Do not depend on Windows kernel drivers or separate Windows services.
4. **OpenVR and OpenXR compatibility.** Ordinary games need a working game-facing runtime surface, compositor, tracking, input and frame timing. Running Valve's complete SteamVR service stack is a different and currently unproven target.
5. **Quest receiver is explicit.** A native Quest-side receiver is required; the iPhone cannot simply present itself as a passive headset screen.
6. **Rust core / Swift platform adapter is the current proposal.** Rust owns deterministic protocol/session logic; Swift owns iOS lifecycle, Network.framework, Metal and VideoToolbox. This remains pending architecture review.

## Runtime layers

| Layer | Responsibility | Current status |
|---|---|---|
| Madeira game execution | Wine/FEX Windows user-mode execution | Existing source; not VR-validated |
| Graphics translation | DXMT and custom D3D12-to-Metal | Existing source; stereo/compositor interop not proven |
| OpenVR/OpenXR facade | Game-facing runtime API and runtime discovery | Proposed |
| VR session core | Lifecycle, state, failure and recovery | Rust prototype implemented; 10 Windows x64 unit tests pass; iOS build pending |
| Compositor | Stereo swapchains, predicted display timing and frame submission | Proposed |
| Encoder | Hardware video encode on iOS | Proposed; VideoToolbox feasibility to verify |
| Transport | ALVR-compatible packets and low-latency Wi-Fi | Protocol reuse under audit |
| Quest receiver | Decode, display, tracking and controller return path | ALVR client is source reference; iOS-host interoperability unverified |

## Timing constraints

Wolfram calculations give these display frame periods:

| Refresh | Frame period |
|---:|---:|
| 72 Hz | 13.889 ms |
| 90 Hz | 11.111 ms |
| 120 Hz | 8.333 ms |

These are total display periods, not available encoder budgets. Game rendering, compositor work, encode, network transport, Quest decode and display must fit within a low-latency pipeline. Thermal throttling and Wi-Fi jitter are first-order risks.

## Required architecture review

- Confirm whether OpenXR is the first compatibility target, with OpenVR layered after it, or whether legacy OpenVR games must be supported from the first milestone.
- Confirm the runtime registration/loader strategy inside Wine/FEX.
- Confirm whether ALVR's existing Quest client can be adapted without retaining the PC server assumptions.
- Confirm the Metal texture-sharing path between Madeira's graphics layer and the VR compositor.
- Confirm transport encryption, pairing and device identity strategy.
- Confirm which ALVR packet crates and server modules can be reused on iOS without Windows/Linux dependencies.

The first deterministic host-core prototype now exists at `integration/host-core/` with a C ABI and Swift adapter shell. It remains limited to lifecycle and ABI boundaries; it does not claim rendering or streaming capability. The OpenXR/OpenVR priority, Wine runtime discovery, ALVR packet subset, Metal sharing and pairing/security design remain open architecture decisions.

## Verification-model status

`docs/verification/HostLifecycle.tla` and its TLC configuration are specification artifacts only. The model has **not** been model checked; Java/TLC were unavailable in the recorded Windows environment. Do not treat the presence of the TLA+ files as a verified invariant proof.
