#!/bin/bash
# Packages the SwiftPM executable into a runnable macOS .app bundle (ad-hoc signed).
# Usage: scripts/package_app.sh [debug|release]
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_DIR=".build/$CONFIG"
if [ "${UNIVERSAL:-1}" = "1" ]; then
  echo "Building universal binary (arm64 + x86_64)..."
  if swift build -c "$CONFIG" --arch arm64 --arch x86_64 --disable-sandbox; then
    if [ "$CONFIG" = "release" ]; then BUILD_DIR=".build/apple/Products/Release"; else BUILD_DIR=".build/apple/Products/Debug"; fi
  else
    echo "Universal build unavailable — falling back to the host architecture"
    swift build -c "$CONFIG" --disable-sandbox
  fi
else
  swift build -c "$CONFIG" --disable-sandbox
fi

DIST="$ROOT/dist"
mkdir -p "$DIST"
# Build into a fresh staging directory so previous installs/symlinks are never deleted in place.
STAGE="$(mktemp -d "$DIST/.stage.XXXXXX")"
APP="$STAGE/OrbitClean.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$BUILD_DIR/OrbitClean" "$CONTENTS/MacOS/OrbitClean"
chmod +x "$CONTENTS/MacOS/OrbitClean"

# SwiftPM resource bundles must sit in Contents/Resources so Bundle.module resolves inside the .app
cp -R "$BUILD_DIR/OrbitClean_OrbitCore.bundle" "$CONTENTS/Resources/"
cp -R "$BUILD_DIR/OrbitClean_OrbitKit.bundle" "$CONTENTS/Resources/"

if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
fi
if [ -f "$ROOT/Sources/OrbitCore/Resources/PrivacyInfo.xcprivacy" ]; then
  cp "$ROOT/Sources/OrbitCore/Resources/PrivacyInfo.xcprivacy" "$CONTENTS/Resources/PrivacyInfo.xcprivacy"
fi

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleDisplayName</key><string>OrbitClean</string>
    <key>CFBundleExecutable</key><string>OrbitClean</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>cn.orbitclean.app</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>OrbitClean</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1207</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>OrbitClean 星轨清理 · 本地扫描与彻底删除工具</string>
</dict>
</plist>
PLIST

# Sign with a persistent local code-signing identity when available. TCC (Full Disk Access)
# ties ad-hoc signatures to the exact binary CDHash; a certificate-based designated
# requirement (identifier + certificate leaf) stays valid across re-builds, so the user does
# not have to remove/re-add OrbitClean after every update.
SIGN_DIR="$ROOT/.signing"
SIGN_KC="$SIGN_DIR/orbitclean.keychain-db"
SIGN_NAME="OrbitClean Local Signing"
SIGN_PASS="orbitclean-local"
mkdir -p "$SIGN_DIR"
if [ ! -f "$SIGN_KC" ] || ! security find-identity -p codesigning "$SIGN_KC" 2>/dev/null | grep -q "$SIGN_NAME"; then
  echo "Creating local code-signing identity..."
  TMPD="$(mktemp -d)"
  cat > "$TMPD/ssl.cnf" <<'SSLCNF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=OrbitClean Local Signing
[ext]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=codeSigning
SSLCNF
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMPD/key.pem" -out "$TMPD/cert.pem" -days 3650 -config "$TMPD/ssl.cnf" >/dev/null 2>&1
  openssl pkcs12 -export -inkey "$TMPD/key.pem" -in "$TMPD/cert.pem" -out "$TMPD/id.p12" -passout "pass:$SIGN_PASS" -name "$SIGN_NAME" >/dev/null 2>&1
  if [ ! -f "$SIGN_KC" ]; then security create-keychain -p "$SIGN_PASS" "$SIGN_KC" >/dev/null 2>&1; fi
  security unlock-keychain -p "$SIGN_PASS" "$SIGN_KC" >/dev/null 2>&1 || true
  security import "$TMPD/id.p12" -k "$SIGN_KC" -P "$SIGN_PASS" -T /usr/bin/codesign >/dev/null 2>&1 || true
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$SIGN_PASS" "$SIGN_KC" >/dev/null 2>&1 || true
  rm -rf "$TMPD"
fi

SIGNED=0
if security find-identity -p codesigning "$SIGN_KC" 2>/dev/null | grep -q "$SIGN_NAME"; then
  ORIG_CHAINS=()
  while IFS= read -r line; do
    ORIG_CHAINS+=("$(printf '%s' "$line" | sed -e 's/^[[:space:]]*"//' -e 's/"$//')")
  done < <(security list-keychains -d user)
  security unlock-keychain -p "$SIGN_PASS" "$SIGN_KC" >/dev/null 2>&1 || true
  security list-keychains -d user -s "$SIGN_KC" "${ORIG_CHAINS[@]}" >/dev/null 2>&1 || true
  if codesign --force --deep --sign "$SIGN_NAME" "$APP" >/dev/null 2>&1; then SIGNED=1; fi
  security list-keychains -d user -s "${ORIG_CHAINS[@]}" >/dev/null 2>&1 || true
fi
if [ "$SIGNED" = "1" ]; then
  echo "Signed with local identity: $SIGN_NAME"
else
  echo "Local identity signing unavailable — signing ad-hoc"
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
fi

# TCC (Full Disk Access) grants are tied to the concrete app copy. Install the bundle into
# /Applications and keep dist/OrbitClean.app as a symlink so every launch path resolves to the
# same copy that the user authorized.
STAMP="$(date +%s)"
if [ -w /Applications ]; then
  if [ -e /Applications/OrbitClean.app ] || [ -L /Applications/OrbitClean.app ]; then
    mv /Applications/OrbitClean.app "/tmp/OrbitClean.old.$STAMP.app"
  fi
  cp -R "$APP" /Applications/OrbitClean.app
  # Replace dist/OrbitClean.app atomically with a symlink to the installed copy.
  ln -sfn /Applications/OrbitClean.app "$DIST/OrbitClean.app"
  mv "$STAGE" "/tmp/OrbitClean.stage.$STAMP"
  echo "Installed: /Applications/OrbitClean.app"
else
  if [ -e "$DIST/OrbitClean.app" ] || [ -L "$DIST/OrbitClean.app" ]; then
    mv "$DIST/OrbitClean.app" "/tmp/OrbitClean.old.link.$STAMP"
  fi
  mv "$APP" "$DIST/OrbitClean.app"
  mv "$STAGE" "/tmp/OrbitClean.stage.$STAMP"
fi

echo "Packaged: $DIST/OrbitClean.app"
