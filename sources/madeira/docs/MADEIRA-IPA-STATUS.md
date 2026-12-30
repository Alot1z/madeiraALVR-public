# Madeira IPA status

**No Madeira IPA was built in this workspace.** The `build-ipa.ps1` path
encodes upstream's order and refuses to run outside a Mac with the missing
inputs present. What exists instead is upstream's own published release, which
was downloaded and inspected here (read-only) so the compatibility claim is not
a guess.

## Built here: none

| Requirement (from upstream `docs/BUILDING.md`) | State here |
|---|---|
| macOS + Xcode + `xcodebuild` | absent (Windows host; no Apple toolchain) |
| LLVM built for iOS (`toolchains/llvm-ios-build`, `llvm-host-build`) | absent — hours of build, needs macOS |
| Metal Shader Converter package (`research/GPTK/…pkg`) | absent — Apple developer download, licence-bound |
| Microsoft VC++ x64 runtime (`app/Madeira/x86_64-vcruntime/`) | absent — extracted from `vc_redist.x64.exe`, not in the repo |
| FEX/Wine/dxmt submodule commits | upstream documents that some exist only on the development machine |
| Apple ID / signing | not available |

`scripts/build-ipa.ps1` checks that list and exits 2 with the exact missing
entries. It does not fabricate a manifest.

## Upstream release, inspected (not built here)

`willfaust/Madeira` publishes `Madeira-0.1.3.ipa` (release `v0.1.3`,
2026-10-03).

| Fact | Value | How |
|---|---|---|
| Size | 145,554,426 bytes | `curl`, `ls` |
| SHA-256 | `71e900cbc140778bd6fa67c1062821981ed98e6bfb674d853cfeefd6d242e1c0` | local `sha256sum`; matches the published `.sha256` asset |
| Bundle id | `com.willfaust.madeora` | `Info.plist` in the IPA (yes, “madeora”) |
| Executable | `Madeira` | `Info.plist` |
| MinimumOSVersion | **17.0** | plist, and Mach-O `LC_BUILD_VERSION minos 17.0.0` |
| SDK | 27.0.0 | Mach-O |
| Arch | arm64 | Mach-O (`cputype 16777228`, `MH_EXECUTE`) |
| Signature | ad-hoc, SHA-256, 5/5 code pages valid, Info.plist slot matches | `scripts/verify-trollstore-ipa.py` |
| Entitlements | `get-task-allow`, `com.apple.developer.kernel.increased-memory-limit` | embedded entitlements blob |
| JIT helper | `PlugIns/MadeiraJITHelper.appex` present | zip listing |

The full parsed report is [`docs/evidence/madeira-0.1.3.verify.json`](evidence/madeira-0.1.3.verify.json).

The artifact therefore installs on **iOS 17.0+**, not on the 15.5 device, and
not (by TrollStore) on iOS 26/27 where TrollStore is unavailable. Upstream's
README and `docs/JIT.md` describe iOS 26+ behaviour; the released binary's own
minimum is 17.0. Both statements are recorded because they disagree; the
artifact is the one that determines installation.

## Consequence

- iOS 15.5 device: Madeira cannot run. No packaging step changes that.
- The TrollStore artifact that *is* reachable for 15.5 is PhotoCraft; see
  [PHOTOCRAFT-TROLLSTORE.md](PHOTOCRAFT-TROLLSTORE.md).

## What would change this

1. Upstream lowering Madeira's deployment target to ≤ 15.5 **and** its runtime
   requirements (JIT/debugger, memory entitlement) being satisfiable there; or
2. a macOS runner with the BUILDING.md inputs, producing a Madeira IPA whose
   minOS is explicitly 15.5 — still untested on device, and still without JIT
   unless a debugger is attached.

Neither is claimed here.
