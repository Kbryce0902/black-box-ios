#!/bin/bash
set -euo pipefail
out=$1
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; data=json.load(sys.stdin)["devices"]; print(next(d["udid"] for os in sorted(data,reverse=True) if "iOS-27" in os for d in data[os] if d["name"].startswith("iPhone")))')
xcrun simctl list devices | grep "$device"
echo "Using iOS 27 simulator $device"
xcrun simctl boot "$device"
xcodebuild -quiet -project TheLibrary.xcodeproj -target TheLibrary -configuration Debug -sdk iphonesimulator ARCHS=arm64 ONLY_ACTIVE_ARCH=YES SYMROOT="$out/sim" OBJROOT="$out/simbuild" build
xcrun simctl bootstatus "$device" -b
id=com.kbryce.thelibrary
xcrun simctl install "$device" "$out/sim/Debug-iphonesimulator/TheLibrary.app"
dir="$(xcrun simctl get_app_container "$device" "$id" data)/Documents"
mkdir -p "$dir"
base64 -D -i Tests/Chapters.m4b.base64 -o "$dir/chapters.m4b"
python3 - "$dir/sample.wav" <<'PY'
import wave,sys,math,struct
with wave.open(sys.argv[1],'wb') as w:
    w.setparams((1,2,22050,0,"NONE","not compressed"))
    w.writeframes(b''.join(struct.pack('<h',int(1200*math.sin(2*math.pi*220*i/22050))) for i in range(22050))*40)
PY
run_check() {
  rm -f "$dir/verification.txt"
  xcrun simctl launch "$device" "$id" --library-test "$@" || return 1
  for i in {1..110}; do
    if test -e "$dir/verification.txt"; then break; fi
    sleep 1
  done
  xcrun simctl terminate "$device" "$id" || true
  cat "$dir/verification.txt" || return 1
  echo
  grep -q '^PASS' "$dir/verification.txt"
}
if run_check && run_check --resume; then
  echo "PASS · live LibriVox playback and relaunch"
else
  echo "::warning::Live check incomplete. Running local AVPlayer fixture."
  run_check --local
  run_check --resume
  echo "PASS · local audio playback and relaunch"
fi
run_check --chapters
run_check --resume
