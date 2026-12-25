#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/NetSpeed.app"
ARCH="$(uname -m)"

echo "==> 编译 (arch=$ARCH)"
BIN="$(mktemp -t netspeed-bin)"
trap 'rm -f "$BIN" "$BIN.dSYM"' EXIT

swiftc \
  -O \
  -disable-sandbox \
  -swift-version 5 \
  -target "$ARCH-apple-macos13.0" \
  -o "$BIN" \
  "$ROOT"/Sources/*.swift

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv "$BIN" "$APP/Contents/MacOS/NetSpeed"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 签名 (ad-hoc)"
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "   签名跳过"

echo "==> 完成: $APP"
