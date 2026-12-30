#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""单卡/全局流程门禁、归档终态扫描、发版预检与初始化 DoD。"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from . import VERSION
from .core import (
    BASE_FILES, BATCH_KEYS, BATCH_SCHEMA, CANCELLED, CARD_ID_RE, CLOSED,
    HOTFIX_GRACE_DAYS, HTML_COMMENT_RE, JOURNAL, LEGACY_FILES, PATH_KEYS, PLACEHOLDER,
    PLACEHOLDER_FIELDS, PLACEHOLDER_VALUES, SETTLED, SRC_PATH_RE, STANDARD_FILES,
    STATUSES, TAG_COMMENT_RE, TAG_RE, TERMINAL, TOOL_FILES, TOOL_VERSION_RE,
    TOPIC_KEYS, TOPIC_RE, TRACK_TERMINAL, TRANSITIONS,
    dependencies, dependency_error, design_rules, digest, discussion, discussion_gap, rule_checks,
    batch_manifests, check_duplicate_keys, checks_accepted, checks_of, digest, disk_rel, hotfix_days, is_light,
    is_readme, known_gap,
    ledger_cards, ledger_rel, legacy_schema_target, mentions, norm_version, runid_ok, seal_issue, seal_of, version_key,
)

def check_card_shape(ctx, card, cid, rel, full=True):
    """仅校验后续读取必需的类型；归档卡只读取身份和状态。"""
    valid = True

    # 非法身份不能作为诊断卡号（数组/对象不可哈希），降为无卡号并保留路径与字段。
    owner = cid if isinstance(cid, str) else None

    def require(ok, field, kind):
        nonlocal valid
        if not ok:
            ctx.hard("JSON_TYPE", owner, rel, "%s 必须为%s" % (field, kind))
            valid = False

    if not isinstance(cid, str):
        ctx.hard("JSON_TYPE", None, rel, "id 必须为字符串（实际为 %s）" % type(cid).__name__)
        valid = False
    require(isinstance(card.get("status"), str), "status", "字符串")
    if not full:
        return valid
    for field in ("target", "verification", "acceptance", "sync", "gate", "design", "cancellation", "seal"):
        value = card.get(field)
        require(value is None or isinstance(value, dict), field, "对象或 null")
        if isinstance(value, dict):
            for key in (("design_doc", "design_topic") if field == "target" else
                        ("doc",) if field == "design" else ()):
                require(value.get(key) is None or isinstance(value[key], str),
                        "%s.%s" % (field, key), "字符串或 null")
            if field in ("verification", "acceptance"):
                checks = value.get("checks")
                require(checks is None or (isinstance(checks, list) and
                        all(isinstance(c, dict) for c in checks)),
                        field + ".checks", "对象数组或 null")
    deps = card.get("depends_on")
    require(deps is None or (isinstance(deps, list) and all(isinstance(d, str) for d in deps)),
            "depends_on", "字符串数组或 null")
    if card.get("workflow") == 2 and "areas" in card:
        require(isinstance(card["areas"], list) and all(isinstance(a, str) for a in card["areas"]),
                "areas", "模块名数组")
    if card.get("workflow") == 2 or "requires" in card:
        error = dependency_error(card.get("requires", []))
        require(not error, "requires", error)
    for field in ("rejections", "changes", "tasks"):
        value = card.get(field)
        require(value is None or (isinstance(value, list) and
                all(isinstance(item, dict) for item in value)), field, "对象数组或 null")
    return valid


def check_status(ctx, card, cid, rel, track):
    status = card.get("status")
    if not isinstance(status, str) or status not in STATUSES[track]:
        ctx.hard("STATUS_INVALID", cid, rel, "%s 轨不支持状态 %r" % (track, status))


# ---- 单卡结构校验（与终态无关，任何 status 都查）----
def check_structural(ctx, card, cid, rel, track):
    t = card.get("target", {}) or {}
    doc = t.get("design_doc")
    topic = t.get("design_topic")

    if card.get("lane") is not None and card.get("lane") not in (
            ("standard", "major") if track == "change" else ("single", "standard", "stage")):
        issues = [text for bad, text in (
            (not is_light(card), "未知的卡片子类型"), (track != "change", "仅变更卡可用轻量流程"),
            (card.get("is_hotfix"), "Hotfix 须走标准 C 卡"),
            ((card.get("design") or {}).get("modified") is True, "改动设计规则须走标准 C 卡")) if bad]
        if issues:
            ctx.hard("LIGHT_SCOPE", cid, rel, "、".join(issues))

    # P1 设计挂接（轻量卡可不挂设计；挂接了就照常核对）
    if not doc and is_light(card):
        pass
    elif not doc:
        ctx.hard("DESIGN_DOC_MISSING", cid, rel, "缺少 target.design_doc（文档先行：必须先挂接现行基线设计）")
    elif is_readme(doc):
        ctx.hard("NO_README_AS_DESIGN_DOC", cid, rel, "design_doc 指向 README: %s" % doc)
    elif not ctx.exists(doc):
        ctx.hard("DESIGN_DOC_MISSING", cid, rel, "设计文档不存在: %s" % doc)
    elif topic and topic not in ctx.topics_in(doc):
        ctx.hard("TOPIC_ANCHOR_MISSING", cid, rel, "@%s 锚标未出现在 %s" % (topic, doc))
    design_doc = (card.get("design") or {}).get("doc")
    if design_doc and is_readme(design_doc):
        ctx.hard("NO_README_AS_DESIGN_DOC", cid, rel, "design.doc 指向 README: %s" % design_doc)

    if card.get("workflow") == 2 and doc and ctx.exists(doc) and card["status"] not in SETTLED:
        text = ctx.read_text(doc)
        assigned = card.get("implements") or []
        issues = rule_checks(card, design_rules(text))
        if track == "task" or card.get("discussion") or (card.get("design") or {}).get("modified") is True:
            record = discussion(text, topic)
            error = discussion_gap(record, assigned if not issues else [])
            if error or card.get("discussion") != digest(record):
                issues.append(error or "讨论依据已变化，请重新核对批准范围")
        for issue in issues:
            ctx.hard("CONTRACT_INCOMPLETE", cid, rel, issue)

    # P5 期望必填，失败条件可选
    for c in checks_of(card):
        ti = c["true_if"].strip() if isinstance(c.get("true_if"), str) else ""
        fi = str(c.get("false_if", "")).strip()
        if not ti:
            ctx.hard("CONTRACT_INCOMPLETE", cid, rel, "checks[].true_if 缺失: %r" % c.get("item"))
        elif ti == fi:
            ctx.hard("CONTRACT_SYMMETRIC", cid, rel, "true_if 与 false_if 相同: %r" % c.get("item"))

    if card.get("requires"):
        from .views import dependency_plan
        plan = dependency_plan(ctx, card)
        for edge in plan["edges"]:
            if edge["id"] not in ctx.all_ids or edge["id"] == cid or edge.get("invalid_step"):
                ctx.hard("DEP_DANGLING", cid, rel, "缺少有效上游或步骤：" + edge["id"])
        if cid == ctx.proposed_id and card["status"] in TERMINAL and plan["delivery"]:
            ctx.hard("DEP_NOT_COMPLETED", cid, rel, "、".join(plan["delivery"]))

    # P12 悬空依赖（任务卡，任何状态都查存在性）
    for dep in card.get("depends_on", []) or []:
        if dep not in ctx.all_ids:
            ctx.hard("DEP_DANGLING", cid, rel, "depends_on 引用了不存在的卡: %s" % dep)

    # P6 脱钩物理路径（软）
    def scan(obj):
        if isinstance(obj, dict):
            for k, v in obj.items():
                if k in PATH_KEYS:
                    vals = v if isinstance(v, list) else [v]
                    for s in vals:
                        if isinstance(s, str) and SRC_PATH_RE.search(s):
                            ctx.soft("DECOUPLING_VIOLATION", cid, rel,
                                     "卡片硬编码源码物理路径（应只声明 module/component/capability）: %s" % s)
                else:
                    scan(v)
        elif isinstance(obj, list):
            for v in obj:
                scan(v)
    scan(card)


