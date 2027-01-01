#!/bin/bash
# Run resolve, package and test from the project root, in that order.
set -euo pipefail
out="$PWD/build"
project=NikoSync.xcodeproj
lock="$project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
common=(-project "$project" -scheme NikoSync -derivedDataPath "$out/DerivedData"
        -clonedSourcePackagesDirPath "$out/packages")
case "${1:-}" in
  resolve)
    echo "Runner: ${ImageOS:-local} ${ImageVersion:-unknown}"
    sw_vers
    xcodebuild -version
    xcrun swift --version
    xcrun --sdk iphoneos --show-sdk-version
    revision=$(plutil -extract pins.0.state.revision raw -o - "$lock")
    xcodebuild "${common[@]}" -resolvePackageDependencies
    checkout="$out/packages/checkouts/OpenCine"
    actual=$(git -C "$checkout" rev-parse HEAD)
    echo "Resolved OpenCine: $actual"
    [[ "$actual" == "$revision" ]]
    grep -Fq "$actual" NikoSync/NikonAdapter.swift
    for file in LICENSE NOTICE; do
      cmp "$checkout/$file" "NikoSync/ThirdPartyNotices/OpenCine/$file"
    done
    ;;
  package)
    xcodebuild "${common[@]}" -disableAutomaticPackageResolution -configuration Release \
      -destination 'generic/platform=iOS' -quiet CODE_SIGNING_ALLOWED=NO \
      CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" build
    app="$out/DerivedData/Build/Products/Release-iphoneos/NikoSync.app"
    if codesign -d "$app" 2>/dev/null; then
      echo 'Unexpected signature on device build' >&2
      exit 1
    fi
    xcrun vtool -show-build "$app/NikoSync"
    otool -L "$app/NikoSync"
    stage=$(mktemp -d)
    trap 'rm -rf "$stage"' EXIT
    mkdir "$stage/Payload"
    ditto --norsrc "$app" "$stage/Payload/NikoSync.app"
    (cd "$stage" && zip -qry NikoSync-unsigned.ipa Payload)
    ipa="$out/NikoSync-unsigned.ipa"
    mv "$stage/NikoSync-unsigned.ipa" "$ipa"
    python3 scripts/verify_ipa.py "$ipa"
    shasum -a 256 "$ipa"
    ;;
  test)
    device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    for device in devices[runtime]:
        if ".iOS-" in runtime and device["name"].startswith("iPhone"):
            print(device["udid"])
            sys.exit(0)
sys.exit("No available iPhone Simulator")
')
    xcodebuild "${common[@]}" -disableAutomaticPackageResolution -configuration Debug \
      -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
      test
    ;;
  *)
    echo "Usage: bash scripts/ios.sh {resolve|package|test}" >&2
    exit 2
    ;;
esac
