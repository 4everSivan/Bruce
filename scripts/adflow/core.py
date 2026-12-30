#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""公共常量、Ctx 缓存上下文、Git 封装与基础工具函数。"""
from datetime import date
import hashlib
import json
import os
import re
import subprocess
import unicodedata
from pathlib import Path

from . import VERSION
from .catalog import CHECKS

# ---- 常量 ----
TOPIC_RE = re.compile(r"<!--\s*@topic:\s*([A-Za-z0-9_]+)\s*-->")
TAG_RE = re.compile(r"@ad-flow:\s*initialized(?:\s+v([0-9.]+))?")
TAG_COMMENT_RE = re.compile(r"<!--\s*@ad-flow:\s*initialized(?:\s+v([0-9.]+))?\s*-->")
HTML_COMMENT_RE = re.compile(r"<!--.*?-->", re.S)
TOOL_VERSION_RE = re.compile(r'^VERSION\s*=\s*"([^"]*)"', re.M)
RUNID_RE = re.compile(r"^(\d+|local-[\d\-]+)$")              # 纯数字或 local-YYYYMMDD-HH，禁内网
# C/T 加两到三位数字，编号超过 999 后自然进位为不以 0 开头的四位及以上数字（工具从不生成
# T0111 一类补零长号）。用 ASCII 边界而非 \b，中文紧邻卡号（如“修复C001问题”）也能识别，
# C100 不会命中 C1000 的前缀。
CARD_ID_RE = re.compile(r"(?<![A-Za-z0-9_])([CT](?:\d{2,3}|[1-9]\d{3,}))(?![A-Za-z0-9_])")
SRC_PATH_RE = re.compile(r"(?:^|/)(src|app|lib|cmd|internal)/[\w/.\-]+\.\w+")
CANNED_QUOTES = {"已确认", "确认", "已通过", "同意", "ok", "yes", "done", "tested", "lgtm"}
PATH_KEYS = {"files", "file", "paths", "file_path", "filepath", "sources"}
TERMINAL = {"verified", "closed", "completed"}
CLOSED = {"closed", "completed"}
CANCELLED = "cancelled"          # 人工决定不再推进；终态，保留卡号与理由
SETTLED = CLOSED | {CANCELLED}   # 可归档、不再接受协作写入
TRACK_TERMINAL = {"change": "closed", "task": "completed"}
TRANSITIONS = {"change": {"verified", "closed"}, "task": {"completed"}}
# 验收转入要求完整实测快照，C 卡关闭时另核对 verified 固定的收口基准。
ACCEPTANCE_STATE = {"change": "verified", "task": "completed"}
STATUSES = {"change": {"draft", "pending", "in_progress", "rejected", "verified", "closed", CANCELLED},
            "task": {"pending", "in_progress", "completed", CANCELLED}}
# 归档批次总账：冻结的归档卡路由随批次存放，现行总账只承载可变的活跃卡。
BATCH_SCHEMA = "adflow-archive-batch-v1"
# 已废弃的外部占位 $schema URL -> 纯字符标识映射（避免编辑器外联第三方域名）。
LEGACY_SCHEMA_MAP = {
    "https://ad-flow.org/schemas/task-card.v1.json": "adflow-task-card-v1",
    "https://ad-flow.org/schemas/change-card.v1.json": "adflow-change-card-v1",
    "https://ad-flow.org/schemas/task-index.v1.json": "adflow-task-index-v1",
    "https://ad-flow.org/schemas/change-index.v1.json": "adflow-change-index-v1",
}
LEGACY_SCHEMA_URL_RE = re.compile(r"^https?://ad-flow\.org(?:/|$)", re.I)
BATCH_KEYS = {"change": "cards", "task": "tasks"}
TOPIC_KEYS = {"change": "changes", "task": "tasks"}
ID_PREFIX = {"change": "C", "task": "T"}
ID_WIDTH = {"change": 3, "task": 2}
TOPIC_NAME_RE = re.compile(r"[A-Za-z0-9_]+")
HERE = "当前工作区"  # --next-id 出处标签：目标目录本身

