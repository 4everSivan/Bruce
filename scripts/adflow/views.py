#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""工作区快照与协作只读视图：--context/--resume/--review/--board/--ready。"""
import hashlib
import json
import os
import re
from pathlib import Path

from .core import (
    CANCELLED, CARD_ID_RE, CLOSED, JOURNAL, LEGACY_FILES, STANDARD_FILES, TERMINAL, TOPIC_RE,
    checks_accepted, contract, dependencies, design_rules, digest, handoff_of, is_light, known_gap, ledger_rel, light_gap, own_hotfix_warning, proof_of, runid_ok,
)

def implementation_file(name):
    """实现快照排除受管卡片、卡池总账与中断写入清单（清单只属于工具，不是交付内容）。"""
    return name != JOURNAL and not re.fullmatch(r"docs/devel/(change|task)/(index|[CT]\d+)\.json", name)


def uncarded_commits(ctx, base_ref):
    """只读非阻断审查（09 §4.4 B4）：列出 base_ref..HEAD 中改动业务实现或设计正文却无对应卡片的提交。"""
    if not base_ref or not ctx.git_ok():
        return []
    known = set()
    for card in ctx.all_ids.values():
        sync = card.get("sync") or {}
        c = full_commit(ctx, sync.get("commit"))
        if c:
            known.add(c)
        for item in sync.get("relinked") or []:
            if isinstance(item, dict):
                for key in ("to", "from"):
                    rc = full_commit(ctx, item.get(key))
                    if rc:
                        known.add(rc)
    raw = ctx.git_out("rev-list", "--no-merges", "--max-count=50", "%s..HEAD" % base_ref)
    if not raw:
        return []
    prefix = (ctx.git_out("rev-parse", "--show-prefix") or "").strip()
    found = []
    for sha in raw.splitlines():
        sha = sha.strip()
        if not sha or sha in known:
            continue
        names = (ctx.git_out("diff-tree", "--no-commit-id", "--name-only", "-r", sha) or "").splitlines()
        rel_names = [n[len(prefix):] if prefix and n.startswith(prefix) else n for n in names if n]
        meaningful = [n for n in rel_names if implementation_file(n)
                      and n != "CHANGELOG.md"
                      and not n.startswith("docs/archive/")]
        if not meaningful:
            continue
        subject = (ctx.git_out("show", "-s", "--format=%s", sha) or "").strip()
        found.append({"commit": sha[:12], "subject": subject, "files": meaningful[:8]})
    return found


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
    allowed = closure_docs(ctx, card)
    return {name: meta for name, meta in tree.items()
            if not (name in allowed and meta.startswith("100644 "))}


def closure_docs(ctx, card):
    """收口允许回写的文件：根 CHANGELOG，以及声明修改设计时本卡挂接的设计正文。"""
    doc = (card.get("target") or {}).get("design_doc") or ""
    allowed = {"CHANGELOG.md"}
    if ((card.get("design") or {}).get("modified") is True
            and is_design(doc) and ledger_rel(ctx, doc) == doc):
        allowed.add(doc)
    return allowed


def is_design(name):
    return name.startswith("docs/devel/design/") and name.lower().endswith(".md")


LIGHT_LINES = 100  # 轻量卡不经签收可交付的增删行数；锁文件由工具生成，不计行数
LOCK_FILE_RE = re.compile(r"(?:^|/)(?:package-lock\.json|npm-shrinkwrap\.json|pnpm-lock\.yaml|go\.sum|[^/]+\.lock)$")


def full_commit(ctx, value):
    """把提交号解析为完整 SHA；分支名、标签与不可见的对象返回空串。"""
    value = str(value or "").strip().lower()
    if not re.fullmatch(r"[0-9a-f]{7,64}", value):
        return ""
    full = (ctx.git_out("rev-parse", "--verify", "--quiet", value + "^{commit}") or "").strip()
    return full if full.startswith(value) else ""


MAINLINES = ("main", "master", "trunk")


