#!/bin/sh
set -eu

echo "Developer directory:"
xcode-select -p

echo
echo "xcodebuild:"
if xcodebuild -version >/tmp/radiodj-xcodebuild-version.txt 2>/tmp/radiodj-xcodebuild-version.err; then
  cat /tmp/radiodj-xcodebuild-version.txt
else
  cat /tmp/radiodj-xcodebuild-version.err
  exit 1
fi

echo
echo "Available RadioDJ schemes:"
xcodebuild -list -project RadioDJ.xcodeproj

echo
echo "Available simulator devices:"
xcrun simctl list devices available
