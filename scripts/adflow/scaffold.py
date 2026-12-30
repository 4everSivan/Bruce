#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""A6 只读建卡计划与受管写入：--scaffold new-card --plan/--apply/--batch。"""
import argparse
import copy
import json
from pathlib import Path
import re

from . import VERSION
from .audit import audit, collect_cards
from .catalog import summarize
from .core import (
    STANDARD_FILES, TOPIC_NAME_RE, TOPIC_RE,
    dependency_error, design_rules, discussion, discussion_gap, rule_checks,
    digest, disk_rel, encoded, is_readme, ledger_cards, ledger_rel, norm_version,
)
from .ops import COLLISIONS, blockers, file_hash, require_clean, write_group
from .query import next_id

# ---- 建卡只读计划（A6）----
SCAFFOLD_TRACK_KEY = {"change": "cards", "task": "tasks"}
SCAFFOLD_TOPIC_KEY = {"change": "changes", "task": "tasks"}
SCAFFOLD_TEMPLATE = {"change": "change_template", "task": "task_template"}
SCAFFOLD_REQUIRED = (("design_topic", "设计主题"), ("title", "标题"),
                     ("card_version", "发布批次"), ("branch", "执行分支"))
# 建卡后须填写或删去的字段；只提示卡片中实际存在的，旧模板的 precheck、callback 照旧提示。
SCAFFOLD_FILL = {
    "change": ("precheck", "callback", "implements", "related", "why", "not_doing", "symptom", "reproduce",
               "root_cause", "changes", "design", "regression_test"),
    "task": ("precheck", "callback", "implements", "related", "tasks", "goal", "not_doing", "shared",
             "prototype", "decisions")}
LIGHT_OMITS = {"design", "precheck", "callback", "rejections", "is_hotfix", "implements", "related", "not_doing",
               "symptom", "reproduce", "root_cause", "regression_test"}


def design_version(ctx, doc):
    """设计文档最近一次提交的提交号与日期；尚未提交或有未提交的修改时留空，不记录与正文不符的版本。"""
    if ctx.git_out("status", "--porcelain", "--", doc) == "":
        last = (ctx.git_out("log", "-1", "--format=%H %cd", "--date=short", "--", doc) or "").split()
        if len(last) == 2:
            return {"commit": last[0], "date": last[1]}
    return {"commit": "", "date": ""}


def design_status(ctx, doc):
    """doc 为项目内规范相对路径；登记的 file 先按同一规则归一化再匹配，写法不同不改变判定。"""
    hub = ctx.load_json("docs/devel/index.json") or {}
    states = set()
    subsystems = hub.get("subsystems")
    for sub in subsystems if isinstance(subsystems, list) else []:
        if isinstance(sub, dict) and sub.get("name") == "design" and isinstance(sub.get("designs"), list):
            for row in sub["designs"]:
                if (isinstance(row, dict) and row.get("status")
                        and disk_rel(ctx, ledger_rel(ctx, row.get("file"))) == doc):
                    states.add(str(row["status"]).strip().lower())
    for line in (ctx.read_text(doc) or "").splitlines()[:8]:
        match = re.search(r"\bstatus\**\s*[:：]\s*\**\s*([a-z]+)", line, re.I)
        if match:
            states.add(match.group(1).lower())
    if not states:
        return "unknown"
    return "baseline" if states == {"baseline"} else "unapproved"


def todo_match(ctx, text, track, missing):
    paths = ["docs/devel/todo/%s.md" % k for k in ("now", "future")]
    matches = []
    for rel in paths:
        lines = (ctx.read_text(rel) or "").splitlines()
        for n, line in enumerate(lines, 1):
            if n < len(lines) and re.fullmatch(r"[\s|:-]*-[\s|:-]*", lines[n]):
                continue
            if line.strip().startswith("|") and text.strip() in line:
                matches.append((rel, n, line))
    default = paths[1] if track == "task" else paths[0]
    path, n, line = matches[0] if matches else (default, None, None)
    if (len(matches) != 1 or not text.strip() or
            text.strip() not in [line.strip()] + [s.strip() for s in line.split("|")] or
            re.fullmatch(r"[\s|:-]*", line)):
        missing.append("todo（须唯一匹配待办表的完整数据行或单元格，建议传入整行）")
    return ({"path": path, "action": "remove", "match": text, "present": len(matches) == 1},
            {"number": n, "line": line})


