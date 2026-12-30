# PhotoCraft TrollStore IPA — build record

Built 2026-10-19 (last rebuild 19:15:21 UTC, with the gesture fixes — cancelled
touches releasing the pointer, a pan that never resumes an open stroke, a
rebased centroid, and a pan that stays a pan with Zoom with Scroll Wheel on —
plus the strip that stays live under the scrim, the Tools tab and the UIKit
bridge) in `madeira-trollstore-builder:local` (Storytold iOS toolchain:
clang 21, LLVM 18 `ld64.lld`, public `iPhoneOS16.5.sdk`, Rust `aarch64-apple-ios`)
plus ProcursusTeam/ldid, pinned at `af86971ae72ec3ed3d0a699107c4e882324c941b`.

**Artifact**

```
artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/
  PhotoCraft-TrollStore.ipa   28,060,576 bytes
  manifest.json               size, SHA-256, Mach-O/signature facts
  verify.json                 verifier output for this file
  build.log                   every phase with UTC timestamps
  entitlements.plist          what was passed to ldid
  entitlements.dump.plist     ldid -e read-back
```

| Fact | Value |
|---|---|
| SHA-256 | `22fb7685e1a76eb2632a56cbc972828e148d1b580dab88d7c99f01a45fb96d56` |
| Bundle | `ai.storyteller.photocraft` 0.10.0 (1) |
| Executable | `PhotoCraft`, 62,660,976 bytes, SHA-256 `e773b1ccd3251799d5afbb395a896cf575bb8e55d04f5878027c590223cd9cb8` |
| Source commit | `f3fb5781ef432aaeff42656865f9dcc9c94d17b3` |
| Target | `aarch64-apple-ios`, `-platform_version ios 15.5` |
| Mach-O | `cputype 16777228` (arm64), `filetype 2` (MH_EXECUTE), `platform iOS`, `minos 15.5.0`, `sdk 15.5.0` |
| Signature | ad-hoc (`flags 2`), SHA-256 CodeDirectory, identifier `ai.storyteller.photocraft`, empty team |
| Code pages | 15,180 / 15,180 SHA-256 hashes match |
| Entitlements | `get-task-allow = true` (for StikDebug/built-in JIT attach) |
| Layout | `Payload/`, `Payload/PhotoCraft.app/`, `…/Info.plist`, `…/PhotoCraft` — nothing else |

## Commands

Host wrapper (Windows):

```powershell
./scripts/package-trollstore.ps1 -IosMin 15.5
```

Equivalent direct run (what the wrapper does):

```bash
MSYS_NO_PATHCONV=1 docker run --rm -e IOS_MIN=15.5 \
  -v E:/E-github-repos/storytold:/work \
  -v E:/E-github-repos/madeira-trollstore:/fork \
  madeira-trollstore-builder:local \
  bash /fork/scripts/container/build-trollstore-ipa.sh
```

Inside the container, `scripts/container/build-trollstore-ipa.sh` runs:

1. `cargo build -p photocraft-ios --release --target aarch64-apple-ios --target-dir /work/ios/build/trollstore-rust`
   with `IPHONEOS_DEPLOYMENT_TARGET=15.5`.
2. `clang -target arm64-apple-ios15.5 -isysroot $IOS_SDK -O2 -fobjc-arc -c main.c`.
3. `/work/ios/builder/clang-ios.sh` with `IOS_MIN=15.5`, i.e. `ld64.lld -arch arm64 -platform_version ios 15.5 15.5`,
   linking the static library with UIKit/Foundation/Metal/MetalKit/IOSurface/… .
4. rewrites `MinimumOSVersion` to `15.5` in `Info.plist`.
5. `ldid -S<entitlements> -Cadhoc -Iai.storyteller.photocraft PhotoCraft`.
6. zips `Payload/`, runs `scripts/verify-trollstore-ipa.py --target-ios 15.5`,
   writes `manifest.json`, updates `manifests/builds.ndjson`.

## Evidence, copied from the run

```
$ sha256sum artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/PhotoCraft-TrollStore.ipa
22fb7685e1a76eb2632a56cbc972828e148d1b580dab88d7c99f01a45fb96d56

$ unzip -l …
     1640  Payload/PhotoCraft.app/Info.plist
 62660976  Payload/PhotoCraft.app/PhotoCraft

$ unzip -t …
No errors detected in compressed data …

$ llvm-objdump --macho --private-headers PhotoCraft
       cmd LC_BUILD_VERSION
  platform ios
       sdk 15.5
     minos 15.5
      tool lld
      cmd LC_CODE_SIGNATURE
  dataoff 62174416
 datasize 486560

$ ldid -e PhotoCraft
<dict><key>get-task-allow</key><true/></dict>
```

