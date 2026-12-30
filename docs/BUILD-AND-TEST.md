# Build and test guide

## Toolchain boundaries

### Madeira

Madeira's existing iOS app is an Apple-platform project. Building the app requires macOS, Xcode, the iOS SDK, Metal tooling and the project's required generated/binary inputs. A Windows checkout alone cannot produce the complete iOS app. The source architecture uses Wine, FEX, DXMT and a custom D3D12-to-Metal layer; JIT is a runtime requirement for the Windows game code.

The source checkout documents that iOS process restrictions require the Wine server and related components to operate in-process rather than assuming ordinary Windows child processes or services.

### ALVR

ALVR is a Rust workspace with a PC server and a Quest/Android client. The existing PC server is a reference for protocol, negotiation, encoding and session behavior, not an iOS-host implementation. Some server modules are tied to Windows/Linux APIs and must be isolated from the iOS target. The exact Rust toolchain is pinned in the ALVR source tree.

### Nested dependencies

Direct Madeira submodules and ALVR's OpenVR source are included as source snapshots. Nested FEX and DXMT gitlinks are pinned in `docs/provenance/dependency-lock.json` but not vendored. A complete upstream build requires fetching those exact commits and reviewing their licenses.

## First host-core prototype

`integration/host-core/` is a dependency-free Rust library with `rlib` and `staticlib` outputs, a C ABI header/module map, and `integration/ios/MadeiraVRHostAdapter.swift`. The core owns only deterministic lifecycle state and returns typed effect flags; the Swift adapter is expected to execute those effects on a serialized iOS host queue. The prototype does not open sockets, create Metal resources, encode frames, pair a Quest, or implement OpenXR/OpenVR.

Recorded Windows x64 checks with Rust/Cargo 1.98.0 and offline dependency resolution:

```powershell
cargo fmt --manifest-path integration/host-core/Cargo.toml -- --check
cargo test --manifest-path integration/host-core/Cargo.toml --offline
cargo clippy --manifest-path integration/host-core/Cargo.toml --offline --locked -- -D warnings
```

The focused suite currently contains 10 unit tests covering lifecycle progression, invalid transitions, client identity, missing game session, disconnect/retry, terminal failure, identifier validation and C ABI behavior. The latest recorded Windows x64 run passed 10/10. `cargo fmt --check` and `cargo clippy --offline --locked -- -D warnings` also passed. The iOS target build and Swift type-check must run on a macOS runner with the Apple toolchain; they are not verified on this Windows host.

A release-mode Cargo build is not included in the recorded verification evidence for this checkpoint. Do not infer it from the test or Clippy results.

## Full application build

Use the Madeira build instructions in `sources/madeira/docs/BUILDING.md` on a supported macOS/Xcode environment. Do not treat the legacy TrollStore/PhotoCraft builder in `sources/madeira/builder/` as a Madeira or PCVR build path.

## Test evidence levels

Every report must distinguish:

1. **Source inspected** — code/docs read; no execution implied.
2. **Unit tested** — automated test executed and passed.
3. **Cross-compiled** — target artifact produced by the declared toolchain.
4. **App tested** — app launched on the target OS.
5. **Device verified** — real iPhone 15 Pro and Quest 3 connected and exercised.

No VR feature may be labelled device-verified without level 5 evidence. No Quest streaming test has been performed as part of this source foundation.
