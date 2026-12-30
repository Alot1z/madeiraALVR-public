# Source provenance

## Imported source snapshots

| Source | Included at | Commit | Origin | Upstream |
|---|---|---|---|---|
| Madeira TrollStore fork | `sources/madeira/` | 279fd0f83170425db002fe25d6bd62f6355f497d | [Alot1z/madeira-trollstore](https://github.com/Alot1z/madeira-trollstore) | [willfaust/Madeira](https://github.com/willfaust/Madeira) |
| ALVR | `sources/alvr/` | d20d507b1f7184702f59f93730c1ffeaa14e8df5 | [alvr-org/ALVR](https://github.com/alvr-org/ALVR) | [alvr-org/ALVR](https://github.com/alvr-org/ALVR) |

Direct submodules are vendored as source snapshots at their pinned commits. Nested FEX and DXMT gitlinks are recorded, but their contents are not vendored in this first delivery. See [source-lock.json](provenance/source-lock.json) and [dependency-lock.json](provenance/dependency-lock.json).

## Per-file traceability

`provenance/file-license-manifest.jsonl` contains one record per imported file: relative path, source repository, exact source revision, SHA-256, source-vs-overlay status, SPDX declaration when present, license evidence, and review status. `file-license-summary.json` gives counts and exceptions.

Current manifest: 14,015 files (13,199 Madeira and 816 ALVR); 5 documented local overlays; 0 files without license evidence. FEX/DXMT mixed components remain flagged for review; the Wine files map to LGPL-2.1-or-later on the pinned madeira-lgpl branch.

## Local sanitization overlays

The source snapshot includes the clean base commit plus 23 selected local source-worktree files and documented local overlays. Two scripts were sanitized to remove machine-specific absolute paths: `sources/madeira/scripts/clone-upstream.ps1` and `sources/madeira/scripts/package-trollstore.ps1`. Three license notices were reconciled against the pinned Wine `madeira-lgpl` branch; original hashes are recorded in the manifest. The per-file manifest records each file's source-worktree status and hashes. The source checkout's modified README.md and .gitignore were not imported; local agent state, raw verification evidence, a conversation transcript, and binary IPA artifacts were excluded.

## Upstream isolation

The imported source directories contain no nested Git metadata. The only Git root for this product is the repository root. The original source worktrees were not moved or overwritten; no push is made to either upstream.

## License gate

There is no single root license. See [LICENSES/README.md](../LICENSES/README.md). The Wine branch maps to LGPL-2.1-or-later; the upstream parent notices were corrected in documented local overlays. The authorship confirmation recorded in `sources/madeira/docs/wine-lgpl-provenance.md` remains pending, and the mixed FEX/DXMT file-level map still needs review.
