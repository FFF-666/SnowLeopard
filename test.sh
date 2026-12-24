#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
clang -target arm64-apple-macosx14.0 -O2 -Wall -Wextra -c SCSIEngine.c -o "$out/SCSIEngine.o"
swiftc -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library -DTESTING \
  -import-objc-header Bridging.h \
  Model.swift Tests.swift "$out/SCSIEngine.o" \
  -framework IOKit -framework CoreFoundation -framework DiskArbitration \
  -o "$out/tests"
"$out/tests" "$@"
