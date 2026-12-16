#!/bin/bash
set -euo pipefail
out=$1
phase=$2
mkdir -p "$out"
if [[ "$phase" == "build" ]]; then
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; data=json.load(sys.stdin)["devices"]; print(next(d["udid"] for os in sorted(data,reverse=True) if "iOS-27" in os for d in data[os] if d["name"] == "iPhone 18 Pro Max"))')
xcrun simctl list devices | grep "$device"
echo "Using iPhone simulator $device"
echo "$device" > "$out/device"
xcodebuild -quiet -project TheLibrary.xcodeproj -target TheLibrary -configuration Debug -sdk iphonesimulator ARCHS=arm64 ONLY_ACTIVE_ARCH=YES SYMROOT="$out/sim" OBJROOT="$out/simbuild" build
exit 0
fi
device=$(cat "$out/device")
if [[ "$phase" == "boot" ]]; then
  xcrun simctl bootstatus "$device" -b
  exit 0
fi
id=com.kbryce.thelibrary
if [[ "$phase" == "install" ]]; then
  xcrun simctl install "$device" "$out/sim/Debug-iphonesimulator/TheLibrary.app"
fi
dir="$(xcrun simctl get_app_container "$device" "$id" data)/Documents"
if [[ "$phase" == "install" ]]; then
mkdir -p "$dir"
base64 -D -i Tests/Chapters.m4b.base64 -o "$dir/chapters.m4b"
python3 - "$dir/sample.wav" <<'PY'
import wave,sys,math,struct
with wave.open(sys.argv[1],'wb') as w:
    w.setparams((1,2,22050,0,"NONE","not compressed"))
    w.writeframes(b''.join(struct.pack('<h',int(1200*math.sin(2*math.pi*220*i/22050))) for i in range(22050))*40)
PY
exit 0
fi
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
if [[ "$phase" == "appearance" ]]; then
  screens() {
  rm -f "$dir/verification.txt" "$dir/next-screen"
  xcrun simctl launch "$device" "$id" "$1" "$2"
  for style in "$3" "$4"; do
    for i in {1..45}; do
      if grep -qs "^$style" "$dir/verification.txt"; then break; fi
      sleep 1
    done
    grep -q "^$style" "$dir/verification.txt"
    mkdir -p Screens
    xcrun simctl io "$device" screenshot "Screens/$style.png"
    touch "$dir/next-screen"
  done
  xcrun simctl terminate "$device" "$id" || true
  }
  screens --library-test --appearance-test light dark
  screens --provider-test --search-screens results settings
elif [[ "$phase" == "metadata" ]]; then
  mkdir -p Screens
  python3 - "$dir" <<'PY'
import pathlib,sys,json
base=pathlib.Path(sys.argv[1]).parent/'Library'/'Application Support'
base.mkdir(parents=True,exist_ok=True)
rows=[('Project Hail Mary [B08G9PRS1K]','Andy Weir'),('The Enemy [B0036IN93I]','Charlie Higson'),('The Lightning Thief','Rick Riordan'),('Gone [B01M9C78A2]','Michael Grant')]
data=[dict(book=dict(id='test-'+str(i),title=t,author=a,source='Knaben',narrator='',format='M4B',size='',tracks=[])) for i,(t,a) in enumerate(rows)]
(base/'bookmarks.json').write_text(json.dumps(data))
PY
  rm -f "$dir/verification.txt" "$dir"/snap-*
  xcrun simctl launch "$device" "$id" --metadata-test
  for t in {1..145}; do
    if grep -qs '^MIGRATED' "$dir/verification.txt"; then break; fi
    if grep -qs '^FAIL' "$dir/verification.txt"; then cat "$dir/verification.txt"; exit 1; fi
    sleep 1
  done
  grep '^MIGRATED' "$dir/verification.txt"
  echo
  xcrun simctl terminate "$device" "$id"
  rm -f "$dir/verification.txt"
  xcrun simctl launch "$device" "$id" --metadata-test --reopen-covers
  for tag in grid details list editor PASS; do
    for t in {1..145}; do
      if grep -qs "^$tag" "$dir/verification.txt"; then break; fi
      if grep -qs '^FAIL' "$dir/verification.txt"; then cat "$dir/verification.txt"; exit 1; fi
      sleep 1
    done
    grep -q "^$tag" "$dir/verification.txt"
    if [[ "$tag" != PASS ]]; then
      xcrun simctl io "$device" screenshot "Screens/$tag.png"
      touch "$dir/snap-$tag"
    fi
  done
  cat "$dir/verification.txt"
  echo
  xcrun simctl terminate "$device" "$id" || true
elif [[ "$phase" == "chapters" ]]; then
  run_check --background-audio
  run_check --collection
  run_check --chapters
  run_check --resume
elif run_check && run_check --resume; then
  echo "PASS · live LibriVox playback and relaunch"
else
  echo "::warning::Live check incomplete. Running local AVPlayer fixture."
  run_check --local
  run_check --resume
  echo "PASS · local audio playback and relaunch"
fi