`llvm-objdump --macho --dylibs-used` lists `/System/Library/Frameworks/UIKit`,
`Foundation`, `CoreGraphics`, `QuartzCore`, `CoreText`, `Metal`, `MetalKit`,
`IOSurface`, `CoreVideo`, `CoreMedia`, `CoreServices`, `ImageIO`, `Security` and
`/usr/lib/libobjc.A.dylib` — iOS system paths only, no Linux libraries.

`llvm-nm` reports 67,385 symbols and finds `winit::platform_impl::ios::app_state`,
`eframe::native::wgpu_integration`, and `photocraft_ios_start`, plus 13
`PickerDelegate` entries, so the binary carries the actual UI and the UIKit
bridge rather than a launcher stub.

## Platform bridge

The iOS-only crate `storytold/repos/photocraft/apps/photocraft-ios` implements
`photocraft_ui_egui::Services` with UIKit (`objc2`/`block2`); no upstream crate
was modified, and `Services` was implemented as it already exists. The crate is
untracked local work, so a fresh clone of upstream will not contain it — copy
the crate (and its `Cargo.lock` entries) along with the checkout before
rebuilding:

| Seam | Implementation |
|---|---|
| Open | `UIAlertController` → Photo Library (`UIImagePickerController`, original image → PNG) or Files (`UIDocumentPickerViewController`, security-scoped read) |
| Save / Export As | a path in `NSTemporaryDirectory()` |
| Write | writes the encoded bytes, then `UIActivityViewController` (`write_unconfirmed = true`) |
| Clipboard | `UIPasteboard` image in/out, PNG via `photocraft_codecs` |
| Preferences | `NSUserDefaults` |

Not implemented: printing, screen sampling, "beep", open-URL, folder picker.

`src/touch.rs` adds the touch presentation without touching the app: a
`TouchShell` (`eframe::App`) with a 44 pt `interact_size`, 15 pt body text,
solid 12 pt scrollbars, a 1.5 s tooltip delay, UIKit `safeAreaInsets` fed into
`RawInput.safe_area_insets` plus four inset panels, and a 44 pt **bottom panel**
carrying ⌥/⇧/⌘ latches and a **Commands** button. Because the strip is a panel,
it reserves its own space: the app's status bar (zoom %, dimensions) stays fully
visible above it and no canvas pixel is covered.