def scaffold_design_issue(ctx, doc, topic):
    """返回 (规范相对路径, 问题)。检查、登记匹配、计划与落盘统一使用规范路径。"""
    if is_readme(doc):
        return None, "README 不能作为设计正文"
    rel = disk_rel(ctx, ledger_rel(ctx, doc))
    if rel is None:
        return None, "须使用 docs/devel/design/ 下的 Markdown 正文相对路径"
    if not ctx.exists(rel):
        return None, "文件不存在"
    path = Path(rel)
    if is_readme(path):
        return None, "README 不能作为设计正文"
    if path.parts[:3] != ("docs", "devel", "design") or path.suffix.lower() != ".md":
        return None, "须使用 docs/devel/design/ 下的 Markdown 正文相对路径"
    if topic not in ctx.topics_in(rel):
        return None, "缺少 @%s 锚标" % topic
    return rel, None


def scaffold_plan(ctx, args, allocation=None):
    """只读建卡计划：给出确定性写入差异与缺失输入；不写文件。

    卡号遵循 --next-id 的取号规则。Agent 核对计划后按建卡 SOP 落盘并复核。
    """
    track = args.track or "change"
    card_id, basis = allocation or next_id(ctx, track)
    template = STANDARD_FILES[SCAFFOLD_TEMPLATE[track]]
    index_rel = "docs/devel/%s/index.json" % track
    card_rel = "docs/devel/%s/%s.json" % (track, card_id)
    quick = getattr(args, "light", False)
    lane = getattr(args, "lane", None) or ("light" if quick else "standard")
    allowed = ("micro", "light", "standard", "major") if track == "change" else ("single", "standard", "stage")
    if (quick and lane != "light") or (not quick and lane not in allowed):
        raise ValueError("子类型与轨道或 --light 不匹配")
    light = lane in ("light", "micro")
    if not args.branch:
        args.branch = (ctx.git_out("symbolic-ref", "--short", "-q", "HEAD") or "").strip()
    missing = [label for name, label in SCAFFOLD_REQUIRED if not (getattr(args, name) or "").strip()
               and not (light and name == "design_topic")]
    if light and track != "change":
        missing.append("轻量流程仅用于变更卡")
    if light and (args.design_topic or args.design_doc):
        missing.append("轻量卡不挂接设计；需要改动设计规则时请建标准 C 卡")
    if track == "change" and args.milestone:
        missing.append("变更卡不使用里程碑")
    if track == "task" and not (args.milestone or "").strip():
        missing.append("里程碑")
    if args.design_topic and not TOPIC_NAME_RE.fullmatch(args.design_topic):
        missing.append("设计主题格式")
    if ctx.exists(card_rel):
        missing.append("卡号已占用")
    candidates = []
    baseline = "unknown"

    design_doc, anchor_ok = args.design_doc, None
    if args.design_topic:
        if design_doc:
            rel, issue = scaffold_design_issue(ctx, design_doc, args.design_topic)
            anchor_ok = issue is None
            if issue:
                missing.append("design_doc（%s）" % issue)
            else:
                design_doc = rel
        else:
            for path in sorted((ctx.root / "docs/devel/design").glob("*.md")):
                rel, issue = scaffold_design_issue(ctx, str(path.relative_to(ctx.root)), args.design_topic)
                if issue is None and rel not in [c["doc"] for c in candidates]:
                    candidates.append({"doc": rel, "status": design_status(ctx, rel)})
            approved = [c for c in candidates if c["status"] == "baseline"]
            choices = approved or [c for c in candidates if c["status"] == "unknown"]
            if len(choices) == 1:
                design_doc, anchor_ok = choices[0]["doc"], True
            elif choices:
                missing.append("design_doc（多个候选，请明确指定现行基线）")
            else:
                missing.append("design_doc（主题 %s 的设计 %s 尚未批准，状态改为 baseline 后才能建卡）" % (
                    args.design_topic, candidates[0]["doc"]) if candidates else
                    "design_doc（主题 %s 未在现行设计正文中命中）" % args.design_topic)
        if anchor_ok:
            baseline = design_status(ctx, design_doc)
            if baseline == "unapproved":
                missing.append("design_doc（设计未批准或状态冲突）")

    tpl = ctx.load_json(template)
    if not isinstance(tpl, dict):
        missing.append("模板（%s 不存在或不可解析）" % template)
        tpl = {}
    card = copy.deepcopy(tpl)
    fields = dict(getattr(args, "fields", {}))
    problem = dependency_error(fields.get("requires", []))
    if problem:
        missing.append(problem)
    checks = fields.pop("checks", None)
    discussion_level = "L0"
    modern = card.get("workflow") == 2
    text = ctx.read_text(design_doc) if anchor_ok else ""
    numbered = design_rules(text)
    pinned = design_version(ctx, design_doc) if anchor_ok else {}
    if anchor_ok and ctx.git_ok() and not pinned["commit"]:
        missing.append("先提交设计正文，再按已提交版本建卡")
    if modern:
        if not light and lane != "standard":
            card["lane"] = lane
        for key in ("precheck", "callback"):
            if key in fields:
                missing.append(key + " 已停用，请改填相关卡与设计依据")
        if not fields.get("implements"):
            card.pop("implements", None)
            if track == "task" and numbered:
                missing.append("有编号的设计须用 --batch 指明 fields.implements 和 checks")
        if track == "change" and fields.get("type", card.get("type")) != "BugFix":
            for key in ("symptom", "reproduce", "root_cause", "regression_test"):
                card.pop(key, None)
        if track == "change" and isinstance(card.get("design"), dict):
            card["design"]["modified"] = bool(fields.get("rule_change"))
            if not card["design"]["modified"]:
                card["design"].pop("rule_diff", None)
    if track == "task" or lane == "major" or fields.get("rule_change") or fields.get("discussed"):
        record = discussion(text, args.design_topic)
        discussion_level = record.get("level")
        gap = discussion_gap(record, fields.get("implements", []))
        if gap:
            missing.append(gap)
        else:
            card["discussion"] = digest(record)
    if light and (fields.get("rule_change") or fields.get("discussed") or fields.get("implements")):
        missing.append("需讨论或修改规则时不能使用微型或轻量卡")
    fields.pop("rule_change", None)
    fields.pop("discussed", None)
    card.update(copy.deepcopy(fields))
    if light:
        # 一条记录：只留原因、改动、一项实测与提交，不含设计回写、回调与签收字段。
        card = {k: v for k, v in card.items() if k not in LIGHT_OMITS}
        card["lane"] = lane
        card.update({"why": "", "changes": [{"before": "", "after": ""}]}, **copy.deepcopy(fields))
        card["target"] = {}
        card["sync"] = {"commit": ""}
        proof = card.get("verification") if isinstance(card.get("verification"), dict) else {}
        card["verification"] = {"result": None, "run_id": "", "checks": (proof.get("checks") or [])[:1]}
    if lane == "micro" and not card.get("why"):
        card["why"] = args.title
    proof = card.get("verification" if track == "change" else "acceptance")
    if isinstance(proof, dict):
        if checks is not None:
            if not checks or (light and len(checks) != 1):
                missing.append("检查不能为空，微型或轻量卡仅一项实测")
            proof["checks"] = [dict(c, evidence="", result=None) for c in checks]
        elif modern:
            for check in proof.get("checks", []):
                check.pop("rule", None)
    if set(fields.get("deferred", [])) - set(numbered):
        missing.append("暂不实施的规则编号须存在")
    if set(fields.get("deferred", [])) & set(fields.get("implements", [])):
        missing.append("同一编号不能同时实施和暂缓")
    if modern and (fields.get("implements") or checks):
        missing.extend(rule_checks(card, numbered))
    card["created"] = ctx.today
    card["id"] = card_id
    card["status"] = card.get("status") or ("draft" if track == "change" else "pending")
    if args.title:
        card["title"] = args.title
    if args.card_version:
        card["version"] = args.card_version
    if args.branch:
        card["branch"] = args.branch
    if args.design_topic:
        target = card.get("target")
        if not isinstance(target, dict):
            target = card["target"] = {}
        target["design_topic"] = args.design_topic
        if design_doc:
            target["design_doc"] = design_doc
        if anchor_ok and "design_version" in target:
            target["design_version"] = pinned
    if track == "change" and isinstance(card.get("design"), dict):  # 新模板只在 target 记设计位置
        if args.design_topic and "topic" in card["design"]:
            card["design"]["topic"] = args.design_topic
        if design_doc and "doc" in card["design"]:
            card["design"]["doc"] = design_doc
    if track == "task":
        card["milestone"] = args.milestone
        for n, task in enumerate(card.get("tasks") or [], 1):
            if isinstance(task, dict):
                task["id"] = "%s-%d" % (card_id, n)

    index = ctx.load_json(index_rel)
    key = SCAFFOLD_TRACK_KEY[track]
    if isinstance(index, dict) and key not in index and "cards" in index:
        key = "cards"  # 兼容旧布局的 cards 键
    entry = {field: card.get(field) for field in ("status", "title", "version", "branch")}
    entry.update(file=card_rel)
    if args.design_topic or not light:
        entry["topic"] = args.design_topic
    if track == "task":
        entry.update(milestone=args.milestone, depends_on=card.get("depends_on", []))
    if track == "task" and args.milestone and isinstance(index, dict):
        milestones = index.get("milestones", {})
        if not isinstance(milestones, dict):
            missing.append("有效的里程碑登记")
        elif isinstance(milestones.get(args.milestone), dict) and (
                milestones[args.milestone].get("status") == "completed"):
            missing.append("里程碑已完成")
    if not isinstance(index, dict) or not isinstance(index.get(key), dict):
        missing.append("有效的总账")
    writes = [
        {"path": card_rel, "action": "create", "content": card},
        {"path": index_rel, "action": "upsert", "collection": key,
         "entry": {card_id: entry}},
    ]
    topics = None
    if args.design_topic:
        topics = {"path": index_rel, "action": "append", "topic": args.design_topic,
                  "key": SCAFFOLD_TOPIC_KEY[track], "card": card_id}
    todo, row = todo_match(ctx, args.todo, track, missing) if args.todo is not None else (None, None)

    version = (card.get("target") or {}).get("design_version")
    data = {"action": "new-card", "track": track, "card_id": card_id,
            "next_id_basis": basis, "template": template,
            "design": {"doc": design_doc, "topic": args.design_topic, "anchor_ok": anchor_ok},
            "writes": writes, "topics": topics, "todo": todo,
            "milestone": args.milestone if track == "task" else None,
            "baseline": baseline, "candidates": candidates, "todo_row": row,
            "missing": missing, "executable": not missing,
            "complete_before_work": ["why", "changes", "verification.checks"] if light else
            ["target.module"] + (["target.design_version"] if isinstance(version, dict) and not version.get("commit")
                                 else []) +
            [k for k in SCAFFOLD_FILL[track] if k in card] +
            ["acceptance.checks" if track == "task" else "verification.checks"]}

    data["routing"] = {"lane": lane, "discussion": discussion_level,
                       "isolation": "dedicated" if lane == "major" or (track == "task" and lane == "standard")
                       else "stage" if lane == "stage" else "risk"}
    basis_text = ("当前最大 %s 位于 %s" % (basis["max"], "、".join(basis["found_in"]))
                  if basis.get("max") else "未发现既有卡号")
    lines = ["scaffold new-card  track=%s  card=%s  executable=%s"
             % (track, card_id, "yes" if data["executable"] else "no"),
             "取号：%s（%s；本机可见分支 %d / 工作树 %d，不构成原子预占）"
             % (card_id, basis_text, basis["scanned"]["branches"], basis["scanned"]["worktrees"]),
             "模板：%s" % template,
             "设计：%s @%s %s" % (design_doc or "未确定", args.design_topic or "未指定",
                                "✓" if anchor_ok else "✗" if anchor_ok is False else "—"),
             "写入计划（未落盘）："]
    lines += ["  %s %s" % (w["action"], w["path"]) for w in writes]
    if topics:
        lines.append("  append %s topics.%s.%s += %s"
                     % (topics["path"], topics["topic"], topics["key"], card_id))
    if todo:
        lines.append("  remove %s: %s（%s）" % (todo["path"], todo["match"],
                                               "已匹配" if todo["present"] else "未匹配"))
    if track == "task":
        lines.append("  里程碑：%s" % (args.milestone or "未指定"))
    return data, "\n".join(lines)


