#!/usr/bin/env python3
"""Prove a TrollStore IPA from the file on disk, with no Apple tooling.

    python scripts/verify-trollstore-ipa.py <ipa> [--target-ios 15.5] [--json]

Checks, in order:
  * one Payload/<Name>.app, zip integrity, no absolute or traversal entries
  * Info.plist parses; CFBundleExecutable names a file in the same app
  * that file is a thin arm64 MH_EXECUTE Mach-O for platform iOS
  * LC_BUILD_VERSION minos equals Info.plist MinimumOSVersion and is no newer
    than the target device
  * LC_CODE_SIGNATURE points at an embedded SuperBlob whose CodeDirectory is
    ad-hoc (CS_ADHOC), and every code-page SHA-256 in it matches the file
  * the embedded entitlements blob contains get-task-allow (debugger/JIT)
  * the build's minOS falls inside TrollStore's supported range

Exit 0 only when every check is true. Output is JSON; --json is accepted for
symmetry with the shell verifier, plain output prints a short report.
"""
import argparse
import hashlib
import json
import os
import plistlib
import struct
import sys
import zipfile

LC_VERSION_MIN_IPHONEOS = 0x25
LC_BUILD_VERSION = 0x32
LC_CODE_SIGNATURE = 0x1D
CPU_TYPE_ARM64 = 0x0100000C
MH_EXECUTE = 2
PLATFORM_IOS = 2

CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02
CSMAGIC_ENTITLEMENTS = 0xFADE7171
CSSLOT_CODEDIRECTORY = 0
CSSLOT_ENTITLEMENTS = 5
CS_ADHOC = 0x00000002

HASH_TYPES = {1: "sha1", 2: "sha256", 3: "sha256-truncated"}


def version_str(v):
    return f"{v >> 16}.{(v >> 8) & 0xFF}.{v & 0xFF}"


def version_tuple(v):
    out = []
    for part in str(v).split("."):
        try:
            out.append(int(part))
        except ValueError:
            out.append(0)
    while len(out) > 2 and out[-1] == 0:
        out.pop()
    return tuple(out) or (0,)


def parse_macho(data):
    if len(data) < 32:
        raise ValueError("shorter than a Mach-O 64 header")
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        raise ValueError("fat binary: expected a thin arm64 executable")
    if magic != 0xFEEDFACF:
        raise ValueError(f"not a Mach-O 64 image (magic 0x{magic:08x})")
    cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, _ = struct.unpack_from(
        "<iiIIIII", data, 4
    )
    out = {
        "magic": f"0x{magic:08x}",
        "cputype": cputype,
        "cpusubtype": cpusubtype,
        "filetype": filetype,
        "ncmds": ncmds,
        "flags": flags,
        "platform": None,
        "minos": None,
        "sdk": None,
        "code_signature": None,
    }
    off = 32
    end = 32 + sizeofcmds
    for _ in range(ncmds):
        if off + 8 > min(len(data), end):
            break
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmdsize < 8:
            break
        if cmd == LC_BUILD_VERSION and off + 24 <= len(data):
            platform, minos, sdk, _ntools = struct.unpack_from("<IIII", data, off + 8)
            out["platform"] = "iOS" if platform == PLATFORM_IOS else f"platform {platform}"
            out["minos"] = version_str(minos)
            out["sdk"] = version_str(sdk)
        elif cmd == LC_VERSION_MIN_IPHONEOS and off + 16 <= len(data):
            _v, minos, sdk = struct.unpack_from("<III", data, off + 8)
            out["platform"] = "iOS"
            out["minos"] = version_str(minos)
            out["sdk"] = version_str(sdk)
        elif cmd == LC_CODE_SIGNATURE and off + 16 <= len(data):
            dataoff, datasize = struct.unpack_from("<II", data, off + 8)
            out["code_signature"] = {"dataoff": dataoff, "datasize": datasize}
        off += cmdsize
    return out


