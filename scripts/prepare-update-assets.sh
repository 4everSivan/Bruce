#!/bin/zsh

# 生成软件更新所需的签名与清单 (design/07 R1.3)。
# 输入: local/dist 下的 Bruce.zip、SHA256SUMS、release-notes-<version>.md。
# 输出: 同目录的 Bruce.zip.sig (minisign) 与 latest.json。
# 任一输入缺失、私钥缺失、签名为空或哈希不符都立即失败, 不留下半成品清单。
#
# 需要环境变量 TAURI_SIGNING_PRIVATE_KEY / TAURI_SIGNING_PRIVATE_KEY_PASSWORD,
# 以及 tauri-cli (cargo tauri signer)。与应用内置公钥是同一对密钥, 不得重新生成。
#
# 用法: prepare-update-assets.sh <tag> [产物目录]

set -euo pipefail

BRUCE_SCRIPT_DIR=${0:A:h}
BRUCE_REPO_ROOT=${BRUCE_SCRIPT_DIR:h}
BRUCE_TAG="${1:?用法: prepare-update-assets.sh <tag> [产物目录]}"
BRUCE_DIST="${2:-$BRUCE_REPO_ROOT/local/dist}"
BRUCE_ZIP="$BRUCE_DIST/Bruce.zip"
BRUCE_SIG="$BRUCE_ZIP.sig"
BRUCE_MANIFEST="$BRUCE_DIST/latest.json"

if [[ -z "${TAURI_SIGNING_PRIVATE_KEY:-}" ]]; then
  echo "缺少 TAURI_SIGNING_PRIVATE_KEY: 未签名的更新包禁止发布" >&2
  exit 1
fi
if [[ ! -s "$BRUCE_ZIP" ]]; then
  echo "更新包不存在或为空: $BRUCE_ZIP" >&2
  exit 1
fi

rm -f "$BRUCE_SIG" "$BRUCE_MANIFEST"
cargo tauri signer sign "$BRUCE_ZIP"
if [[ ! -s "$BRUCE_SIG" ]]; then
  echo "签名文件缺失或为空: $BRUCE_SIG" >&2
  exit 1
fi

node "$BRUCE_SCRIPT_DIR/generate-update-manifest.mjs" \
  --version-file "$BRUCE_REPO_ROOT/VERSION" \
  --mac-zip "$BRUCE_ZIP" \
  --mac-sums "$BRUCE_DIST/SHA256SUMS" \
  --mac-sig "$BRUCE_SIG" \
  --notes "$BRUCE_DIST/release-notes-${BRUCE_TAG#v}.md" \
  --tag "$BRUCE_TAG" \
  --out "$BRUCE_MANIFEST"
