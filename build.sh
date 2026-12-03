#!/bin/sh
# Builds Psst.app (macOS 12+). Needs Xcode Command Line Tools. A release (release.sh sets VERSION) is universal, Apple
# Silicon + Intel, optimized as a whole; a test build is only for this Mac's kind, its files compiled side by side.
set -e
cd "$(dirname "$0")"
APP=Psst.app
CORES=$(sysctl -n hw.ncpu)
if [ -n "$VERSION" ]; then ARCHS="arm64 x86_64" MODE="-wmo -num-threads $CORES"
else ARCHS=$(uname -m) MODE="-no-whole-module-optimization -j $CORES"; fi
# Version: $VERSION (release.sh sets it), else the latest git tag, else 0.
VERSION=${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed "s/^v//")}
VERSION=${VERSION:-0}
TMP=$(mktemp -d)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Psst.icns "$APP/Contents/Resources/"

# Each architecture at once, on every core.
PIDS=
for arch in $ARCHS; do
  swiftc -O $MODE -swift-version 5 -target "$arch-apple-macos12" Sources/*.swift -o "$TMP/psst-$arch" &
  PIDS="$PIDS $!"
done
for p in $PIDS; do wait "$p"; done  # set -e: one failing stops the build
lipo -create $(for a in $ARCHS; do echo "$TMP/psst-$a"; done) -output "$APP/Contents/MacOS/Psst"
rm -rf "$TMP"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.psst</string>
  <key>CFBundleName</key><string>Psst</string>
  <key>CFBundleExecutable</key><string>Psst</string>
  <key>CFBundleIconFile</key><string>Psst</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Psst finds other Macs running Psst on this network.</string>
  <key>NSBonjourServices</key><array><string>_psst._tcp</string></array>
</dict></plist>
EOF

codesign --force -s - "$APP"
du -sh "$APP"
