#!/bin/zsh

# 平台无关的 Rust 验证入口: fixture 契约扫描 + fmt + test + clippy。
# 覆盖 core/collector workspace; 由 verify-local.sh 调用, CI 经它执行。

set -euo pipefail

BRUCE_SCRIPT_DIR=${0:A:h}
BRUCE_REPO_ROOT=${BRUCE_SCRIPT_DIR:h}
BRUCE_RUST_MANIFEST="$BRUCE_REPO_ROOT/core/collector/Cargo.toml"

cd "$BRUCE_REPO_ROOT"

if ! command -v cargo >/dev/null 2>&1; then
  echo "缺少 Rust/Cargo, 无法执行 Rust 验证" >&2
  exit 1
fi
source "$BRUCE_SCRIPT_DIR/runtime-manifest.zsh"
Bruce_prepare_cargo_home

verify_rust_manifest() {
  local manifest=$1
  echo "-- Rust 验证: $manifest"
  cargo fmt --manifest-path "$manifest" --all -- --check
  cargo test --manifest-path "$manifest"
  cargo clippy --manifest-path "$manifest" --all-targets -- -D warnings
}

zsh "$BRUCE_SCRIPT_DIR/check-collector-fixtures.sh"
verify_rust_manifest "$BRUCE_RUST_MANIFEST"

echo "Bruce Rust 验证全部通过"
