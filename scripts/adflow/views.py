#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""工作区快照与协作只读视图：--context/--resume/--review/--board/--ready。"""
import hashlib
import json
import os
import re

from .core import (
    CLOSED, JOURNAL, LEGACY_FILES, STANDARD_FILES, TERMINAL, TOPIC_RE,
    contract, digest, handoff_of, ledger_rel, own_hotfix_warning, proof_of, runid_ok,
)

def implementation_file(name):
    """实现快照排除受管卡片、卡池总账与中断写入清单（清单只属于工具，不是交付内容）。"""
    return name != JOURNAL and not re.fullmatch(r"docs/devel/(change|task)/(index|[CT]\d+)\.json", name)


def _parse_status_v2(raw, prefix):
    """解析 git status --porcelain=v2 --branch --untracked-files=all --no-renames -z 输出。"""
    head, branch = None, None
    staged, unstaged, untracked = [], [], []
    tokens = raw.split("\0")
    i = 0

    def rel(path):
        if prefix and path.startswith(prefix):
            return path[len(prefix):]
        return path

    while i < len(tokens):
        tok = tokens[i]
        i += 1
        if not tok:
            continue
        if tok.startswith("# branch.oid "):
            val = tok[len("# branch.oid "):].strip()
            head = None if not val or val == "(initial)" else val
        elif tok.startswith("# branch.head "):
            val = tok[len("# branch.head "):].strip()
            branch = None if not val or val == "(detached)" else val
        elif tok.startswith("1 "):
            parts = tok.split(" ", 8)
            if len(parts) == 9:
                xy, path = parts[1], rel(parts[8])
                if xy[0] != ".":
                    staged.append(path)
                if xy[1] != ".":
                    unstaged.append(path)
        elif tok.startswith("2 "):
            parts = tok.split(" ", 9)
            if len(parts) == 10:
                xy, path = parts[1], rel(parts[9])
                if xy[0] != ".":
                    staged.append(path)
                if xy[1] != ".":
                    unstaged.append(path)
            i += 1  # 跳过紧随其后的 origPath
        elif tok.startswith("u "):
            parts = tok.split(" ", 10)
            if len(parts) == 11:
                xy, path = parts[1], rel(parts[10])
                if xy[0] != ".":
                    staged.append(path)
                if xy[1] != ".":
                    unstaged.append(path)
        elif tok.startswith("? "):
            untracked.append(rel(tok[2:]))
    return head, branch, sorted(staged), sorted(unstaged), sorted(untracked)


def workspace(ctx, base=None, *, closure_card=None):
    """快照包含索引和未提交的实现文件，不把源码或日志正文带入视图。"""
    raw = ctx.git_out("--no-optional-locks", "status", "--porcelain=v2", "--branch",
                      "--untracked-files=all", "--no-renames", "-z", "--", ".")
    if raw is None:
        return {"head": None, "branch": None, "snapshot": None}
    prefix = "" if (ctx.root / ".git").exists() else (ctx.git_out("rev-parse", "--show-prefix") or "").strip()
    head, branch, staged, unstaged, untracked = _parse_status_v2(raw, prefix)
    info = {
        "head": head,
        "branch": branch,
        "snapshot": None,
        "staged": staged,
        "unstaged": unstaged,
        "untracked": untracked,
    }

    def files(*args):
        out = ctx.git_out(*args, "--", ".")
        return None if out is None else [name for name in out.split("\0") if name]

    diff = ("diff", "--no-ext-diff", "--no-renames", "--relative", "--name-only", "-z")
    if base:
        if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_./~^-]*", base):
            raise ValueError("无效比较基准")
        ref = (ctx.git_out("rev-parse", "--verify", base + "^{commit}") or "").strip()
        if not ref:
            raise ValueError("无法解析比较基准 " + base)
        info["base"] = ref
        info["changed"] = files(*diff, ref)
    ref = info.get("base", head)
    if ref:
        if not base and not staged and not unstaged:
            info["diff_stat"] = ""
        else:
            stats = ctx.git_out("diff", "--no-ext-diff", "--no-renames", "--relative", "--shortstat",
                                ref, "--", ".")
            info["diff_stat"] = stats.strip() if stats is not None else None
    if not head:
        return info
    # 只计算工作区差异的内容，其他文件复用索引 blob。
    entries = files("ls-files", "--stage", "-z")
    if entries is None:
        return info
    tree = {}
    for entry in entries:
        meta, name = entry.split("\t", 1)
        if not meta.endswith(" 0"):
            return info
        if implementation_file(name):
            tree[name] = meta
    for name in set(info["unstaged"] + info["untracked"]):
        if not implementation_file(name):
            continue
        path = ctx.root / name
        if path.is_symlink() or path.is_dir():
            return info
        if not path.exists():
            tree.pop(name, None)
            continue
        if not path.is_file():
            return info
        # 与 Git blob 的原始表示对齐，避免每个变更文件启动一次子进程。
        raw = hashlib.new("sha256" if len(head) == 64 else "sha1")
        raw.update(("blob %d\0" % path.stat().st_size).encode())
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(65536), b""):
                raw.update(chunk)
        blob = raw.hexdigest()
        tree[name] = "%s %s 0" % ("100755" if os.access(str(path), os.X_OK) else "100644",
                                  blob.strip())
    info["snapshot"] = digest(tree)
    if closure_card is not None:
        # 复用同一次 Git 读取，保留完整快照供门禁和审查。只忽略指定 Markdown 正文的回写。
        info["closure_snapshot"] = digest(closure_tree(ctx, tree, closure_card))
    return info


