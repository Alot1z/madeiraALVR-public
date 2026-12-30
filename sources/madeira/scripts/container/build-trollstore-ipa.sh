#!/usr/bin/env bash
# Build a TrollStore-installable PhotoCraft IPA for iOS 15.5.
#
# Runs INSIDE madeira-trollstore-builder (storytold iOS toolchain + ldid).
# Mounts expected:
#   /work  = storytold checkout (repos/photocraft, ios/, artifacts/)
#   /fork  = madeira-trollstore checkout (this repository)
#
#   RUN_ID=... IOS_MIN=15.5 /fork/scripts/container/build-trollstore-ipa.sh
#
# Every phase is appended to <artifact>/build.log. The result is a fakesigned
# (ad-hoc, entitlements embedded) arm64 iOS executable zipped as Payload/, a
# manifest.json built from the artifact itself, and verify.json from the
# Mach-O/CodeDirectory reader in scripts/verify-trollstore-ipa.py.
set -euo pipefail

ROOT="${ROOT:-/work}"
FORK="${FORK:-/fork}"
IOS_MIN="${IOS_MIN:-15.5}"
SDK="${IOS_SDK:?IOS_SDK is not set in the builder image}"
FORCE="${FORCE:-0}"

SRC="$ROOT/repos/photocraft"
LIB="$ROOT/ios/build/trollstore-rust/aarch64-apple-ios/release/libphotocraft_ios.a"
BUILD="$ROOT/ios/build/photocraft-trollstore"
APP="$BUILD/PhotoCraft.app"
VERIFY="$FORK/scripts/verify-trollstore-ipa.py"

command -v clang >/dev/null || { echo "build: clang missing" >&2; exit 2; }
command -v ldid >/dev/null || { echo "build: ldid missing (use builder/Dockerfile)" >&2; exit 2; }
command -v python3 >/dev/null || { echo "build: python3 missing" >&2; exit 2; }
[[ -f "$SDK/usr/lib/libSystem.tbd" ]] || { echo "build: no SDK at $SDK" >&2; exit 2; }
[[ -f "$VERIFY" ]] || { echo "build: missing verifier $VERIFY" >&2; exit 2; }

PKG_VERSION="$(awk -F'"' '/^\[workspace.package\]/{f=1;next} f&&/^version/{print $2; exit}' "$SRC/Cargo.toml")"
PKG_VERSION="${PKG_VERSION:-0.0.0}"
COMMIT="$(git -C "$SRC" rev-parse HEAD)"
SHORT="${COMMIT:0:12}"
LABEL="${LABEL:-$PKG_VERSION-$SHORT-trollstore$IOS_MIN}"
OUT="$FORK/artifacts/ipa/$LABEL"
IPA="$OUT/PhotoCraft-TrollStore.ipa"
# The Storytold sideload IPA at the same commit; hashed at build time so
# manifest.json never points at an earlier file with the same path.
STORY_LABEL="$PKG_VERSION-$SHORT"
STORY_IPA="$ROOT/artifacts/ios/photocraft/$STORY_LABEL/PhotoCraft.ipa"
ENT="$BUILD/PhotoCraft.entitlements"

mkdir -p "$OUT" "$BUILD"
LOG="$OUT/build.log"
: > "$LOG"
exec > >(tee -a "$LOG") 2>&1

