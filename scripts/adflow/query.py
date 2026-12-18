#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""只读路由查询：--next-id 与 --topic（含 --scope active|history）。"""
from pathlib import Path

from .core import (
    BATCH_KEYS, CARD_ID_RE, HERE, ID_PREFIX, ID_WIDTH, STATUSES, TOPIC_KEYS,
    batch_manifests, cell, check_duplicate_keys, ledger_cards, ledger_rel,
)

# ---- 路由查询 ----
def card_stems(root, track, hidden=frozenset()):
    """hidden 为恢复重验中原本不存在的受管文件（相对路径），不参与取号。"""
    return {p.stem for pattern in ("docs/devel/%s/*.json" % track, "docs/archive/**/%s/*.json" % track)
            for p in root.glob(pattern) if not hidden or str(p.relative_to(root)) not in hidden}


def next_id(ctx, track):
    """下一卡号：当前工作区、本机其他工作树与本地/远端跟踪分支中已出现的最大卡号 +1。

    只看得到本机可见的分支与工作树，仍不是原子预占；漏网的撞号由合入前校验的 ID_DUPLICATE 兜底。
    """
    prefix = ID_PREFIX[track]
    found = {}  # 卡号 -> 出现位置

    def note(ids, where):
        for i in ids:
            if CARD_ID_RE.fullmatch(i) and i[0] == prefix and where not in found.setdefault(i, []):
                found[i].append(where)

    hidden = {rel for rel, data in getattr(ctx, "overlay", {}).items() if data is None}
    note(set(getattr(ctx, "all_ids", ())) | set(getattr(ctx, "ledger_ids", ()))
         | card_stems(ctx.root, track, hidden), HERE)
    scanned = {"branches": 0, "worktrees": 0}
    tips = {}
    # 仅扫描尚未合入 HEAD 的本地/远端分支；已合入 HEAD 的卡号已存在于当前工作树或归档区。
    # 空仓/无 HEAD 时安全回退至全量 for-each-ref。
    refs_out = ctx.git_out("for-each-ref", "--no-merged", "HEAD",
                           "--format=%(objectname)\t%(refname)",
                           "refs/heads", "refs/remotes")
    if refs_out is None:
        refs_out = ctx.git_out("for-each-ref", "--format=%(objectname)\t%(refname)",
                               "refs/heads", "refs/remotes")
    if refs_out is not None:
        for line in refs_out.splitlines():
            obj, _, ref = line.partition("\t")
            tips.setdefault(obj, ref)
        for obj, ref in sorted(tips.items(), key=lambda t: t[1]):
            out = ctx.git_out("ls-tree", "-r", "-z", "--name-only", obj, "--",
                              "docs/devel/" + track, "docs/archive")
            if out is not None:
                scanned["branches"] += 1
                note({Path(f).stem for f in out.split("\0") if f and Path(f).parent.name == track}, ref)
        # 其他工作树中尚未提交的卡片同样占号；仅在存在多个工作树时才查询子目录前缀。
        wt_paths = [line[len("worktree "):]
                    for line in (ctx.git_out("worktree", "list", "--porcelain") or "").splitlines()
                    if line.startswith("worktree ")]
        if len(wt_paths) > 1:
            sub = "" if (ctx.root / ".git").exists() else (ctx.git_out("rev-parse", "--show-prefix") or "").strip()
            for raw in wt_paths:
                root = (Path(raw) / sub).resolve()
                if root != ctx.root and root.is_dir():
                    scanned["worktrees"] += 1
                    note(card_stems(root, track), "工作树 %s" % root)

    top = max(found, key=lambda i: int(i[1:]), default=None)
    width = max([ID_WIDTH[track]] + [len(i) - 1 for i in found])
    nid = "%s%0*d" % (prefix, width, int(top[1:]) + 1 if top else 1)
    return nid, {"max": top, "found_in": found.get(top, []), "scanned": scanned}


