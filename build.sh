#!/bin/zsh
# Build Device Check-In (Release), run the core tests, and install it in /Applications.
# Usage: ./build.sh            (build + test + install)
#        ./build.sh --no-install
set -e
cd "${0:A:h}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
echo "== Core tests"
Tests/run.sh
echo "== Building (Release)"
xcodebuild -scheme DeviceCheckIn -configuration Release -derivedDataPath build/DerivedData build -quiet
APP="build/DerivedData/Build/Products/Release/Device Check-In.app"
codesign --verify --deep "$APP" && echo "signature OK (signed to run on this Mac)"
if [[ "$1" != "--no-install" ]]; then
  if pgrep -xq "Device Check-In"; then echo "Quit Device Check-In first, then run this again."; exit 1; fi
  rm -rf "/Applications/Device Check-In.app"
  cp -R "$APP" /Applications/
  echo "Installed: /Applications/Device Check-In.app"
fi
