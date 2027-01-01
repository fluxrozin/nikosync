"""Check the unsigned M0-1 iPhone artifact on macOS or Linux without extracting it."""
import plistlib
import sys
from pathlib import Path
from zipfile import ZipFile

APP = "Payload/NikoSync.app/"


def verify(path):
    with ZipFile(path) as ipa:
        files = ipa.namelist()
        if ipa.testzip() or len(files) != len(set(files)):
            raise ValueError("Corrupt or duplicate archive entries")
        for name in files:
            if name != "Payload/" and not name.startswith(APP) or ".." in Path(name).parts:
                raise ValueError(f"Unexpected archive path: {name}")
            if any(part in name.lower() for part in (
                "_codesignature", ".mobileprovision", ".xctest", ".cube", "sentry", "openzcine"
            )):
                raise ValueError(f"Unexpected resource: {name}")

        info = plistlib.loads(ipa.read(APP + "Info.plist"))
        expected = {
            "CFBundleIdentifier": "com.fluxrozin.nikosync",
            "CFBundleExecutable": "NikoSync",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "UIDeviceFamily": [1],
        }
        for key, value in expected.items():
            if info.get(key) != value:
                raise ValueError(f"{key}: {info.get(key)!r}, expected {value!r}")
        if any(key.endswith("UsageDescription") for key in info):
            raise ValueError("Offline diagnostics should not request protected resources")
        binary = ipa.getinfo(APP + "NikoSync")
        if not binary.external_attr >> 16 & 0o111 or not binary.file_size:
            raise ValueError("Missing executable or execute permission")
        for name in ["LICENSE", "NOTICE"]:
            relative = "ThirdPartyNotices/OpenCine/" + name
            if ipa.read(APP + relative) != (Path(__file__).resolve().parents[1] / "NikoSync" / relative).read_bytes():
                raise ValueError(f"Incorrect {name}")
        print(info["CFBundleIdentifier"], info["CFBundleShortVersionString"], "build", info["CFBundleVersion"])
        print(*files, sep="\n")


if __name__ == "__main__":
    verify(sys.argv[1])
