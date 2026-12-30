<!-- SPDX-License-Identifier: GPL-3.0-only -->

# iOS host adapter

`MadeiraVRHostAdapter.swift` bridges the in-process Rust host core through the C ABI. The Madeira Xcode target now references this source, the C module map, and the Rust static library output path. Build the Rust library before invoking Xcode.

## Xcode integration contract

1. Device library: `cargo build --manifest-path integration/host-core/Cargo.toml --release --target aarch64-apple-ios`.
2. The CI job also builds `aarch64-apple-ios-sim` and combines the device/simulator libraries into `integration/host-core/target/apple/MadeiraVRHostCore.xcframework`; the Xcode target links that XCFramework.
3. `integration/host-core/include` is on the C and Swift module search paths; its module map exposes `MadeiraVRHostCore`.
4. `MadeiraVRHostAdapter.swift` is a Madeira app target source and imports `MadeiraVRHostCore`.
5. Serialize calls through one host queue or the main actor. The Rust host handle is not internally synchronized.

## Pinned ALVR host integration

`integration/host-core` now depends directly on the vendored ALVR `21.0.0-dev17` crates at `d20d507b1f7184702f59f93730c1ffeaa14e8df5`: `alvr_common`, `alvr_packets`, `alvr_session` and `alvr_sockets`. The production adapter uses ALVR's actual bincode-2 handshake, packet definitions, TCP/UDP shard multiplexing and UDP probe implementation; the separate `alvr_transport` module remains a focused framing reference and is not the production socket implementation.

- mDNS browse uses ALVR's `_alvr._tcp.local.` service type and `protocol` TXT key. The pinned client announcer does not currently publish `device_id`, so the adapter uses that optional key when present and otherwise follows ALVR's hostname fallback.
- The iPhone host connects to the Quest client's TCP listener on port 9944, validates both protocol identifiers, receives `ClientConnectionResult`, sends the negotiated `StreamConfigPacket`, starts the stream and waits for `StreamReady`.
- `SocketConnection::from_client_connection` performs the pinned ALVR UDP probe (`ALVR_PRB` / `ALVR_ACK`) on server port 9943 and negotiates the TCP fallback when UDP is unavailable. ALVR's own socket layer handles real TCP/UDP shard framing and stream multiplexing.
- The session exposes control packets, tracking return, video packet headers/access units and haptics. Video and tracking prefer UDP; control uses TCP; the upstream socket layer chooses TCP fallback when UDP is unavailable.
- Client advertisements are not authorization. `MadeiraALVRClientTrustStore.swift` persists explicit user-approved client IDs in `UserDefaults`; the Swift adapter refuses unapproved clients before calling the C ABI. This is a local allowlist, not cryptographic device authentication or replay protection. ALVR's pinned handshake itself does not provide cryptographic pairing.
- `alvr_ffi.rs` exposes discovery/connect/control/decoder-config/video/haptics/tracking/disconnect through an opaque C handle and bounded JSON buffers. `MadeiraALVRHostAdapter.swift` wraps that C ABI; all calls to one handle must be serialized on one Swift queue.
- iOS `Info.plist` now declares `_alvr._tcp` and a local-network usage description.

Software tests exercise live local mDNS registration/browse, hostname fallback, protocol/allowlist rejection, the actual upstream TCP handshake and `StartStream`/`StreamReady`, bidirectional control, decoder configuration, video header plus access-unit transport, tracking return over TCP fallback, and the actual upstream UDP probe plus tracking datagram on a non-loopback interface.

## Rendering and encoding skeletons

