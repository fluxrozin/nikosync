#!/bin/bash
# Pin one released Xcode for CI and TestFlight, whatever the runner's default is.
set -euo pipefail
version=27.2
export DEVELOPER_DIR="/Applications/Xcode_$version.app/Contents/Developer"
info=$(xcodebuild -version)
echo "$info"
[[ "$(head -1 <<< "$info")" == "Xcode $version" ]]
for sdk in iphoneos iphonesimulator; do
  [[ "$(xcrun --sdk "$sdk" --show-sdk-version)" == "$version" ]]
done
echo "DEVELOPER_DIR=$DEVELOPER_DIR" >> "$GITHUB_ENV"