def parse_signature(data, sig):
    start = sig["dataoff"]
    size = sig["datasize"]
    blob = data[start:start + size]
    if len(blob) != size:
        raise ValueError("LC_CODE_SIGNATURE extends past end of file")
    magic, length, count = struct.unpack_from(">III", blob, 0)
    if magic != CSMAGIC_EMBEDDED_SIGNATURE:
        raise ValueError(f"not an embedded signature SuperBlob (0x{magic:08x})")
    slots = {}
    for i in range(count):
        slot_type, slot_off = struct.unpack_from(">II", blob, 12 + i * 8)
        slots[slot_type] = slot_off

    cd_off = slots.get(CSSLOT_CODEDIRECTORY)
    if cd_off is None:
        raise ValueError("no CodeDirectory slot in the SuperBlob")
    (cd_magic,) = struct.unpack_from(">I", blob, cd_off)
    if cd_magic != CSMAGIC_CODEDIRECTORY:
        raise ValueError(f"bad CodeDirectory magic 0x{cd_magic:08x}")

    (_magic, _length, version, flags, hash_offset, ident_offset, n_special,
     n_code, code_limit) = struct.unpack_from(">IIIIIIIII", blob, cd_off)
    hash_size, hash_type, _platform, page_size_log2 = struct.unpack_from(
        ">BBBB", blob, cd_off + 36
    )
    # pageSize is log2(page bytes); 0 means a single, unbounded page.
    page_size = 0 if page_size_log2 == 0 else 1 << page_size_log2
    team_offset = 0
    if version >= 0x20200:
        (team_offset,) = struct.unpack_from(">I", blob, cd_off + 48)
    ident = blob[cd_off + ident_offset:].split(b"\0", 1)[0].decode("utf-8", "replace")
    team = ""
    if team_offset:
        team = blob[cd_off + team_offset:].split(b"\0", 1)[0].decode("utf-8", "replace")

    result = {
        "identifier": ident,
        "team_id": team,
        "version": version,
        "flags": flags,
        "adhoc": bool(flags & CS_ADHOC),
        "hash_type": HASH_TYPES.get(hash_type, f"type-{hash_type}"),
        "hash_size": hash_size,
        "page_size": page_size,
        "page_size_log2": page_size_log2,
        "code_limit": code_limit,
        "code_slots": n_code,
        "special_slots": n_special,
        "entitlements": {},
        "entitlements_present": False,
    }

    ent_off = slots.get(CSSLOT_ENTITLEMENTS)
    if ent_off is not None:
        (ent_magic, _ent_len) = struct.unpack_from(">II", blob, ent_off)
        if ent_magic == CSMAGIC_ENTITLEMENTS:
            payload = blob[ent_off + 8:]
            ent = load_entitlements(payload)
            result["entitlements"] = ent
            result["entitlements_present"] = True

    # Verify every code page hash against the CodeDirectory.
    algo = {1: hashlib.sha1, 2: hashlib.sha256, 3: hashlib.sha256}.get(hash_type)
    checked = 0
    bad = []
    if algo is not None and page_size > 0 and hash_offset + n_code * hash_size <= _length:
        for i in range(n_code):
            page = data[i * page_size:min((i + 1) * page_size, code_limit)]
            digest = algo(page).digest()[:hash_size]
            stored = blob[cd_off + hash_offset + i * hash_size:
                          cd_off + hash_offset + (i + 1) * hash_size]
            checked += 1
            if digest != stored:
                bad.append(i)
    result["_code_pages_checked"] = checked
    result["_code_pages_bad"] = bad
    result["_blob"] = blob
    result["_cd_off"] = cd_off
    return result


def load_entitlements(payload):
    """Codesign entitlements are XML, XML followed by a DER blob, or binary."""
    errors = []
    try:
        return plistlib.loads(payload)
    except Exception as exc:  # noqa: BLE001 - try the next framing
        errors.append(str(exc))
    end = payload.find(b"</plist>")
    if end >= 0:
        try:
            return plistlib.loads(payload[:end + len(b"</plist>")])
        except Exception as exc:  # noqa: BLE001
            errors.append(str(exc))
    start = payload.find(b"bplist00")
    if start >= 0:
        try:
            return plistlib.loads(payload[start:])
        except Exception as exc:  # noqa: BLE001
            errors.append(str(exc))
    return {"_parse_error": "; ".join(errors) or "no plist framing found"}