def mainline_tips(ctx):
    refs = ["refs/heads/" + name for name in MAINLINES] + ["refs/remotes/*/" + name for name in MAINLINES]
    return sorted(set((ctx.git_out("for-each-ref", "--format=%(objectname)", *refs) or "").split()))


def upstream(ctx, commit):
    """排除主干上他人的提交，变基后它们会落在领取起点与交付提交之间。直接在主干上开发时不排除。"""
    return ["^" + tip for tip in mainline_tips(ctx) if ctx.git_out("merge-base", "--is-ancestor", commit, tip) is None]


def light_delivery(ctx, card):
    """轻量卡自领取以来在本分支交付的改动：文件、增删行数与被改动的设计正文。

    合并提交带入的主干内容不计；提交说明只写了其他卡号的提交属于其他卡。领取前就已实现时只看交付提交。
    """
    commit = full_commit(ctx, (card.get("sync") or {}).get("commit"))
    if not commit:
        return None
    base = full_commit(ctx, handoff_of(card).get("base"))
    log = ("log", "--first-parent", "--no-merges", "--format=%H%x1f%B%x1e")
    picked = []
    if base and base != commit and (ctx.git_out("merge-base", base, commit) or "").strip() == base:
        for entry in (ctx.git_out(*log, base + ".." + commit, *upstream(ctx, commit)) or "").split("\x1e"):
            sha, _, message = entry.strip().partition("\x1f")
            named = set(CARD_ID_RE.findall(message))
            if sha and (not named or card.get("id") in named):
                picked.append(sha)
    out = ctx.git_out("show", "--first-parent", "--format=", "--numstat", "--no-renames", "--no-ext-diff",
                      "--relative", "-z", *(picked or [commit]), "--", ".")
    if out is None:
        return None
    files, lines = set(), 0
    for item in out.split("\0"):
        added, _, rest = item.strip("\n").partition("\t")
        removed, _, name = rest.partition("\t")
        if not name or name == "CHANGELOG.md" or not implementation_file(name):
            continue
        files.add(name)
        if not LOCK_FILE_RE.search(name):
            lines += sum(int(n) for n in (added, removed) if n.isdigit())
    return {"files": sorted(files), "lines": lines, "designs": sorted(n for n in files if is_design(n))}


def light_siblings(ctx, card, cid):
    """同一分支上未经签收、尚未合入的其他轻量卡，返回 {卡号: 行数}，用于发现把一项大改动拆成多张。

    直接在主干上开发时没有合入之分，只看同一天建的卡。用户签收过一张后，此前的部分不再累计。
    """
    branch, found = card.get("branch"), {}
    for other in sorted(ctx.all_ids, key=lambda i: (len(i), i)):
        peer, proof = ctx.all_ids[other], ctx.all_ids[other].get("verification") or {}
        if (other == cid or not is_light(peer) or not branch or peer.get("branch") != branch
                or peer.get("status") not in CLOSED or not ctx.paths.get(other, "").startswith("docs/devel/")):
            continue
        if str(proof.get("user_quote") or "").strip() and signoff_matches(proof):
            if (len(other), other) < (len(cid), cid):
                found = {}
            continue
        commit = full_commit(ctx, (peer.get("sync") or {}).get("commit"))
        if branch in MAINLINES:
            together = peer.get("created") == card.get("created")
        else:
            together = len(upstream(ctx, commit)) == len(mainline_tips(ctx)) if commit else False
        if commit and together:
            found[other] = (light_delivery(ctx, peer) or {}).get("lines", 0)
    return found


