#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="DiskLens"
BUILD_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
FRAMEWORKS_DIR="${CONTENTS_DIR}/Frameworks"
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
mkdir -p "${MACOS_DIR}" "${FRAMEWORKS_DIR}" "${RESOURCES_DIR}"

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

# Embed Swift 5.5 Concurrency back-deployment runtime for macOS 11 (Big Sur)
SWIFT_BIN="$(xcrun --find swift)"
TOOLCHAIN_USR="$(cd "$(dirname "${SWIFT_BIN}")/.." && pwd)"
DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"

CONCURRENCY_DYLIB=""
CONCURRENCY_CANDIDATES=(
  "${TOOLCHAIN_USR}/lib/swift-5.5/macosx/libswift_Concurrency.dylib"
)
if [[ -n "${DEVELOPER_DIR}" ]]; then
  CONCURRENCY_CANDIDATES+=(
    "${DEVELOPER_DIR}/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-5.5/macosx/libswift_Concurrency.dylib"
    "${DEVELOPER_DIR}/usr/lib/swift-5.5/macosx/libswift_Concurrency.dylib"
  )
fi
CONCURRENCY_CANDIDATES+=(
  "/Library/Developer/CommandLineTools/usr/lib/swift-5.5/macosx/libswift_Concurrency.dylib"
)

for candidate in "${CONCURRENCY_CANDIDATES[@]}"; do
  if [[ -f "${candidate}" ]]; then
    CONCURRENCY_DYLIB="${candidate}"
    break
  fi
done

if [[ -z "${CONCURRENCY_DYLIB}" ]]; then
  echo "Error: Could not find libswift_Concurrency.dylib for macOS 11 back-deployment." >&2
  echo "Searched: ${CONCURRENCY_CANDIDATES[*]}" >&2
  exit 1
fi

echo "Embedding back-deployment Swift Concurrency runtime: ${CONCURRENCY_DYLIB}"
cp "${CONCURRENCY_DYLIB}" "${FRAMEWORKS_DIR}/libswift_Concurrency.dylib"
chmod 755 "${FRAMEWORKS_DIR}/libswift_Concurrency.dylib"

# Append @executable_path/../Frameworks AFTER /usr/lib/swift so macOS 12+ still
# uses the OS dyld shared cache library while macOS 11 falls back to Contents/Frameworks.
APP_BIN="${MACOS_DIR}/${APP_NAME}"
if ! otool -l "${APP_BIN}" | awk '/cmd LC_RPATH/{flag=1; next} flag && $1=="path"{print $2; flag=0}' | grep -Fxq "@executable_path/../Frameworks"; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "${APP_BIN}"
fi

for arch in $(lipo -archs "${APP_BIN}"); do
  rpaths="$(otool -arch "${arch}" -l "${APP_BIN}" | awk '/cmd LC_RPATH/{flag=1; next} flag && $1=="path"{print $2; flag=0}')"
  sys_idx="$(echo "${rpaths}" | grep -nxF "/usr/lib/swift" | cut -d: -f1 | head -n1 || true)"
  fw_idx="$(echo "${rpaths}" | grep -nxF "@executable_path/../Frameworks" | cut -d: -f1 | head -n1 || true)"
  if [[ -z "${sys_idx}" || -z "${fw_idx}" || "${sys_idx}" -ge "${fw_idx}" ]]; then
    echo "Error: Invalid LC_RPATH ordering for arch ${arch} (expected /usr/lib/swift before @executable_path/../Frameworks):" >&2
    echo "${rpaths}" >&2
    exit 1
  fi
done

# Re-sign inside-out with ad-hoc signature (install_name_tool invalidates the linker signature)
codesign --force --sign - "${FRAMEWORKS_DIR}/libswift_Concurrency.dylib"
codesign --force --sign - "${APP_BUNDLE}"

echo "Bundled app created at: ${APP_BUNDLE}"