def plan_inputs(args):
    items = getattr(args, "batch_items", None)
    if items is None and not args.batch:
        return [args]
    if items is None:
        items = json.loads(Path(args.batch).read_text(encoding="utf-8"))
    if not isinstance(items, list) or not items:
        raise ValueError("批量输入须为非空 JSON 数组")
    inputs = []
    keys = ("track", "title", "design_topic", "design_doc", "card_version", "branch", "milestone", "todo")
    for item in items:
        if (not isinstance(item, dict) or set(item) - set(keys) - {"fields", "light", "lane"}
                or not isinstance(item.get("light", False), bool)
                or any(not isinstance(item[k], str) for k in keys if k in item)
                or item.get("track") not in ("change", "task")):
            raise ValueError("批量条目须指定 track，并使用建卡选项对应的字符串字段")
        fields = item.get("fields", {})
        if isinstance(fields, dict):
            if "type" in fields and (item["track"] != "change" or not isinstance(fields["type"], str)
                                     or not fields["type"].strip()):
                raise ValueError("type 仅供 C 卡填写变更原因")
            for k in ("rule_change", "discussed"):
                if k in fields and not isinstance(fields[k], bool):
                    raise ValueError(k + " 须为布尔值")
            if not isinstance(fields.get("checks", []), list) or any(
                    not isinstance(c, dict) or set(c) - {"item", "true_if", "false_if", "rule"}
                    or not all(isinstance(c.get(key), str) and c[key].strip() for key in ("item", "true_if"))
                    for c in fields.get("checks", [])):
                raise ValueError("检查应含情形和期望，不可预填结果")
            for k in ("implements", "deferred", "areas"):
                if k in fields and (not isinstance(fields[k], list) or
                                    not all(isinstance(v, str) and v.strip() for v in fields[k])):
                    raise ValueError(k + " 须为文本数组")
        if (not isinstance(fields, dict) or set(fields) -
                {"goal", "why", "type", "tasks", "changes", "depends_on", "precheck", "callback",
                 "implements", "unchecked", "deferred", "checks", "rule_change", "discussed", "areas", "requires"}
                or not isinstance(fields.get("tasks", []), list)
                or any(not isinstance(t, dict) or t.get("done") is not False for t in fields.get("tasks", []))
                or not isinstance(fields.get("depends_on", []), list)
                or any(not isinstance(dep, str) for dep in fields.get("depends_on", []))):
            raise ValueError("批量业务字段无效，不允许预填完成或验收结果")
        inputs.append(argparse.Namespace(fields=fields, lane=item.get("lane"), light=item.get("light", False),
                                         **{k: item.get(k) for k in keys}))
    return inputs


