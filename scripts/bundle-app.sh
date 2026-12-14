#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="DiskLens"
BUILD_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "${ROOT_DIR}"

UNIVERSAL=false
if [[ "${1:-}" == "--universal" ]]; then
  UNIVERSAL=true
fi

EXTRA_FLAGS=()
if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]]; then
  EXTRA_FLAGS+=(--disable-sandbox -Xswiftc -module-cache-path -Xswiftc /tmp/swift-mc)
fi

if [[ "${UNIVERSAL}" == "true" ]]; then
  echo "Building Universal Binary (arm64 + x86_64)..."
  swift build -c release --arch arm64 --arch x86_64 ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --product "${APP_NAME}"
  BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --show-bin-path)/${APP_NAME}"
else
  echo "Building release binary for host architecture..."
  swift build -c release ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --product "${APP_NAME}"
  BIN_PATH="$(swift build -c release ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --show-bin-path)/${APP_NAME}"
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp "${ROOT_DIR}/Config/Info.plist" "${CONTENTS_DIR}/Info.plist"

if [[ -n "${APP_VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "${CONTENTS_DIR}/Info.plist"
fi
if [[ -n "${APP_BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${APP_BUILD_NUMBER}" "${CONTENTS_DIR}/Info.plist"
fi

if [[ -f "${ROOT_DIR}/Config/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Config/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

echo "Bundled app created at: ${APP_BUNDLE}"