def closure_tree(ctx, tree, card):
    """C 卡收口比较：去掉根 CHANGELOG 与 design.modified=true 时本卡设计 Markdown 正文。

    工作区与交付提交共用同一规则，保证 closure_matches 与提交证据口径一致。
    """
    doc = (card.get("target") or {}).get("design_doc") or ""
    allowed = {"CHANGELOG.md"}
    if ((card.get("design") or {}).get("modified") is True
            and doc.startswith("docs/devel/design/") and doc.lower().endswith(".md")
            and ledger_rel(ctx, doc) == doc):
        allowed.add(doc)
    return {name: meta for name, meta in tree.items()
            if not (name in allowed and meta.startswith("100644 "))}


def signoff_matches(proof):
    """人工确认记录对应当前实测流水：同一句原话可用于不同轮次，轮次由 signoff_run_id 区分。"""
    run = str(proof.get("run_id") or "").strip()
    return bool(run) and str(proof.get("signoff_run_id") or "").strip() == run


def acceptance_digest(card, git):
    """固定验收时的实现、设计范围与实测依据，后续预检或交接不能刷新该基准。"""
    return digest([git["closure_snapshot"], card.get("target"), card.get("design"),
                   proof_of(card, "change"), handoff_of(card).get("tested")])


def closure_matches(card, git):
    return bool(git.get("closure_snapshot") and
                handoff_of(card).get("accepted") == acceptance_digest(card, git))


CLOSURE_RECHECK = "收口基准缺失或实现、验收依据已变化，请核对实测并重新验收后同步 verified"


def evidence_state(card, track, git):
    saved = handoff_of(card).get("tested")
    proof = proof_of(card, track)
    if not isinstance(saved, dict) or not git.get("snapshot"):
        return "unknown"
    if (saved.get("snapshot") != git["snapshot"] or saved.get("run_id") != proof.get("run_id")
            or saved.get("checks") != digest(proof.get("checks"))):
        return "stale"
    return "match"


