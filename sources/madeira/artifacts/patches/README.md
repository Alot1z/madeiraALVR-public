# Packaging patches

**None.** The iOS 15.5 build changes only build inputs:

- `IPHONEOS_DEPLOYMENT_TARGET=15.5`
- `-platform_version ios 15.5 15.5` in the linker invocation
- `MinimumOSVersion` in the generated bundle's `Info.plist`
- the signing step (`ldid -S… -Cadhoc`)

No file in `repos/photocraft` or upstream Madeira is edited. If a future change
does need one, add it here as `git format-patch` output named
`<base-commit>-<topic>.patch`, and reference it from `docs/PHOTOCRAFT-TROLLSTORE.md`.
