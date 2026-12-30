# Device truth table

What runs where, stated from artifacts rather than intentions. Two different
apps are involved: **Madeira** (upstream, Windows games) and **PhotoCraft** (a
Storytold Craft app packaged here because it is the one that can actually be
built and TrollStore-installed for the iOS 15.5 device).

## The three things people confuse

| Thing | What it is | Range |
|---|---|---|
| TrollStore | an on-device installer that exploits a CoreTrust bug; it signs the IPA itself | iOS 14.0b2–16.6.1, 16.7 RC, 17.0, on **arm64e** devices (A12 and later) |
| Madeira | the Windows-game app in this repository | its own release IPA says **MinimumOSVersion 17.0**; upstream README/JIT docs describe iOS 26+ behaviour |
| PhotoCraft TrollStore IPA | the artifact built in this workspace (`artifacts/ipa/…`) | **MinimumOSVersion 15.5**, arm64, no JIT requirement |

## Rows

| Device / OS | TrollStore available? | Madeira (release v0.1.3, minOS 17.0) | PhotoCraft TrollStore IPA (minOS 15.5) |
|---|---|---|---|
| iPhone on **iOS 15.5**, arm64e (A12+) | **yes** | **no** — minOS 17.0, and JIT needs a debugger | **installable** (TrollStore signs on install); launch not device-tested |
| iPhone on **iOS 15.5**, arm64 (A11 or older) | **no** — the 15.x bug is arm64e-only | no | the binary would run on 15.5, but there is no TrollStore installer |
| iPhone on **iOS 16.6.1**, arm64e | yes | no (needs 17.0) | installable |
| iPhone on **iOS 17.0**, arm64e | yes | yes for install; JIT still needs StikDebug/LocalDevVPN | installable |
| iPhone on **iOS 17.1–26/27** | **no** | sideload (AltStore/SideStore/Plume) + StikDebug; not TrollStore | sideload or TrollStore-not-available |

## What "works" means in each cell

- **Installable** means the IPA's minimum OS is at or below the device OS and the
  zip/Mach-O/signature checks pass (`scripts/verify-trollstore-ipa.py`). It does
  **not** mean the app was launched on that device.
- **Madeira** carries `get-task-allow` and `com.apple.developer.kernel.increased-memory-limit`
  in its release build, plus `PlugIns/MadeiraJITHelper.appex`. TrollStore installs
  an IPA but does not itself provide a debugger, so JIT still follows
  `docs/JIT.md` (StikDebug or built-in StikJIT + LocalDevVPN).
- **PhotoCraft** is an egui/eframe editor with a UIKit platform bridge: Open
  (Photos or Files), Save/Export via the share sheet, clipboard and preferences
  are implemented and linked into both IPAs. Printing, screen sampling and a
  folder picker are not. No bridge call has run on a device — the procedure is
  `storytold/docs/DEVICE-TEST.md`.

## Why no Madeira TrollStore IPA exists here

Madeira's own release IPA requires iOS 17.0, and the device in question runs
15.5. Even a locally rebuilt Madeira could not lower that: upstream's build is
macOS/Xcode-only and its docs describe iOS 26+ behaviour. See
[MADEIRA-IPA-STATUS.md](MADEIRA-IPA-STATUS.md) and the upstream
`docs/BUILDING.md` table of inputs that are not in the repository.

The reachable TrollStore deliverable is therefore PhotoCraft, built here from
the same verified Storytold source at `-platform_version ios 15.5`.