def progress(ctx, card, cid, track):
    proof = proof_of(card, track)
    checks = proof.get("checks") or []
    tasks = card.get("tasks") or []
    status = card["status"]
    handoff = handoff_of(card)
    deps = {dep: ctx.all_ids.get(dep, {}).get("status") for dep in card.get("depends_on") or []}
    reasons = [dep + " " + str(state) for dep, state in deps.items() if state != "completed"]
    reasons += [f["code"] for f in ctx.findings if f["card"] == cid and not own_hotfix_warning(f, cid) and (
        f["sev"] != "ADVISORY" or f["code"] in (
            "CARD_VERSION_DRIFT", "TOPIC_ROUTE_MISSING", "DEP_CYCLE", "DESIGN_TOPIC_MISSING",
            "SIGNOFF_STALE", "CLOSURE_GAP", "GATE_RECHECK_FAILED"))]
    if any(f["code"] in ("ID_DUPLICATE", "LEDGER_DUPLICATE_KEY", "ARCHIVE_ID_COLLISION")
           for f in ctx.findings):
        reasons.append("需先解决卡号冲突")
    if any(f["card"] in deps and (f["sev"] != "ADVISORY" or f["code"] in (
            "DEP_CYCLE", "TASK_SIGNOFF_MISSING", "TASKS_NOT_ALL_DONE", "CHECKS_NOT_ALL_TRUE",
            "CLOSURE_GAP", "CARD_VERSION_DRIFT")) for f in ctx.findings):
        reasons.append("前置任务存在待复核的问题")
    if handoff.get("blockers"):
        reasons.append("存在交接阻塞")
    if status in ("draft", "pending") and (card.get("target") or {}).get("module") == "模块名":
        reasons.append("尚未补全业务模板")
    if status == "pending" and card.get("owner"):
        reasons.append("已有执行者")
    passed = all(c.get("result") is True and str(c.get("evidence") or "").strip()
                 for c in checks) and bool(checks) and proof.get("result") is not False
    done = track == "change" or bool(tasks) and all(t.get("done") is True for t in tasks)
    signed = all(str(proof.get(k) or "").strip() for k in ("user_quote", "signoff"))
    confirmed = signed and signoff_matches(proof)
    if status in TERMINAL and not (passed and done and signed):
        reasons.append("核对实际验收、工作项和人工确认")
    if reasons:
        phase, action = "blocked", "处理阻塞后重新核验"
    elif handoff.get("pending_decisions"):
        phase, action = "decision", "核对待决定事项与人工反馈"
    elif status in CLOSED:
        phase, action = "terminal", "核对批次与发布授权"
    elif status == "verified":
        phase, action = "integration", "核对合入授权、实际合入提交、设计回写与变更日志"
    elif status == "rejected":
        phase, action = "rework", "按驳回记录返工并重新取证"
    elif done and passed:
        if not runid_ok(proof.get("run_id")):
            phase, action = "evidence", "核对测试流水和覆盖范围"
        elif not confirmed:
            phase, action = "acceptance", "核对证据后请求本轮人工确认，记录原话、签署人与 signoff_run_id"
        elif track == "task" and not (card.get("sync") or {}).get("commit"):
            phase, action = "closure", "核对人工确认范围与实现提交，再回填提交并做完成预检"
        else:
            phase, action = "closure", "核对人工确认范围与目标预检，复核后同步状态"
    elif status == "pending":
        phase, action = "ready", "领取前核对工作范围，执行授权范围内的预检"
    elif status == "draft":
        phase, action = "draft", "补齐业务目标与验收契约"
    elif (track == "task" and done) or any(c.get("result") is False for c in checks):
        phase, action = "evidence", "核对失败和未覆盖项，补齐实现或实测"
    else:
        phase, action = "working", "核对已有改动与未完成项"
    return {"id": cid, "title": card.get("title"), "status": status,
            "version": card.get("version"), "milestone": card.get("milestone"),
            "phase": phase, "owner": card.get("owner"), "dependencies": deps,
            "reasons": reasons, "next": action}