def prepare_scaffolds(ctx, args):
    plans, descriptions, allocation, claimed = [], [], {}, set()
    for row in plan_inputs(args):
        track = row.track or "change"
        if track not in allocation:
            allocation[track] = next_id(ctx, track)
        cid, basis = allocation[track]
        plan, description = scaffold_plan(ctx, row, (cid, basis))
        allocation[track] = (cid[0] + str(int(cid[1:]) + 1).zfill(len(cid) - 1), basis)
        if plan["todo"]:
            key = (plan["todo"]["path"], plan["todo_row"]["number"])
            if key in claimed:
                plan["missing"].append("同一待办被多次选择")
                plan["executable"] = False
            claimed.add(key)
        plans.append(plan)
        descriptions.append(description)
    owners = {}
    for card in list(ctx.all_ids.values()) + [p["writes"][0]["content"] for p in plans]:
        target = card.get("target")
        doc = target.get("design_doc") if isinstance(target, dict) else None
        if isinstance(doc, str) and card.get("status") != "cancelled":
            for field in ("implements", "deferred"):
                values = card.get(field)
                if isinstance(values, list):
                    owners.setdefault(doc, set()).update(v for v in values if isinstance(v, str))
    for plan in plans:
        doc = plan["design"]["doc"]
        if plan["track"] != "task" or not plan["design"]["anchor_ok"]:
            continue
        orphaned = set(design_rules(ctx.read_text(doc))) - owners.get(doc, set())
        if orphaned:
            plan["missing"].append("规则未分配或未标明暂不做：" + "、".join(sorted(orphaned)))
            plan["executable"] = False
    # 与 --apply 共用同一套内存沙箱校验，保证 Plan ≡ Apply（同批步骤依赖、依赖环、总账与主题冲突在预览即暴露）。
    blocked_by = blockers(ctx, ())
    sim_updates = None
    if all(p["executable"] for p in plans) and not blocked_by:
        sim_updates, sim_card_errors, sim_global_errors = simulate_scaffold(ctx, plans)
        for plan in plans:
            errs = sim_card_errors.get(plan["card_id"], [])
            if errs:
                plan["missing"].extend(errs)
                plan["executable"] = False
        if sim_global_errors:
            blocked_by = list(dict.fromkeys(blocked_by + sim_global_errors))
    for i, plan in enumerate(plans):
        descriptions[i] += "\n缺少输入：%s" % ("、".join(plan["missing"]) or "无")
    descriptions.append("说明：计划只读。核对建议卡号与拟变更后，按建卡 SOP 落盘并复核。")
    batch = args.batch or getattr(args, "batch_items", None) is not None
    summary = ({"cards": plans, "executable": all(p["executable"] for p in plans)}
               if batch else plans[0])
    if batch:
        descriptions.append("批次可执行 " + ("是" if summary["executable"] else "否"))
    sources = {rel: file_hash(data) for rel, data in ctx.original.items()
               if rel.startswith("docs/devel/") or rel.startswith("docs/standards/")}
    summary["plan_id"] = digest([str(ctx.root), ctx.git_out("rev-parse", "HEAD"),
                                 ctx.git_out("symbolic-ref", "-q", "HEAD"), sources, plans])
    # 能否落盘由工具一次算清：其他卡自身的问题与未闭环 Hotfix 不妨碍登记新卡，全局错误与撞号仍阻断。
    summary["blocked_by"] = blocked_by
    ready = summary["executable"]
    summary["executable"] = ready and not summary["blocked_by"]
    summary["gate_exit"] = summarize(ctx)[2]
    if args.apply:
        require_clean(ctx, ())
        if args.apply != summary["plan_id"] or not summary["executable"] or sim_updates is None:
            raise ValueError("预览不存在、输入已变或计划不可执行，请重新生成计划")
        write_group(ctx, sim_updates)
        return {"applied": [p["card_id"] for p in plans]}, "已建卡 " + ", ".join(p["card_id"] for p in plans)
    if args.compact:
        for p in plans:
            del p["writes"][0]["content"]
    if summary["blocked_by"]:
        descriptions.append("暂不可落盘，先处理：" + "、".join(summary["blocked_by"]))
    return summary, "\n".join(descriptions) + "\n计划摘要 " + summary["plan_id"]