def changed_after_close(ctx, card, cid):
    """本卡分支上收口之后又改动的实现文件。已合入主干，或同分支有后续卡覆盖时不列。"""
    branch = card.get("branch")
    commit = full_commit(ctx, (card.get("sync") or {}).get("commit"))
    current = (ctx.git_out("rev-parse", "--abbrev-ref", "HEAD") or "").strip()
    if card.get("status") not in CLOSED or not commit or not branch or branch != current or branch in MAINLINES:
        return []
    for other, peer in ctx.all_ids.items():
        if other == cid or peer.get("branch") != branch:
            continue
        later = full_commit(ctx, (peer.get("sync") or {}).get("commit"))
        if peer.get("status") == "in_progress" or (peer.get("status") in CLOSED and later and later != commit
                and (ctx.git_out("merge-base", commit, later) or "").strip() == commit):
            return []
    names = (ctx.git_out("diff", "--no-ext-diff", "--no-renames", "--relative", "--name-only", "-z",
                         commit, "--", ".") or "").split("\0")
    names += (ctx.git_out("ls-files", "--others", "--exclude-standard", "-z", "--", ".") or "").split("\0")
    return sorted({n for n in names if n and implementation_file(n)} - closure_docs(ctx, card))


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


CLOSURE_RECHECK = ("收口基准缺失或实现、验收依据已变化；若只是主干前进，切回本卡分支先关闭再合入，"
                   "否则请核对实测并重新验收后同步 verified")


def changed_since(ctx, card, git):
    """自绑定实测时的提交以来有变化的实现文件；实测时若有未提交改动，结果可能偏多。"""
    tested = handoff_of(card).get("tested")
    head = tested.get("head") if isinstance(tested, dict) else None
    names = ctx.git_out("diff", "--no-ext-diff", "--no-renames", "--relative", "--name-only", "-z",
                        head, "--", ".") if isinstance(head, str) and re.fullmatch(r"[0-9a-f]{40,64}", head) else None
    return sorted({n for n in (names or "").split("\0") + (git.get("untracked") or [])
                   if n and implementation_file(n)})


def tested_commit(ctx, card):
    """只承认能还原实测内容的、已经进入本工作树历史的提交。"""
    tested = handoff_of(card).get("tested")
    proof = proof_of(card, "task" if str(card.get("id")).startswith("T") else "change")
    if (not isinstance(tested, dict) or not tested.get("snapshot") or not runid_ok(proof.get("run_id"))
            or proof.get("result") is not True or not checks_accepted(card)
            or tested.get("run_id") != proof.get("run_id") or tested.get("checks") != digest(proof.get("checks"))):
        return None
    commit = full_commit(ctx, (card.get("sync") or {}).get("commit"))
    if commit and ctx.commit_state(commit) == "ancestor" and tested["snapshot"] == commit_snapshot(ctx, commit):
        return commit
    return None


def combination(ctx, card, members, git):
    """核对本次组合。成员版本、依赖、检查或实际实现变化后旧记录失效。"""
    cid = card["id"]
    if (not isinstance(members, list) or not all(isinstance(k, str) for k in members)
            or cid not in members or len(set(members)) != len(members)):
        raise ValueError("集成须明确且不重复地列出本卡与其他成员")
    for edge in dependencies(card):
        if edge["kind"] in ("contract", "integration") and edge["id"] not in members:
            raise ValueError("集成成员缺少 " + edge["id"])
    if not git.get("snapshot") or not git.get("head") or commit_snapshot(ctx, git["head"]) != git["snapshot"]:
        raise ValueError("先提交并在可重现的组合上实测")
    versions = {}
    for key in sorted(members):
        other = card if key == cid else ctx.all_ids.get(key)
        if not other or other.get("status") in (CANCELLED, "rejected"):
            raise ValueError(key + " 不可用于集成")
        commit = tested_commit(ctx, other)
        if not commit:
            raise ValueError(key + " 未在当前基线取得与实测相符的提交")
        upstream = {}
        for edge in dependencies(other):
            source = ctx.all_ids.get(edge["id"]) or {}
            if source.get("status") in ("rejected", CANCELLED) or not source:
                raise ValueError(key + " 上游不可用")
            upstream[edge["id"]] = (source.get("sync") or {}).get("commit")
        tested = handoff_of(other)["tested"]
        versions[key] = dict(commit=commit, run_id=tested["run_id"], checks=tested["checks"],
                             inputs=digest([dependencies(other), upstream, other.get("implements"),
                                            other.get("discussion"), other.get("tasks")]))
    return {"versions": versions, "snapshot": git["snapshot"]}


