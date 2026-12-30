# Product documentation index

This directory documents the combined Madeira/ALVR source snapshot and the proposed iPhone-hosted Quest 3 integration. Documentation describes architecture and contracts; it does not imply that proposed runtime components are implemented.

## Start here

- [Architecture spine](ARCHITECTURE-SPINE.md) — proposed runtime layers, boundaries and open decisions.
- [Integration contract](INTEGRATION-CONTRACT.md) — implemented host lifecycle interface versus future frame/tracking contracts.
- [Build and test](BUILD-AND-TEST.md) — verified Windows checks and unverified Apple/device gates.
- [Security](SECURITY.md) — pairing, transport and input threat boundaries.
- [Source provenance](SOURCE-PROVENANCE.md) — imported source revisions and boundaries.

## Provenance and verification

- [Imported source file-license manifest](provenance/file-license-manifest.jsonl)
- [Local integration file-license manifest](provenance/integration-file-license-manifest.jsonl)
- [Dependency lock](provenance/dependency-lock.json)
- [Source lock](provenance/source-lock.json)
- [Wine license reconciliation](provenance/LICENSE-RECONCILIATION.md)
- [Host lifecycle TLA+ specification](verification/HostLifecycle.tla) — not model checked.

## Current implementation boundary

The only new runtime code is a deterministic in-process Rust lifecycle core, its C ABI and a Swift adapter shell. It does not implement OpenXR/OpenVR, a compositor, Metal texture sharing, VideoToolbox encoding, ALVR transport, Quest discovery/pairing, video decode/presentation, or tracking/controller return. No iOS/Xcode build or Quest hardware test has been completed.
