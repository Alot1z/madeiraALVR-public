# Third-party component inventory

This inventory covers the three imported source trees tracked in
`docs/provenance/file-license-manifest.jsonl`. File counts are manifest rows
under each component root, not counts of every file in the overall Madeira
checkout. License coverage is described at component level; it does not
resolve the outstanding file-by-file upstream-versus-Madeira attribution.

| Component | Manifest files | License / provenance policy | License and notice files in this repository |
|---|---:|---|---|
| ALVR | 816 | MIT: 486 files; BSD-3-Clause: 330 files (OpenVR and other vendored notices). | `sources/alvr/LICENSE`; `sources/alvr/alvr/client_core/LICENSE`; `sources/alvr/alvr/common/LICENSE`; `sources/alvr/alvr/server_openvr/LICENSE`; `sources/alvr/alvr/vulkan_layer/LICENSE`; `sources/alvr/alvr/xtask/LICENSE`; `sources/alvr/openvr/LICENSE`; `sources/alvr/openvr/samples/thirdparty/glew/glew-1.11.0/LICENSE.txt`. The dashboard `notice.rs` is also referenced as notice evidence in the manifest, but is source code, not a standalone license text. |
| FEX | 3,303 | Upstream FEX code remains MIT; Madeira-authored modifications/new files are GPL-3.0-or-later (with the Madeira Converter Exception). The manifest currently has 462 single-license SPDX rows and 2,841 file-level-unattributed rows in this component. | `sources/madeira/FEX/LICENSE`; `sources/madeira/FEX/FEXCore/LICENSE`; `sources/madeira/FEX/COPYING.GPL-3.0`; `sources/madeira/FEX/LICENSE-MADEIRA.md`; `sources/madeira/FEX/CONTRIBUTING.md`. |
| DXMT | 424 | Upstream DXMT code remains MIT; the imported D3D9/DXSO code remains LGPL-2.1-or-later; Madeira-authored changes are GPL-3.0-or-later (with the Madeira Converter Exception). The manifest has 27 single-license SPDX rows, 3 composite GPL/LGPL rows and 394 file-level-unattributed rows in this component. | `sources/madeira/dxmt/LICENSE`; `sources/madeira/dxmt/COPYING.LIB`; `sources/madeira/dxmt/COPYING.GPL-3.0`; `sources/madeira/dxmt/LICENSE-MADEIRA.md`; `sources/madeira/dxmt/CONTRIBUTING.md`. |

The umbrella Madeira notice also records the component-level inventory and
must accompany a release that redistributes the combined Madeira source or
application: `sources/madeira/THIRD-PARTY-NOTICES.md`.

## Validation

- Counts were recalculated from the manifest by component-root path: ALVR
  816, FEX 3,303, DXMT 424.
- Every license/notice path listed above, including the umbrella notice, was
  checked against the working tree and exists.
- ALVR's manifest evidence includes `sources/alvr/alvr/dashboard/src/dashboard/components/settings_controls/notice.rs` as a source notice reference; it is deliberately not represented as a license file.
- FEX's 2,841 and DXMT's 394 unattributed rows remain file-level unknowns.
  Component mapping is not individual-file clearance. The three DXMT
  composite files have separate distribution decisions in the adjacent
  `DXMT-D3D9SHIM-*-DISTRIBUTION-DECISION.md` records.
