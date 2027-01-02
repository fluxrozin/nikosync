#!/bin/bash
# Run resolve and then test from the project root.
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
  test)
    device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    for device in devices[runtime]:
        if ".iOS-" in runtime and device["name"] == "iPhone 17":
            print(device["udid"])
            sys.exit(0)
sys.exit("No available iPhone 17 Simulator")
')
    xcodebuild "${common[@]}" -disableAutomaticPackageResolution -configuration Debug \
      -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
      test
    ;;
  *)
    echo "Usage: bash scripts/ios.sh {resolve|test}" >&2
    exit 2
    ;;
esac
