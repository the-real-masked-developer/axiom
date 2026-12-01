"""Derive a diagnostic phone-only IPA from the verified unsigned alpha.2.

Never remove content from a signed input. Preserve the phone binary and
all other archive entries exactly (uncompressed bytes). No signing occurs.
"""
import copy
import hashlib
from pathlib import Path
import plistlib
import sys
import zipfile

SOURCE_SHA256 = "ffcd1eac5f66722501a5a00563a7da6f679d0561dee1584bc300b232bcd9e4b8"
WATCH = "Payload/AXIOM.app/PlugIns/AXIOMWatch.app/"
PHONE = "Payload/AXIOM.app/"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def derive(source: Path, output: Path):
    require(hashlib.sha256(source.read_bytes()).hexdigest() == SOURCE_SHA256,
            "Unexpected source release digest")
    require(not output.exists(), "Output already exists")
    with zipfile.ZipFile(source) as src:
        entries = src.infolist()
        names = [entry.filename for entry in entries]
        require(len(names) == len(set(names)), "Duplicate ZIP entries")
        require(src.testzip() is None, "Invalid source ZIP")
        require(WATCH + "Info.plist" in names, "Expected companion missing")
        require(all(name.startswith("Payload/") and ".." not in name.split("/")
                    and not name.startswith("/") for name in names), "Unexpected archive layout")
        require(not any(name.endswith("embedded.mobileprovision") or
                        "/_CodeSignature/" in name for name in names),
                "Refusing to modify a provisioned or signed bundle")
        p = plistlib.loads(src.read(PHONE + "Info.plist"))
        w = plistlib.loads(src.read(WATCH + "Info.plist"))
        require(p["CFBundleIdentifier"] == "com.therealmaskeddeveloper.axiom", "Unexpected phone identifier")
        require(w["WKCompanionAppBundleIdentifier"] == p["CFBundleIdentifier"], "Companion mismatch")
        require("iPhoneOS" in p["CFBundleSupportedPlatforms"], "Not an iPhone build")
        require(PHONE + p["CFBundleExecutable"] in names, "Missing phone executable")
        keep = [entry for entry in entries if not (
            entry.filename.startswith(WATCH) or entry.filename == WATCH.rstrip("/")
            or entry.filename == PHONE + "PlugIns/"
        )]
        require(not any(entry.filename.startswith(PHONE + "PlugIns/")
                        or entry.filename.startswith(PHONE + "Watch/") for entry in keep),
                "Unexpected remaining embedded apps")
        with zipfile.ZipFile(output, "x") as dst:
            for entry in keep:
                dst.writestr(copy.copy(entry), src.read(entry.filename))
        with zipfile.ZipFile(output) as dst:
            require(dst.testzip() is None, "Invalid output ZIP")
            require(dst.namelist() == [entry.filename for entry in keep], "Unexpected output contents")
            for entry in keep:
                require(dst.read(entry.filename) == src.read(entry.filename),
                        "Phone payload changed")
    print("Verified diagnostic IPA: only companion removed, phone bytes unchanged.")


if __name__ == "__main__":
    derive(Path(sys.argv[1]), Path(sys.argv[2]))
