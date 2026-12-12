#!/bin/bash
set -euo pipefail
ROOT="$PWD"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
xcodebuild -quiet -project TheLibrary.xcodeproj -target TheLibrary -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO SYMROOT="$out/products" OBJROOT="$out/build" build
mkdir "$out/Payload"
cp -R "$out/products/Release-iphoneos/TheLibrary.app" "$out/Payload/"
(cd "$out" && /usr/bin/zip -qry "$ROOT/TheLibrary-unsigned.ipa" Payload)
unzip -tq TheLibrary-unsigned.ipa
if test -f Tests/simulator.sh; then
  bash Tests/simulator.sh "$out"
fi