def integration_matches(ctx, card, git):
    value = handoff_of(card).get("integration")
    if not isinstance(value, dict) or not runid_ok(value.get("run_id")) or not value.get("evidence"):
        return False
    try:
        actual = combination(ctx, card, value.get("members"), git)
    except ValueError:
        return False
    return all(value.get(k) == v for k, v in actual.items())


def needs_integration(card):
    return (card.get("lane") == "stage" or bool(handoff_of(card).get("integration"))
            or any(e["kind"] in ("contract", "integration") for e in dependencies(card)))


def evidence_state(card, track, git, ctx=None):
    saved = handoff_of(card).get("tested")
    proof = proof_of(card, track)
    if not isinstance(saved, dict) or not git.get("snapshot"):
        return "unknown"
    if ctx is not None and needs_integration(card):
        return "match" if integration_matches(ctx, card, git) else "stale"
    if (saved.get("snapshot") != git["snapshot"] or saved.get("run_id") != proof.get("run_id")
            or saved.get("checks") != digest(proof.get("checks"))):
        return "stale"
    return "match"


def revision_rules(ctx, doc, commit):
    revision = full_commit(ctx, commit)
    if not revision or not doc or ledger_rel(ctx, doc) != doc:
        return None
    prefix = (ctx.git_out("rev-parse", "--show-prefix") or "").strip()
    text = ctx.git_out("show", revision + ":" + prefix + doc)
    return design_rules(text) if text is not None else None


def dependency_plan(ctx, card):
    """将开工与交付分别求值。没有 step 的边约束整张卡。"""
    steps = [t["id"] for t in card.get("tasks") or [] if isinstance(t.get("id"), str)]
    blocked, delivery, details = {}, [], []
    for edge in dependencies(card):
        dep, kind = edge["id"], edge["kind"]
        source = ctx.all_ids.get(dep) or {}
        state, step = source.get("status"), edge.get("step")
        data = dict(edge, status=state)
        waiting = None
        if step and step not in steps:
            data["invalid_step"] = True
            waiting = "未知步骤 " + step
        elif not source or state in (CANCELLED, "rejected") or dep == card.get("id"):
            waiting = str(state) + " 缺失、取消、驳回或自依赖"
        elif kind == "completion":
            if state != ("closed" if dep.startswith("C") and dep not in (card.get("depends_on") or []) else "completed"):
                waiting = "待正式完成"
        elif kind == "contract":
            doc = (source.get("target") or {}).get("design_doc")
            old = revision_rules(ctx, doc, edge["version"])
            text = design_rules(ctx.read_text(doc)).get(edge["rule"]) if old else None
            if (not text or old.get(edge["rule"]) != text
                    or (source.get("implements") and edge["rule"] not in source["implements"])):
                waiting = "契约不可用或已变化"
            else:
                data["contract"] = text
        if kind != "completion":
            commit = full_commit(ctx, (source.get("sync") or {}).get("commit"))
            data["commit"] = commit
            available = (bool(commit and ctx.commit_state(commit) == "ancestor") if state in CLOSED
                         else bool(tested_commit(ctx, source)))
            if not available:
                delivery.append(dep + " 缺可用且通过实测的实现")
                if kind == "implementation" and not waiting:
                    waiting = "等待已验证的实现提交进入当前基线"
            if kind in ("contract", "integration"):
                data["integration_required"] = True
        if waiting:
            blocked.setdefault(step or "*", []).append(dep + " " + waiting)
            delivery.append(dep + " " + waiting)
        data["wait"] = waiting
        details.append(data)
    ready = [] if "*" in blocked else [s for s in steps if s not in blocked]
    return dict(edges=details, blocked=blocked, ready_steps=ready,
                start=[] if ready else [r for group in blocked.values() for r in group], delivery=delivery)