# Templates and coding standards use root-index registration; legacy layouts stay valid.
BASE_FILES = [
    "AGENTS.md", "CHANGELOG.md",
    "docs/README.md", "docs/index.json", "docs/assets/README.md",
    "docs/guide/README.md", "docs/guide/index.json", "docs/guide/01-本地部署指南.md",
    "docs/devel/README.md", "docs/devel/index.json", "docs/devel/design/README.md",
    "docs/devel/change/README.md", "docs/devel/change/index.json",
    "docs/devel/task/README.md", "docs/devel/task/index.json",
    "docs/devel/todo/README.md", "docs/devel/todo/now.md", "docs/devel/todo/future.md",
    "docs/devel/env/README.md", "docs/devel/env/01-环境缓存与依赖清理指南.md",
    "docs/archive/README.md",
]
PLACEHOLDER = "docs/devel/design/01-系统设计方案.md"
TOOL_FILES = [
    "scripts/adflow_verify.py",
    "scripts/adflow-verify",
    "scripts/adflow/__init__.py",
    "scripts/adflow/core.py",
    "scripts/adflow/catalog.py",
    "scripts/adflow/audit.py",
    "scripts/adflow/query.py",
    "scripts/adflow/views.py",
    "scripts/adflow/ops.py",
    "scripts/adflow/scaffold.py",
    "scripts/adflow/maintenance.py",
    "scripts/adflow/upgrade.py",
]
STANDARD_FILES = {
    "coding": "docs/standards/coding.json",
    "task_template": "docs/standards/task-template.json",
    "change_template": "docs/standards/change-template.json",
}
LEGACY_FILES = {
    "docs/guide/01-本地部署指南.md": "docs/guide/01-local-deployment.md",
    "docs/devel/env/01-环境缓存与依赖清理指南.md": "docs/devel/env/01-cache-and-dependency-cleanup.md",
    "docs/standards/task-template.json": "docs/devel/task/template.json",
    "docs/standards/change-template.json": "docs/devel/change/template.json",
    "docs/standards/coding.json": "docs/devel/coding-standards.json",
}
# 模板占位符：初始化须渲染为真实项目名与日期；正文中的格式示例不在检查范围。
PLACEHOLDER_VALUES = {"MyProject", "YYYY-MM-DD"}
PLACEHOLDER_FIELDS = {
    "docs/index.json": ("project", "created", "last_change"),
    "docs/devel/index.json": ("project", "created", "last_change"),
    "docs/guide/index.json": ("project", "created", "last_change"),
    "docs/devel/change/index.json": ("updated_at",),
    "docs/devel/task/index.json": ("updated_at",),
}


JOURNAL = "docs/devel/.adflow-pending.json"
WRITABLE = re.compile(r"docs/devel/(?:(?:task|change)/(?:[CT]\d+|index)\.json|todo/(?:now|future)\.md)")


def encoded(value):
    return json.dumps(value, ensure_ascii=False, indent=2) + "\n"


def legacy_schema_target(value):
    """若 $schema 为废弃的外部占位 URL，返回目标纯字符标识（未知路径返回空串），否则返回 None。"""
    if not isinstance(value, str):
        return None
    if value in LEGACY_SCHEMA_MAP:
        return LEGACY_SCHEMA_MAP[value]
    if LEGACY_SCHEMA_URL_RE.match(value):
        return ""
    return None


