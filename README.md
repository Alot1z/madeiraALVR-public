# Madeira + ALVR iPhone-hosted PCVR

This private repository combines pinned source snapshots of Madeira and ALVR and defines an iPhone-hosted PCVR integration for Meta Quest 3.

**Goal:** run Windows VR games through Madeira on an iPhone 15 Pro and use Quest 3 as the tracked headset, without a separate Windows PC.

This is an engineering project, not a claim that PCVR or full SteamVR compatibility already works. The current delivery contains source snapshots, provenance and licensing records, architecture and interface contracts, and a deterministic in-process Rust host-core prototype with a C ABI and Swift adapter shell. Runtime API compatibility, compositor, transport and real-device validation remain separate milestones.

## Source layout

- `sources/madeira/` — Madeira fork snapshot and selected local source-worktree files.
- `sources/alvr/` — ALVR upstream snapshot, including its OpenVR submodule snapshot.
- `docs/provenance/` — source commit lock, nested dependency lock, imported-source SHA-256/license manifest, and a separate local-integration license manifest.
- `LICENSES/` — primary license texts and the component-level licensing map.
- `docs/` — architecture, integration, build/test and security contracts.
- `integration/host-core/` — deterministic Rust lifecycle core, C ABI header and unit tests.
- `integration/ios/` — Swift adapter shell for the existing iOS process; it is not yet wired into Madeira's Xcode target.

The only Git root is this repository. Imported source trees contain no nested `.git` directories. Upstream repositories are read-only inputs; no upstream push is part of this project.

## Architecture summary

Madeira remains the Windows game execution environment (Wine + FEX + DXMT/custom D3D12-to-Metal). A new in-process iOS VR host must expose the game-facing OpenVR/OpenXR runtime surface, own the VR session/compositor lifecycle, encode frames with Apple media APIs, and adapt ALVR-compatible transport to a native Quest receiver. The Quest sends head pose and controller input back to the host.

Running Windows applications under Wine/FEX does not itself provide a SteamVR runtime. The target is a compatible runtime surface for ordinary OpenVR/OpenXR games; running Valve's complete SteamVR service/driver/compositor stack on iOS is not assumed. See [the architecture spine](docs/ARCHITECTURE-SPINE.md) and [integration contract](docs/INTEGRATION-CONTRACT.md).

## Build and test

See [BUILD-AND-TEST.md](docs/BUILD-AND-TEST.md). The existing Madeira app requires Apple's macOS/Xcode/Metal toolchain. The first host-core prototype is designed to be testable independently of the full app and to cross-compile for iOS on macOS CI.

## Licensing

There is **no single repository-wide license**. Imported source files retain their source and license evidence in [the imported-source manifest](docs/provenance/file-license-manifest.jsonl); locally authored integration files are classified separately in [the integration-file manifest](docs/provenance/integration-file-license-manifest.jsonl). Start with [LICENSES/README.md](LICENSES/README.md). The stale parent Wine notices have been reconciled against the pinned `madeira-lgpl` submodule; separate confirmation concerning the 51-patch series remains pending. FEX/DXMT mixed-component review also remains open.

## Status

- Source snapshots and per-file provenance: assembled.
- Host lifecycle core: implemented; 10 unit tests pass on Windows x64; `cargo fmt --check` and Clippy pass. No Apple-target build or Swift type-check has been run.
- Swift adapter: authored, not type-checked with Apple's Swift/Xcode toolchain.
- Nested FEX/DXMT gitlinks: pinned but not vendored.
- OpenVR/OpenXR runtime, VR compositor, iOS transport host and Quest receiver integration: not yet implemented.
- Quest 3 streaming and real iPhone performance: not yet device-verified.
