#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="DiskLens"
VERSION="${APP_VERSION:-0.1.0}"
BUILD_NUMBER="${APP_BUILD_NUMBER:-1}"
BUILD_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
DMG_PATH="${BUILD_DIR}/${APP_NAME}-${VERSION}.dmg"
ZIP_PATH="${BUILD_DIR}/${APP_NAME}-${VERSION}.zip"
SUMS_PATH="${BUILD_DIR}/SHA256SUMS.txt"
STAGE_DIR="${BUILD_DIR}/dmg-stage"

cd "${ROOT_DIR}"

BUNDLE_ARGS=(--universal)
if [[ "${1:-}" == "--local-arch" ]]; then
  BUNDLE_ARGS=()
fi

echo "==> Step 1: Building ${APP_NAME}.app (v${VERSION} build ${BUILD_NUMBER})"
APP_VERSION="${VERSION}" APP_BUILD_NUMBER="${BUILD_NUMBER}" \
  "${ROOT_DIR}/scripts/bundle-app.sh" ${BUNDLE_ARGS[@]+"${BUNDLE_ARGS[@]}"}

echo "==> Step 2: Code signing ${APP_BUNDLE}"
KEYCHAIN_ARGS=()
if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then
  KEYCHAIN_ARGS+=(--keychain "${SIGN_KEYCHAIN}")
fi

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  echo "Signing with Apple Developer ID: ${DEVELOPER_ID_APP}"
  codesign --force --deep --options runtime --timestamp \
    --entitlements "${ROOT_DIR}/Config/DiskLens.entitlements" \
    ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} \
    --sign "${DEVELOPER_ID_APP}" \
    "${APP_BUNDLE}"
elif [[ -n "${SELF_SIGNED_IDENTITY:-}" ]]; then
  echo "Signing with persistent self-signed certificate: ${SELF_SIGNED_IDENTITY}"
  # Omit --timestamp because Apple's timestamp authority rejects self-signed certificates;
  # keeping the same certificate + Hardened Runtime maintains a stable Designated Requirement.
  codesign --force --deep --options runtime \
    --entitlements "${ROOT_DIR}/Config/DiskLens.entitlements" \
    ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} \
    --sign "${SELF_SIGNED_IDENTITY}" \
    "${APP_BUNDLE}"
else
  echo "WARNING: Neither DEVELOPER_ID_APP nor SELF_SIGNED_IDENTITY is set; falling back to ad-hoc signing (signature changes each build)."
  codesign --force --deep --sign - "${APP_BUNDLE}"
fi

codesign --verify --deep --strict "${APP_BUNDLE}"
echo "==> Signature details:"
codesign -dv --verbose=2 "${APP_BUNDLE}" 2>&1 || true
codesign -dr - "${APP_BUNDLE}" 2>&1 || true

echo "==> Step 3: Packaging DMG & ZIP"
rm -rf "${STAGE_DIR}" "${DMG_PATH}" "${ZIP_PATH}" "${SUMS_PATH}"
mkdir -p "${STAGE_DIR}"
cp -R "${APP_BUNDLE}" "${STAGE_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGE_DIR}/Applications"

hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

rm -rf "${STAGE_DIR}"

ditto -c -k --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

(
  cd "${BUILD_DIR}"
  shasum -a 256 "$(basename "${DMG_PATH}")" "$(basename "${ZIP_PATH}")" > "${SUMS_PATH}"
)

if [[ -n "${NOTARY_PROFILE:-}" && -n "${DEVELOPER_ID_APP:-}" ]]; then
  echo "==> Step 4: Submitting DMG for Apple Notarization (profile: ${NOTARY_PROFILE})"
  xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARY_PROFILE}" --wait
  xcrun stapler staple "${DMG_PATH}"
  echo "Notarization and stapling complete."
else
  echo "==> Step 4: Skipped notarization (requires DEVELOPER_ID_APP + NOTARY_PROFILE)."
fi

echo "Release artifacts ready:"
echo "  - ${DMG_PATH}"
echo "  - ${ZIP_PATH}"
echo "  - ${SUMS_PATH}"