def info_plist_slot(data, blob, cd_off, cd, info_bytes):
    """Special slot 1 is the Info.plist; report whether ldid filled it."""
    if cd["special_slots"] < 1 or cd["hash_size"] not in (20, 32):
        return "absent"
    algo = hashlib.sha256 if cd["hash_size"] == 32 else hashlib.sha1
    stored = blob[cd_off + cd["_hash_offset"] - cd["hash_size"]:
                  cd_off + cd["_hash_offset"]]
    if stored == b"\0" * cd["hash_size"]:
        return "zeroed (executable-only signature; TrollStore re-signs the bundle)"
    return "match" if algo(info_bytes).digest()[:cd["hash_size"]] == stored else "mismatch"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("ipa")
    ap.add_argument("--target-ios", default="15.5",
                    help="device iOS version the build must install on")
    ap.add_argument("--json", action="store_true", help="accepted; output is JSON")
    args = ap.parse_args(argv)

    path = os.path.abspath(args.ipa)
    if not os.path.isfile(path):
        print(f"verify-trollstore-ipa: missing {path}", file=sys.stderr)
        return 2

    report = {"ipa": path, "bytes": os.path.getsize(path), "target_ios": args.target_ios}
    with open(path, "rb") as f:
        sha = hashlib.sha256()
        for chunk in iter(lambda: f.read(1 << 20), b""):
            sha.update(chunk)
    report["sha256"] = sha.hexdigest()

    checks = {}
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        bad_zip = z.testzip()
        checks["zip_intact"] = bad_zip is None
        checks["no_traversal"] = all(
            not n.startswith("/") and ".." not in n.split("/") for n in names
        )
        plists = [n for n in names if n.count("/") == 2 and n.startswith("Payload/")
                  and n.endswith(".app/Info.plist")]
        checks["one_app_bundle"] = len(plists) == 1
        if len(plists) != 1:
            report["checks"] = checks
            print(json.dumps(report, indent=2))
            return 1
        info_bytes = z.read(plists[0])
        info = plistlib.loads(info_bytes)
        app_dir = plists[0].rsplit("/", 1)[0]
        exe_name = info.get("CFBundleExecutable", "")
        exe_entry = f"{app_dir}/{exe_name}"
        checks["bundle_executable_present"] = exe_entry in names
        files = [n for n in names if not n.endswith("/")]
        report["archive"] = {"app": app_dir, "files": files}

    report["info"] = {
        k: info.get(k)
        for k in ("CFBundleIdentifier", "CFBundleExecutable",
                  "CFBundleShortVersionString", "CFBundleVersion",
                  "MinimumOSVersion", "CFBundlePackageType")
    }
    checks["plist_parses"] = True

    if not checks["bundle_executable_present"]:
        report["checks"] = checks
        print(json.dumps(report, indent=2))
        return 1

    with zipfile.ZipFile(path) as z:
        exe = z.read(exe_entry)

    macho = parse_macho(exe)
    report["macho"] = {
        k: macho[k] for k in ("cputype", "filetype", "platform", "minos", "sdk")
    }
    checks["arm64"] = macho["cputype"] == CPU_TYPE_ARM64
    checks["mh_execute"] = macho["filetype"] == MH_EXECUTE
    checks["ios_platform"] = macho["platform"] == "iOS"
    checks["min_os_present"] = macho["minos"] is not None
    plist_min = str(info.get("MinimumOSVersion", "0"))
    checks["plist_min_os_matches_macho"] = (
        macho["minos"] is not None
        and version_tuple(plist_min) == version_tuple(macho["minos"])
    )
    target = version_tuple(args.target_ios)
    checks["min_os_within_target"] = (
        macho["minos"] is not None and version_tuple(macho["minos"]) <= target
    )

    signature = {}
    sig_check = {}
    if macho["code_signature"]:
        try:
            sig = parse_signature(exe, macho["code_signature"])
            blob = sig.pop("_blob")
            cd_off = sig.pop("_cd_off")
            checked = sig.pop("_code_pages_checked")
            bad = sig.pop("_code_pages_bad")
            sig["_hash_offset"] = struct.unpack_from(">I", blob, cd_off + 16)[0]
            checks["code_signature_present"] = True
            checks["adhoc"] = sig["adhoc"]
            checks["code_hashes_valid"] = (
                checked == sig["code_slots"] and not bad and checked > 0
            )
            ent = sig.get("entitlements") or {}
            checks["entitlements_get_task_allow"] = bool(
                ent.get("get-task-allow") or ent.get("com.apple.security.get-task-allow")
            )
            sig_check = {
                "code_pages_checked": checked,
                "code_pages_total": sig["code_slots"],
                "code_pages_bad": bad,
                "info_plist_slot": info_plist_slot(
                    exe, blob, cd_off, sig, info_bytes
                ),
                "signature_bytes": macho["code_signature"]["datasize"],
            }
            sig.pop("_hash_offset", None)
            signature = sig
        except Exception as exc:  # noqa: BLE001 - a failed proof is a failed check
            report["signature_error"] = str(exc)
            checks["code_signature_present"] = False
            checks["entitlements_get_task_allow"] = False
    else:
        checks["code_signature_present"] = False
        checks["entitlements_get_task_allow"] = False

    report["signature"] = signature
    report["signature_check"] = sig_check

    # TrollStore's CoreTrust bug covers 14.0 -> 17.0 (16.6.1, 16.7 RC, 17.0).
    minos = macho["minos"] or "0"
    v = version_tuple(minos)
    trollstore_range = (14, 0) <= v <= (17, 0)
    report["trollstore"] = {
        "supported_ios": "14.0 - 17.0 (14.0b2-16.6.1, 16.7 RC, 17.0; arm64e devices)",
        "eligible_build": trollstore_range,
        "requires_arm64e_device": True,
        "target_device_ios": args.target_ios,
        "note": "arm64 slice runs on arm64e devices; the installer is provided by TrollStore, not this IPA",
    }
    checks["trollstore_min_os_range"] = trollstore_range

    report["checks"] = checks
    report["ok"] = all(checks.values())
    print(json.dumps(report, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