- `MetalStereoCompositor.swift` and `StereoCompositor.metal` compose two BGRA eye buffers into a side-by-side texture.
- `VideoToolboxEncoder.swift` wraps an H.264 `VTCompressionSession` and returns compressed `CMSampleBuffer` values to a caller-supplied handler.
- `ALVRVideoPacketContract.swift` converts VideoToolbox AVCC access units to Annex-B NAL units and encodes the pinned `VideoPacketHeader` JSON shape, including Rust `Duration`, `Pose`, `Fov` and `ViewParams` representations.
- `MadeiraALVRVideoPipeline.swift` adds an injectable `MadeiraStereoFrameSource` contract and coordinates stereo composition, VideoToolbox encoding, SPS/PPS extraction, decoder configuration, timestamp/view metadata and ALVR `sendVideo` calls. Source submission is limited to three in-flight encoded frames; overload is surfaced through `onFrameDropped`.
- `MadeiraVRPipelineContract.swift` validates stereo dimensions and buffer layout. `ALVRTransportContract.swift` covers ALVR stream IDs, the 14-byte UDP common shard prefix, the 18-byte TCP shard prefix (including its little-endian payload length), and UDP-to-TCP fallback. The Rust reference tests UDP out-of-order reassembly and TCP ordered-shard framing against the pinned source.
- `Package.swift` exposes the portable contracts to `swift test --package-path integration/ios`; tests do not require a headset or a running VR stream.
- Rust's `frame_pipeline` provides a deterministic CPU side-by-side reference, while `alvr_transport` tests the matching stream IDs and shard prefix.

The app-level frame-to-transport coordinator is now implemented in source and is wired into the Xcode target and Swift package. It extracts H.264 parameter sets, converts AVCC access units to Annex-B, builds the pinned ALVR header JSON and forwards decoder/video packets through the existing C-ABI adapter. A Rust serialization test verifies the Swift header's wire-compatible JSON shape. The Swift suite now includes a deterministic source → Metal → VideoToolbox → recording-transport integration test, plus four packet-contract tests; none has executed because no macOS/Xcode runner has started. No concrete Madeira game/OpenXR stereo-frame source is present; an external source must implement `MadeiraStereoFrameSource` and provide calibrated per-eye poses/FOV plus matching presentation timestamps. Thus the source-level pipeline connection exists, but end-to-end game capture, compiled Swift integration and live stream delivery remain unverified.

The software ALVR handshake, packet serialization, discovery, transport negotiation and stream channels are implemented against the pinned upstream protocol and have local loopback/network-interface tests. This does **not** prove Quest 3 interoperability, a working iPhone hardware encoder, actual Quest decoding, OpenXR runtime compatibility, or a sustained PCVR session.

## Unsigned IPA CI

`.github/workflows/ios-unsigned-ipa.yml` is `workflow_dispatch` only and uses GitHub's Apple Silicon `xcode-27` runner with an explicit Xcode 27 version assertion. It builds Rust device/simulator static libraries, assembles `MadeiraVRHostCore.xcframework`, runs Rust and Swift tests, preflights native Madeira inputs, archives in Debug without code signing, and first attempts `xcodebuild -exportArchive` using Xcode's `debugging` export method. The export path rejects any signed output. If Xcode explicitly refuses export because signing assets are absent, the fallback directly packages the archive `.app` and verifies that the extracted `Payload/Madeira.app` is byte-for-byte identical to the archive app; this proves archive-payload identity, not equivalence to an Xcode export. Export logs and the decision report are uploaded separately. Workflow run #1 (52660060383) was requested on 2026-12-30 but GitHub did not start its job because the account has a billing/payment or spending-limit restriction; no macOS runner steps or Swift tests ran. The native preflight still needs all documented LLVM/FEX/Wine/DXMT inputs, which this workflow currently checks but does not build.

The Madeira `Sign bundled dylibs` build phase explicitly skips its prior ad-hoc signing fallback when `CODE_SIGNING_ALLOWED=NO`; normal signed builds retain the existing identity/ad-hoc behavior. CI checks the app bundle and the loose converter dylib for signatures before packaging.

## Current limitation

Rust host-core tests and Windows release builds run locally. Both `aarch64-apple-ios` and `aarch64-apple-ios-sim` Rust target `cargo check` now pass on the Windows host after installing their standard-library targets; these checks do not link an Apple static library. The package currently contains **19 Swift test methods** (exceeding the requested minimum of 12); none has executed yet. Xcode module import, Metal shader compilation, VideoToolbox API compilation, coordinator compilation, archive/export and IPA packaging require the macOS CI run. Actual GPU encoding, Quest playback, tracking fidelity, latency, thermal and sustained-session behavior require the iPhone 15 Pro and Quest 3.