def commit_tree(ctx, full):
    out = ctx.git_out("ls-tree", "-r", "-z", full)
    if out is None:
        return None
    tree = {}
    for entry in out.split("\0"):
        if entry:
            meta, name = entry.split("\t", 1)
            mode, _, obj = meta.split(" ")
            if implementation_file(name):
                tree[name] = "%s %s 0" % (mode, obj)
    return tree


def commit_snapshot(ctx, full):
    tree = commit_tree(ctx, full)
    return digest(tree) if tree is not None else None


def other_claim(ctx, rel, cid):
    """只查同一仓库已登记工作树中的同号卡，不能代替跨机器的交接。"""
    prefix = (ctx.git_out("rev-parse", "--show-prefix") or "").strip()
    for raw in worktrees(ctx).values():
        root = (Path(raw) / prefix).resolve()
        if root == ctx.root:
            continue
        path = root / rel
        if not path.is_file() or path.resolve() != path:
            continue
        try:
            other = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            raise ValueError("无法核对另一工作树同号卡，先检查领取记录")
        if (isinstance(other, dict) and other.get("id") == cid and other.get("owner")
                and other.get("status") not in CLOSED | {CANCELLED}):
            return other["owner"]
    return None


def worktrees(ctx):
    raw = ctx.git_out("worktree", "list", "--porcelain", "-z") or ""
    paths = {}
    path = None
    for item in raw.split("\0"):
        if item.startswith("worktree "):
            path = item[9:]
        elif item.startswith("branch refs/heads/") and path:
            paths[item[18:]] = path
    return paths


def reading_pack(ctx, card, track, doc, lines):
    target = card.get("target") or {}
    current = design_rules("\n".join(lines))
    version = target.get("design_version")
    old = revision_rules(ctx, doc, version.get("commit")) if isinstance(version, dict) else None
    assigned = card.get("implements") or []
    keys = [k for k in assigned if isinstance(k, str)] if isinstance(assigned, list) else []
    links = card.get("related")
    related = [r.get("id") for r in links if isinstance(r, dict)] if isinstance(links, list) else []
    content = {k: v for k, v in card.items() if k not in ("handoff", "seal", "gate", "sync")}
    return dict(content=content, rules_text={k: current.get(k) for k in keys},
                rule_changes=None if old is None else {
                    k: {"before": old.get(k), "after": current.get(k)}
                    for k in keys if old.get(k) != current.get(k)},
                related_titles={k: (ctx.all_ids.get(k) or {}).get("title")
                                for k in related if isinstance(k, str)},
                deliveries={e["id"]: (ctx.all_ids.get(e["id"]) or {}).get("sync")
                            for e in dependencies(card)})