class Ctx:
    """一次运行的共享上下文。"""

    def __init__(self, root):
        self.root = Path(root).resolve()
        self.findings = []          # list[dict(sev, code, card, path, msg)]
        self._json_cache = {}
        self._text_cache = {}
        self.original = {}  # 写入前按原始字节检查并发变化
        self._git = None            # None=未知, True/False
        self._shallow = None        # None=未探测；浅克隆判定按上下文缓存
        self.proposed_id = None
        self.record_ids = set()
        self.paths = {}             # 卡号 -> 首个登记路径，供主题查询定位
        self.ledger_ids = set()     # 现行总账与批次总账出现过的全部卡号（含失效登记）
        self.legacy_routes = {"change": set(), "task": set()}  # 现行总账中仍登记的归档卡
        self.dup_keys = {}          # 文件 -> 重名键计数；json 默认只保留最后一个，合并冲突时会静默吞掉登记
        # 中断恢复重验：受管文件按清单原文呈现（None 表示原本不存在），清单自身对审计不可见。
        self.overlay = {}
        self.today = date.today().isoformat()  # 受管写入的日期字段；恢复时沿用清单记录的日期
        self.capture = None         # 非 None 时 write_group 只收集拟写内容，不落盘
        self.op = None              # 本次受管写入的操作输入，写入清单供恢复重算
        self.hotfix_focus = None    # 本次命令针对的 Hotfix 卡号（逐张补票）
        self.sealed_before = None   # Git 历史中有过封记的活跃卡路径，首次用到时查询
        self.card_focus = None      # 本次命令针对的卡号；时限内的其他 Hotfix 不阻断它

    def fork(self):
        """同根新上下文：继承覆盖视图与日期，供内存复核使用。"""
        other = Ctx(self.root)
        other.overlay = dict(self.overlay)
        other.today = self.today
        return other

    # ---- 基础读取 ----
    def read_text(self, rel):
        if rel not in self._text_cache:
            if rel in self.overlay:
                data = self.overlay[rel]
            else:
                p = self.root / rel
                data = p.read_bytes() if p.is_file() else None
            self.original.setdefault(rel, data)
            self._text_cache[rel] = data.decode("utf-8") if data is not None else None
        return self._text_cache[rel]

    def load_json(self, rel):
        if rel not in self._json_cache:
            present = (self.overlay[rel] is not None if rel in self.overlay
                       else (self.root / rel).exists())
            if not present:
                self._json_cache[rel] = None
            else:
                dups = {}

                def keep_last(pairs):
                    seen = set()
                    for key, _ in pairs:
                        if key in seen:
                            dups[key] = dups.get(key, 1) + 1
                        seen.add(key)
                    return dict(pairs)

                try:
                    data = json.loads(self.read_text(rel), object_pairs_hook=keep_last)
                    self.dup_keys[rel] = dups
                    if not isinstance(data, dict):
                        self.hard("JSON_TYPE", None, rel, "JSON 顶层必须为对象")
                        data = None
                    self._json_cache[rel] = data
                except Exception as e:  # noqa: BLE001
                    self.hard("JSON_PARSE", None, rel, "JSON 解析失败: %s" % e)
                    self._json_cache[rel] = None
        return self._json_cache[rel]

    def exists(self, rel):
        if self._json_cache.get(rel) is not None:
            return True
        if rel in self.overlay:
            return self.overlay[rel] is not None
        return (self.root / rel).is_file()

    def topics_in(self, rel):
        txt = self.read_text(rel)
        return set(TOPIC_RE.findall(txt)) if txt else set()

    def git_ok(self):
        if self._git is None:
            try:
                subprocess.run(["git", "rev-parse", "--is-inside-work-tree"],
                               cwd=self.root, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, check=True)
                self._git = True
            except Exception:  # noqa: BLE001
                self._git = False
        return self._git

    def git_out(self, *args):
        """只读 git 查询的标准输出；无 git 或命令失败返回 None。"""
        if self._git is False:
            return None
        try:
            r = subprocess.run(["git"] + list(args), cwd=self.root, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, universal_newlines=True)
        except Exception:  # noqa: BLE001
            self._git = False
            return None
        if r.returncode == 0:
            self._git = True
            return r.stdout
        return None

    def is_shallow(self):
        """仓库是否为浅克隆（历史被截断）。首次探测后按上下文缓存。

        使用 `git rev-parse --is-shallow-repository`（Git 2.15+）；命令不可用时保守
        视为非浅克隆，维持原有硬阻断，不把环境异常误报成通过。
        """
        if self._shallow is None:
            self._shallow = False
            if self.git_ok():
                try:
                    r = subprocess.run(["git", "rev-parse", "--is-shallow-repository"],
                                       cwd=self.root, stdout=subprocess.PIPE,
                                       stderr=subprocess.DEVNULL, universal_newlines=True)
                    self._shallow = r.returncode == 0 and r.stdout.strip() == "true"
                except Exception:  # noqa: BLE001
                    self._shallow = False
        return self._shallow

    def commit_state(self, commit):
        """sync.commit 与 HEAD 的关系（调用前须已确认 git 可用）。

        返回 ancestor / not_ancestor / shallow / unresolved：
        - ancestor：提交为 HEAD 祖先，或合并进行中时为 MERGE_HEAD 祖先；
        - not_ancestor：提交存在但不是祖先（git 返回 1）；
        - shallow：浅克隆缺少该对象，无法核验；
        - unresolved：完整历史中对象缺失或无法解析。
        仅当祖先判定返回非 0/1 时才探测浅克隆，正常仓库零额外 git 调用。
        """
        try:
            r = subprocess.run(["git", "merge-base", "--is-ancestor", str(commit), "HEAD"],
                               cwd=self.root, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL)
        except Exception:  # noqa: BLE001
            return "unresolved"
        if r.returncode == 0:
            return "ancestor"
        if r.returncode == 1:
            # 合并尚未提交时 HEAD 仍是目标分支，被合入一侧由 MERGE_HEAD 指向，两侧共同构成合并结果。
            merging = (self.git_out("rev-parse", "--verify", "--quiet", "MERGE_HEAD") or "").strip()
            if merging and self.git_out("merge-base", "--is-ancestor", str(commit), merging) is not None:
                return "ancestor"
            return "not_ancestor"
        return "shallow" if self.is_shallow() else "unresolved"

    # ---- findings ----
    def add(self, sev, code, card, path, msg, hint=None):
        """唯一发出路径：注册表提供默认 hint，调用点可传更具体的一条覆盖。"""
        meta = CHECKS.get(code)
        if card is not None and not isinstance(card, str):
            card = None  # 非法身份（数组、对象等）降为无卡号，路径与字段保留在 path/msg 中
        self.findings.append({"sev": sev, "code": code, "card": card, "path": path, "msg": msg,
                              "hint": hint if hint is not None else (meta[2] if meta else "")})

    def hard(self, code, card, path, msg, hint=None):
        self.add("ERROR", code, card, path, msg, hint)

    def soft(self, code, card, path, msg, hint=None):
        self.add("WARN", code, card, path, msg, hint)

    def advisory(self, code, card, path, msg, hint=None):
        self.add("ADVISORY", code, card, path, msg, hint)


