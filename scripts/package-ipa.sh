#!/usr/bin/env bash
set -euo pipefail
# Separate, unsigned device builds; no Apple certificates or credentials.
# Xcode 26 single-target Watch layout is an experimental candidate.
# Do not call this an installable or App Store-validated IPA.
phone="$1"
watch="$2"
output="$3"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload"
ditto "$phone" "$stage/Payload/AXIOM.app"
mkdir -p "$stage/Payload/AXIOM.app/PlugIns"
ditto "$watch" "$stage/Payload/AXIOM.app/PlugIns/AXIOMWatch.app"
python3 - "$stage/Payload/AXIOM.app" <<'PY'
import pathlib, plistlib, subprocess, sys
phone = pathlib.Path(sys.argv[1])
watch = phone / "PlugIns" / "AXIOMWatch.app"
def require(condition, message):
    if not condition:
        raise SystemExit(message)
def inspect(bundle, platform, expected_id):
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == expected_id, "Bundle identifier mismatch")
    require(info["CFBundlePackageType"] == "APPL", "Expected application bundle")
    require(platform in info["CFBundleSupportedPlatforms"], "Wrong device platform")
    require(info["MinimumOSVersion"] == "26.0", "Unexpected deployment target")
    require(info["CFBundleShortVersionString"] == "0.1.0", "Unexpected version")
    require(info["CFBundleVersion"] == "2", "Unexpected build number")
    exe = bundle / info["CFBundleExecutable"]
    require(exe.is_file(), "Missing executable")
    arch = subprocess.check_output(["xcrun", "lipo", "-archs", str(exe)], text=True).split()
    require(bool(set(arch) & ({"arm64"} if platform == "iPhoneOS" else {"arm64", "arm64_32"})), "Missing device architecture")
    build = subprocess.check_output(["xcrun", "vtool", "-show-build", str(exe)], text=True)
    require(("platform IOS" if platform == "iPhoneOS" else "platform WATCHOS") in build, "Incorrect Mach-O platform")
    require(not (bundle / "embedded.mobileprovision").exists(), "Unexpected provisioning profile")
    print(bundle.name, platform, arch)
    return info
p = inspect(phone, "iPhoneOS", "com.therealmaskeddeveloper.axiom")
w = inspect(watch, "WatchOS", "com.therealmaskeddeveloper.axiom.watchkitapp")
require(w.get("WKCompanionAppBundleIdentifier") == p["CFBundleIdentifier"], "Wrong companion identifier")
require(w.get("WKApplication") is True, "Missing WKApplication")
require(not (phone / "Watch").exists(), "Unexpected duplicate legacy Watch content")
PY
name="AXIOM-0.1.0-alpha.2-unsigned.ipa"
ditto -c -k --norsrc "$stage" "$output/$name"
python3 - "$output/$name" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    assert archive.testzip() is None
    names = set(archive.namelist())
    assert "Payload/AXIOM.app/Info.plist" in names
    assert "Payload/AXIOM.app/PlugIns/AXIOMWatch.app/Info.plist" in names
    assert all(n.startswith("Payload/") for n in names)
PY
(cd "$output" && shasum -a 256 "$name" > SHA256SUMS.txt)