def topic_history(ctx, cards, name):
    """主题历史：现行总账与批次总账的主题登记、登记条目 topic 及活跃卡 design_topic 的并集。"""
    members, docs = set(), []

    def take(topics, regs):
        entry = topics.get(name) if isinstance(topics, dict) else None
        if isinstance(entry, dict):
            doc = entry.get("design_doc")
            if isinstance(doc, str) and doc and doc not in docs:
                docs.append(doc)
            for key in TOPIC_KEYS.values():
                if isinstance(entry.get(key), list):
                    members.update(i for i in entry[key] if isinstance(i, str))
        for reg in regs:
            if isinstance(reg, dict):
                members.update(cid for cid, ent in reg.items()
                               if isinstance(ent, dict) and ent.get("topic") == name)

    for track in ("change", "task"):
        idx = ctx.load_json("docs/devel/%s/index.json" % track) or {}
        take(idx.get("topics"), [ledger_cards(idx, track)])
    for rel in batch_manifests(ctx):
        data = ctx.load_json(rel) or {}
        take(data.get("topics"), [data.get(key) for key in BATCH_KEYS.values()])
    members.update(cid for _, card, cid in cards
                   if (card.get("target") or {}).get("design_topic") == name)

    rows = []
    for cid in sorted(members, key=lambda i: (i[:1], int(i[1:]) if i[1:].isdigit() else 0, i)):
        card, ent = ctx.all_ids.get(cid) or {}, ctx.entries.get(cid) or {}
        rows.append({"id": cid, "status": card.get("status") or ent.get("status"),
                     "version": card.get("version") or ent.get("version"),
                     "title": card.get("title") or ent.get("title"), "file": ctx.paths.get(cid)})
    if not rows and not docs:
        ctx.advisory("TOPIC_EMPTY", None, "-", "未找到主题 %s 的登记或卡片；核对主题拼写" % name)
    lines = ["### 主题 %s · %s" % (name, " / ".join(docs) or "—"), "",
             "| 卡号 | 状态 | 批次 | 标题 | 路径 |", "|---|---|---|---|---|"]
    lines += ["| %s | %s | %s | %s | %s |" % (cell(r["id"]), cell(r["status"] or "缺失"),
                                             cell(r["version"]), cell(r["title"]), cell(r["file"]))
              for r in rows] or ["| （无卡片） | — | — | — | — |"]
    return {"name": name, "design_docs": docs, "cards": rows}, "\n".join(lines)


# ---- 主题查询范围（--topic --scope）----
def scoped_id_key(cid):
    return (cid[:1], int(cid[1:]) if cid[1:].isdigit() else 0, cid)


def _topic_doc(ctx, tinfo, rel, name, docs):
    if not isinstance(tinfo, dict):
        return
    doc = tinfo.get("design_doc")
    if doc is None:
        return
    if not isinstance(doc, str):
        ctx.hard("JSON_TYPE", None, rel, "topics[%s].design_doc 必须为字符串" % name)
    elif doc and doc not in docs:
        docs.append(doc)


def _topic_members(tinfo, reg, name, key):
    members = set()
    if isinstance(tinfo, dict):
        for item in (tinfo.get(key) if isinstance(tinfo.get(key), list) else []):
            if isinstance(item, str):
                members.add(item)
    for cid, ent in reg.items():
        if isinstance(ent, dict) and ent.get("topic") == name:
            members.add(cid)
    return members


def _scoped_render(data):
    history = data["scope"] == "history"
    head = "### 主题 %s · %s · %s" % (
        data["name"], "历史卡" if history else "活跃卡",
        " / ".join(data["design_docs"]) or "—")
    if history:
        lines = [head, "", "| 卡号 | 状态 | 版本 | 归档批次 | 标题 | 路径 |",
                 "|---|---|---|---|---|---|"]
        lines += ["| %s | %s | %s | %s | %s | %s |" % (
            cell(r["id"]), cell(r.get("status")), cell(r.get("version")), cell(r.get("batch")),
            cell(r.get("title")), cell(r["file"])) for r in data["cards"]]
        empty = "| （无卡片） | — | — | — | — | — |"
    else:
        lines = [head, "", "| 卡号 | 状态 | 批次 | 标题 | 路径 |", "|---|---|---|---|---|"]
        lines += ["| %s | %s | %s | %s | %s |" % (
            cell(r["id"]), cell(r.get("status")), cell(r.get("version")),
            cell(r.get("title")), cell(r["file"])) for r in data["cards"]]
        empty = "| （无卡片） | — | — | — | — |"
    if not data["cards"]:
        lines.append(empty)
    return "\n".join(lines)


def _scoped_payload(ctx, name, scope, docs, rows):
    cards = sorted(rows, key=lambda r: scoped_id_key(r["id"]))
    if not cards and not docs:
        ctx.advisory("TOPIC_EMPTY", None, "-", "未找到主题 %s 的登记或卡片；核对主题拼写" % name)
    data = {"name": name, "scope": scope, "design_docs": docs, "cards": cards}
    return data, _scoped_render(data)


