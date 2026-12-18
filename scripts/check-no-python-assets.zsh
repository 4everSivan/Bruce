#!/bin/zsh
# 仓库内禁 Python 资产门禁 (AGENTS.md「项目自定义规则」第 6 条，C231)。
# 仅检查已跟踪文件和未被忽略的新文件。忽略本机工具及备份，但仍检查强制跟踪的文件。
# 只有 ad-flow 的 Python 入口及清单内模块可以入库，包内其他路径仍受检查。
# 用法：zsh scripts/check-no-python-assets.zsh [仓库根目录]
# 自检使用独立临时仓库，退出时删除。违规或自检失败返回 1，无法检查仓库返回 2。

set -euo pipefail

BRUCE_SCRIPT_DIR=${0:A:h}
BRUCE_REPO_ROOT=${1:-${BRUCE_SCRIPT_DIR:h}}
typeset -ar BRUCE_PYTHON_ALLOWLIST=(
  scripts/adflow_verify.py
  scripts/adflow/__init__.py
  scripts/adflow/core.py
  scripts/adflow/catalog.py
  scripts/adflow/audit.py
  scripts/adflow/query.py
  scripts/adflow/views.py
  scripts/adflow/ops.py
  scripts/adflow/scaffold.py
  scripts/adflow/maintenance.py
  scripts/adflow/upgrade.py
)

# 输出首个违规相对路径。NUL 分隔保留中文和特殊字符，(Ie) 按完整路径匹配。
function Bruce_first_python_asset() {
  local root=$1 files file
  if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
      ! files=$(git -C "$root" ls-files -z --cached --others --exclude-standard); then
    echo "Python 资产门禁无法列出 $root 的仓库文件" >&2
    return 2
  fi
  for file in "${(@0)files}"; do
    [[ "$file" == *.py || "$file" == *.pyc || "${file:t}" == pyproject.toml ]] || continue
    (( ${BRUCE_PYTHON_ALLOWLIST[(Ie)$file]} )) && continue
    print -r -- "$file"
    return 0
  done
  return 0
}

# 在一次性仓库检查放行和拦截边界，避免误放整个 scripts/adflow/ 目录。
function Bruce_gate_self_test() {
  local root=$1 file actual
  git -C "$root" init -q
  mkdir -p "$root/.agent/tools" "$root/scripts/adflow" "$root/src"
  print -r -- '.agent/' > "$root/.gitignore"
  : > "$root/.agent/tools/tool.py"
  for file in "${BRUCE_PYTHON_ALLOWLIST[@]}"; do
    : > "$root/$file"
  done
  actual=$(Bruce_first_python_asset "$root")
  if [[ -n "$actual" ]]; then
    echo "Python 资产门禁自检失败，误拦截 $actual" >&2
    return 1
  fi

  for file in src/leak.py src/pyproject.toml scripts/adflow/extra.py \
      scripts/adflow/core.pyc 'src/未登记.py'; do
    : > "$root/$file"
    actual=$(Bruce_first_python_asset "$root")
    if [[ "$actual" != "$file" ]]; then
      echo "Python 资产门禁自检失败，未拦截 $file" >&2
      return 1
    fi
    rm "$root/$file"
  done
  git -C "$root" add -f .agent/tools/tool.py
  actual=$(Bruce_first_python_asset "$root")
  if [[ "$actual" != .agent/tools/tool.py ]]; then
    echo "Python 资产门禁自检失败，未拦截强制跟踪的文件" >&2
    return 1
  fi
}

BRUCE_GATE_SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/bruce-no-python-gate.XXXXXX")
trap 'rm -rf "$BRUCE_GATE_SANDBOX"' EXIT
Bruce_gate_self_test "$BRUCE_GATE_SANDBOX"

BRUCE_PYTHON_VIOLATION=$(Bruce_first_python_asset "$BRUCE_REPO_ROOT")
if [[ -n "$BRUCE_PYTHON_VIOLATION" ]]; then
  echo "检测到未获准的 Python 资产: $BRUCE_PYTHON_VIOLATION" >&2
  exit 1
fi
echo "Python 资产门禁通过 (自检 7 项，ad-flow 精确白名单 ${#BRUCE_PYTHON_ALLOWLIST} 项)"
