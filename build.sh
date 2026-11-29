#!/bin/bash
# Builds Duo, installs it to /Applications and launches it.
# Run from anywhere:  bash ~/Desktop/Personal/Claude\ Projects/Duo/build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP="Duo"
# Assemble outside the iCloud-synced Desktop: iCloud adds extended attributes that codesign rejects.
STAGE="${TMPDIR:-/tmp}/duo-build"
OUT="${STAGE}/${APP}.app"

echo "▸ Building ${APP}..."
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

echo "▸ Packaging..."
rm -rf "${STAGE}"
mkdir -p "${OUT}/Contents/MacOS" "${OUT}/Contents/Resources"
cp "${BIN_DIR}/${APP}" "${OUT}/Contents/MacOS/${APP}"
cp Info.plist "${OUT}/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset
  if swift Scripts/MakeIcon.swift build/AppIcon.iconset >/dev/null 2>&1 \
     && iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns; then
    :
  else
    echo "  (icon skipped)"
  fi
fi
[ -f build/AppIcon.icns ] && cp build/AppIcon.icns "${OUT}/Contents/Resources/AppIcon.icns"

echo "▸ Signing..."
xattr -cr "${OUT}"
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}' || true)"
if [ -n "${IDENTITY}" ]; then
  codesign --force --sign "${IDENTITY}" --identifier com.amedeocroci.duo "${OUT}"
else
  codesign --force --sign - --identifier com.amedeocroci.duo "${OUT}"
fi

echo "▸ Installing to /Applications..."
pkill -x "${APP}" 2>/dev/null || true
sleep 0.5
rm -rf "/Applications/${APP}.app"
ditto "${OUT}" "/Applications/${APP}.app"
open "/Applications/${APP}.app"
echo "✓ Duo is running. Look for the cursor icon in the menu bar."
