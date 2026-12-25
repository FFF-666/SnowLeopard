#!/bin/sh
set -eu
cd "$(dirname "$0")"

VERSION=${VERSION:-1.2.1}
OUT_DIR="/tmp/sl-release-$VERSION"
mkdir -p build assets "$OUT_DIR"

if [ -f /tmp/win-icons/snowleopard.ico ] && [ ! -f assets/snowleopard.ico ]; then
  cp /tmp/win-icons/snowleopard.ico assets/snowleopard.ico
fi
if [ ! -f assets/ui/icon.png ]; then
  sips -z 128 128 ../SnowLeopard.png --out assets/ui/icon.png >/dev/null
fi

echo "== 1/4 Go tests (host)"
go test -v ./...

echo "== 2/4 Cross-compile Windows x64"
GOOS=windows GOARCH=amd64 go vet -unsafeptr=false ./...
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -H=windowsgui" -o build/SnowLeopard.exe .

echo "== 3/4 Package portable ZIP"
PORTABLE="$OUT_DIR/SnowLeopard-$VERSION-windows-x64.zip"
rm -f "$PORTABLE"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/SnowLeopard"
cp build/SnowLeopard.exe assets/snowleopard.ico "$STAGE/SnowLeopard/"
cp ../LICENSE "$STAGE/SnowLeopard/LICENSE.txt"
(cd "$STAGE" && zip -rq "$PORTABLE" SnowLeopard)

echo "== 4/4 Build NSIS installer"
SETUP="$OUT_DIR/SnowLeopard-$VERSION-windows-x64-setup.exe"
rm -f "$SETUP"
makensis -DOUT_FILE="$SETUP" installer.nsi
ls -lh "$PORTABLE" "$SETUP"
