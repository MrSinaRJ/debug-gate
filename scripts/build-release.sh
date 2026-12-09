#!/usr/bin/env bash
set -euo pipefail

RAW_VERSION="${1:-0.1.0}"
VERSION="${RAW_VERSION#v}"
APP_NAME="DebugGate"
BUNDLE_ID="${BUNDLE_ID:-com.debuggate.app}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
DEVELOPER_ID="${DEVELOPER_ID:-}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_STAGE="$ROOT/build/release"
DIST_DIR="$ROOT/dist"
rm -rf "$BUILD_STAGE" "$DIST_DIR"
mkdir -p "$BUILD_STAGE" "$DIST_DIR"

echo "==> Building ${APP_NAME} ${VERSION} for x86_64 and arm64..."
swift build -c release --arch x86_64
swift build -c release --arch arm64

X86_BIN_DIR="$(swift build -c release --arch x86_64 --show-bin-path)"
ARM_BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
X86_BIN="${X86_BIN_DIR}/${APP_NAME}"
ARM_BIN="${ARM_BIN_DIR}/${APP_NAME}"

if [[ ! -f "$X86_BIN" ]]; then
  echo "ERROR: Missing x86_64 binary at $X86_BIN" >&2
  exit 1
fi
if [[ ! -f "$ARM_BIN" ]]; then
  echo "ERROR: Missing arm64 binary at $ARM_BIN" >&2
  exit 1
fi

UNIVERSAL_BIN="${BUILD_STAGE}/${APP_NAME}-universal"
lipo -create "$X86_BIN" "$ARM_BIN" -output "$UNIVERSAL_BIN"
chmod +x "$UNIVERSAL_BIN"
echo "==> Universal binary arches: $(lipo -archs "$UNIVERSAL_BIN")"

ICONSET_DIR="${BUILD_STAGE}/AppIcon.iconset"
ICNS_PATH="${BUILD_STAGE}/AppIcon.icns"
echo "==> Generating app icon..."
swift "$ROOT/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"

write_info_plist() {
  local plist_path="$1"
  cat > "$plist_path" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAccessibilityUsageDescription</key>
    <string>DebugGate uses Accessibility to detect Chrome's "Allow remote debugging?" dialog and click Allow only when an approved app or CLI tool is active.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST
}

assemble_app() {
  local arch_label="$1"
  local binary_src="$2"
  local stage_root="${BUILD_STAGE}/${arch_label}"
  local app_bundle="${stage_root}/${APP_NAME}.app"

  rm -rf "$stage_root"
  mkdir -p "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"

  cp "$binary_src" "$app_bundle/Contents/MacOS/${APP_NAME}"
  chmod +x "$app_bundle/Contents/MacOS/${APP_NAME}"
  cp "$ICNS_PATH" "$app_bundle/Contents/Resources/AppIcon.icns"
  write_info_plist "$app_bundle/Contents/Info.plist"

  xattr -cr "$app_bundle"
  find "$app_bundle" -name '._*' -delete

  if [[ -n "$DEVELOPER_ID" ]]; then
    codesign --force --deep --timestamp --options runtime --sign "$DEVELOPER_ID" "$app_bundle"
  else
    codesign --force --deep --sign - "$app_bundle"
  fi

  codesign --verify --deep --strict "$app_bundle"
  echo "$app_bundle"
}

create_dmg() {
  local arch_label="$1"
  local app_bundle="$2"
  local dmg_stage="${BUILD_STAGE}/dmg-${arch_label}"
  local dmg_path="${DIST_DIR}/${APP_NAME}-${VERSION}-${arch_label}.dmg"

  rm -rf "$dmg_stage" "$dmg_path"
  mkdir -p "$dmg_stage"
  ditto "$app_bundle" "${dmg_stage}/${APP_NAME}.app"
  ln -s /Applications "${dmg_stage}/Applications"

  local attempt=1
  while true; do
    if hdiutil create \
      -volname "${APP_NAME} ${VERSION}" \
      -srcfolder "$dmg_stage" \
      -ov \
      -format UDZO \
      "$dmg_path" >/dev/null; then
      break
    fi
    if [[ "$attempt" -ge 3 ]]; then
      echo "ERROR: hdiutil create failed after 3 attempts for ${dmg_path}" >&2
      exit 1
    fi
    attempt=$((attempt + 1))
    sleep 2
  done

  if [[ -n "$DEVELOPER_ID" ]]; then
    codesign --force --timestamp --sign "$DEVELOPER_ID" "$dmg_path"
  fi
}

echo "==> Assembling and signing .app bundles..."
UNIVERSAL_APP="$(assemble_app "universal" "$UNIVERSAL_BIN")"
ARM_APP="$(assemble_app "arm64" "$ARM_BIN")"
X86_APP="$(assemble_app "x86_64" "$X86_BIN")"

echo "==> Packaging DMGs into ${DIST_DIR}..."
create_dmg "universal" "$UNIVERSAL_APP"
create_dmg "arm64" "$ARM_APP"
create_dmg "x86_64" "$X86_APP"

echo "==> Generating SHA256SUMS.txt..."
(
  cd "$DIST_DIR"
  shasum -a 256 \
    "${APP_NAME}-${VERSION}-universal.dmg" \
    "${APP_NAME}-${VERSION}-arm64.dmg" \
    "${APP_NAME}-${VERSION}-x86_64.dmg" > SHA256SUMS.txt
)

echo "==> Build complete:"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS.txt"
