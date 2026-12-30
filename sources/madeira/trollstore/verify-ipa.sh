#!/usr/bin/env bash
# Report whether an IPA satisfies Madeira's TrollStore-side preconditions.
# Read-only: extracts metadata into a temp directory and deletes it.
#
#   ./trollstore/verify-ipa.sh Madeira.ipa [--json]
#
# Exit 0 = eligible (iOS >= 26, arm64, JIT helper present, get-task-allow seen)
# Exit 1 = not eligible (the reason is printed)
# Exit 2 = usage or unreadable IPA
set -euo pipefail

IPA="${1:-}"
JSON="${2:-}"
if [[ -z "$IPA" || ! -f "$IPA" ]]; then
  echo "usage: $0 <path/to/app.ipa> [--json]" >&2
  exit 2
fi

PY="$(command -v python3 || command -v python || true)"
UNZIP="$(command -v unzip || true)"
if [[ -z "$PY" || -z "$UNZIP" ]]; then
  echo "verify-ipa: needs python3 (or python) and unzip on PATH" >&2
  exit 2
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/madeira-ipa.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

INFO_ENTRY="$("$UNZIP" -Z1 "$IPA" | grep -E '^Payload/[^/]+\.app/Info\.plist$' | head -n 1 || true)"
if [[ -z "$INFO_ENTRY" ]]; then
  echo "verify-ipa: no Payload/*.app/Info.plist in $IPA" >&2
  exit 1
fi
APP_DIR="${INFO_ENTRY%/Info.plist}"
"$UNZIP" -p "$IPA" "$INFO_ENTRY" > "$TMP/Info.plist"

"$PY" - "$TMP/Info.plist" "$IPA" "$APP_DIR" "$TMP" "$JSON" <<'PY'
import json, plistlib, struct, subprocess, sys, zipfile, os

info_path, ipa, app_dir, tmp, json_flag = sys.argv[1:6]
with open(info_path, "rb") as f:
    info = plistlib.load(f)

bundle_id = info.get("CFBundleIdentifier", "")
minimum = str(info.get("MinimumOSVersion", "0"))
exe = info.get("CFBundleExecutable", "")
version = info.get("CFBundleShortVersionString", "")

def version_tuple(v):
    out = []
    for part in str(v).replace("-", ".").split("."):
        try:
            out.append(int(part))
        except ValueError:
            out.append(0)
    return tuple(out) or (0,)

def macho_arches(path):
    with open(path, "rb") as f:
        head = f.read(8)
    if len(head) < 8:
        return []
    magic = struct.unpack(">I", head[:4])[0]
    if magic in (0xCAFEBABE, 0xCAFEBABF):  # fat, big-endian
        n = struct.unpack(">I", head[4:8])[0]
        with open(path, "rb") as f:
            data = f.read(8 + n * 20)
        arches = []
        for i in range(n):
            cputype = struct.unpack(">i", data[8 + i * 20:12 + i * 20])[0] & 0xFFFFFFFF
            arches.append({0x0100000C: "arm64", 0x01000007: "x86_64", 0x0000000C: "armv7"}.get(cputype, hex(cputype)))
        return arches
    # thin: little-endian Mach-O magic 0xfeedfacf / 0xfeedface
    le = struct.unpack("<I", head[:4])[0]
    if le in (0xFEEDFACF, 0xFEEDFACE):
        cputype = struct.unpack("<I", head[4:8])[0]
        return [{0x0100000C: "arm64", 0x01000007: "x86_64", 0x0000000C: "armv7"}.get(cputype, hex(cputype))]
    return []

with zipfile.ZipFile(ipa) as z:
    names = z.namelist()
    helper = [n for n in names if n.startswith(app_dir + "/PlugIns/MadeiraJITHelper.appex/")]

executable_path = os.path.join(tmp, "main-executable")
arches = []
jtask = "unknown"
if exe:
    entry = f"{app_dir}/{exe}"
    try:
        with zipfile.ZipFile(ipa) as z, z.open(entry) as src, open(executable_path, "wb") as dst:
            dst.write(src.read())
        arches = macho_arches(executable_path)
        with open(executable_path, "rb") as f:
            jtask = "yes" if b"get-task-allow" in f.read() else "not found"
    except KeyError:
        arches = []
        jtask = "missing executable"

ok_min = version_tuple(minimum) >= (26,)
ok_arch = "arm64" in arches
ok_jit = jtask == "yes"
ok_helper = bool(helper)
eligible = ok_min and ok_arch and ok_helper and ok_jit

report = {
    "ipa": os.path.abspath(ipa),
    "bundle_id": bundle_id,
    "version": version,
    "minimum_ios": minimum,
    "bundle_executable": exe,
    "architectures": arches,
    "get_task_allow": jtask,
    "jit_helper_present": ok_helper,
    "checks": {
        "ios_26_or_later": ok_min,
        "arm64": ok_arch,
        "jit_helper": ok_helper,
        "get_task_allow": ok_jit,
    },
    "eligible_for_madeira_trollstore": eligible,
}

if json_flag == "--json":
    print(json.dumps(report, indent=2))
else:
    print(f"bundle:            {bundle_id} {version}")
    print(f"minimum iOS:       {minimum} ({'ok' if ok_min else 'too old; Madeira needs 26+'})")
    print(f"executable:        {exe}  arch={','.join(arches) or 'unknown'}")
    print(f"get-task-allow:    {jtask}")
    print(f"JIT helper:        {'present' if ok_helper else 'MISSING'}")
    print(f"eligible:          {'yes' if eligible else 'no'}")

sys.exit(0 if eligible else 1)
PY