step() { printf '\n[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

step "TrollStore build: PhotoCraft $PKG_VERSION @ $COMMIT, target iOS $IOS_MIN"
step "  root=$ROOT fork=$FORK sdk=$SDK"
step "  clang=$(clang --version | head -1)"
step "  ldid=$(ldid 2>&1 | head -1)"
step "  python=$(python3 --version 2>&1)"

export SDKROOT="$SDK"
export IPHONEOS_DEPLOYMENT_TARGET="$IOS_MIN"
export IOS_MIN
export CARGO_TARGET_AARCH64_APPLE_IOS_LINKER="$ROOT/ios/builder/clang-ios.sh"
chmod +x "$ROOT/ios/builder/clang-ios.sh"

# --- 1. Rust static library ------------------------------------------------
NEED_BUILD=1
if [[ -f "$LIB" && "$FORCE" != "1" ]]; then
  if ! find "$SRC/apps/photocraft-ios" "$SRC/Cargo.toml" "$SRC/Cargo.lock" \
        -newer "$LIB" -print -quit | grep -q .; then
    NEED_BUILD=0
  fi
fi
if [[ "$NEED_BUILD" == "1" ]]; then
  step "cargo build -p photocraft-ios --release --target aarch64-apple-ios (deployment target $IOS_MIN)"
  ( cd "$SRC" && cargo build -p photocraft-ios --release --target aarch64-apple-ios \
      --target-dir "$ROOT/ios/build/trollstore-rust" )
else
  step "reusing $LIB (newer than sources; FORCE=1 to rebuild)"
fi
[[ -f "$LIB" ]] || { echo "build: cargo produced no $LIB" >&2; exit 1; }
step "  rust lib: $(stat -c%s "$LIB") bytes sha256=$(sha256sum "$LIB" | cut -d' ' -f1)"

# --- 2. Bundle -------------------------------------------------------------
rm -rf "$BUILD"
mkdir -p "$APP"

step "clang -target arm64-apple-ios$IOS_MIN -c main.c"
clang -target "arm64-apple-ios$IOS_MIN" -isysroot "$SDK" \
  -O2 -fobjc-arc -c "$ROOT/ios/apps/photocraft/main.c" -o "$BUILD/main.o"

step "link PhotoCraft with LLVM 18 ld64.lld (platform ios $IOS_MIN, ad-hoc)"
"$ROOT/ios/builder/clang-ios.sh" \
  -Wl,-adhoc_codesign \
  -o "$APP/PhotoCraft" \
  "$BUILD/main.o" "$LIB" \
  -L"$SDK/usr/lib" -F"$SDK/System/Library/Frameworks" \
  -framework UIKit \
  -framework Foundation \
  -framework CoreFoundation \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework CoreText \
  -framework Metal \
  -framework MetalKit \
  -framework IOSurface \
  -framework CoreVideo \
  -framework CoreMedia \
  -framework CoreServices \
  -framework ImageIO \
  -framework Security \
  -framework SystemConfiguration \
  -framework UniformTypeIdentifiers \
  -framework AudioToolbox \
  -framework AVFoundation \
  -framework CoreAudio \
  -framework CoreMotion \
  -lSystem -lobjc -lz -liconv -lc++

step "write Info.plist (MinimumOSVersion=$IOS_MIN)"
python3 - "$ROOT/ios/apps/photocraft/Info.plist" "$APP/Info.plist" "$IOS_MIN" <<'PY'
import plistlib, sys
src, dst, minimum = sys.argv[1:4]
with open(src, "rb") as f:
    info = plistlib.load(f)
info["MinimumOSVersion"] = minimum
with open(dst, "wb") as f:
    plistlib.dump(info, f, fmt=plistlib.FMT_XML)
PY

# get-task-allow is what a debugger (StikDebug / built-in JIT) needs to attach.
# TrollStore itself does not require it; it is embedded so the same artifact
# works for JIT debugging without a second signing pass.
step "write entitlements (get-task-allow for debugger/JIT attach)"
cat > "$ENT" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>get-task-allow</key>
	<true/>
</dict>
</plist>
PLIST

BUNDLE_ID="$(python3 -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))["CFBundleIdentifier"])' "$APP/Info.plist")"
step "ldid -S -Cadhoc -I$BUNDLE_ID PhotoCraft (fakesign)"
ldid -S"$ENT" -Cadhoc -I"$BUNDLE_ID" "$APP/PhotoCraft"
cp "$ENT" "$OUT/entitlements.plist"

step "ldid -e PhotoCraft (read back embedded entitlements)"
ldid -e "$APP/PhotoCraft" | tee "$OUT/entitlements.dump.plist"

# --- 3. Package ------------------------------------------------------------
step "zip Payload/PhotoCraft.app -> PhotoCraft-TrollStore.ipa"
rm -rf "$BUILD/Payload"
mkdir -p "$BUILD/Payload"
cp -R "$APP" "$BUILD/Payload/"
rm -f "$IPA"
( cd "$BUILD" && zip -qry "$IPA" Payload )

BYTES="$(stat -c%s "$IPA")"
SHA="$(sha256sum "$IPA" | cut -d' ' -f1)"
EXE_BYTES="$(stat -c%s "$APP/PhotoCraft")"
EXE_SHA="$(sha256sum "$APP/PhotoCraft" | cut -d' ' -f1)"
step "  ipa: $BYTES bytes sha256=$SHA"
step "  exe: $EXE_BYTES bytes sha256=$EXE_SHA"

# --- 4. Prove it from the artifact ---------------------------------------
step "verify-trollstore-ipa.py --target-ios $IOS_MIN"
python3 "$VERIFY" "$IPA" --target-ios "$IOS_MIN" --json | tee "$OUT/verify.json"

# --- 5. Manifest ----------------------------------------------------------
step "write manifest.json"
python3 - "$OUT" "$IPA" "$LABEL" "$IOS_MIN" "$PKG_VERSION" "$COMMIT" \
  "$LIB" "$ROOT/ios/apps/photocraft/Info.plist" "$EXE_BYTES" "$EXE_SHA" \
  "$STORY_LABEL" "$STORY_IPA" <<'PY'
import hashlib, json, os, subprocess, sys, datetime

(out, ipa, label, ios_min, pkg, commit, lib, plist_src, exe_bytes, exe_sha,
 story_label, story_ipa) = sys.argv[1:13]
with open(os.path.join(out, "verify.json")) as f:
    verify = json.load(f)
with open(os.path.join(out, "build.log"), "rb") as f:
    log_sha = hashlib.sha256(f.read()).hexdigest()

def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

manifest = {
    "schema": 1,
    "kind": "trollstore-ipa",
    "repo": "photocraft",
    "upstream": "https://github.com/storytold/photocraft",
    "fork": "https://github.com/Alot1z/madeira-trollstore",
    "package_version": pkg,
    "label": label,
    "commit": commit,
    "target": "aarch64-apple-ios",
    "target_device_ios": ios_min,
    "min_ios": verify["info"]["MinimumOSVersion"],
    "bundle_id": verify["info"]["CFBundleIdentifier"],
    "executable": verify["info"]["CFBundleExecutable"],
    "arch": "arm64",
    "signing": "ldid -S -Cadhoc (ad-hoc CodeDirectory + embedded get-task-allow)",
    "signer": "ProcursusTeam/ldid",
    "toolchain": {
        "clang": subprocess.check_output(["clang", "--version"]).decode().splitlines()[0],
        "linker": "LLVM 18 ld64.lld",
        "sdk": "iPhoneOS16.5.sdk",
        "ldid": (lambda p: (p.stdout + p.stderr).strip().splitlines()[0])(
            subprocess.run(["ldid"], capture_output=True, text=True)
        ),
    },
    "built_at": datetime.datetime.now(datetime.timezone.utc)
        .replace(microsecond=0).isoformat().replace("+00:00", "Z"),
    "derived_from": {
        "ipa": "storytold/artifacts/ios/photocraft/" + story_label + "/PhotoCraft.ipa",
        "present": os.path.isfile(story_ipa),
        "sha256": sha256(story_ipa) if os.path.isfile(story_ipa) else None,
        "relation": "same source commit; relinked with -platform_version ios "
                    + ios_min + " and re-signed for TrollStore",
    },
    "files": [
        {"name": "PhotoCraft-TrollStore.ipa", "bytes": os.path.getsize(ipa),
         "sha256": sha256(ipa)},
        {"name": "PhotoCraft.app/PhotoCraft", "bytes": int(exe_bytes),
         "sha256": exe_sha},
        {"name": "build.log", "bytes": os.path.getsize(os.path.join(out, "build.log")),
         "sha256": log_sha},
    ],
    "macho": verify["macho"],
    "signature": verify["signature"],
    "check_signature": verify["signature_check"],
    "checks": verify["checks"],
    "verified_by": "scripts/verify-trollstore-ipa.py (exit 0)",
    "device_tested": False,
    "trollstore_compatibility": verify["trollstore"],
    "log": "build.log",
    "verify": "verify.json",
}
with open(os.path.join(out, "manifest.json"), "w") as f:
    json.dump(manifest, f, indent=2)
    f.write("\n")
PY

step "done: $IPA"
ls -lh "$IPA" "$OUT/manifest.json" "$OUT/verify.json"

# --- 6. History -----------------------------------------------------------
# This is the last writer. Every log line exists by now, so the build.log
# entry is recomputed here and rewritten into the manifest: hashing it before
# the final `step` lines would record a size and sha256 that no longer match
# the file on disk.
step "append manifests/builds.ndjson"
mkdir -p "$FORK/manifests"
python3 - "$OUT/manifest.json" "$FORK/manifests/builds.ndjson" <<'PY'
import hashlib, json, os, sys
manifest_path, history_path = sys.argv[1:3]
with open(manifest_path) as f:
    m = json.load(f)

log_path = os.path.join(os.path.dirname(manifest_path), "build.log")
with open(log_path, "rb") as f:
    log_bytes = f.read()
for entry in m["files"]:
    if entry["name"] == "build.log":
        entry["bytes"] = len(log_bytes)
        entry["sha256"] = hashlib.sha256(log_bytes).hexdigest()
with open(manifest_path, "w") as f:
    json.dump(m, f, indent=2)
    f.write("\n")

exe = next(e for e in m["files"] if e["name"].endswith("/PhotoCraft"))
row = {
    "ts": m["built_at"],
    "repo": m["repo"],
    "kind": m["kind"],
    "label": m["label"],
    "min_ios": m["min_ios"],
    "target_device_ios": m["target_device_ios"],
    "arch": m["arch"],
    "bundle_id": m["bundle_id"],
    "ipa": f"artifacts/ipa/{m['label']}/PhotoCraft-TrollStore.ipa",
    "bytes": m["files"][0]["bytes"],
    "sha256": m["files"][0]["sha256"],
    "exit": 0,
    "verified": m["checks"],
    "derived_from": {
        "ipa": m["derived_from"]["ipa"],
        "sha256": m["derived_from"]["sha256"],
        "relation": m["derived_from"]["relation"],
    },
    "executable": {"name": "PhotoCraft", "bytes": exe["bytes"], "sha256": exe["sha256"]},
}
rows = []
if os.path.exists(history_path):
    with open(history_path) as f:
        rows = [json.loads(line) for line in f if line.strip()]
# One row per artifact label: the directory is overwritten by a rebuild, so an
# older row with the same label would point at a hash that no longer exists.
rows = [r for r in rows if r.get("label") != row["label"]]
rows.append(row)
with open(history_path, "w") as f:
    for r in rows:
        f.write(json.dumps(r, sort_keys=True) + "\n")
PY