def query_active_topic(ctx, name):
    """活跃卡查询：只读两份现行总账及活跃卡实体，不发现、遍历或读取归档区。"""
    rows, docs, by_id = [], [], {}
    for track in ("change", "task"):
        idx_rel = "docs/devel/%s/index.json" % track
        if not ctx.exists(idx_rel):
            ctx.hard("INDEX_MISSING", None, idx_rel, "缺少卡片总账索引")
            continue
        idx = ctx.load_json(idx_rel)
        if not isinstance(idx, dict):
            continue
        check_duplicate_keys(ctx, idx_rel)
        topics = idx.get("topics")
        if topics is None:
            topics = {}
        if not isinstance(topics, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics 必须为对象")
            topics = {}
        tinfo = topics.get(name)
        if tinfo is not None and not isinstance(tinfo, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics[%s] 必须为对象" % name)
        _topic_doc(ctx, tinfo, idx_rel, name, docs)
        reg = ledger_cards(idx, track)
        if not isinstance(reg, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "卡片登记表必须为对象")
            continue
        for cid in sorted(_topic_members(tinfo, reg, name, TOPIC_KEYS[track]), key=scoped_id_key):
            ent = reg.get(cid)
            if not isinstance(ent, dict):
                ctx.hard("INDEX_MISSING_CARD", cid, idx_rel, "卡片未登记到 %s" % idx_rel)
                continue
            f = ent.get("file")
            if not isinstance(f, str) or not f.strip():
                ctx.hard("INDEX_FILE_MISSING", cid, idx_rel, "索引缺少非空 file 路径")
                continue
            rel = ledger_rel(ctx, f)
            if rel is None:
                ctx.hard("INDEX_FILE_INVALID", cid, idx_rel, "索引 file 必须位于目标项目内: %s" % f)
                continue
            parts = Path(rel).parts
            if parts[:2] == ("docs", "archive"):
                continue  # 旧总账保留的归档登记不属于活跃结果
            if len(parts) != 4 or parts[:2] != ("docs", "devel") or parts[2] != track:
                ctx.hard("INDEX_FILE_INVALID", cid, idx_rel,
                         "索引 file 必须指向所属活跃卡池: %s" % f)
                continue
            if not ctx.exists(rel):
                ctx.hard("INDEX_FILE_DEAD", cid, idx_rel, "索引 file 路径失效: %s" % f)
                continue
            card = ctx.load_json(rel)
            if not isinstance(card, dict):
                continue
            actual = card.get("id", Path(rel).stem)
            if actual != cid:
                ctx.hard("INDEX_ID_DRIFT", cid, idx_rel,
                         "索引 %s 指向了身份为 %s 的卡片: %s" % (cid, actual, f))
                continue
            if ent.get("status") != card.get("status"):
                ctx.hard("INDEX_STATUS_DRIFT", cid, idx_rel,
                         "索引状态 %r 与卡片 %r 不一致" % (ent.get("status"), card.get("status")))
            prev = by_id.get(cid)
            if prev is not None:
                if prev["file"] != rel:
                    ctx.hard("ID_DUPLICATE", cid, idx_rel,
                             "同一卡号指向不同活跃路径: %s 与 %s" % (prev["file"], rel))
                continue
            row = {"id": cid, "status": card.get("status"), "version": card.get("version"),
                   "title": card.get("title"), "file": rel}
            by_id[cid] = row
            rows.append(row)
    return _scoped_payload(ctx, name, "active", docs, rows)


def query_history_topic(ctx, name):
    """历史卡查询：只读批次总账与旧布局归档登记，不读取归档卡正文。"""
    rows, docs, seen = [], [], {}

    def add_row(cid, ent, track, batch, batch_dir, idx_rel):
        f = ent.get("file")
        if not isinstance(f, str) or not f.strip():
            ctx.hard("INDEX_FILE_MISSING", cid, idx_rel, "索引缺少非空 file 路径")
            return
        rel = ledger_rel(ctx, f)
        if rel is None:
            ctx.hard("INDEX_FILE_INVALID", cid, idx_rel, "索引 file 必须位于目标项目内: %s" % f)
            return
        parts = Path(rel).parts
        if (len(parts) != 5 or parts[:2] != ("docs", "archive")
                or parts[2] != batch_dir or parts[3] != track):
            ctx.hard("INDEX_FILE_INVALID", cid, idx_rel,
                     "索引 file 必须指向本批次 %s/%s/: %s" % (batch_dir, track, f))
            return
        if not ctx.exists(rel):
            ctx.hard("INDEX_FILE_DEAD", cid, idx_rel, "索引 file 路径失效: %s" % f)
            return
        prev = seen.get(cid)
        if prev is not None:
            if prev != rel:
                ctx.hard("ID_DUPLICATE", cid, idx_rel,
                         "同一卡号指向不同归档路径: %s 与 %s" % (prev, rel))
            return
        seen[cid] = rel
        rows.append({"id": cid, "status": ent.get("status"), "version": ent.get("version"),
                     "title": ent.get("title"), "batch": batch, "file": rel})

    for idx_rel in batch_manifests(ctx):
        data = ctx.load_json(idx_rel)
        if not isinstance(data, dict):
            continue
        check_duplicate_keys(ctx, idx_rel)
        batch_dir = Path(idx_rel).parent.name
        release = data.get("release")
        batch = release if isinstance(release, str) and release.strip() else batch_dir
        topics = data.get("topics")
        if topics is None:
            topics = {}
        if not isinstance(topics, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics 必须为对象")
            topics = {}
        tinfo = topics.get(name)
        if tinfo is not None and not isinstance(tinfo, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics[%s] 必须为对象" % name)
        _topic_doc(ctx, tinfo, idx_rel, name, docs)
        for track, key in BATCH_KEYS.items():
            reg = data.get(key)
            if reg is None:
                reg = {}
            if not isinstance(reg, dict):
                ctx.hard("JSON_TYPE", None, idx_rel, "%s 必须为对象" % key)
                continue
            for cid in sorted(_topic_members(tinfo, reg, name, TOPIC_KEYS[track]),
                              key=scoped_id_key):
                ent = reg.get(cid)
                if not isinstance(ent, dict):
                    ctx.hard("INDEX_MISSING_CARD", cid, idx_rel, "卡片未登记到 %s" % idx_rel)
                    continue
                add_row(cid, ent, track, batch, batch_dir, idx_rel)

    for track in ("change", "task"):
        idx_rel = "docs/devel/%s/index.json" % track
        if not ctx.exists(idx_rel):
            ctx.hard("INDEX_MISSING", None, idx_rel, "缺少卡片总账索引")
            continue
        idx = ctx.load_json(idx_rel)
        if not isinstance(idx, dict):
            continue
        check_duplicate_keys(ctx, idx_rel)
        topics = idx.get("topics")
        if topics is None:
            topics = {}
        if not isinstance(topics, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics 必须为对象")
            topics = {}
        tinfo = topics.get(name)
        if tinfo is not None and not isinstance(tinfo, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "topics[%s] 必须为对象" % name)
        _topic_doc(ctx, tinfo, idx_rel, name, docs)
        reg = ledger_cards(idx, track)
        if not isinstance(reg, dict):
            ctx.hard("JSON_TYPE", None, idx_rel, "卡片登记表必须为对象")
            continue
        for cid in sorted(_topic_members(tinfo, reg, name, TOPIC_KEYS[track]), key=scoped_id_key):
            ent = reg.get(cid)
            if not isinstance(ent, dict):
                ctx.hard("INDEX_MISSING_CARD", cid, idx_rel, "卡片未登记到 %s" % idx_rel)
                continue
            f = ent.get("file")
            rel = ledger_rel(ctx, f) if isinstance(f, str) else None
            if rel is None:
                ctx.hard("INDEX_FILE_INVALID", cid, idx_rel, "索引 file 必须位于目标项目内: %s" % f)
                continue
            parts = Path(rel).parts
            if parts[:2] != ("docs", "archive"):
                continue  # 活跃卡不属于历史结果
            if len(parts) != 5 or parts[3] != track:
                ctx.hard("INDEX_FILE_INVALID", cid, idx_rel,
                         "索引 file 必须指向归档轨道: %s" % f)
                continue
            add_row(cid, ent, track, parts[2], parts[2], idx_rel)
    return _scoped_payload(ctx, name, "history", docs, rows)


def scoped_topic_query(ctx, name, scope):
    return query_active_topic(ctx, name) if scope == "active" else query_history_topic(ctx, name)