def is_readme(rel):
    return Path(rel).name.lower() == "readme.md"


def own_hotfix_warning(finding, cid):
    """仅本张 C 卡可在保留未闭环告警时补票。"""
    return (cid is not None and finding["card"] == cid and finding["sev"] == "WARN"
            and finding["code"] == "HOTFIX_OPEN" and finding["path"].startswith("docs/devel/change/"))


def checks_of(card):
    """变更轨读 verification.checks，任务轨读 acceptance.checks。"""
    if isinstance(card.get("verification"), dict) and card["verification"].get("checks"):
        return card["verification"]["checks"]
    if isinstance(card.get("acceptance"), dict) and card["acceptance"].get("checks"):
        return card["acceptance"]["checks"]
    return []


def runid_ok(rid):
    rid = str(rid or "").strip()
    return bool(RUNID_RE.match(rid)) and "http" not in rid and "://" not in rid


def mentions(text, cid):
    """卡号整词出现：C001 不命中 C0011，HTML 注释中的语法示例不算互链。"""
    text = HTML_COMMENT_RE.sub("", text or "")
    return re.search(r"(?<![A-Za-z0-9_])%s(?![A-Za-z0-9_])" % re.escape(cid), text) is not None


def norm_version(v):
    """发布批次比较忽略前导 v：`v0.1.0` 与 `0.1.0` 视为同一批次。"""
    return v.strip().lstrip("vV") if isinstance(v, str) else ""