def progress(ctx, card, cid, track):
    proof = proof_of(card, track)
    checks = proof.get("checks") or []
    tasks = card.get("tasks") or []
    status = card["status"]
    handoff = handoff_of(card)
    deps = {dep: ctx.all_ids.get(dep, {}).get("status") for dep in card.get("depends_on") or []}
    plan = dependency_plan(ctx, card)
    reasons = list(plan["start"])
    deps.update({e["id"]: e["status"] for e in plan["edges"]})
    reasons += [f["code"] for f in ctx.findings if f["card"] == cid and not own_hotfix_warning(f, cid) and (
        f["sev"] != "ADVISORY" or f["code"] in (
            "CARD_VERSION_DRIFT", "TOPIC_ROUTE_MISSING", "DEP_CYCLE", "DESIGN_TOPIC_MISSING",
            "SIGNOFF_STALE", "CLOSURE_GAP", "GATE_RECHECK_FAILED"))]
    if any(f["code"] in ("ID_DUPLICATE", "LEDGER_DUPLICATE_KEY", "ARCHIVE_ID_COLLISION")
           for f in ctx.findings):
        reasons.append("需先解决卡号冲突")
    if any(f["card"] in (card.get("depends_on") or []) and (f["sev"] != "ADVISORY" or f["code"] in (
            "DEP_CYCLE", "TASK_SIGNOFF_MISSING", "TASKS_NOT_ALL_DONE", "CHECKS_NOT_ALL_TRUE",
            "CLOSURE_GAP", "CARD_VERSION_DRIFT")) for f in ctx.findings):
        reasons.append("前置任务存在待复核的问题")
    if handoff.get("blockers"):
        reasons.append("存在交接阻塞")
    if status in ("draft", "pending") and (card.get("target") or {}).get("module") == "模块名":
        reasons.append("尚未补全业务模板")
    if status in ("draft", "pending") and is_light(card) and light_gap(card):
        reasons.append("尚未写明原因与改动")
    if status in ("draft", "pending") and card.get("owner"):
        reasons.append("已有执行者")
    elif status in ("draft", "pending") and cid in ctx.paths:
        peer_owner = other_claim(ctx, ctx.paths[cid], cid)
        if peer_owner:
            reasons.append("另一工作树已有领取者 " + peer_owner)
    passed = (checks_accepted(card) and all(str(c.get("evidence") or "").strip() for c in checks)
              and proof.get("result") is not False)
    done = track == "change" or bool(tasks) and all(t.get("done") is True for t in tasks)
    light = is_light(card)
    signed = light or all(str(proof.get(k) or "").strip() for k in ("user_quote", "signoff"))
    confirmed = light or signed and signoff_matches(proof)
    if status in TERMINAL and not (passed and done and signed):
        reasons.append("核对实际验收、工作项和人工确认")
    if status == CANCELLED:
        phase, action = "terminal", "已取消，随批次归档"
    elif reasons:
        phase, action = "blocked", "处理阻塞后重新核验"
    elif handoff.get("pending_decisions"):
        phase, action = "decision", "核对待决定事项与人工反馈"
    elif status in CLOSED:
        phase, action = "terminal", "核对批次与发布授权"
    elif status == "verified":
        phase, action = "integration", "在本卡分支完成设计回写与变更日志，提交后做关闭预检，再按授权合入"
    elif status == "rejected":
        phase, action = "rework", "按驳回记录返工并重新取证"
    elif done and passed and plan["delivery"]:
        phase, action = "blocked", "、".join(plan["delivery"])
        reasons.extend(plan["delivery"])
    elif done and passed:
        if not runid_ok(proof.get("run_id")):
            phase, action = "evidence", "核对测试流水和覆盖范围"
        elif needs_integration(card) and not integration_matches(ctx, card, workspace(ctx)):
            phase, action = "integration", "在当前组合完成真实联调与全量测试，绑定新的集成流水"
        elif not confirmed:
            phase, action = "acceptance", "核对证据后请求本轮人工确认，逐项说明已知缺口，记录原话、签署人与 signoff_run_id"
        elif (track == "task" or light) and not (card.get("sync") or {}).get("commit"):
            phase, action = "closure", ("回填实现提交并做关闭预检" if light else
                                        "核对人工确认范围与实现提交，再回填提交并做完成预检")
        elif light:
            phase, action = "closure", "做关闭预检并同步 closed"
        else:
            phase, action = "closure", "核对人工确认范围与目标预检，复核后同步状态"
    elif status in ("pending", "draft"):
        phase, action = "ready", "领取前核对工作范围，执行授权范围内的预检"
    elif (track == "task" and done) or any(c.get("result") is False for c in checks):
        phase, action = "evidence", "核对失败和未覆盖项，补齐实现或实测"
    else:
        phase, action = "working", "核对已有改动与未完成项"
    return {"id": cid, "title": card.get("title"), "status": status,
            "version": card.get("version"), "milestone": card.get("milestone"),
            "phase": phase, "owner": card.get("owner"), "dependencies": deps,
            "reasons": reasons, "next": action, "dependency_plan": plan,
            "lane": card.get("lane", "standard"), "branch": card.get("branch"),
            "areas": card.get("areas") if isinstance(card.get("areas"), list) else
            [(card.get("target") or {}).get("module")]}