def work_view(ctx, cards, args):
    mode = next(k for k in ("ready", "board", "context", "resume", "review") if getattr(args, k))
    if mode in ("board", "ready"):
        rows = [progress(ctx, card, cid, "task" if "/task/" in rel else "change")
                for rel, card, cid in cards]
        return mode, {"cards": [r for r in rows if mode == "board" or r["phase"] == "ready"],
                      "scope": "活跃卡，执行前须复核授权与全局发现"}
    cid = getattr(args, mode)
    matches = [(r, c) for r, c, key in cards if key == cid]
    if len(matches) != 1:
        ctx.hard("TRANSITION_CARD", cid, "-", "请指定唯一的活跃卡号")
        return mode, {}
    rel, card = matches[0]
    track = "task" if "/task/" in rel else "change"
    proof = proof_of(card, track)
    view = progress(ctx, card, cid, track)
    target = card.get("target") or {}
    doc = target.get("design_doc")
    anchor = target.get("design_topic")
    lines = (ctx.read_text(doc) or "").splitlines() if doc and ledger_rel(ctx, doc) else []
    # 已安装项目、技能包自身和旧布局的入口不同，只返回实际可读的路径。
    sop = "references/03-task-sop.md" if track == "task" else "references/02-change-sop.md"
    rules = ("docs/devel/%s/README.md" % track, sop, "AGENTS.md")
    view.update(file=rel, version=card.get("version"), branch=card.get("branch"),
                goal=card.get("goal") or card.get("why"), topic=anchor, design=doc,
                line=next((i for i, line in enumerate(lines, 1) if anchor in TOPIC_RE.findall(line)), None),
                rules=next((p for p in rules if ctx.exists(p)), None),
                remaining=[t.get("title") for t in card.get("tasks") or [] if t.get("done") is not True],
                handoff={k: v for k, v in handoff_of(card).items() if k != "retired_run_ids"},
                authority="核实确认范围和操作授权，视图不授予权限")
    if mode == "context":
        coding = STANDARD_FILES["coding"]
        view.update(precheck=card.get("precheck"), criteria=contract(card, track),
                    coding=next((p for p in (coding, LEGACY_FILES[coding]) if ctx.exists(p)), None))
        return mode, view
    verified = track == "change" and card["status"] == "verified"
    git = workspace(ctx, args.base, closure_card=card if verified else None)
    view.update(workspace=git, branch_match=(card.get("branch") == git["branch"]
                if card.get("branch") and git["branch"] else None),
                evidence_state=evidence_state(card, track, git),
                run_id=proof.get("run_id"), sync=card.get("sync"),
                checks_passed=sum(c.get("result") is True for c in proof.get("checks") or []),
                checks_total=len(proof.get("checks") or []),
                user_quote=proof.get("user_quote"), signoff=proof.get("signoff"), gate=card.get("gate"))
    # 已关闭卡的后续漂移只提示。待合入的 verified 卡还需要核对验收时固定的基准。
    terminal = card["status"] in TERMINAL
    notes = []
    if verified:
        view["closure_matches"] = closure_matches(card, git)
        if not view["closure_matches"]:
            view["reasons"].append(CLOSURE_RECHECK)

    def risk(text, informational=False):
        (notes if terminal or informational else view["reasons"]).append(text)

    saved = handoff_of(card).get("checkpoint")
    if isinstance(saved, dict):
        view["checkpoint_changed"] = [k for k in ("branch", "head", "snapshot") if saved.get(k) != git[k]]
        if view["checkpoint_changed"] == ["head"] and git["snapshot"]:
            # 快照覆盖卡片与总账以外的全部 Git 可见文件；仅 HEAD 变化说明新提交只含卡片或总账。
            risk("上次交接后仅有不含实现变化的提交", informational=True)
        elif view["checkpoint_changed"]:
            risk("上次交接后工作区已变化")
    checks = proof.get("checks") or []
    view["verification"] = {
        "all_checks_passed": bool(checks) and all(c.get("result") is True for c in checks),
        "missing_evidence": [c.get("item") for c in checks if not str(c.get("evidence") or "").strip()],
        "overall": proof.get("result"),
        "signoff_recorded": all(str(proof.get(k) or "").strip() for k in ("user_quote", "signoff")),
        "signoff_run_matches": signoff_matches(proof),
        "target_preflight": (card.get("gate") or {}).get("target_status"),
        "authority": "未由工具核实",
    }
    recorded = (card.get("gate") or {}).get("snapshot")
    view["gate_snapshot_matches"] = (recorded == git["snapshot"]
                                     if recorded and git["snapshot"] else None)
    if view["gate_snapshot_matches"] is False:
        risk("门禁记录后的工作区快照已变化")
    if view["branch_match"] is False:
        risk("声明分支与当前分支不同，核对工作树")
    if view["evidence_state"] == "stale" and view.get("closure_matches"):
        notes.append("完整实测快照与当前工作区仅有收口文档差异")
    elif view["evidence_state"] == "stale":
        risk("实现、验收条件或证据有变化，重新核验")
    elif view["evidence_state"] == "unknown" and proof.get("run_id") and not terminal:
        notes.append("实测未绑定当前实现，验收同步前用 --checkpoint 的 evidence_run_id 绑定")
    view["notes"] = notes
    if view["reasons"]:
        view["phase"] = "blocked"
        view["next"] = "先核对风险，暂停依赖这些条件的操作"
    if mode == "review":
        view.update(changes=card.get("changes"), design_change=card.get("design"),
                    tasks=card.get("tasks"), checks=proof.get("checks"), result=proof.get("result"),
                    rejections=card.get("rejections"), criteria_changed=None,
                    comparison="指定 --base 比较历史提交，默认仅显示工作区差异")
        if git.get("base"):
            prefix = (ctx.git_out("rev-parse", "--show-prefix") or "").strip()
            old = ctx.git_out("show", git["base"] + ":" + prefix + rel)
            view["comparison"] = "未找到可用的历史卡片，需人工核对"
            try:
                prev = json.loads(old or "")
                if prev.get("id") == cid:
                    before = contract(prev, track)
                    view.update(criteria_changed=before != contract(card, track),
                                comparison="基准提交与当前卡片")
                    if view["criteria_changed"]:
                        view["previous_criteria"] = before
            except (ValueError, TypeError, AttributeError):
                pass
    if args.compact:
        for k in ("staged", "unstaged", "untracked", "changed"):
            if git.get(k) and len(git[k]) > 8:
                git[k + "_total"] = len(git[k])
                git[k] = git[k][:8]
    return mode, view