def version_key(v):
    """取版本号开头的数字段用于比较先后（`0.12.0+` 视为 0.12.0）；末尾补零不影响比较，无法解析返回 None。"""
    m = re.match(r"\d+(?:\.\d+)*", norm_version(v))
    if not m:
        return None
    key = [int(p) for p in m.group(0).split(".")]
    while len(key) > 1 and key[-1] == 0:
        key.pop()
    return tuple(key)


def ledger_cards(idx, track):
    # 任务模板使用 tasks；兼容已经使用 cards 的项目，不迁移其索引结构。
    return idx.get("tasks", idx.get("cards", {})) if track == "task" else idx.get("cards", {})


def batch_manifests(ctx):
    """归档批次总账：docs/archive/<批次>/index.json 且声明 adflow-archive-batch-v1。

    未声明该 schema 的批次根文件（如项目自建快照）不按清单解析，也不新增检查。
    """
    base = ctx.root / "docs" / "archive"
    if not base.is_dir():
        return []
    found = []
    for p in sorted(base.glob("*/index.json")):
        rel = str(p.relative_to(ctx.root))
        if BATCH_SCHEMA not in (ctx.read_text(rel) or ""):
            continue
        data = ctx.load_json(rel)
        if isinstance(data, dict) and data.get("$schema") == BATCH_SCHEMA:
            found.append(rel)
    return found


def ledger_rel(ctx, value):
    """总账 file 归一化为项目内相对路径；绝对路径、越界、反斜杠与空值返回 None。"""
    if not isinstance(value, str) or not value.strip() or "\\" in value:
        return None
    if Path(value).is_absolute():
        return None
    try:
        return str((ctx.root / value).resolve().relative_to(ctx.root))
    except ValueError:
        return None


def disk_rel(ctx, rel):
    """按目录项的实际写法返回项目内相对路径。

    大小写或 Unicode 规范化不敏感的文件系统（macOS、Windows）上，01-CORE.md 也能打开 01-core.md；
    设计路径须先换成磁盘上的实际写法，再与登记匹配并落盘。找不到唯一目录项时原样返回。
    """
    if rel is None:
        return None
    current, parts = ctx.root, []
    for part in Path(rel).parts:
        try:
            names = os.listdir(str(current))
        except OSError:
            return rel
        if part not in names:
            key = unicodedata.normalize("NFC", part).casefold()
            alike = [n for n in names if unicodedata.normalize("NFC", n).casefold() == key]
            if len(alike) != 1:
                return rel
            part = alike[0]
        parts.append(part)
        current = current / part
    return str(Path(*parts)) if parts else rel


def cell(value):
    """单行文本：折叠换行、转义表格竖线，空值显示为 —。"""
    text = " ".join(str(value).split()) if value not in (None, "") else ""
    return text.replace("|", "\\|") or "—"


def known_gap(check):
    """验收项写明的已知缺口；只有如实记为 false 的项才算，供用户确认时一并接受。"""
    return str(check.get("gap") or "").strip() if check.get("result") is False else ""


def checks_accepted(card):
    """每项为 true，或为写明缺口的 false。轻量卡不签收，不能接受缺口；全部是缺口等于没有验收。"""
    checks = checks_of(card)
    return any(c.get("result") is True for c in checks) and all(
        c.get("result") is True or (known_gap(c) and not is_light(card)) for c in checks)


def mark(result):
    return "✓" if result is True else ("✗" if result is False else "待定")


def issue_summary(ctx, cid):
    """按严重度聚合问题码；与本卡相关的码加 [本卡] 标注。ADVISORY 段始终输出。"""
    parts = []
    for sev in ("ERROR", "WARN", "ADVISORY"):
        counts, own = {}, set()
        for f in ctx.findings:
            if f["sev"] == sev:
                counts[f["code"]] = counts.get(f["code"], 0) + 1
                if f["card"] == cid:
                    own.add(f["code"])
        items = []
        for code, n in sorted(counts.items()):
            tag = ("[本卡]" if n == 1 else "[含本卡]") if code in own else ""
            items.append("%s%s%s" % (code, "×%d" % n if n > 1 else "", tag))
        if items or sev == "ADVISORY":
            parts.append("%s %s" % (sev, ", ".join(items) or "无"))
    return " · ".join(parts)