The sheet it opens is derived, not hand-written: `src/touch/commands.rs` reads
`photocraft_ui_egui::menus::menu_items` — the same tree the desktop menu bar
draws — keeps the ids `menus::is_live` binds, and groups them by `TOP_MENUS`
order. A **Tools** tab follows the menus (the engine's own tool table, in toolbar
order) and **More** holds shell commands with no menu entry, so every live id is
reachable, not only the ones the menu model lists. Rows call `menus::invoke`
(the desktop menu's own gate) and close the sheet. Each tab and row is 44 pt,
and the sheet's bottom edge is 8 pt above the status bar; the scrim stops at the
strip's top edge, so the strip's latches and **Done** stay tappable, and the
sheet's own **Done** or a tap on the dimmed area also dismiss it. This is what
makes Filter/View/Window/Help reachable at all, since `egui::MenuBar` does not
wrap and ten desktop titles exceed a 393 pt screen, and the tools reachable at
44 pt rather than the toolbar's 36 pt buttons.

Pinch-zoom is the app's own `wheel_nav` (`zoom_delta`). Two-finger pan is the
shell's: `wheel_nav` reads only the wheel, and egui reports a two-finger drag
only as `MultiTouchInfo::translation_delta`, so the shell turns the centroid's
motion into a `MouseWheel` event (the event the canvas already pans on). A
stroke that is open when the second finger lands is released at that point and
never resumed, so the pan cannot paint a line across the distance it travelled;
no button edge reaches the app while two fingers are down, a finger landing or
lifting rebases the centroid, and a cancelled touch gets the release egui-winit
omits. The synthetic wheel carries Alt when Zoom with Scroll Wheel is on, which
`wheel_nav` reads as a pan in that mode. The style is re-applied after the app
installs its theme, so a theme change cannot revert it.

Its twenty-two host tests (`cargo test -p photocraft-ios --lib`) pass 22/22,
including rendered 44 pt controls, that the sheet never intersects the
status-bar band (393 pt portrait) and fits 320 pt portrait and landscape, that
the scrim stops above the strip, that a two-finger centroid move becomes one
wheel delta of the same direction (with and without Zoom with Scroll Wheel),
that an open stroke is released when the pan begins, that a cancelled touch and
a bare `PointerGone` release exactly once while a normal End is not duplicated,
that a third finger landing or lifting adds no pan, and that every live command —
menus, `SHELL_COMMANDS` and `TOOLS` — appears exactly once with the app's own
enabled state, with the Tools tab in toolbar order.

`strings` on the executable finds `Open in PhotoCraft`,
`documentPicker:didPickDocumentsAtURLs:`,
`imagePickerController:didFinishPickingMediaWithInfo:`,
`documentPickerWasCancelled:`, `imagePickerControllerDidCancel:`,
`dismissViewControllerAnimated:completion:`, `UIActivityViewController`,
`generalPasteboard` and `startAccessingSecurityScopedResource`, and `llvm-nm -u`
imports `objc_allocateClassPair`, `class_addMethod`, `objc_registerClassPair`,
`sel_registerName` and `objc_msgSend`, so the delegate class and its methods are
registered with the ObjC runtime and the bridge is linked into this IPA.

No bridge call and no touch gesture has run on a device. The exact procedure for
the 15.5 device and the iPhone 15 Pro is in `storytold/docs/DEVICE-TEST.md`
(touch: section 6); the list of things only a device can confirm is in
`storytold/docs/LIMITATIONS.md`.

The verifier's all-true checks:

```json
{"zip_intact": true, "no_traversal": true, "one_app_bundle": true,
 "bundle_executable_present": true, "plist_parses": true, "arm64": true,
 "mh_execute": true, "ios_platform": true, "min_os_present": true,
 "plist_min_os_matches_macho": true, "min_os_within_target": true,
 "code_signature_present": true, "adhoc": true, "code_hashes_valid": true,
 "entitlements_get_task_allow": true, "trollstore_min_os_range": true}
```

## Why the verifier can be trusted

It was run against a file it did not produce: upstream `Madeira-0.1.3.ipa`.
It parsed `minOS 17.0.0`, a 5-page SHA-256 CodeDirectory with 5/5 hashes valid,
the Info.plist special slot matching, and the entitlements
`get-task-allow` + `com.apple.developer.kernel.increased-memory-limit`. That
exercised the multi-page, slot-present path; the PhotoCraft artifact exercises
the executable-only path (see limitations).

## Limitations

- **No device install or launch.** The artifact is proven on disk only.
- **Executable-only signature.** `ldid` on a file produces a valid ad-hoc
  CodeDirectory and entitlements but no `_CodeSignature/CodeResources` and a
  zeroed Info.plist special slot. TrollStore re-signs the bundle on install;
  this is expected for fakesigned binaries, not a corrupted signature.
- **Rust library rebuild is 3–8 minutes** depending on the target cache (the
  target lives on the Windows bind mount; it reuses compiled crates when it can).
- **Rebuilds are not bit-identical IPA files**: the executable hash is stable
  for identical inputs, but `zip` records the build time in each entry, so the
  archive hash changes even when the binary does not. `manifest.json` records
  the hash and size of the archive that exists; compare it, never a hash
  remembered from a previous round.
- `ld64.lld` prints `warning: Option '-ios_version_min' is not yet implemented`
  while the driver passes the deployment target; `LC_BUILD_VERSION minos 15.5`
  proves the platform version that actually landed.
- The iOS 15.5 device must be arm64e for TrollStore; the arm64 slice runs on it.
- **No bridge call has run.** The pickers, share sheet, Photos save, pasteboard
  and `NSUserDefaults` are linked and statically evidenced (symbols and selector
  strings), not exercised. A failed picker presents as "Open does nothing"; a
  failed `NSUserDefaults` write as preferences resetting. That is the first thing
  the device run in `storytold/docs/DEVICE-TEST.md` checks.
- **Touch behaviour is unit-tested, not device-tested.** 44 pt controls,
  safe-area maths, sheet-vs-status-bar and scrim-vs-strip geometry, pan delivery
  and the live-command coverage are proved on the host; whether they feel usable,
  keep chrome out of the notch in both orientations, render every row uncut at
  320 pt, let a pinch zoom instead of paint, let a two-finger drag pan 1:1 and
  let the strip's Done dismiss the sheet, only the device run can show.
- Printing, screen sampling and a folder picker are still unimplemented, so the
  UI treats those services as unavailable.
