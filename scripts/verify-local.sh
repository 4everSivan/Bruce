#!/bin/zsh

set -euo pipefail

BRUCE_SCRIPT_DIR=${0:A:h}
BRUCE_REPO_ROOT=${BRUCE_SCRIPT_DIR:h}
BRUCE_SWIFT_PACKAGE="$BRUCE_REPO_ROOT/apps/macos"
BRUCE_RUST_BIN=${BRUCE_RUST_BIN:-$BRUCE_REPO_ROOT/core/collector/target/debug/Bruce-collector}

cd "$BRUCE_REPO_ROOT"

if ! command -v cargo >/dev/null 2>&1; then
  echo "缺少 Rust/Cargo, 无法执行标准验证" >&2
  exit 1
fi
source "$BRUCE_SCRIPT_DIR/runtime-manifest.zsh"
source "$BRUCE_SCRIPT_DIR/swift-sdk.zsh"
Bruce_prepare_swift_sdk
Bruce_prepare_cargo_home

# 仓库内禁 Python 资产 (AGENTS.md「项目自定义规则」第 6 条): 只检查已跟踪与未被忽略的
# 文件，按精确路径放行 ad-flow 校验器入口和官方模块 (C231)。
zsh "$BRUCE_SCRIPT_DIR/check-no-python-assets.zsh" "$BRUCE_REPO_ROOT"

zsh -n "$BRUCE_SCRIPT_DIR/collector-release-smoke.sh"
zsh -n "$BRUCE_SCRIPT_DIR/build-test-app.sh"
zsh -n "$BRUCE_SCRIPT_DIR/build-release-app.sh"
zsh -n "$BRUCE_SCRIPT_DIR/prepare-update-assets.sh"
zsh -n "$BRUCE_SCRIPT_DIR/release-notes.sh"
zsh "$BRUCE_SCRIPT_DIR/check-bundle-resources.zsh"
node "$BRUCE_REPO_ROOT/scripts/check-ci-tool-deps.mjs"
# release 作业只在 tag 场景执行, 签名与清单契约须在每次 push 时守住 (C324)。
node "$BRUCE_REPO_ROOT/scripts/check-release-pipeline.mjs"
zsh "$BRUCE_SCRIPT_DIR/verify-rust.sh"

if [[ ! -x "$BRUCE_RUST_BIN" ]]; then
  echo "Rust Collector 构建产物不存在: $BRUCE_RUST_BIN" >&2
  exit 1
fi

echo "构建共享策略静态库 (T16, local/build/policy-ffi)"
Bruce_build_policy_ffi "$BRUCE_REPO_ROOT"

# 每个 *Harness testTarget 都必须有对应的 XCTestCase (C270): 新增 Harness 却漏接时
# 直接失败, 让 AGENTS.md「全部 Harness」的承诺不随手写计数漂移。
BRUCE_HARNESS_TARGETS=(${(f)"$(grep -oE 'name: "[A-Za-z]+Harness"' "$BRUCE_SWIFT_PACKAGE/Package.swift" | sed -E 's/^name: "(.*)"$/\1/')"})
if (( ${#BRUCE_HARNESS_TARGETS} == 0 )); then
  echo "未从 Package.swift 解析到任何 Harness testTarget" >&2
  exit 1
fi
for BRUCE_HARNESS_TARGET in $BRUCE_HARNESS_TARGETS; do
  if ! grep -rqE "final class ${BRUCE_HARNESS_TARGET}Tests" "$BRUCE_SWIFT_PACKAGE/Tests"; then
    echo "Harness testTarget 缺少 XCTestCase: $BRUCE_HARNESS_TARGET" >&2
    exit 1
  fi
done
echo "Harness 接入完整: ${#BRUCE_HARNESS_TARGETS} 个 testTarget 均有 XCTestCase"

echo "构建 Swift 应用与全部测试 target"
swift build --package-path "$BRUCE_SWIFT_PACKAGE" --build-tests

echo "运行全部 Swift 测试 (C270: 原 20 个 Harness executableTarget 已迁移为 testTarget)"
BRUCE_REPO_ROOT="$BRUCE_REPO_ROOT" swift test --package-path "$BRUCE_SWIFT_PACKAGE"

echo "运行 Widget 像素动画性能 Harness"
node "$BRUCE_REPO_ROOT/scripts/widget-performance-harness.mjs"

echo "校验 Provider 品牌图形产物与源文件一致"
node "$BRUCE_REPO_ROOT/scripts/gen-provider-glyphs.mjs" --check

echo "校验品牌注册表产物与 config/brand-registry.json 一致 (C263)"
node "$BRUCE_REPO_ROOT/scripts/gen-brand-registry.mjs" --check

echo "校验 mac 内置价卡与采集端价卡同源 (C108)"
node "$BRUCE_REPO_ROOT/scripts/gen-pricing-catalog.mjs" --check

echo "校验 mac 内置 Coding Plan 目录与 config/coding-plans.json 同源 (T56)"
node "$BRUCE_REPO_ROOT/scripts/gen-coding-plans.mjs" --check

echo "校验变更总账一致性 (topic 归属下限与路径映射)"
node "$BRUCE_REPO_ROOT/scripts/check-change-ledger.mjs"

echo "校验官网源码与仓库事实源同步 (T27)"
node "$BRUCE_REPO_ROOT/scripts/check-site-sync.mjs"

# 顶层 tests/unit 契约测试 (C242): 按文件通配传给 node --test (传目录在当前 Node 版本下
# 会被当作单个失败用例); 先自检 tests/unit 下没有未被通配命中的测试文件, 防止命名漂移后
# 静默漏跑。tests/benchmark 为手动基准, 不进门禁。
echo "运行顶层 Node 契约单元测试 (tests/unit, C242)"
BRUCE_UNIT_TESTS=("$BRUCE_REPO_ROOT"/tests/unit/*.test.mjs(N))
if (( ${#BRUCE_UNIT_TESTS} == 0 )); then
  echo "tests/unit 下未找到 *.test.mjs" >&2
  exit 1
fi
BRUCE_UNIT_MISSED=()
for BRUCE_UNIT_FILE in "$BRUCE_REPO_ROOT"/tests/unit/**/*(N.); do
  case ${BRUCE_UNIT_FILE:t} in
    *test*|*spec*)
      if (( ! ${BRUCE_UNIT_TESTS[(Ie)$BRUCE_UNIT_FILE]} )); then
        BRUCE_UNIT_MISSED+=("${BRUCE_UNIT_FILE#$BRUCE_REPO_ROOT/}")
      fi
      ;;
  esac
done
if (( ${#BRUCE_UNIT_MISSED} > 0 )); then
  echo "tests/unit 存在未被 *.test.mjs 通配命中的测试文件 (会被静默漏跑): ${BRUCE_UNIT_MISSED[*]}" >&2
  exit 1
fi
node --test "${BRUCE_UNIT_TESTS[@]}"

# PanelParityHarness 已随 C270 迁移为 testTarget, 由上面的 swift test 统一执行。

echo "Bruce 本地验证全部通过"