def digest(value):
    data = json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"))
    return hashlib.sha256(data.encode()).hexdigest()


def proof_of(card, track):
    return card.get("verification" if track == "change" else "acceptance") or {}


def handoff_of(card):
    return card["handoff"] if isinstance(card.get("handoff"), dict) else {}


def is_light(card):
    """轻量 C 卡：不挂设计、不单独签收，实测后直接关闭。"""
    return card.get("lane") in ("light", "micro")


def light_gap(card):
    """轻量卡唯一必须写明的内容：为什么改、改成什么。"""
    changes = card.get("changes") if isinstance(card.get("changes"), list) else []
    return not (str(card.get("why") or "").strip()
                and any(isinstance(c, dict) and str(c.get("after") or "").strip() for c in changes))


def hotfix_days(card, today):
    """Hotfix 建卡至今的整日数；未记录建卡日期或格式无效时返回 None。"""
    try:
        parts = [[int(p) for p in str(v).split("-")] for v in (card.get("created"), today)]
        return (date(*parts[1]) - date(*parts[0])).days
    except (TypeError, ValueError):
        return None


HOTFIX_GRACE_DAYS = 1  # 只有日期精度：建卡当日与次日视为 24 小时补票期内


def seal_of(card):
    return card["seal"] if isinstance(card.get("seal"), dict) else {}


def seal_digest(card, track):
    """封记覆盖终态所依据的内容；归档时才填的 sync.tag、协作字段与 gate 不在其中。"""
    parts = [card.get("id"), card.get("status"), card.get("lane"), proof_of(card, track),
                   card.get("tasks"), card.get("depends_on"), card.get("cancellation"),
                   (card.get("sync") or {}).get("commit")]
    if card.get("workflow") == 2 or card.get("requires") or handoff_of(card).get("integration"):
        parts.extend([card.get("requires"), card.get("implements"), card.get("discussion"),
                      handoff_of(card).get("integration")])
    return digest(parts)


def seal(card, track, today):
    """仅由受管写入调用。封记用于发现绕过流程的改动，不是防伪签名。"""
    if "contract" in seal_of(card):
        card["seal"] = {"contract": card["seal"]["contract"], "status": card["status"], "at": today,
                        "rejections": len(card.get("rejections") or []), "digest": seal_digest(card, track)}


def seal_issue(card, track):
    """新模板的卡须经受管写入进入终态；没有 created 与 seal 的旧卡不追溯。"""
    saved = seal_of(card)
    if card.get("status") not in TERMINAL | {CANCELLED}:
        return None
    if "contract" not in saved:  # created 与 seal 由同一版模板写入，只剩前者说明封记被去掉
        return "缺少封记字段 seal.contract" if card.get("created") else None
    if saved.get("status") != card["status"]:
        return "状态 %s 未经 --sync/--cancel 写入" % card["status"]
    if saved.get("rejections") != len(card.get("rejections") or []):
        return "驳回后未重新同步 %s" % card["status"]
    # verified 之后仍可重测换证，由收口基准核对；真正终态的内容不得再变。
    if card["status"] in SETTLED and saved.get("digest") != seal_digest(card, track):
        return "同步后验收记录、工作项或 sync.commit 被改动"
    return None


def contract(card, track):
    return [{k: c.get(k) for k in ("item", "true_if", "false_if", "rule") if k != "rule" or k in c}
            for c in proof_of(card, track).get("checks") or []]


def check_duplicate_keys(ctx, idx_rel):
    """同一登记表内卡号重名：解析时只保留最后一条，另一张卡的登记被静默吞掉。"""
    for key, n in sorted((ctx.dup_keys.get(idx_rel) or {}).items()):
        if CARD_ID_RE.fullmatch(key):
            ctx.hard("LEDGER_DUPLICATE_KEY", key, idx_rel,
                     "总账中卡号 %s 登记了 %d 次（JSON 重名键只保留最后一条，常见于合并冲突保留两侧登记）；"
                         "先修正卡号及引用" % (key, n))




