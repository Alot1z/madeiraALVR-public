# Fork and upstream state (API read, 2026-10-19)

Read with GitHub's REST API using the agent-knowledge token. No push, no
commit, no fork operation was performed in this session; local `origin` is
**ahead of nothing** because nothing was pushed.

## Repository

`GET /repos/Alot1z/madeira-trollstore`

```json
{
  "full_name": "Alot1z/madeira-trollstore",
  "fork": true,
  "private": false,
  "default_branch": "main",
  "created_at": "2026-10-19T13:05:37Z",
  "pushed_at": "2026-10-14T18:15:06Z",
  "size": 198424,
  "archived": false,
  "disabled": false,
  "permissions": {"admin": true, "maintain": true, "push": true, "triage": true, "pull": true}
}
```

| Field | Value |
|---|---|
| Parent / source | `willfaust/Madeira` (branch `main`) |
| Fork `main` | `279fd0f83170425db002fe25d6bd62f6355f497d` — “Record bahacan16's pull requests as merged”, 2026-10-14T18:12:51Z |
| Upstream `main` | same commit `279fd0f83170425db002fe25d6bd62f6355f497d` |
| Compare upstream…fork | `status: identical`, ahead 0, behind 0, 0 commits |

`scripts/sync-upstream.ps1` was exercised read-only: it added the `upstream`
remote, fetched `main` and tags `v0.1.0`–`v0.1.3`, and reported
`behind=0 ahead=0`. That is a local fetch, not a push.

So the fork is a byte-for-byte mirror on `main`; every file this workspace adds
(`TROLLSTORE.md`, `trollstore/`, `scripts/`, `docs/`, `manifests/`,
`artifacts/`) is **local and uncommitted**. `git status` in the clone shows
those additions and one pre-existing README banner edit.

## Upstream releases

`GET /repos/willfaust/Madeira/releases`

| Tag | Published | Assets |
|---|---|---|
| v0.1.3 | 2026-10-03T16:49:54Z | `Madeira-0.1.3.ipa` (145,554,426 B), `.sha256` |
| v0.1.2 | 2026-10-03T05:43:06Z | IPA + sha256 |
| v0.1.1 | 2026-10-02T08:54:33Z | IPA + sha256 |

The v0.1.3 IPA was downloaded to `.tmp/` for inspection, its SHA-256 matched
the published sidecar, and it was removed afterwards. Its facts are in
[MADEIRA-IPA-STATUS.md](MADEIRA-IPA-STATUS.md).

## Layout note

The fork's own checkout is the repository root (`app/`, `FEX/`, `wine/`, …),
not a nested `repo-upstream/`. The plan's `repo-upstream/` slot is served by
`scripts/clone-upstream.ps1`, which creates a separate, untouched upstream
clone on demand for diffing or a clean BUILDING.md run. Keeping the fork at the
root avoids rewriting a 198 MB working tree and its submodules.

## Boundaries kept

- No commits, no pushes, no tags, no releases.
- No edits inside `app/`, `FEX/`, `wine/`, `dxmt/`, `madeira-d3d12/`,
  `build/` or any other upstream source.
- The only local source-tree change outside this fork's added directories is
  the existing README banner (pre-existing in this workspace).
