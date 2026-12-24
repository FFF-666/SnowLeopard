#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

app="${BUILD_DIR:-build}/雪豹.app"
contents="$app/Contents"
res="$contents/Resources"
obj_dir="${BUILD_DIR:-build}/obj"
mkdir -p "$contents/MacOS" "$res" "$obj_dir"

cp Info.plist "$contents/"

if [ ! -f SnowLeopard.png ] || [ ! -f LeopardMark.png ] || [ make_icon.swift -nt SnowLeopard.png ]; then
  swift make_icon.swift .
fi

cp LeopardMark.png "$res/LeopardMark.png"
cp LICENSE "$res/LICENSE.txt"

if [ ! -f "$res/SnowLeopard.icns" ] || [ ! -f "$res/LeopardIcon.png" ] || [ SnowLeopard.png -nt "$res/SnowLeopard.icns" ]; then
  temp=$(mktemp -d)
  icons="$temp/SnowLeopard.iconset"
  mkdir -p "$icons"
  for n in 16 32 128 256 512; do
    sips -z "$n" "$n" SnowLeopard.png --out "$icons/icon_${n}x${n}.png" >/dev/null
    sips -z "$((2*n))" "$((2*n))" SnowLeopard.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
  done
  iconutil -c icns "$icons" -o "$res/SnowLeopard.icns"
  cp "$icons/icon_256x256.png" "$res/LeopardIcon.png"
  rm -rf "$temp"
fi

clang -target arm64-apple-macosx14.0 -O2 -Wall -Wextra -c SCSIEngine.c -o "$obj_dir/SCSIEngine.o"
swiftc -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library \
  -import-objc-header Bridging.h \
  "${@}" \
  Model.swift Theme.swift Interface.swift "$obj_dir/SCSIEngine.o" \
  -framework IOKit -framework CoreFoundation -framework DiskArbitration \
  -o "$contents/MacOS/SnowLeopard"

codesign --force --sign - "$app"
echo "Built $app successfully."