# 编号只取设计正文，跳过代码围栏内的示例。
def design_lines(text):
    fence = None
    for line in (text or "").splitlines():
        match = re.match(r"^\s*(`{3,}|~{3,})", line)
        if match:
            if fence is None:
                fence = match[1]
            elif match[1].startswith(fence):
                fence = None
        elif fence is None:
            yield line


def design_rules(text):
    rules = {}
    for line in design_lines(text):
        match = re.match(r"^\s*(?:[-*+] |#+ )?\**(R\d+(?:\.\d+)+)\**(?:[：: ]+)(.+)", line)
        if match:
            rules[match[1]] = match[2].strip() if match[1] not in rules else None
    return rules


def rule_checks(card, rules):
    """只约束声明编号的卡，兼容以章节名为依据的旧设计。"""
    assigned = card.get("implements") or []
    if not isinstance(assigned, list) or not all(isinstance(k, str) for k in assigned):
        return ["implements 须为编号数组"]
    if len(assigned) != len(set(assigned)):
        return ["implements 存在重复编号"]
    checked = set()
    for item in checks_of(card):
        keys = item.get("rule") or []
        if isinstance(keys, str):
            keys = [keys]
        if not isinstance(keys, list) or not all(isinstance(k, str) for k in keys):
            return ["检查的 rule 须为编号或编号数组"]
        checked.update(keys)
    skipped = card.get("unchecked", {})
    if not isinstance(skipped, dict) or any(not isinstance(v, str) or not v.strip() for v in skipped.values()):
        return ["unchecked 须按编号写明免查理由"]
    absent = [k for k in assigned if not rules.get(k)]
    extra = (checked | set(skipped)) - set(assigned)
    missing = set(assigned) - checked - set(skipped)
    return [label + "、".join(sorted(keys)) for label, keys in (
        ("设计规则不存在或重号：", absent), ("检查超出引用：", extra), ("缺少检查或理由：", missing)) if keys]


def discussion(text, topic):
    matches = []
    for line in design_lines(text):
        match = re.fullmatch(r"\s*<!--\s*@grill:\s*(\{.*\})\s*-->\s*", line)
        if match:
            try:
                record = json.loads(match[1])
            except ValueError:
                continue
            if isinstance(record, dict) and record.get("topic") == topic:
                matches.append(record)
    return matches[0] if len(matches) == 1 else {}


def discussion_gap(record, rules):
    level = record.get("level")
    if level not in ("L1", "L2", "L3"):
        return "设计须有唯一匹配主题的 @grill 讨论记录（L1–L3）"
    required = ["question", "decision", "approval"]
    if level == "L3":
        required.extend(["architecture", "interfaces", "failure", "acceptance"])
    for field in required:
        if not isinstance(record.get(field), str) or not record[field].strip():
            return "@grill 缺少 " + field
    scope = record.get("rules", [])
    if not isinstance(scope, list) or not all(isinstance(k, str) for k in scope):
        return "@grill rules 须为编号数组"
    if set(rules) - set(scope):
        return "引用规则超出 @grill 批准范围"
    return None


def dependency_error(edges):
    if not isinstance(edges, list):
        return "requires 须为数组"
    for edge in edges:
        if (not isinstance(edge, dict) or set(edge) - {"id", "kind", "step", "rule", "version"}
                or not all(isinstance(v, str) and v.strip() for v in edge.values())
                or not CARD_ID_RE.fullmatch(edge.get("id", ""))
                or edge.get("kind") not in ("contract", "implementation", "completion", "integration")):
            return "依赖须指定上游 id 和 kind，可选 step、rule、version"
        if edge["kind"] == "contract" and not (edge.get("rule") and edge.get("version")):
            return "契约依赖须指定上游 rule 和设计提交 version"
    return None


def dependencies(card):
    edges = card.get("requires", [])
    return ([{"id": dep, "kind": "completion"} for dep in card.get("depends_on") or []]
            + ([] if dependency_error(edges) else edges))