# ---- 单卡终态前置（状态感知）----
def check_state(ctx, card, cid, rel, track):
    status = card.get("status")
    checks = checks_of(card)
    v = card.get("verification", {}) if isinstance(card.get("verification"), dict) else {}
    acc = card.get("acceptance", {}) if isinstance(card.get("acceptance"), dict) else {}
    run_id = v.get("run_id") or acc.get("run_id")
    quote = v.get("user_quote")
    signoff = v.get("signoff")

    if status == CANCELLED:
        note = card.get("cancellation") or {}
        if not all(str(note.get(k) or "").strip() for k in ("date", "reason", "user_quote")):
            ctx.hard("REJECTION_NO_AUDIT", cid, rel, "cancelled 卡缺少 cancellation 的日期、理由或人工确认原话")

    if status in TERMINAL:
        if not runid_ok(run_id):
            ctx.hard("EVIDENCE_RUNID", cid, rel, "run_id 为空或含内网/非法格式: %r" % run_id)
        if track == "change" and not is_light(card):
            # 只核对是否记录；措辞长短不能说明原话真伪。
            if not str(quote or "").strip():
                ctx.hard("EVIDENCE_QUOTE", cid, rel, "缺少人类原话 user_quote（严禁 AI 自导自演代签）")
            if not str(signoff or "").strip():
                ctx.hard("EVIDENCE_SIGNOFF", cid, rel, "缺少 signoff")
        if any(c.get("result") is None for c in checks):
            ctx.hard("CHECK_RESULT_MISSING", cid, rel, "存在 result 未裁决的验收项（二值契约必须落 true/false）")

    if status in CLOSED:
        # P8 commit 祖先（浅克隆历史不可核验时降级为 WARN，见设计 06）
        commit = (card.get("sync", {}) or {}).get("commit")
        if not ctx.git_ok():
            ctx.soft("COMMIT_SKIPPED_NO_GIT", cid, rel, "无 git 环境，跳过 commit 祖先校验")
        elif not commit:
            ctx.hard("COMMIT_MISSING", cid, rel, "终态卡缺少 sync.commit")
        else:
            state = ctx.commit_state(commit)
            if state == "shallow":
                ctx.soft("COMMIT_SHALLOW_UNVERIFIED", cid, rel,
                         "浅克隆缺少提交对象，无法核对祖先（非伪造结论）: %s" % commit)
            elif state != "ancestor":
                reason = "无法解析为本地提交对象" if state == "unresolved" else "非 HEAD 祖先"
                landed = (ctx.git_out("log", "-1", "--format=%H", "--", rel) or "").strip()
                ctx.hard("COMMIT_NOT_ANCESTOR", cid, rel,
                         "sync.commit %s: %s。若经 squash 或 rebase 合入，核对后用 --card %s --relink %s 重新关联；"
                         "否则按无效证据处理" % (reason, commit, cid, landed[:12] or "<主干上的提交>"))
        # P9 CHANGELOG 互链（软）
        if status == "closed" and not is_light(card):
            if not mentions(ctx.read_text("CHANGELOG.md"), cid):
                ctx.soft("CHANGELOG_LINK_MISSING", cid, rel, "closed 卡号未出现在 CHANGELOG.md")
        # P12 前置闭环（任务卡 completed）
        if status == "completed":
            for dep in card.get("depends_on", []) or []:
                dc = ctx.all_ids.get(dep)
                if dc is not None and dc.get("status") != "completed":
                    ctx.hard("DEP_NOT_COMPLETED", cid, rel, "前置任务 %s 尚未 completed" % dep)

    if status == "rejected":
        rej = card.get("rejections") or []
        if not rej or any(not str(r.get("reason", "")).strip() for r in rej):
            ctx.hard("REJECTION_NO_AUDIT", cid, rel, "rejected 卡缺少含 reason 的驳回审计记录")

    # P13 hotfix 未闭环（软）。命令针对其他卡时：Hotfix 之间始终逐张补票；普通卡只在补票期内放行，
    # 逾期或建卡日期未知时恢复阻断，避免补票被无限搁置。
    if card.get("is_hotfix") and status in ("draft", "pending", "in_progress"):
        days = hotfix_days(card, ctx.today)
        if days is not None and days < -1:  # 容许跨时区差一天；更晚的日期不可信，不得借此延长补票期
            days = None
        in_grace = days is not None and days <= HOTFIX_GRACE_DAYS
        other = ctx.card_focus and ctx.card_focus != cid
        if other and (ctx.hotfix_focus or in_grace):
            ctx.advisory("HOTFIX_PARALLEL", cid, rel, "hotfix 卡仍未闭环；不阻断本次针对的 %s" % ctx.card_focus)
        else:
            ctx.soft("HOTFIX_OPEN", cid, rel, "hotfix 卡仍未闭环，需在故障恢复后 24h 内补票" + (
                "" if in_grace else "；建卡日期缺失或无效，按逾期处理" if days is None else "；建卡已 %d 天，已逾期" % days))

    # P3 gate 追责 + 证伪
    if status in CLOSED and cid != ctx.proposed_id and cid not in ctx.record_ids:
        gate = card.get("gate", {}) or {}
        if gate.get("exit_code") != 0:
            ctx.hard("GATE_EXIT_NONZERO", cid, rel,
                     "终态卡未记录 adflow-verify gate.exit_code==0（收口前必须过门禁并回写）")


def check_commit_evidence(ctx, card, cid, rel, track):
    """新收口的交付提交须为提交号，且提交树与实测快照（T）或 C 卡收口基准一致。

    只检查本次拟转入 completed/closed 的卡；历史终态卡不追溯。无法解析的对象由祖先检查报告。
    """
    from .views import acceptance_digest, closure_tree, commit_tree, implementation_file
    commit = str((card.get("sync") or {}).get("commit") or "").strip()
    if not commit or not ctx.git_ok():
        return
    if not re.fullmatch(r"[0-9a-fA-F]{7,64}", commit):
        ctx.advisory("COMMIT_EVIDENCE_GAP", cid, rel,
                     "sync.commit 须为提交号，不接受 HEAD、分支、标签等可变引用: %s" % commit)
        return
    full = (ctx.git_out("rev-parse", "--verify", "--quiet", commit + "^{commit}") or "").strip()
    if not full:
        return  # 缺失、歧义或浅克隆不可见：COMMIT_NOT_ANCESTOR / COMMIT_SHALLOW_UNVERIFIED 已覆盖
    if not full.lower().startswith(commit.lower()):
        # Git 先把短名解析为同名分支或标签（如 20261215、abcdef1），它会随引用移动，不是提交号。
        ctx.advisory("COMMIT_EVIDENCE_GAP", cid, rel,
                     "sync.commit %s 解析为同名分支或标签（指向 %s），不是提交号；请填写提交 SHA" % (commit, full[:12]))
        return
    tree = commit_tree(ctx, full)
    if tree is None:
        ctx.advisory("COMMIT_EVIDENCE_GAP", cid, rel, "无法读取交付提交树")
        return
    note = card.get("handoff") if isinstance(card.get("handoff"), dict) else {}
    tested = note.get("tested") if isinstance(note.get("tested"), dict) else {}
    if track == "task" or is_light(card):
        # 未绑定实测时由同步缺口“实测未绑定”拦截，这里不重复提示。
        if tested.get("snapshot") and digest(tree) != tested["snapshot"]:
            ctx.advisory("COMMIT_EVIDENCE_GAP", cid, rel,
                         "交付提交 %s 的实现与实测快照不一致（缺少已实测的改动，或含未经实测的改动）%s"
                         % (commit, differing_paths(ctx, full, implementation_file)))
    elif note.get("integration") and tested.get("snapshot"):
        if digest(tree) != tested["snapshot"]:
            ctx.advisory("COMMIT_EVIDENCE_GAP", cid, rel, "交付提交与集成前的单卡实测不一致")
    elif note.get("accepted") and acceptance_digest(
            card, {"closure_snapshot": digest(closure_tree(ctx, tree, card))}) != note["accepted"]:
        ctx.advisory("COMMIT_EVIDENCE_GAP", cid, rel,
                     "交付提交 %s 与 verified 时固定的收口基准不一致（仅允许根 CHANGELOG 与本卡设计正文差异）" % commit)


