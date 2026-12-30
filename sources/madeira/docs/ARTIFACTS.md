# Artifacts

```
artifacts/
  ipa/
    0.10.0-f3fb5781ef43-trollstore15.5/
      PhotoCraft-TrollStore.ipa   28,060,576 B  sha256 22fb7685e1a76eb2632a56cbc972828e148d1b580dab88d7c99f01a45fb96d56
      manifest.json
      verify.json
      build.log
      entitlements.plist
      entitlements.dump.plist
  patches/
    README.md                     (no source patches; see below)
```

`artifacts/ipa/madeira/` does not exist because no Madeira IPA was built here;
upstream's release is documented, not vendored, in
[MADEIRA-IPA-STATUS.md](MADEIRA-IPA-STATUS.md).

## History

`manifests/builds.ndjson` holds one JSON line per artifact label — the latest
build for that label. The artifact directory is overwritten on rebuild, so a
second line for the same label would point at a hash that no longer exists.

`manifests/fork.manifest.json` is the human/agent entry point: fork state,
device matrix summary, the PhotoCraft artifact, and Madeira's status.

## Re-verify, from the file

```powershell
./scripts/verify-ipa.ps1 artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/PhotoCraft-TrollStore.ipa -TargetIos 15.5
```

```bash
python scripts/verify-trollstore-ipa.py artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/PhotoCraft-TrollStore.ipa --target-ios 15.5
```

Both exit 0 only when the layout, plist, arm64 iOS Mach-O, minOS, ad-hoc flag,
every CodeDirectory page hash and `get-task-allow` all hold.

```powershell
./scripts/status.ps1
```

recomputes each recorded SHA-256 and prints `OK`, `MISSING` or `MISMATCH`.
It also re-checks every file the artifact's `manifest.json` lists that sits
beside the IPA (the archive and `build.log`, including size), printing
`STALE:<file>` when one no longer matches; exit 1 if anything is wrong. A
manifest written before the last log lines is therefore caught here rather than
surviving unnoticed.

## Why there are no patches

The build-specific differences from the Storytold sideload IPA are deployment
target and signing:

- `IPHONEOS_DEPLOYMENT_TARGET=15.5`
- `-platform_version ios 15.5 15.5` (through `ios/builder/clang-ios.sh`)
- `MinimumOSVersion` rewritten in `Info.plist`
- `ldid -S<entitlements> -Cadhoc`

No upstream Storytold/PhotoCraft crate is modified, so there is nothing to
publish as a git patch. Both IPAs do now contain the platform bridge, which
lives in a **new** iOS-only app crate in the Storytold checkout:

```
storytold/repos/photocraft/apps/photocraft-ios/   (Cargo.toml, src/lib.rs, src/ios.rs, src/touch.rs, src/touch/commands.rs)
```

It is untracked local work (not a change to any existing file); the only
workspace-level edits are that crate's membership and the `objc2`/`block2`
entries in `Cargo.lock`. Reproducing these IPAs therefore needs that crate
present in the checkout — a plain `git clone` of upstream will build a
PhotoCraft without pickers, a share sheet or the touch shell (`src/touch.rs`:
44 pt controls, safe-area panels, docked strip, modifier latches; and
`src/touch/commands.rs`: the command sheet's menu-derived model). If a future build does need to
change an upstream file, put it in `artifacts/patches/` as a `git format-patch`
output named after the base commit.

## Retention

Everything here is local and uncommitted. Deleting an `artifacts/ipa/<label>/`
directory makes `scripts/status.ps1` report `MISSING` for that label; remove the
matching `builds.ndjson` line at the same time, or rebuild.
