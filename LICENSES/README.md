# License and attribution map

This combined repository has **no single project-wide license**. Each source file retains its upstream origin and license evidence in [the per-file manifest](../docs/provenance/file-license-manifest.jsonl). The original license and component notices remain beside each source tree under `sources/`; this directory mirrors the primary license texts for review.

| Component | Source license evidence | Handling |
|---|---|---|
| Madeira application and first-party files | `sources/madeira/LICENSE`, `LICENSE-EXCEPTION.md` | GPL-3.0-or-later with the project's stated converter exception; review the exact exception scope before redistribution. |
| FEX | `sources/madeira/FEX/LICENSE`, `LICENSE-MADEIRA.md` | Mixed upstream MIT and Madeira changes; file-level map is required. |
| DXMT | `sources/madeira/dxmt/LICENSE`, `LICENSE-MADEIRA.md`, `COPYING.LIB` | Mixed MIT, LGPL-2.1-or-later imported D3D9 material, and GPL-3.0-or-later changes; file-level map is required. |
| Wine fork | `sources/madeira/wine/LICENSE`, `LICENSE-MADEIRA.md`, `docs/wine-lgpl-provenance.md` | LGPL-2.1-or-later on the pinned `madeira-lgpl` branch. The stale parent notices are reconciled in recorded local overlays; the 51-patch authorship confirmation remains pending. |
| Madeira D3D12 and dock | Component `LICENSE` files and the root converter exception | GPL-3.0-or-later; confirm exception applicability per component. |
| Local host lifecycle integration | SPDX headers on `integration/host-core/src/lib.rs`, `src/tests.rs`, `include/madeira_vr_host.h`, `include/module.modulemap` and `integration/ios/MadeiraVRHostAdapter.swift`; `integration/host-core/Cargo.toml` declares `GPL-3.0-only` | GPL-3.0-only. The generated `Cargo.lock` is classified separately as build metadata and carries no independent SPDX assertion. See `docs/provenance/integration-file-license-manifest.jsonl`. |
| ALVR | `sources/alvr/LICENSE` | MIT. |
| OpenVR | `sources/alvr/openvr/LICENSE` | BSD-3-Clause. |
| Nested FEX/DXMT gitlinks | Listed in `docs/provenance/dependency-lock.json` | Not vendored in this first delivery; fetch their exact pinned commits and license files before a full redistribution/build closure. |

Upstream copyright notices and contributor attributions are preserved. No user account email or machine-specific workspace path is added by this project.