def simulate_scaffold(ctx, plans):
    """在内存沙箱中构造拟写文件并复核整个批次（含同批步骤依赖、环路、总账与主题冲突）。

    预览（--plan）与落盘（--apply）共用此函数，保证 Plan ≡ Apply。
    返回 (updates, card_errors, global_errors)。
    """
    updates, ledgers, removals = {}, {}, {}
    card_errors, global_errors = {}, []
    for plan in plans:
        create, register = plan["writes"]
        cid = plan["card_id"]
        rel = register["path"]
        card = create["content"]
        if (ctx.dup_keys.get(plan["template"]) or ctx.exists(create["path"])
                or card["status"] != ("pending" if plan["track"] == "task" else "draft")):
            card_errors.setdefault(cid, []).append("模板、初始状态或卡号冲突")
            continue
        updates[create["path"]] = card
        if rel not in ledgers:
            ledgers[rel] = copy.deepcopy(ctx.load_json(rel))
        idx = ledgers[rel]
        idx[register["collection"]].update(register["entry"])
        idx["updated_at"] = ctx.today
        topic = plan["topics"]
        if topic:
            info = idx.setdefault("topics", {}).setdefault(topic["topic"], {})
            if not isinstance(info, dict) or info.get("design_doc", plan["design"]["doc"]) != plan["design"]["doc"]:
                card_errors.setdefault(cid, []).append("主题设计登记冲突")
                continue
            info["design_doc"] = plan["design"]["doc"]
            members = info.setdefault(topic["key"], [])
            if not isinstance(members, list) or cid in members:
                card_errors.setdefault(cid, []).append("主题成员登记冲突")
                continue
            members.append(cid)
        if plan["milestone"]:
            milestones = idx.setdefault("milestones", {})
            if not isinstance(milestones, dict):
                card_errors.setdefault(cid, []).append("里程碑登记格式冲突")
                continue
            milestone = milestones.setdefault(plan["milestone"], {"status": "pending", "tasks": []})
            if isinstance(milestone, dict):
                if milestone.get("status") == "completed":
                    card_errors.setdefault(cid, []).append("里程碑已完成")
                    continue
                milestone = milestone.setdefault("tasks", [])
            if not isinstance(milestone, list) or cid in milestone:
                card_errors.setdefault(cid, []).append("里程碑成员冲突")
                continue
            milestone.append(cid)
        if plan["todo"]:
            removals.setdefault(plan["todo"]["path"], set()).add(plan["todo_row"]["number"])
    if card_errors:
        return None, card_errors, global_errors
    updates.update(ledgers)
    for rel, numbers in removals.items():
        lines = ctx.read_text(rel).splitlines(keepends=True)
        updates[rel] = "".join(line for i, line in enumerate(lines, 1) if i not in numbers)
    shadow = ctx.fork()
    for rel, value in updates.items():
        if rel.endswith(".json"):
            shadow._json_cache[rel] = value
        else:
            shadow._text_cache[rel] = value
    audit(shadow)
    plan_ids = {p["card_id"] for p in plans}
    for f in shadow.findings:
        if f["code"] == "DEP_CYCLE":
            if f["card"] in plan_ids:
                card_errors.setdefault(f["card"], []).append("存在依赖环：" + f["msg"])
            else:
                global_errors.append("DEP_CYCLE")
        elif f["sev"] == "ERROR" and (f["card"] in plan_ids or f["card"] is None or f["code"] in COLLISIONS):
            if f["card"] in plan_ids:
                card_errors.setdefault(f["card"], []).append("%s: %s" % (f["code"], f["msg"]))
            else:
                global_errors.append(f["code"])
    if card_errors or global_errors:
        return None, card_errors, global_errors
    return updates, card_errors, global_errors


def scaffold_updates(ctx, plans):
    updates, card_errors, global_errors = simulate_scaffold(ctx, plans)
    if card_errors or global_errors:
        first = next(iter(card_errors.values()))[0] if card_errors else "、".join(global_errors)
        raise ValueError(first)
    return updates