def differing_paths(ctx, full, implementation_file):
    """列出提交与当前工作区不同的实现文件（同步要求实测与工作区一致，故即与实测快照的差异）。"""
    changed = (ctx.git_out("diff", "--no-ext-diff", "--no-renames", "--relative", "--name-only", "-z",
                           full, "--", ".") or "").split("\0")
    untracked = (ctx.git_out("ls-files", "--others", "--exclude-standard", "-z", "--", ".") or "").split("\0")
    names = sorted({n for n in changed + untracked if n and implementation_file(n)})
    if not names:
        return ""
    shown = "、".join(names[:5]) + ("等 %d 个" % len(names) if len(names) > 5 else "")
    return "；与当前工作区不同的文件：%s（未跟踪文件也计入实测快照）" % shown


def lost_seal(ctx, card, rel):
    """看似旧模板的终态卡，若在 Git 历史中有过封记，说明 created 与 seal 被一并去掉。"""
    if (card.get("status") not in CLOSED | {CANCELLED} or card.get("created") or "contract" in seal_of(card)
            or not rel.startswith("docs/devel/")):
        return None
    if ctx.sealed_before is None:  # 只在活跃区有这类卡时查一次历史
        pools = ("docs/devel/change", "docs/devel/task")
        ctx.sealed_before = set((ctx.git_out("-c", "core.quotePath=false", "log", "--format=", "--name-only", "--relative",
                                             "--no-renames", '-S"seal": {', "--", *pools) or "").split("\n"))
    return "Git 历史中有过封记，现已去掉 created 与 seal" if rel in ctx.sealed_before else None


def check_card(ctx, card, cid, rel, track):
    before = len([f for f in ctx.findings if f["card"] == cid and f["sev"] == "ERROR"])
    if card.get("status") != CANCELLED:  # 取消的卡只核对取消依据，不再要求设计与契约可用
        check_structural(ctx, card, cid, rel, track)
    check_state(ctx, card, cid, rel, track)
    broken = (seal_issue(card, track) or lost_seal(ctx, card, rel)) if cid != ctx.proposed_id else None
    if broken:
        ctx.hard("SEAL_BROKEN", cid, rel, broken)
    # gate 证伪：声称已过门禁但实测有硬违规 → 追责
    if (cid != ctx.proposed_id and cid not in ctx.record_ids and card.get("status") in CLOSED
            and (card.get("gate", {}) or {}).get("exit_code") == 0):
        after = [f for f in ctx.findings if f["card"] == cid and f["sev"] == "ERROR"]
        if len(after) > before:
            ctx.hard("GATE_CLAIM_CONTRADICTION", cid, rel,
                     "卡片声称 gate.exit_code==0，但实测存在硬违规（伪造/漏跑门禁）")


def check_legacy_templates(ctx):
    idx = ctx.load_json("docs/index.json") or {}
    if "standards" in idx:
        for legacy in (LEGACY_FILES["docs/standards/change-template.json"],
                       LEGACY_FILES["docs/standards/task-template.json"]):
            if ctx.exists(legacy):
                ctx.hard("LEGACY_TEMPLATE_EXISTS", None, legacy,
                         "已启用 standards 规范，旧模板 %s 必须删除" % legacy)


def same_milestone(a, b):
    """判断两个里程碑标签是否指同一里程碑（ID、标题或带后缀的标题）。

    只认整词边界（`-`、空格、括号），因此 `M1` 不会误匹配 `M10`。
    """
    a, b = str(a).strip(), str(b).strip()
    if not a or not b:
        return False
    if a == b:
        return True
    shorter, longer = (a, b) if len(a) <= len(b) else (b, a)
    return any(longer.startswith(shorter + sep) for sep in ("-", " ", "(", "（"))


def milestone_members(mid, milestone, reg):
    """解析里程碑的成员任务号。

    真实项目存在三种登记形态，任一形态都应能定位成员：
    1. 里程碑对象自带 `tasks` 成员清单（模板结构）；
    2. 任务登记的 `milestone` 字段填里程碑 ID；
    3. 任务登记的 `milestone` 字段填里程碑标题（可能带 “(已发版归档)” 一类后缀）。
    """
    aliases = {str(mid)}
    title = milestone.get("title")
    if isinstance(title, str) and title.strip():
        aliases.add(title.strip())
        stripped = re.sub(r"\s*[（(][^）)]*[）)]\s*$", "", title.strip())
        if stripped:
            aliases.add(stripped)
    members = set()
    listed = milestone.get("tasks")
    if isinstance(listed, list):
        members.update(str(t) for t in listed if isinstance(t, str))
    for cid, ent in reg.items():
        if not isinstance(ent, dict):
            continue
        label = ent.get("milestone")
        if isinstance(label, str) and any(same_milestone(label, a) for a in aliases):
            members.add(str(cid))
    return members


def check_milestones(ctx):
    """里程碑标记与成员任务状态矛盾时旁路观察，不提高硬门槛。"""
    idx_rel = "docs/devel/task/index.json"
    idx = ctx.load_json(idx_rel) or {}
    milestones = idx.get("milestones")
    if not isinstance(milestones, dict):
        return
    reg = idx.get("tasks", idx.get("cards", {}))
    if not isinstance(reg, dict):
        reg = {}
    for mid, m in milestones.items():
        # list 型里程碑（仅成员清单、无状态字段）没有可矛盾的状态标记，跳过。
        if not (isinstance(m, dict) and m.get("status") == "completed"):
            continue
        for cid in sorted(milestone_members(mid, m, reg)):
            ent = reg.get(cid)
            if (isinstance(ent, dict) and ent.get("status") is not None
                    and ent.get("status") not in ("completed", CANCELLED)):
                ctx.advisory("MILESTONE_STATUS_DRIFT", cid, idx_rel,
                             "里程碑 %s 标记 completed，但该任务状态为 %r（里程碑须与成员卡对齐）"
                             % (mid, ent.get("status")))


# ---- 全局检查 ----
def check_design_routes(ctx):
    """设计文档机器路由：仅在 devel index 声明 designs 时生效，旧布局保持只读兼容。"""
    rel_idx = "docs/devel/index.json"
    idx = ctx.load_json(rel_idx)
    if not isinstance(idx, dict):
        return
    subsystems = idx.get("subsystems")
    if not isinstance(subsystems, list):
        return
    design = next((s for s in subsystems
                   if isinstance(s, dict) and s.get("name") == "design"), None)
    if not isinstance(design, dict) or "designs" not in design:
        return  # 旧布局或尚未建立机器路由：不追溯要求
    if not isinstance(design["designs"], list):
        ctx.advisory("DESIGN_ROUTE_DRIFT", None, rel_idx,
                     "design 子系统的 designs 必须为数组")
        return
    registered = {}
    for i, entry in enumerate(design["designs"]):
        if (not isinstance(entry, dict) or not isinstance(entry.get("file"), str)
                or not entry["file"].strip()):
            ctx.advisory("DESIGN_ROUTE_DRIFT", None, rel_idx,
                         "designs[%d] 必须含非空 file 路径" % i)
            continue
        rel = entry["file"]
        # 登记路径按项目内规范路径匹配，./ 或 .. 写法不被误报为未登记。
        canonical = disk_rel(ctx, ledger_rel(ctx, rel)) or rel
        registered[canonical] = entry
        if not ctx.exists(canonical):
            ctx.advisory("DESIGN_ROUTE_DRIFT", None, rel_idx,
                         "designs[%d] 指向不存在的设计文档: %s" % (i, rel))
            continue
        topic = entry.get("topic")
        if topic is not None and not isinstance(topic, str):
            ctx.advisory("DESIGN_ROUTE_DRIFT", None, rel_idx,
                         "designs[%d].topic 必须为字符串" % i)
        elif topic and topic not in ctx.topics_in(canonical):
            ctx.advisory("DESIGN_ROUTE_DRIFT", None, rel_idx,
                         "designs[%d] 主题 @%s 未出现在 %s" % (i, topic, rel))
    design_dir = ctx.root / "docs/devel/design"
    if design_dir.is_dir():
        for path in sorted(design_dir.glob("*.md")):
            if path.name == "README.md":
                continue
            rel = str(path.relative_to(ctx.root))
            if rel not in registered:
                ctx.advisory("DESIGN_ROUTE_DRIFT", None, rel,
                             "设计文档未登记到 docs/devel/index.json designs；"
                             "补齐 file/topic/status/title 或确认其为非基线草稿")