def schedule(rows):
    """按声明的模块和分支分组；同组可并行，未知范围保守单列。"""
    groups, waiting = [], {}
    busy = {r["id"] for r in rows if r["owner"] and r["phase"] not in ("terminal", "acceptance")}
    for row in rows:
        if row["phase"] == "blocked":
            waiting[row["id"]] = row["reasons"]
        if row["phase"] != "ready":
            continue
        conflicts = set(row["coordinate_with"])
        if conflicts & busy:
            waiting[row["id"]] = ["先协调进行中的 " + "、".join(sorted(conflicts & busy))]
            continue
        for group in groups:
            if not conflicts.intersection(group):
                group.append(row["id"])
                break
        else:
            groups.append([row["id"]])
    return {"groups": groups, "waiting": waiting,
            "partial": [row["id"] for row in rows if row["phase"] == "ready"
                        and row["dependency_plan"]["blocked"]]}


def work_view(ctx, cards, args):
    mode = next(k for k in ("ready", "board", "context", "resume", "review") if getattr(args, k))
    if mode in ("board", "ready"):
        rows = [progress(ctx, card, cid, "task" if "/task/" in rel else "change")
                for rel, card, cid in cards]
        locations = worktrees(ctx)
        for row in rows:
            row["worktree"] = locations.get(row["branch"]) if isinstance(row["branch"], str) else None
            row["isolation_required"] = (row["lane"] == "major" or (
                row["lane"] == "standard" and row["id"].startswith("T")))
            row["coordinate_with"] = [other["id"] for other in rows
                if other is not row and other["phase"] not in ("terminal", "blocked")
                and (not any(row["areas"]) or not any(other["areas"])
                     or row["branch"] == other["branch"]
                     or any(a and a in other["areas"] for a in row["areas"]))]
            if row["phase"] == "ready":
                row["handoff_prompt"] = ("领取 %s 前读取 --context 和 --resume。基线 %s，范围 %s；"
                                          "只做就绪步骤，复核并发写入、实测和交接。"
                                          % (row["id"], row["branch"], row["areas"]))
        return mode, {"cards": [r for r in rows if mode == "board" or r["phase"] == "ready"],
                      "schedule": schedule(rows),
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
    view["worktree"] = worktrees(ctx).get(str(card.get("branch")))
    if mode == "context":
        coding = STANDARD_FILES["coding"]
        view.update(precheck=card.get("precheck"), criteria=contract(card, track),
                    coding=next((p for p in (coding, LEGACY_FILES[coding]) if ctx.exists(p)), None))
        view.update(reading_pack(ctx, card, track, doc, lines))
        view["coding_rules"] = ctx.load_json(view["coding"]) if view["coding"] else None
        return mode, view
    verified = track == "change" and card["status"] == "verified"
    git = workspace(ctx, args.base, closure_card=card if verified else None)
    view.update(workspace=git, branch_match=(card.get("branch") == git["branch"]
                if card.get("branch") and git["branch"] else None),
                evidence_state=evidence_state(card, track, git, ctx),
                tested_commit=tested_commit(ctx, card),
                integration_required=needs_integration(card),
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
            risk("上次交接后工作区已变化", informational=view["evidence_state"] == "match")
    checks = proof.get("checks") or []
    view["verification"] = {
        "all_checks_passed": bool(checks) and all(c.get("result") is True for c in checks),
        "known_gaps": [c.get("item") for c in checks if known_gap(c)],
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
        if view["tested_commit"] and not terminal:
            risk("单卡实测仍对应交付提交，需核对当前组合并重新集成验证")
        else:
            risk("实现、验收条件或证据有变化，重新核验")
        view["changed_since_test"] = changed_since(ctx, card, git)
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
            view["uncarded_commits"] = uncarded_commits(ctx, git["base"])
    if args.compact:
        for group, k in [(git, k) for k in ("staged", "unstaged", "untracked", "changed")] + [(view, "changed_since_test")]:
            if group.get(k) and len(group[k]) > 8:
                group[k + "_total"] = len(group[k])
                group[k] = group[k][:8]
    return mode, view

