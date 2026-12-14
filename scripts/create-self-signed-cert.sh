#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CERT_CN="${CERT_CN:-DiskLens Self-Signed Code Signing}"
VALID_DAYS="${VALID_DAYS:-3650}"
OUT_DIR="${OUT_DIR:-${ROOT_DIR}/.local-signing}"

OPENSSL_BIN="/usr/bin/openssl"
if [[ ! -x "${OPENSSL_BIN}" ]]; then
  echo "Error: macOS built-in ${OPENSSL_BIN} not found." >&2
  exit 1
fi

mkdir -p "${OUT_DIR}"
chmod 700 "${OUT_DIR}"

KEY_FILE="${OUT_DIR}/code-signing.key"
CERT_FILE="${OUT_DIR}/code-signing.crt"
EXT_FILE="${OUT_DIR}/code-signing.ext"
P12_FILE="${OUT_DIR}/disklens-self-signed.p12"
B64_FILE="${OUT_DIR}/disklens-self-signed.p12.base64.txt"

if [[ -z "${P12_PASSWORD:-}" ]]; then
  if [[ -t 0 ]]; then
    read -r -s -p "请输入 .p12 导出密码（留空则自动生成强密码）: " P12_PASSWORD
    echo
  fi
  if [[ -z "${P12_PASSWORD:-}" ]]; then
    P12_PASSWORD="$("${OPENSSL_BIN}" rand -base64 24 | tr -d '\n/+=')"
    echo "已自动生成高强度随机导出密码。"
  fi
fi

cat > "${EXT_FILE}" <<EOF
[req]
distinguished_name = req_dn
x509_extensions = v3_codesign
prompt = no

[req_dn]
CN = ${CERT_CN}

[v3_codesign]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "==> 使用 ${OPENSSL_BIN} 生成 10 年期固定自签名代码签名证书 (${CERT_CN})..."
"${OPENSSL_BIN}" req -x509 -newkey rsa:2048 -nodes \
  -keyout "${KEY_FILE}" \
  -out "${CERT_FILE}" \
  -days "${VALID_DAYS}" \
  -config "${EXT_FILE}" \
  -extensions v3_codesign

"${OPENSSL_BIN}" pkcs12 -export \
  -out "${P12_FILE}" \
  -inkey "${KEY_FILE}" \
  -in "${CERT_FILE}" \
  -name "${CERT_CN}" \
  -passout "pass:${P12_PASSWORD}"

chmod 600 "${KEY_FILE}" "${CERT_FILE}" "${P12_FILE}"
rm -f "${EXT_FILE}"

base64 -i "${P12_FILE}" | tr -d '\n' > "${B64_FILE}"
chmod 600 "${B64_FILE}"

echo
echo "证书生成成功！文件已保存在（已在 .gitignore 中忽略）:"
echo "  - P12 证书: ${P12_FILE}"
echo "  - Base64 文本: ${B64_FILE}"
echo
echo "请在 GitHub 仓库 Settings -> Secrets and variables -> Actions 中配置以下 3 个 Repository Secrets:"
echo "  1. MACOS_SIGN_IDENTITY     = ${CERT_CN}"
echo "  2. MACOS_SIGN_P12_PASSWORD = ${P12_PASSWORD}"
echo "  3. MACOS_SIGN_P12_BASE64   = <复制 ${B64_FILE} 中的全部内容>"
echo
echo "注意：请妥善备份 .local-signing/ 目录中的 .p12 与密码；只要复用同一张证书，所有 Release 版本的签名与 Designated Requirement 将保持一致。"
