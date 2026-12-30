# Madeira on TrollStore — scope of this fork

This fork of [`willfaust/Madeira`](https://github.com/willfaust/Madeira) records
where a TrollStore install does and does not work, and ships the one TrollStore
artifact that is actually reachable on this machine: a **fakesigned PhotoCraft
IPA for iOS 15.5**, derived from the verified Storytold build at the same
commit.

It does **not** contain a Madeira IPA built here. Madeira's app target is
macOS/Xcode-only; upstream publishes its own release IPA, which was inspected
for this record. See [docs/MADEIRA-IPA-STATUS.md](docs/MADEIRA-IPA-STATUS.md).

## The version problem, stated plainly

| Requirement | Madeira | TrollStore |
|---|---|---|
| Operating system | release IPA carries **MinimumOSVersion 17.0**; upstream README/JIT docs describe iOS 26+ behaviour | CoreTrust bug: iOS 14.0–16.6.1, 16.7 RC, 17.0 (arm64e devices) |
| Install method | sideload (AltStore/SideStore/Plume) or TrollStore | on-device unsigned IPA install |
| JIT | attached debugger (StikDebug or built-in StikJIT), `get-task-allow` | does not itself provide a debugger; no `dynamic-codesigning` entitlement |

The iOS 15.5 device cannot run Madeira: its release binary's minimum is 17.0,
and even that would need a debugger for JIT. TrollStore is not the blocker —
the app's own minimum is.

What *is* reachable for that device is PhotoCraft:

| Artifact | minOS | Arch | Signature | Path |
|---|---|---|---|---|
| `PhotoCraft-TrollStore.ipa` | **15.5** | arm64 | ldid ad-hoc + `get-task-allow` | [`artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/`](artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/) |

TrollStore on iOS 15.x requires an arm64e device (A12 or later); the IPA's arm64
slice runs there. Installation is verified from the file; launch on a device is
not.

## What is verified here

- **PhotoCraft IPA**: one `Payload/PhotoCraft.app`, arm64 `MH_EXECUTE` for
  platform iOS, `minos 15.5` equal to `MinimumOSVersion`, ad-hoc CodeDirectory
  with every code-page SHA-256 matching, embedded `get-task-allow`, valid zip.
  `scripts/verify-trollstore-ipa.py` exits 0; `manifest.json` records size,
  SHA-256 and the parsed signature. Exact commands and output are in
  [docs/PHOTOCRAFT-TROLLSTORE.md](docs/PHOTOCRAFT-TROLLSTORE.md).
- **Madeira release v0.1.3** (upstream asset, downloaded read-only): minOS 17.0,
  arm64, bundle `com.willfaust.madeora`, ad-hoc SHA-256 signature whose 5/5 code
  pages and Info.plist slot validate, `get-task-allow` and
  `com.apple.developer.kernel.increased-memory-limit` entitlements, and
  `PlugIns/MadeiraJITHelper.appex`. SHA-256 matches the published sidecar.
- **Fork state**: `Alot1z/madeira-trollstore` mirrors `willfaust/Madeira` at
  `279fd0f` (compare: identical). Nothing in this workspace is pushed.
- The Madeira-specific verifier `trollstore/verify-ipa.sh` exits 1 on the
  PhotoCraft IPA by design (it looks for iOS 26+, the JIT helper and
  `get-task-allow` as Madeira requirements).

## What is not verified here

- Installing or launching any IPA on a real device.
- JIT under TrollStore. Madeira's own documentation is explicit that it needs a
  debugger; TrollStore is an installer, not a debugger.
- Building Madeira itself (macOS-only inputs; see
  [docs/MADEIRA-IPA-STATUS.md](docs/MADEIRA-IPA-STATUS.md)).
- That PhotoCraft's platform services work on iOS. They are implemented
  (`UIDocumentPickerViewController` / `UIImagePickerController` for open,
  `UIActivityViewController` for save, `UIPasteboard`, `NSUserDefaults`) and the
  selectors are linked into this IPA, but no picker, share sheet or pasteboard
  call has run on a device. Printing is not implemented. Procedure:
  `storytold/docs/DEVICE-TEST.md`.

## If you have a Madeira IPA

1. Run `./trollstore/verify-ipa.sh <ipa>` on any machine with `bash` and `unzip`
   (Git Bash on Windows is fine). It reports the bundle id, minimum iOS,
   architectures and the `get-task-allow` entitlement.
2. Follow `trollstore/README.md` to install. Keep the app and
   `MadeiraJITHelper.appex` together; a sideloader or installer that drops the
   extension breaks built-in JIT.
3. Configure JIT exactly as `docs/JIT.md` says. TrollStore does not remove the
   LocalDevVPN/StikDebug requirement.

## Licensing

Madeira is GPL-3.0-or-later with the Madeira Converter Exception; components
keep their own licences. PhotoCraft is MIT OR Apache-2.0. This fork adds
documentation, scripts and build artifacts only. See `LICENSE`,
`LICENSE-EXCEPTION.md`, `LICENSES/` and `THIRD-PARTY-NOTICES.md`.
