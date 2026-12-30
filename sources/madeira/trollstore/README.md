# Installing a Madeira IPA with TrollStore

Read `../TROLLSTORE.md` first. Madeira's release IPA requires iOS 17.0 (upstream
docs describe iOS 26+ behaviour), so the iOS 15.5 device cannot run it. The
TrollStore artifact that does target 15.5 is PhotoCraft:

```
../artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/PhotoCraft-TrollStore.ipa
```

Install that with TrollStore's "Install IPA File" on an arm64e device running
15.5. The Madeira steps below still apply only where Madeira's own minimum is
met, or where a future release lowers it.

## 1. Build the IPA on macOS

There is no Linux/Windows build for Madeira. Follow upstream
`docs/BUILDING.md`; the short form for an already-prepared tree is:

```sh
xcodebuild -project app/Madeira.xcodeproj -scheme Madeira \
  -destination 'generic/platform=iOS' \
  -configuration Debug \
  -allowProvisioningUpdates build

mkdir -p Payload
cp -R build/.../Madeira.app Payload/
zip -qry Madeira-TrollStore.ipa Payload
```

Debug is the configuration upstream says runs games; Release has crashed the
guest. Keep `PlugIns/MadeiraJITHelper.appex` inside the bundle.

## 2. Inspect the IPA before installing

```sh
./trollstore/verify-ipa.sh Madeira-TrollStore.ipa
```

The script extracts only `Info.plist` metadata (`plutil` is not required) and
prints:

- `CFBundleIdentifier`
- `MinimumOSVersion` (Madeira expects 26.0 or later)
- `CFBundleExecutable` and the Mach-O architectures present
- whether the main executable carries `get-task-allow` (needed for JIT)
- whether `PlugIns/MadeiraJITHelper.appex` is present

A non-zero exit means the IPA is not eligible for the TrollStore route as
described here.

## 3. Install

1. Open TrollStore on the device.
2. Tap the `+` / **Install IPA File** control and pick `Madeira-TrollStore.ipa`.
   TrollStore signs it on-device with its CoreTrust bypass; no Apple ID and no
   7-day expiry.
3. If TrollStore offers to keep app extensions, keep
   `MadeiraJITHelper.appex`.
4. Launch Madeira and complete its own JIT setup (`docs/JIT.md` in this
   repository). TrollStore does **not** grant JIT by itself.

## 4. Fakesigning (optional)

TrollStore installs a plain IPA. If you need a fakesigned bundle for a
different installer or to inspect it, run:

```sh
./trollstore/fakesign.sh Madeira.app Madeira-TrollStore.ipa
```

It uses `ldid` when available and falls back to `codesign --force --sign -`.
Fakesigning preserves the entitlements already in the app; it does not add
`get-task-allow` to a build that lacks it.

## Failure modes

- **"Madeira requires iOS 26"** — the OS is below Madeira's minimum; no
  packaging step fixes this.
- **"Failed to add observer" / JIT helper missing** — the installer dropped
  `PlugIns/MadeiraJITHelper.appex`.
- **Signing error before JIT starts** — the executable is not debuggable
  (`get-task-allow` missing). Use the build settings from upstream; do not add
  entitlements ad hoc.
- **JIT times out** — LocalDevVPN is not routing, or the pairing file is stale;
  see `docs/JIT.md`.