def check_globals(ctx):
    check_legacy_templates(ctx)
    check_milestones(ctx)
    # P11 零沉淀：todo 行内含已存在卡号
    for todo in ("docs/devel/todo/now.md", "docs/devel/todo/future.md"):
        txt = ctx.read_text(todo)
        if not txt:
            continue
        for i, line in enumerate(txt.splitlines(), 1):
            for m in CARD_ID_RE.findall(line):
                if m in ctx.all_ids:
                    ctx.hard("ZERO_SEDIMENT_VIOLATION", m, "%s:%d" % (todo, i),
                             "todo 残留已建卡事项 %s（落地建卡即应物理删除）" % m)

    check_version(ctx)

    # index.topics 的 design_doc 也不得指向 README / 必须存在 / 含锚标
    for idx_rel in ("docs/devel/change/index.json", "docs/devel/task/index.json"):
        data = ctx.load_json(idx_rel) or {}
        topics = data.get("topics", {})
        if not isinstance(topics, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics 必须为对象")
            continue
        for topic, tinfo in topics.items():
            if not isinstance(tinfo, dict):
                ctx.hard("JSON_TYPE", None, idx_rel, "topics[%s] 必须为对象" % topic)
                continue
            d = tinfo.get("design_doc")
            if not d:
                continue
            if not isinstance(d, str):
                ctx.hard("JSON_TYPE", None, idx_rel, "topics[%s].design_doc 必须为字符串" % topic)
            elif is_readme(d):
                ctx.hard("INDEX_TOPIC_README", None, idx_rel, "topics[%s].design_doc 指向 README: %s" % (topic, d))
            elif not ctx.exists(d):
                ctx.hard("DESIGN_DOC_MISSING", None, idx_rel, "topics[%s].design_doc 不存在: %s" % (topic, d))
            elif topic not in ctx.topics_in(d):
                ctx.hard("TOPIC_ANCHOR_MISSING", None, idx_rel, "topics[%s] 锚标未出现在 %s" % (topic, d))

    check_design_routes(ctx)


def check_version(ctx, required=False):
    # P14 版本一致；初始化还要求路由元数据明确声明版本。
    am = ctx.read_text("AGENTS.md") or ""
    tag = TAG_RE.search(am)
    idx = ctx.load_json("docs/index.json") or {}
    ver = idx.get("adflow_version")
    if not tag or not tag.group(1):
        ctx.hard("TAG_MISSING", None, "AGENTS.md", "缺少 <!-- @ad-flow: initialized vX.Y.Z --> 标签")
    if required and not ver:
        ctx.hard("VERSION_MISSING", None, "docs/index.json", "缺少 adflow_version")
    elif ver is not None and not isinstance(ver, str):
        ctx.hard("JSON_TYPE", None, "docs/index.json", "adflow_version 必须为字符串")
    elif tag and tag.group(1) and ver and tag.group(1) != ver:
        ctx.hard("VERSION_DRIFT", None, "AGENTS.md",
                 "AGENTS.md 标签 v%s 与 docs/index.json adflow_version=%s 不一致" % (tag.group(1), ver))
    # 只读首个标签；残留的旧标签会让技能的版本路由产生歧义，旁路提示清理。
    tagged = {v for v in TAG_COMMENT_RE.findall(am) if v}
    if len(tagged) > 1:
        ctx.advisory("TAG_DUPLICATE", None, "AGENTS.md",
                     "存在多个版本不同的初始化标签: %s（升级应只保留当前标签）"
                     % ", ".join("v" + v for v in sorted(tagged)))


def check_tool_version(ctx, ver):
    """已安装校验器副本须与治理版本一致，否则升级后项目仍在运行旧门禁。入口与内部包各自声明版本。"""
    if not isinstance(ver, str) or not ver:
        return
    for rel in (TOOL_FILES[0], "scripts/adflow/__init__.py"):
        txt = ctx.read_text(rel)
        if txt is None:
            continue
        m = TOOL_VERSION_RE.search(txt)
        tool_ver = m.group(1) if m else None
        if tool_ver != ver:
            ctx.hard("TOOL_VERSION_DRIFT", None, rel,
                     "校验器副本版本 %s 与 docs/index.json adflow_version=%s 不一致（升级须同步校验器副本）"
                     % (tool_ver or "未知", ver))


# 入口按命令延迟加载的模块及其必需符号；init 在隔离子进程中逐一导入核对，
# 避免空文件、缺模块或混装版本在首次调用时才失败。回归测试核对它覆盖入口的全部延迟导入。
TOOL_ENTRYPOINTS = {
    "adflow_verify": ["main", "execute", "replay", "VERSION"],
    "adflow": ["VERSION"],
    "adflow.catalog": ["CHECKS", "check_catalog", "report", "summarize"],
    "adflow.core": ["BASE_FILES", "Ctx", "HERE", "JOURNAL", "LEGACY_FILES", "PLACEHOLDER",
                    "STANDARD_FILES", "TOOL_FILES", "TOPIC_NAME_RE", "cell", "digest", "encoded",
                    "issue_summary", "norm_version"],
    "adflow.audit": ["audit", "check_release", "run_init"],
    "adflow.query": ["next_id", "scoped_topic_query", "topic_history"],
    "adflow.views": ["CLOSURE_RECHECK", "acceptance_digest", "closure_matches", "closure_tree",
                     "commit_tree", "dependency_plan", "needs_integration", "integration_matches",
                     "implementation_file", "LIGHT_LINES", "light_delivery", "light_siblings",
                     "signoff_matches", "uncarded_commits", "work_view", "workspace"],
    "adflow.ops": ["after_write", "put_file", "record_gates", "recover", "render_receipt",
                   "require_card_clean", "update_card", "write_notes", "writer"],
    "adflow.scaffold": ["prepare_scaffolds"],
    "adflow.maintenance": ["clean", "update_notice"],
    "adflow.upgrade": ["upgrade"],
}
_SMOKE = (
    "import importlib, json, sys\n"
    "sys.path.insert(0, sys.argv[1])\n"
    "out = []\n"
    "for mod, names in json.loads(sys.argv[2]).items():\n"
    "    try:\n"
    "        m = importlib.import_module(mod)\n"
    "    except BaseException as e:\n"
    "        out.append([mod, '%s: %s' % (type(e).__name__, e)])\n"
    "        continue\n"
    "    lost = [n for n in names if not hasattr(m, n)]\n"
    "    if lost:\n"
    "        out.append([mod, '缺少 ' + ', '.join(lost)])\n"
    "print(json.dumps(out, ensure_ascii=False))\n"
)


def module_path(mod):
    return "scripts/" + ("adflow/__init__" if mod == "adflow" else mod.replace(".", "/")) + ".py"


def check_tool_files(ctx, ver):
    """逐字分发的校验器文件须完整可用：非空、入口可执行、全部模块可在隔离环境导入。

    由技能包源码校验目标项目（运行中的校验器不是目标副本）且版本相同时，另逐字节比对来源，
    发现混装或损坏；日常运行的安装副本不依赖源码目录。
    """
    present = [rel for rel in TOOL_FILES if (ctx.root / rel).is_file()]
    for rel in present:
        if not (ctx.root / rel).read_bytes().strip():
            ctx.hard("TOOL_FILE_INVALID", None, rel, "校验器文件为空")
    wrapper = ctx.root / TOOL_FILES[1]
    if wrapper.is_file() and not os.access(str(wrapper), os.X_OK):
        ctx.hard("TOOL_FILE_INVALID", None, TOOL_FILES[1], "包装脚本缺少可执行权限")
    if len(present) == len(TOOL_FILES):
        try:
            done = subprocess.run([sys.executable, "-I", "-B", "-c", _SMOKE, str(ctx.root / "scripts"),
                                   json.dumps(TOOL_ENTRYPOINTS)], stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, universal_newlines=True, timeout=60)
            problems = json.loads(done.stdout) if done.returncode == 0 else [
                ["adflow_verify", (done.stderr.strip().splitlines() or ["导入检查失败"])[-1]]]
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            problems = [["adflow_verify", "导入检查无法运行: %s" % exc]]
        for mod, msg in problems:
            ctx.hard("TOOL_FILE_INVALID", None, module_path(mod), "校验器模块无法加载或缺少入口: %s" % msg)
    source = Path(__file__).resolve().parents[1]
    if source == (ctx.root / "scripts").resolve() or ver != VERSION:
        return
    for rel in present:
        mine = source.parent / rel
        if not mine.is_file() or mine.read_bytes() != (ctx.root / rel).read_bytes():
            ctx.hard("TOOL_FILE_INVALID", None, rel,
                     "与运行中的技能包校验器源码不一致（%s）：目标未逐字复制，或该源码不是此版本的发布内容"
                     "（未发布的开发版本请改用发布版本复核）" % mine)


def check_placeholders(ctx):
    """模板占位符未渲染仅旁路提示：只看 JSON 元数据字段与 Markdown 文首元数据行。"""
    for rel, fields in PLACEHOLDER_FIELDS.items():
        data = ctx.load_json(rel) if ctx.exists(rel) else None
        left = [k for k in fields if isinstance(data, dict) and isinstance(data.get(k), str)
                and data[k] in PLACEHOLDER_VALUES]
        if left:
            ctx.advisory("PLACEHOLDER_UNRENDERED", None, rel, "模板占位符未渲染: %s" % ", ".join(left))
    for rel in BASE_FILES:
        if not rel.endswith(".md"):
            continue
        head = (ctx.read_text(rel) or "").splitlines()[:6]
        if any(("**created**" in line or "**last-change**" in line or "MyProject" in line)
               and any(p in line for p in PLACEHOLDER_VALUES) for line in head):
            ctx.advisory("PLACEHOLDER_UNRENDERED", None, rel, "文首元数据仍为模板占位符（项目名或日期）")


def check_legacy_schema(ctx, data, rel, cid=None):
    if not isinstance(data, dict):
        return
    value = data.get("$schema")
    target = legacy_schema_target(value)
    if target is None:
        return
    if target:
        ctx.advisory("LEGACY_SCHEMA_URL", cid, rel,
                     "$schema 仍为已废弃的外部占位 URL（%s），应替换为纯字符标识 %s" % (value, target))
    else:
        ctx.advisory("LEGACY_SCHEMA_URL", cid, rel,
                     "$schema 仍为已废弃的外部占位 URL（%s），应替换为纯字符标识" % value)


def check_archived_terminal(ctx, card, cid, rel, track):
    # 归档区只允许终态卡：这是 v1.1.0 起既有归档前置的机器覆盖，非新增追溯门槛。
    check_legacy_schema(ctx, card, rel, cid)
    if card.get("status") in STATUSES[track] and card.get("status") not in SETTLED:
        ctx.hard("ARCHIVE_NON_TERMINAL", cid, rel,
                 "归档卡处于非终态 %r（归档前置：C 卡 closed / T 卡 completed / 人工取消；"
                 "历史冻结卡按归档 README「历史批次账实修复」人工处置）" % card.get("status"))


def scan_archive(ctx, routed):
    """物理扫描归档区：未经总账路由的卡同样只允许终态，未登记本身仅旁路提示。

    未登记卡与其他卡撞号时旁路提示（不进入依赖解析：依赖仍须经总账可达）。
    """
    base = ctx.root / "docs" / "archive"
    if not base.is_dir():
        return
    unrouted = {}  # 卡号 -> 首个未登记归档路径
    for jf in sorted(base.rglob("*.json")):
        rel = str(jf.relative_to(ctx.root))
        track = jf.parent.name
        if (track not in STATUSES or jf.name == "index.json" or rel in routed
                or len(Path(rel).parts) < 5):
            continue
        try:
            card = json.loads(jf.read_text(encoding="utf-8"))
        except Exception:  # noqa: BLE001  总账快照、测试报告等非卡片资料不在本检查范围
            continue
        if not isinstance(card, dict):
            continue
        cid = card.get("id", jf.stem)
        # 卡号文件名或 id 可识别缺状态卡，报告等非卡片 JSON 仍跳过。
        if ("status" not in card and not CARD_ID_RE.fullmatch(jf.stem)
                and not (isinstance(cid, str) and CARD_ID_RE.fullmatch(cid))):
            continue
        if not check_card_shape(ctx, card, cid, rel, full=False):
            continue
        check_status(ctx, card, cid, rel, track)
        check_archived_terminal(ctx, card, cid, rel, track)
        if CARD_ID_RE.fullmatch(cid):
            first = ctx.paths.get(cid) if cid in ctx.all_ids else unrouted.get(cid)
            if first:
                ctx.hard("ARCHIVE_ID_COLLISION", cid, rel,
                         "未登记的归档卡与 %s 撞号；依赖与主题判定无法区分两张卡，先修正卡号及引用" % first)
            else:
                unrouted[cid] = rel
        ctx.advisory("ARCHIVE_UNREGISTERED", cid, rel,
                     "归档卡未经现行总账或批次总账路由（缺登记或 file 未指向此处），依赖与主题查询不可达")


def check_ledger_layout(ctx):
    """现行总账仍登记或引用归档卡时旁路提示瘦身；旧布局继续有效，不追溯阻断。"""
    archived = {cid for cid, rel in ctx.paths.items() if Path(rel).parts[:2] == ("docs", "archive")}
    for track in ("change", "task"):
        idx_rel = "docs/devel/%s/index.json" % track
        topics = (ctx.load_json(idx_rel) or {}).get("topics")
        refs = sum(1 for t in (topics.values() if isinstance(topics, dict) else [])
                   if isinstance(t, dict)
                   for key in TOPIC_KEYS.values() if isinstance(t.get(key), list)
                   for cid in t[key] if isinstance(cid, str) and cid in archived)
        entries = len(ctx.legacy_routes[track])
        if entries or refs:
            ctx.advisory("LEDGER_ARCHIVED_ENTRIES", None, idx_rel,
                         "现行总账仍登记 %d 张归档卡、%d 处主题引用归档卡；可按归档 README「现行总账瘦身」"
                         "迁入 docs/archive/<批次>/index.json（旧布局仍有效）" % (entries, refs))


# ---- 采集活跃卡 ----
def collect_cards(ctx):
    ctx.all_ids = {}
    ctx.entries = {}  # 卡号 -> 总账登记条目，供发版预检回退读取 version
    cards = []  # (rel, dict, cid)
    seen_paths = set()
    routed = set()  # 总账引用过的归档路径，物理扫描不重复报告

    def register(rel, card, cid, active):
        if rel in seen_paths:
            return
        seen_paths.add(rel)
        if cid in ctx.all_ids:
            ctx.hard("ID_DUPLICATE", cid, rel, "卡号重复；不可用后一张卡覆盖前一张卡进行依赖判定")
        else:
            ctx.all_ids[cid] = card
            ctx.paths[cid] = rel
        if active:
            cards.append((rel, card, cid))

    def route(idx_rel, track, cid, ent, batch=None):
        """核对一条登记并解析所指卡片；batch 为批次总账所在目录，其登记只能指向本批次轨道。"""
        ctx.ledger_ids.add(cid)
        if not isinstance(ent, dict):
            ctx.hard("JSON_TYPE", cid, idx_rel, "卡片登记条目必须为对象")
            return
        f = ent.get("file")
        if not isinstance(f, str) or not f.strip():
            ctx.hard("INDEX_FILE_MISSING", cid, idx_rel, "索引缺少非空 file 路径")
            return
        try:
            rel = str((ctx.root / f).resolve().relative_to(ctx.root))
        except ValueError:
            ctx.hard("INDEX_FILE_INVALID", cid, idx_rel, "索引 file 必须位于目标项目内: %s" % f)
            return
        archived = Path(rel).parts[:2] == ("docs", "archive")
        if archived:
            routed.add(rel)
            if batch is None:
                ctx.legacy_routes[track].add(cid)
        if batch is not None:
            if Path(rel).parent != Path(batch, track):
                ctx.hard("INDEX_FILE_INVALID", cid, idx_rel,
                         "批次总账 file 必须指向本批次 %s/%s/: %s" % (batch, track, f))
                return
        elif ((archived and (len(Path(rel).parts) < 5 or Path(rel).parent.name != track)) or
                (not archived and str(Path(rel).parent) != "docs/devel/" + track)):
            ctx.hard("INDEX_FILE_INVALID", cid, idx_rel,
                     "索引 file 必须指向所属活跃卡池或归档轨道: %s" % f)
            return
        if not ctx.exists(rel):
            ctx.hard("INDEX_FILE_DEAD", cid, idx_rel, "索引 file 路径失效: %s" % f)
            return
        card = ctx.load_json(rel)
        if card is None:
            return
        actual_id = card.get("id", Path(rel).stem)
        if not check_card_shape(ctx, card, actual_id, rel, full=not archived):
            return
        check_status(ctx, card, actual_id, rel, track)
        if archived:
            check_archived_terminal(ctx, card, actual_id, rel, track)
        if actual_id != cid:
            ctx.hard("INDEX_ID_DRIFT", cid, idx_rel,
                     "索引 %s 指向了身份为 %s 的卡片: %s" % (cid, actual_id, f))
            return
        if ent.get("status") != card.get("status"):
            ctx.hard("INDEX_STATUS_DRIFT", cid, idx_rel,
                     "索引状态 %r 与卡片 %r 不一致" % (ent.get("status"), card.get("status")))
        ctx.entries.setdefault(cid, ent)
        register(rel, card, cid, active=not archived)

    for sub in ("docs/devel/change", "docs/devel/task"):
        track = "task" if sub.endswith("/task") else "change"
        idx_rel = sub + "/index.json"
        if not ctx.exists(idx_rel):
            ctx.hard("INDEX_MISSING", None, idx_rel, "缺少卡片总账索引")
        idx = ctx.load_json(idx_rel) or {}
        check_duplicate_keys(ctx, idx_rel)
        reg = ledger_cards(idx, track)
        if not isinstance(reg, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "卡片登记表必须为对象")
            reg = {}
        # 总账是路由真理源：先核对每个登记，再解析归档卡供依赖判定。
        for cid, ent in reg.items():
            route(idx_rel, track, cid, ent)

        # 保留物理扫描，发现未登记、错误路由，以及与归档卡撞号的活跃卡。
        d = ctx.root / sub
        if not d.exists():
            continue
        for jf in sorted(d.glob("*.json")):
            if jf.name in ("index.json", "template.json"):
                continue
            rel = str(jf.relative_to(ctx.root))
            if rel in seen_paths:
                continue
            card = ctx.load_json(rel)
            if card is None:
                continue
            cid = card.get("id", jf.stem)
            if not check_card_shape(ctx, card, cid, rel):
                continue
            check_status(ctx, card, cid, rel, track)
            register(rel, card, cid, active=True)
            # P2 中枢对齐
            ent = reg.get(cid)
            if ent is None:
                ctx.hard("INDEX_MISSING_CARD", cid, rel, "卡片未登记到 %s" % idx_rel)
            elif isinstance(ent, dict):
                if ent.get("status") != card.get("status"):
                    ctx.hard("INDEX_STATUS_DRIFT", cid, idx_rel,
                             "索引状态 %r 与卡片 %r 不一致" % (ent.get("status"), card.get("status")))
                f = ent.get("file")
                if isinstance(f, str) and (ctx.root / f).resolve() != jf.resolve():
                    ctx.hard("INDEX_FILE_DRIFT", cid, idx_rel,
                             "索引 file 未指向该活跃卡: %s（实际 %s）" % (f, rel))

    # 归档批次总账与现行总账适用同一组路由检查，冻结路由由此参与撞号与依赖判定。
    for idx_rel in batch_manifests(ctx):
        data = ctx.load_json(idx_rel) or {}
        check_duplicate_keys(ctx, idx_rel)
        batch = str(Path(idx_rel).parent)
        for track, key in BATCH_KEYS.items():
            reg = data.get(key, {})
            if not isinstance(reg, dict):
                ctx.hard("JSON_TYPE", None, idx_rel, "%s 必须为对象" % key)
                continue
            for cid, ent in reg.items():
                route(idx_rel, track, cid, ent, batch)
        topics = data.get("topics", {})
        if not isinstance(topics, dict) or not all(
                isinstance(t, dict) and all(isinstance(t.get(k, []), list) and
                                            all(isinstance(i, str) for i in t.get(k, []))
                                            for k in TOPIC_KEYS.values())
                for t in topics.values()):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics 必须为 {主题: {changes: [卡号], tasks: [卡号]}}")
    scan_archive(ctx, routed)
    check_ledger_layout(ctx)
    return cards


def card_versions(ctx, cid, card):
    return {norm_version(source.get("version"))
            for source in (card, ctx.entries.get(cid, {}))} - {""}


def closure_gaps(card, track, origin=None):
    gaps = []
    status = card.get("status")
    if origin and origin != status:
        allowed = {"closed": {"in_progress", "pending"} if is_light(card) else {"verified"},
                   "completed": {"in_progress"},
                   "verified": {"in_progress", "pending", "rejected"}}
        if origin not in allowed.get(status, set()):
            gaps.append("需核对状态顺序 %s → %s" % (origin, status))
    proof = card.get("verification" if track == "change" else "acceptance") or {}
    if any(not str(c.get("evidence") or "").strip() for c in proof.get("checks") or []):
        gaps.append("验收项缺实际证据")
    if proof.get("result") is False:
        gaps.append("验收总结果为失败")
    if status == "closed" and (card.get("design") or {}).get("modified") is True:
        if (card.get("sync") or {}).get("design_pinned") is not True:
            gaps.append("设计规则尚未回写")
    return gaps


def check_light_delivery(ctx, card, cid, rel):
    """轻量卡关闭前按实际提交核对范围，不只看卡片自报。"""
    from .views import LIGHT_LINES, light_delivery, light_siblings, signoff_matches
    done = light_delivery(ctx, card)
    if not done:
        return
    if done["designs"]:
        ctx.hard("LIGHT_SCOPE", cid, rel, "本卡提交改动了设计正文 %s，须走标准 C 卡" % "、".join(done["designs"]))
    proof = card.get("verification") or {}
    signed = all(str(proof.get(k) or "").strip() for k in ("user_quote", "signoff")) and signoff_matches(proof)
    if signed:
        return
    others = {} if done["lines"] > LIGHT_LINES else light_siblings(ctx, card, cid)
    total = done["lines"] + sum(others.values())
    if total > LIGHT_LINES:
        also = "，与同分支未签收的轻量卡 %s 合计 %d 行" % ("、".join(others), total) if others else ""
        ctx.hard("LIGHT_SCOPE", cid, rel, "自领取以来改动 %d 个文件、%d 行%s，超过 %d 行；请用户看过回执后确认，并记录 "
                 "user_quote、signoff 与 signoff_run_id" % (len(done["files"]), done["lines"], also, LIGHT_LINES))


def check_advisories(ctx, cards):
    """新增覆盖先旁路观察；不提高已有项目的硬门槛。"""
    for rel in ("docs/devel/task/index.json", "docs/devel/change/index.json",
                STANDARD_FILES["task_template"], STANDARD_FILES["change_template"]):
        if ctx.exists(rel):
            check_legacy_schema(ctx, ctx.load_json(rel), rel)
    task_cards = {}
    for rel, card, cid in cards:
        check_legacy_schema(ctx, card, rel, cid)
        if (not (card.get("target", {}) or {}).get("design_topic") and not is_light(card)
                and card.get("status") != CANCELLED):
            ctx.advisory("DESIGN_TOPIC_MISSING", cid, rel,
                         "未声明 target.design_topic；现有门禁通过不代表已检查主题挂接")
        track = "task" if "/devel/task/" in rel else "change"
        entry = ctx.entries.get(cid, {})
        versions = card_versions(ctx, cid, card)
        if len(versions) > 1:
            ctx.advisory("CARD_VERSION_DRIFT", cid, rel,
                         "正文 %s 与总账 %s 不一致" % (card["version"], entry["version"]))
        if card.get("status") == CANCELLED:
            continue
        topic = (card.get("target") or {}).get("design_topic")
        ledger = "docs/devel/%s/index.json" % track
        idx = ctx.load_json(ledger) or {}
        topics = idx.get("topics")
        if topic and entry and entry.get("topic") != topic and (
                isinstance(topics, dict) or idx.get("$schema") or "topic" in entry):
            topics = topics or {}
            info = topics.get(topic) if isinstance(topics, dict) else None
            key = TOPIC_KEYS[track]
            members = info.get(key) if isinstance(info, dict) else None
            if not isinstance(members, list) or cid not in members:
                ctx.advisory("TOPIC_ROUTE_MISSING", cid, ledger,
                             "主主题 @%s 不可达，建议核对后追加 topics.%s.%s += %s" %
                             (topic, topic, key, cid))
        if (card.get("gate") or {}).get("last_failure"):
            ctx.advisory("GATE_RECHECK_FAILED", cid, rel, "上次完整复核失败，已保留成功依据")
        if cid == ctx.proposed_id and card.get("status") in TERMINAL:
            from .views import integration_matches, needs_integration, workspace
            if (needs_integration(card) and ctx.load_json(rel).get("status") != "verified"
                    and not integration_matches(ctx, card, workspace(ctx))):
                ctx.hard("CONTRACT_INCOMPLETE", cid, rel, "缺少当前组合的真实联调与全量测试证据")
        if cid == ctx.proposed_id and card.get("status") in CLOSED:
            check_commit_evidence(ctx, card, cid, rel, track)
            if is_light(card):
                check_light_delivery(ctx, card, cid, rel)
        if card.get("status") in TERMINAL:
            gaps = closure_gaps(card, track, ctx.load_json(rel).get("status")
                                if ctx.proposed_id == cid else None)
            if gaps:
                ctx.advisory("CLOSURE_GAP", cid, rel, "、".join(gaps))
            if not checks_accepted(card):
                ctx.advisory("CHECKS_NOT_ALL_TRUE", cid, rel,
                             "验收项为空，或有未通过且未写明 gap 的项；结构门禁不能替代业务验收")
            gaps = ["%s（%s）" % (c.get("item"), known_gap(c)) for c in checks_of(card) if known_gap(c)]
            if gaps:
                ctx.advisory("KNOWN_GAP", cid, rel, "随验收接受的已知缺口：" + "；".join(gaps))
        if "/devel/task/" in rel:
            task_cards[cid] = (rel, card)
            if card.get("status") in TERMINAL:
                # T 卡同样遵守“人工核验代签”；旧卡没有代签字段，只旁路提示，不追溯提高门槛。
                acc = card.get("acceptance") or {}
                if not str(acc.get("user_quote") or "").strip() or not str(acc.get("signoff") or "").strip():
                    ctx.advisory("TASK_SIGNOFF_MISSING", cid, rel,
                                 "completed 任务卡缺少 acceptance.user_quote 或 signoff"
                                 "（须在会话中取得人类明确确认后代签）")
                if any(t.get("done") is not True for t in card.get("tasks") or []):
                    ctx.advisory("TASKS_NOT_ALL_DONE", cid, rel,
                                 "completed 任务卡仍有 tasks[].done 不为 true 的能力单元")
            # 开工条件：前置任务均已 completed；缺失前置已由 DEP_DANGLING 硬阻断。
            if card.get("status") == "in_progress":
                for dep in card.get("depends_on", []) or []:
                    dc = ctx.all_ids.get(dep)
                    if dc is not None and dc.get("status") != "completed":
                        ctx.advisory("DEP_NOT_READY", cid, rel,
                                     "前置任务 %s 状态为 %r，本卡已 in_progress（应先完成前置再开工）"
                                     % (dep, dc.get("status")))
        else:
            # 驳回作废此前的确认：驳回卡不应保留原话，返工后的终态也不能沿用 gate 记录过的驳回前原话。
            quote = str((card.get("verification") or {}).get("user_quote") or "").strip()
            gate = card.get("gate") or {}
            signed = gate.get("signed_rejection_count")
            if quote and card.get("status") == "rejected":
                ctx.advisory("SIGNOFF_STALE", cid, rel,
                             "rejected 卡仍保留驳回前的 user_quote；应清空 user_quote/signoff，"
                             "返工后重新取得人工确认")
            elif (quote and card.get("status") in TERMINAL and isinstance(signed, int)
                  and len(card.get("rejections") or []) > signed and quote == gate.get("signed_quote")):
                ctx.advisory("SIGNOFF_STALE", cid, rel,
                             "user_quote 仍是驳回前已记录的确认原话；返工后须取得新的人工确认")

    visited, active, path = set(), set(), []

    def visit(cid):
        if cid in active:
            cycle = path[path.index(cid):] + [cid]
            ctx.advisory("DEP_CYCLE", cid, task_cards[cid][0],
                         "依赖出现环路: %s（建议修正；本版不新增硬阻断）" % " -> ".join(cycle))
            return
        if cid in visited:
            return
        active.add(cid)
        path.append(cid)
        for edge in dependencies(task_cards[cid][1]):
            dep = edge["id"]
            if edge["kind"] in ("implementation", "completion") and dep in task_cards:
                visit(dep)
        path.pop()
        active.remove(cid)
        visited.add(cid)

    for cid in sorted(task_cards):
        visit(cid)


def propose_state(ctx, cards, cid, status):
    """校验拟转入状态；原始卡片/索引保持不变，消除先置终态才能校验的循环。"""
    matches = [(i, rel, card) for i, (rel, card, found) in enumerate(cards) if found == cid]
    if len(matches) != 1:
        ctx.hard("TRANSITION_CARD", cid, "-", "目标卡必须唯一且存在于活跃卡池")
        return
    i, rel, card = matches[0]
    track = "change" if "/devel/change/" in rel else "task"
    if status not in ({"closed"} if is_light(card) else TRANSITIONS[track]):
        ctx.hard("TRANSITION_STATE", cid, rel, "该轨不支持目标状态 %s" % status)
        return
    candidate = dict(card)
    candidate["status"] = status
    cards[i] = (rel, candidate, cid)
    ctx.all_ids[cid] = candidate
    ctx.proposed_id = cid


# ---- 发版预检 ----
def check_batch_tag(ctx, release):
    """该版本已打 Tag 时，核对本批次归档卡的提交是否随它交付；发布前没有 Tag，不核对。"""
    archived = {}
    for cid, rel in ctx.paths.items():
        parts = Path(rel).parts
        commit = str((ctx.all_ids[cid].get("sync") or {}).get("commit") or "").lower()
        if (parts[:2] == ("docs", "archive") and norm_version(parts[2]) == norm_version(release)
                and re.fullmatch(r"[0-9a-f]{7,64}", commit)):
            archived[cid] = (rel, commit)
    tag = next((t for t in dict.fromkeys((release, "v" + norm_version(release), norm_version(release)))
                if ctx.git_out("rev-parse", "--verify", "--quiet", "refs/tags/%s^{commit}" % t)), None)
    if not archived or not tag or (ctx.git_out("rev-parse", "--is-shallow-repository") or "").strip() == "true":
        return
    shipped = (ctx.git_out("rev-list", "refs/tags/" + tag) or "").split()
    for cid, (rel, commit) in sorted(archived.items()):
        if not any(sha.startswith(commit) for sha in shipped):
            ctx.advisory("RELEASE_STRANDED", cid, rel, "归档在 %s 批次，但 sync.commit %s 不在 Tag %s 中：可能补错了批次，或登记的不是交付提交"
                         % (release, commit[:12], tag))


def check_release(ctx, cards, release):
    """本批次活跃卡必须已到达本轨终态；归档区由 ARCHIVE_NON_TERMINAL 覆盖。

    卡片 version 缺失时回退读取总账登记；仍无法归属的未收口卡交人工划定批次。
    批次早于本次发布、却仍留在活跃区的终态卡不会被按版本精确匹配的归档带走，旁路提示人工处置。
    """
    target = norm_version(release)
    for rel, card, cid in cards:
        track = "change" if "/devel/change/" in rel else "task"
        versions = card_versions(ctx, cid, card)
        version = next(iter(versions)) if len(versions) == 1 else ""
        if card.get("status") in (TRACK_TERMINAL[track], CANCELLED):
            key, target_key = version_key(version), version_key(target)
            if version != target and key and target_key and key < target_key:
                ctx.advisory("RELEASE_STRANDED", cid, rel,
                             "终态卡批次 %s 早于本次发布 %s，仍滞留活跃区；确认是否随本批次归档"
                             "（卡片 version 保持原值）" % (version, release))
            continue
        if not versions:
            ctx.soft("RELEASE_SCOPE_UNKNOWN", cid, rel,
                     "未收口卡未填写 version，无法判定是否属于 %s 批次（先补批次或显式延后）" % release)
        elif target in versions:
            ctx.hard("RELEASE_NOT_TERMINAL", cid, rel,
                     "发布批次 %s 内的卡处于 %r（C 卡须 closed，T 卡须 completed，不再推进的须经人工取消）"
                     % (release, card.get("status")))
    check_batch_tag(ctx, release)
    in_batch = sorted(cid for cid, card in ctx.all_ids.items()
                      if target in card_versions(ctx, cid, card))
    ctx.release_members = in_batch
    ctx.release_conflicts = [cid for cid in in_batch
                             if len(card_versions(ctx, cid, ctx.all_ids[cid])) > 1]
    if not in_batch:
        ctx.advisory("RELEASE_BATCH_EMPTY", None, "-",
                     "未找到 version 为 %s 的卡片；核对版本拼写或确认本次发布确无卡片" % release)
    prev_tag = (ctx.git_out("describe", "--tags", "--abbrev=0", "HEAD") or "").strip() if ctx.git_ok() else ""
    if prev_tag and norm_version(prev_tag) != target:
        from .views import uncarded_commits
        ctx.release_uncarded = uncarded_commits(ctx, prev_tag)
    else:
        ctx.release_uncarded = []


# ---- 初始化 DoD ----
def run_init(ctx):
    def require_file(f, allow_legacy=False):
        if allow_legacy and not ctx.exists(f) and ctx.exists(LEGACY_FILES.get(f, f)):
            f = LEGACY_FILES[f]
        if not ctx.exists(f):
            ctx.hard("BASE_FILE_MISSING", None, f, "缺少基础治理文件或已登记规范")
        elif f.endswith(".json"):
            ctx.load_json(f)

    for f in BASE_FILES + TOOL_FILES:
        require_file(f, allow_legacy=True)
    docs_index = ctx.load_json("docs/index.json") or {}
    devel_index = ctx.load_json("docs/devel/index.json") or {}
    if "standards" in docs_index:
        routes = docs_index["standards"]
        if not isinstance(routes, dict):
            ctx.hard("STANDARD_ROUTE", None, "docs/index.json", "standards 必须为对象")
            routes = {}
        for key, rel in STANDARD_FILES.items():
            if routes.get(key) != rel:
                ctx.hard("STANDARD_ROUTE", None, "docs/index.json", "规范路径不匹配: %s" % key)
            require_file(rel)
    else:
        for key in ("task_template", "change_template"):
            require_file(STANDARD_FILES[key], allow_legacy=True)
        legacy_coding = LEGACY_FILES[STANDARD_FILES["coding"]]
        if devel_index.get("coding_standards") == legacy_coding:
            require_file(legacy_coding)
    # Even unregistered policy documents must be readable; never rewrite their contents.
    for rel in (STANDARD_FILES["coding"], LEGACY_FILES[STANDARD_FILES["coding"]]):
        if ctx.exists(rel):
            ctx.load_json(rel)
    if ctx.exists(PLACEHOLDER):
        ctx.hard("PLACEHOLDER_DESIGN_EXISTS", None, PLACEHOLDER, "存在禁用占位设计文档")
    check_legacy_templates(ctx)
    check_version(ctx, required=True)
    check_tool_version(ctx, docs_index.get("adflow_version"))
    check_tool_files(ctx, docs_index.get("adflow_version"))
    check_placeholders(ctx)
    for rel in (STANDARD_FILES["task_template"], STANDARD_FILES["change_template"],
                LEGACY_FILES[STANDARD_FILES["task_template"]],
                LEGACY_FILES[STANDARD_FILES["change_template"]],
                "docs/devel/task/index.json", "docs/devel/change/index.json"):
        if ctx.exists(rel):
            check_legacy_schema(ctx, ctx.load_json(rel), rel)


def audit(ctx, args=None):
    if ctx.exists(JOURNAL):
        raw_journal = ctx.read_text(JOURNAL)
        try:
            jdoc = json.loads(raw_journal or "")
            jdig = digest(jdoc)
            ctx.hard("WRITE_REFUSED", None, JOURNAL,
                     "存在未完成的受管写入（digest: %s），核对清单后恢复" % jdig,
                     hint="核对 %s 后运行 --recover %s 续写，或加 --rollback 撤回。" % (JOURNAL, jdig))
        except (ValueError, TypeError):
            ctx.hard("WRITE_REFUSED", None, JOURNAL,
                     "存在损坏的未完成写入清单 %s，请按版本库人工核对" % JOURNAL)
    cards = collect_cards(ctx)
    # 逐张补票只针对 C 卡 Hotfix（与本卡告警豁免同一范围）；带 is_hotfix 的 T 卡不获焦点。
    if args and args.card and any(cid == args.card and card.get("is_hotfix")
                                  and rel.startswith("docs/devel/change/")
                                  for rel, card, cid in cards):
        ctx.hotfix_focus = args.card
    if args and args.card:
        ctx.card_focus = args.card
    if args and args.record:
        ctx.record_ids = {cid for _, _, cid in cards if args.card is None or cid == args.card}
    if args and args.card:
        ids = args.card.split(",") if getattr(args, "receipt", False) else [args.card]
        if len(set(ids)) != len(ids) or any(not any(cid == key for _, _, cid in cards) for key in ids):
            ctx.hard("TRANSITION_CARD", args.card, "-", "目标卡不存在于活跃卡池或重复")
    if args and args.to:
        propose_state(ctx, cards, args.card, args.to)
    for rel, card, cid in cards:
        track = "change" if "/devel/change/" in rel else "task"
        check_card(ctx, card, cid, rel, track)
    check_globals(ctx)
    check_advisories(ctx, cards)
    return cards

