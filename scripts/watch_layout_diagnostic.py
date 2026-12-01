"""Relocate only the companion in the exact unsigned alpha.2 IPA.

Experimental signer compatibility variant, not Apple distribution validation.
Never apply to a signed IPA or change identifiers, executables or plists.
"""
import copy
import hashlib
from pathlib import Path
import plistlib
import sys
import zipfile

SOURCE_SHA256 = "ffcd1eac5f66722501a5a00563a7da6f679d0561dee1584bc300b232bcd9e4b8"
PHONE = "Payload/AXIOM.app/"
OLD = PHONE + "PlugIns/AXIOMWatch.app"
NEW = PHONE + "Watch/AXIOMWatch.app"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def derive(source: Path, output: Path):
    require(hashlib.sha256(source.read_bytes()).hexdigest() == SOURCE_SHA256,
            "Unexpected original IPA digest")
    require(not output.exists(), "Output already exists")
    with zipfile.ZipFile(source) as src:
        entries = src.infolist()
        names = [entry.filename for entry in entries]
        require(len(names) == len(set(names)), "Duplicate ZIP entries")
        require(src.testzip() is None, "Invalid source ZIP")
        require(all(name.startswith("Payload/") and ".." not in name.split("/")
                    and not name.startswith("/") for name in names), "Unexpected archive layout")
        require(not any(name.endswith("embedded.mobileprovision") or "/_CodeSignature/" in name
                        for name in names), "Refusing signed or provisioned input")
        require(not any(name.startswith(PHONE + "Watch/") or name == PHONE + "Watch"
                        for name in names), "Watch directory already exists")
        require(OLD + "/Info.plist" in names, "Missing companion")
        p = plistlib.loads(src.read(PHONE + "Info.plist"))
        w = plistlib.loads(src.read(OLD + "/Info.plist"))
        require(p["CFBundleIdentifier"] == "com.therealmaskeddeveloper.axiom", "Unexpected phone identifier")
        require(w["WKCompanionAppBundleIdentifier"] == p["CFBundleIdentifier"], "Companion identifier mismatch")
        require(w["CFBundleIdentifier"] == p["CFBundleIdentifier"] + ".watchkitapp", "Unexpected Watch identifier")
        require("iPhoneOS" in p["CFBundleSupportedPlatforms"], "Wrong phone platform")
        require("WatchOS" in w["CFBundleSupportedPlatforms"], "Wrong Watch platform")
        require(PHONE + p["CFBundleExecutable"] in names and
                OLD + "/" + w["CFBundleExecutable"] in names, "Missing executable")

        def mapped(name):
            if name in (PHONE + "PlugIns", PHONE + "PlugIns/"):
                return name.replace("PlugIns", "Watch")
            if name == OLD or name.startswith(OLD + "/"):
                return NEW + name[len(OLD):]
            require(not name.startswith(PHONE + "PlugIns/"), "Unexpected additional plugin")
            return name

        destinations = [mapped(name) for name in names]
        require(len(destinations) == len(set(destinations)), "Destination collision")
        with zipfile.ZipFile(output, "x") as dst:
            for entry, name in zip(entries, destinations):
                item = copy.copy(entry)
                item.filename = name
                dst.writestr(item, src.read(entry.filename))
        with zipfile.ZipFile(output) as dst:
            require(dst.testzip() is None, "Invalid output ZIP")
            require(dst.namelist() == destinations, "Unexpected output contents")
            for before, after in zip(names, destinations):
                require(src.read(before) == dst.read(after), "Payload bytes changed")
            require(NEW + "/Info.plist" in destinations, "Watch app not relocated")
    print("Verified: companion relocated; every original payload byte preserved.")


if __name__ == "__main__":
    derive(Path(sys.argv[1]), Path(sys.argv[2]))
