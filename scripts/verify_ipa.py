"""Check an iPhone IPA on macOS or Linux without extracting it.

python3 scripts/verify_ipa.py [--signed] path/to/NikoSync.ipa
"""
import argparse
import plistlib
from pathlib import Path
from zipfile import ZipFile

APP = "Payload/NikoSync.app/"
SOURCE = Path(__file__).resolve().parents[1] / "NikoSync"


def verify(path, signed=False):
    with ZipFile(path) as ipa:
        files = ipa.namelist()
        if ipa.testzip() or len(files) != len(set(files)):
            raise ValueError("Corrupt or duplicate archive entries")
        banned = [".xctest", ".cube", "sentry", "openzcine"]
        if not signed:
            banned += ["_codesignature", ".mobileprovision"]
        for name in files:
            # An App Store export also carries symbol files beside Payload.
            inside = name == "Payload/" or name.startswith(APP) or signed and name.startswith("Symbols/")
            if not inside or ".." in Path(name).parts:
                raise ValueError(f"Unexpected archive path: {name}")
            if any(part in name.lower() for part in banned):
                raise ValueError(f"Unexpected resource: {name}")
        if signed:
            for name in ["_CodeSignature/CodeResources", "embedded.mobileprovision"]:
                if APP + name not in files:
                    raise ValueError(f"Missing {name}")

        info = plistlib.loads(ipa.read(APP + "Info.plist"))
        expected = {
            "CFBundleIdentifier": "com.nikosync.app",
            "CFBundleExecutable": "NikoSync",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "UIDeviceFamily": [1],
            "MinimumOSVersion": "17.0",
            "ITSAppUsesNonExemptEncryption": False,
        }
        for key, value in expected.items():
            if info.get(key) != value:
                raise ValueError(f"{key}: {info.get(key)!r}, expected {value!r}")
        sdk = info.get("DTSDKName", "")
        if not sdk.startswith("iphoneos") or int(sdk.removeprefix("iphoneos").split(".")[0]) < 27:
            raise ValueError(f"Built with {sdk or 'an unknown SDK'}, expected iOS 27 or later")
        if {key for key in info if key.endswith("UsageDescription")} != {"NSLocalNetworkUsageDescription"}:
            raise ValueError("Only local network access is expected")
        if not info["NSLocalNetworkUsageDescription"].strip() or info.get("NSBonjourServices") != ["_ptp._tcp"]:
            raise ValueError("Missing local network description or unexpected Bonjour services")
        binary = ipa.getinfo(APP + "NikoSync")
        if not binary.external_attr >> 16 & 0o111 or not binary.file_size:
            raise ValueError("Missing executable or execute permission")
        for name in ["LICENSE", "NOTICE"]:
            relative = "ThirdPartyNotices/OpenCine/" + name
            if ipa.read(APP + relative) != (SOURCE / relative).read_bytes():
                raise ValueError(f"Incorrect {name}")
        # Xcode may rewrite the manifest as a binary plist, so compare the values.
        privacy = "PrivacyInfo.xcprivacy"
        if APP + privacy not in files:
            raise ValueError(f"Missing {privacy}")
        if plistlib.loads(ipa.read(APP + privacy)) != plistlib.loads((SOURCE / privacy).read_bytes()):
            raise ValueError(f"Incorrect {privacy}")
        print(info["CFBundleIdentifier"], info["CFBundleShortVersionString"], "build", info["CFBundleVersion"], sdk)
        print(*files, sep="\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--signed", action="store_true", help="expect an App Store signature and profile")
    parser.add_argument("ipa")
    arguments = parser.parse_args()
    verify(arguments.ipa, arguments.signed)
