# Wine license-notice reconciliation

## Decision

The Wine source included in this repository is the pinned `madeira-lgpl` branch at commit `9129e9684daaeae70da9435e7c6060e59392634e`. Its branch-specific `wine/LICENSE-MADEIRA.md` says the branch was rebuilt from upstream Wine 11.4 and keeps LGPL-2.1-or-later; its `wine/LICENSE` and `wine/COPYING.LIB` provide the LGPL text. The earlier GPL-converted Wine branch is not the submodule snapshot included here.

The parent Madeira `THIRD-PARTY-NOTICES.md` and `LICENSE-EXCEPTION.md` still described the retired GPL-converted branch. That made the imported source snapshot internally inconsistent even though the pinned submodule itself identifies the LGPL branch.

## Local-only corrections

The combined repository copy corrects three parent notices:

1. `sources/madeira/THIRD-PARTY-NOTICES.md` now identifies the active Wine fork as LGPL-2.1-or-later and points to the branch-specific notice.
2. `sources/madeira/LICENSE-EXCEPTION.md` now states that the active Wine branch is outside the GPL converter exception and that the earlier GPL-converted branch is not included.
3. `sources/madeira/docs/wine-lgpl-provenance.md` has a corrected heading indicating that the LGPL branch was adopted while authorship confirmation remains pending.

These are local integration overlays only. The original `madeira-trollstore` source worktree and all upstream repositories were left untouched. The per-file manifest records the original worktree hashes, included hashes, and overlay reasons.

## Per-file mapping

All 8,820 files under `sources/madeira/wine/` are mapped to LGPL-2.1-or-later using the pinned branch's `LICENSE-MADEIRA.md`, `LICENSE` and `COPYING.LIB`. The manifest's `licenseNote` preserves the separate authorship caveat below. This classification does not apply the parent Madeira GPL license or converter exception to Wine.

## Remaining provenance caveat

`sources/madeira/docs/wine-lgpl-provenance.md` records that the 51 Madeira patch commits were authored by Will Faust but that an explicit ownership confirmation requested in that document remains pending. This repository does not independently establish copyright ownership beyond the recorded Git authorship and branch notices. Keep that caveat visible in release review; do not silently treat Git author metadata as proof of ownership.

## Scope

This reconciliation describes source-license notices in the private combined source repository. It is not legal advice and does not resolve the separate mixed-file classification work for FEX/DXMT or the 18 nested gitlinks that are pinned but not vendored.
