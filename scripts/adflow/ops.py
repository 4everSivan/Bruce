#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""显式受管写入、协作锁、中断恢复、单卡流转与节点回执。"""
from contextlib import contextmanager
import copy
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from . import VERSION
from .audit import audit, closure_gaps
from .catalog import SYNC_BLOCKERS, code_counts, report, summarize
from .core import (
    ACCEPTANCE_STATE, CANCELLED, CLOSED, Ctx, JOURNAL, SETTLED, TERMINAL, WRITABLE,
    cell, checks_accepted, checks_of, dependencies, digest, encoded, handoff_of, is_light, issue_summary, known_gap,
    ledger_cards, ledger_rel, light_gap, mark, mentions, own_hotfix_warning, proof_of, runid_ok, seal, seal_issue, seal_of,
)
from .views import (
    CLOSURE_RECHECK, acceptance_digest, changed_after_close, changed_since, closure_docs, closure_matches,
    MAINLINES, combination, dependency_plan, evidence_state, full_commit, implementation_file, light_delivery,
    needs_integration, other_claim, progress, signoff_matches, workspace,
)

@contextmanager
def writer(root):
    """针对当前工作树的协作锁；进程结束时由系统释放。"""
    try:
        import fcntl
    except ImportError:
        raise ValueError("本平台缺少文件锁支持，请在 POSIX 工作树中写入")
    fd = os.open(str(root), os.O_RDONLY)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("另一执行者正在更新工作树")
        yield
    finally:
        os.close(fd)


def file_hash(data):
    return hashlib.sha256(data).hexdigest() if data is not None else None


def put_file(path, content, before):
    # 同目录原子替换。新文件使用排他创建，避免覆盖并发生成的卡。
    with tempfile.NamedTemporaryFile(dir=str(path.parent), delete=False) as tmp:
        stage = Path(tmp.name)
        tmp.write(content)
        tmp.flush()
        os.fsync(tmp.fileno())
    try:
        if before is None:
            os.link(str(stage), str(path))
        else:
            if path.is_symlink() or file_hash(path.read_bytes()) != before:
                raise ValueError("写入前内容已改变 " + str(path))
            stage.chmod(path.stat().st_mode & 0o777)
            os.replace(str(stage), str(path))
    finally:
        if stage.exists():
            stage.unlink()


def destinations(ctx, changes):
    for rel, item in changes.items():
        if (not WRITABLE.fullmatch(rel) or ledger_rel(ctx, rel) != rel or
                not isinstance(item, dict) or not isinstance(item.get("text"), str)
                or "before" not in item):
            raise ValueError("拒绝非受管写入 " + rel)
        path = ctx.root / rel
        if not path.parent.is_dir() or path.is_symlink():
            raise ValueError("目标目录不存在或路径有符号链接 " + rel)
        current = path.read_bytes() if path.exists() else None
        content = item["text"].encode()
        if current != content:
            if file_hash(current) != item["before"]:
                raise ValueError("文件已改变，不能覆盖 " + rel)
            yield path, content, item["before"]


def text_of(value):
    return value if isinstance(value, str) else encoded(value)


def location_of(ctx):
    return [ctx.git_out("rev-parse", "HEAD"), ctx.git_out("symbolic-ref", "-q", "HEAD")]


def write_group(ctx, updates):
    """多文件受管写入：先落清单（操作输入、日期、原文与拟写内容），再逐个原子替换。"""
    if ctx.capture is not None:  # 恢复重验：只收集按当前输入重算出的写入
        ctx.capture.update({rel: text_of(value) for rel, value in updates.items()})
        return
    journal = ctx.root / JOURNAL
    if ledger_rel(ctx, JOURNAL) != JOURNAL:
        raise ValueError("写入清单路径异常")
    changes = {}
    for rel, value in updates.items():
        if ctx.dup_keys.get(rel):
            raise ValueError("文件存在重复键，不可重写 " + rel)
        original = ctx.original.get(rel)
        changes[rel] = {"before": file_hash(original), "text": text_of(value),
                        "original": original.decode("utf-8") if original is not None else None}
    doc = {"root": str(ctx.root), "location": location_of(ctx), "files": changes,
           "op": ctx.op, "date": ctx.today}
    pending = list(destinations(ctx, changes))
    if len(pending) > 1:
        put_file(journal, encoded(doc).encode(), None)
    for path, content, before in pending:
        put_file(path, content, before)
    if len(pending) > 1:
        finish(ctx, journal, changes, doc)


def finish(ctx, journal, changes, doc):
    if list(destinations(ctx, changes)) or digest(json.loads(journal.read_text(encoding="utf-8"))) != digest(doc):
        raise ValueError("落盘复核不一致，已保留恢复清单")
    journal.unlink()


def recover(ctx, key, replay, rollback=False):
    """核对清单后续写或撤回被中断的受管写入。

    续写前在还原视图中重算原命令：已写入的文件按清单原文呈现、清单自身不可见、日期沿用原值。
    重算失败或结果不同说明原前提已失效，拒绝续写并保留清单与现场；--rollback 只还原本操作写入的文件。
    """
    journal = ctx.root / JOURNAL
    if ledger_rel(ctx, JOURNAL) != JOURNAL or not journal.is_file():
        raise ValueError("没有可恢复的写入清单")
    doc = json.loads(journal.read_text(encoding="utf-8"))
    if (not isinstance(doc, dict) or doc.get("root") != str(ctx.root)
            or doc.get("location") != location_of(ctx)
            or not isinstance(doc.get("files"), dict) or digest(doc) != key):
        raise ValueError("恢复摘要或工作树不匹配；切回清单 location 记录的分支与提交（root 记录的工作树）"
                         "后再恢复或撤回")
    changes = doc["files"]
    try:
        pending = list(destinations(ctx, changes))  # 第三方改动在此拒绝，不覆盖也不撤回
    except ValueError as exc:
        raise ValueError("%s。逐项比对清单中该文件的 original（原文）与 text（拟写）：确认归属后把文件恢复为"
                         "其中之一再重试；无法判断时交人工处置，不要直接删除清单" % exc)
    written = {rel: item for rel, item in changes.items()
               if (ctx.root / rel).is_file() and (ctx.root / rel).read_bytes() == item["text"].encode()}
    legacy = not isinstance(doc.get("op"), dict) or any(
        not isinstance(item, dict) or "original" not in item for item in changes.values())
    if rollback:
        undo = {rel: item for rel, item in written.items()
                if file_hash(item["text"].encode()) != item["before"]}
        if legacy and undo:
            raise ValueError("旧版清单未保存原文，无法撤回已写入的文件：%s；按版本库或备份逐项核对后人工处置"
                             % "、".join(sorted(undo)))
        for rel, item in sorted(undo.items()):
            path = ctx.root / rel
            if item["original"] is None:
                if file_hash(path.read_bytes()) != file_hash(item["text"].encode()):
                    raise ValueError("文件已改变，不能撤回 " + rel)
                path.unlink()
            else:
                put_file(path, item["original"].encode(), file_hash(item["text"].encode()))
        for rel, item in changes.items():
            path = ctx.root / rel
            if file_hash(path.read_bytes() if path.is_file() else None) != item["before"]:
                raise ValueError("撤回复核不一致，已保留恢复清单 " + rel)
        journal.unlink()
        return ({"recovered": False, "rolled_back": sorted(undo)},
                "已撤回被中断操作写入的 %d 个文件并作废清单" % len(undo))
    if legacy:
        if pending:
            raise ValueError("旧版清单缺少操作前提记录，不能续写；%s用 --recover %s --rollback 作废后重新执行原操作"
                             % ("" if not written else "已写入部分须按版本库逐项核对，", key))
        journal.unlink()
        return ({"recovered": True, "legacy": True}, "旧版清单的目标文件已全部写入，仅清理清单；以普通复核为准")
    shadow = ctx.fork()
    shadow.overlay[JOURNAL] = None
    for rel, item in written.items():
        shadow.overlay[rel] = item["original"].encode() if item["original"] is not None else None
    shadow.today = doc.get("date") or shadow.today
    shadow.capture = {}
    shadow.op = doc["op"]
    try:
        replay(shadow, doc["op"])
    except (OSError, ValueError) as exc:
        raise ValueError("原操作前提已失效：%s。已保留清单与已写入部分；恢复原输入后重试，"
                         "或用 --recover %s --rollback 撤回本操作写入的文件" % (exc, key))
    if shadow.capture != {rel: item["text"] for rel, item in changes.items()}:
        raise ValueError("按当前输入重算的写入与清单不一致，原操作前提已变化。已保留清单与已写入部分；"
                         "核对后用 --recover %s --rollback 撤回" % key)
    for path, content, before in pending:
        put_file(path, content, before)
    finish(ctx, journal, changes, doc)
    return {"recovered": True}, "已重验原操作前提并完成受管写入"


COLLISIONS = ("ID_DUPLICATE", "LEDGER_DUPLICATE_KEY", "ARCHIVE_ID_COLLISION")
HANDOFF_FIELDS = {"next_action", "blockers", "unverified", "ruled_out", "pending_decisions",
                  "evidence_run_id", "integration", "rejection"}


RELINKABLE = {"COMMIT_NOT_ANCESTOR", "GATE_CLAIM_CONTRADICTION"}  # 重新关联提交要修复的本卡问题


def blockers(ctx, scope=None, *, hotfix_id=None, exempt=()):
    """本次写入须先处理的诊断码。

    scope 为 None 时要求全局无阻断（同步收口）；否则只看全局问题与 scope 内的卡，一张卡的问题不拖住
    无关的卡。卡号冲突始终阻断。hotfix_id 仅豁免该卡自身的 HOTFIX_OPEN；补票逾期的 Hotfix 仍阻断领取，
    但不阻断建卡、交接等 scope 内写入。
    """
    codes = {f["code"] for f in ctx.findings if f["code"] in COLLISIONS}
    for f in ctx.findings:
        if (f["sev"] == "ADVISORY" or own_hotfix_warning(f, hotfix_id)
                or (scope is not None and f["card"] is not None and f["card"] not in scope)
                or (f["card"] in (scope or ()) and f["code"] in exempt)):
            continue
        codes.add(f["code"])
    return sorted(codes)


def require_clean(ctx, scope=None, *, hotfix_id=None, exempt=()):
    codes = blockers(ctx, scope, hotfix_id=hotfix_id, exempt=exempt)
    if codes:
        raise ValueError("先处理全局阻断或撞号，再重新检查：" + "、".join(codes))


def require_card_clean(ctx, args):
    """按操作确定检查范围：领取看本卡、前置与逾期 Hotfix，交接、交还、重新关联只看本卡，同步看全局。

    取消只看全局问题：本卡内容有错时更需要能够取消；卡片不存在或无法读取时仍须先处理。
    """
    cid = args.card
    if args.sync:
        return require_clean(ctx)
    if args.cancel and cid in ctx.paths:
        return require_clean(ctx, ())
    scope = {cid}
    if args.claim:
        scope.update(edge["id"] for edge in dependencies(ctx.all_ids.get(cid) or {}))
        scope.update(f["card"] for f in ctx.findings if f["code"] == "HOTFIX_OPEN" and f["card"])
    require_clean(ctx, scope, hotfix_id=cid, exempt=RELINKABLE if args.relink else ())


def sync_gaps(ctx, card, cid, track, target, git):
    """同步前逐项列出未满足条件，供执行者直接定位缺口。"""
    proof = proof_of(card, track)
    note = handoff_of(card)
    light = is_light(card)
    accepting = target == ("closed" if light else ACCEPTANCE_STATE[track])
    gaps = list(dependency_plan(ctx, card)["delivery"])
    if not git["snapshot"]:
        gaps.append("工作区快照不可核对")
    elif accepting:
        state = evidence_state(card, track, git, ctx)
        if state != "match" and needs_integration(card):
            gaps.append("缺少当前提交组合的全量测试和真实联调记录")
        if state != "match":
            changed = changed_since(ctx, card, git) if state == "stale" else []
            gaps.append("实测%s，测试后用 --checkpoint 的 evidence_run_id 绑定当前实现%s"
                        % ("已过期" if state == "stale" else "未绑定",
                           "（实测后变化：%s；同一工作树的其他改动也计入，并行开发请每卡使用独立 git worktree）"
                           % ("、".join(changed[:5]) + ("等 %d 个" % len(changed) if len(changed) > 5 else ""))
                           if changed else ""))
    elif target == "closed" and not closure_matches(card, git):
        gaps.append(CLOSURE_RECHECK)
    if proof.get("result") is not True or not checks_accepted(card):
        gaps.append("验收项或总结果未全部为 true" + ("" if light else
                    "；用户知情接受的未满足项保持 false，并写明 gap（为何现在不能满足），至少一项须为 true"))
    if card.get("created") and "contract" not in seal_of(card):
        gaps.append('缺少封记字段，按卡片模板补回 "seal": {"contract": 1}')
    if light:  # 轻量卡以实测与合入授权为准，不单独签收
        if light_gap(card):
            gaps.append("尚未写明原因与改动")
    elif not all(str(proof.get(k) or "").strip() for k in ("user_quote", "signoff")):
        gaps.append("缺少人工确认原话或签署人")
    elif accepting and not signoff_matches(proof):
        # 验收轮次以实测流水区分：换绑新流水后须取得并记录本轮确认，原话可以相同。
        gaps.append("人工确认未对应当前实测流水，取得本轮确认后将 signoff_run_id 记为 %s"
                    % (str(proof.get("run_id") or "").strip() or "当前 run_id"))
    if track == "task" and not card.get("tasks"):
        gaps.append("缺少工作项")
    if note.get("blockers"):
        gaps.append("存在交接阻塞")
    if note.get("pending_decisions"):
        gaps.append("存在待决定事项")
    codes = sorted({f["code"] for f in ctx.findings if f["card"] == cid and f["code"] in SYNC_BLOCKERS})
    if codes:
        gaps.append("本卡提示 " + "、".join(codes))
    return gaps


def gate_digest(ctx, card, git):
    fields = {k: v for k, v in card.items() if k != "gate"}
    doc = (card.get("target") or {}).get("design_doc")
    inputs = [fields, ctx.read_text(doc) if doc else None, git.get("snapshot"),
              git.get("branch"), git.get("head")]
    if card.get("requires"):
        inputs.append(dependency_plan(ctx, card))
    return digest(inputs)


def bind_run(note, proof, run, git):
    if not runid_ok(run) or run != proof.get("run_id") or not git["snapshot"]:
        raise ValueError("记录实测基准需要可核对的工作树及本卡实际测试流水")
    bound = note.get("tested", {})
    retired = note.get("retired_run_ids", [])
    if (not isinstance(bound, dict) or not isinstance(retired, list)
            or not all(isinstance(r, str) and runid_ok(r) for r in retired)):
        raise ValueError("本卡实测流水记录异常，请核对原始证据")
    key = str(run).strip()
    if key in retired:
        raise ValueError("该实测流水已被替换，请重新测试并记录新的 run_id")
    checks = digest(proof.get("checks"))
    if bound:
        previous = bound.get("run_id")
        if not runid_ok(previous):
            raise ValueError("本卡已有绑定缺少有效流水，请核对原始证据")
        if key == str(previous).strip():
            if bound.get("snapshot") != git["snapshot"]:
                raise ValueError("该实测流水已绑定其他实现快照；实现变化后须重新测试并记录新的 run_id")
            if previous != run or bound.get("checks") != checks:
                raise ValueError("该实测流水已绑定其他验收记录，请重新测试并记录新的 run_id")
            return  # 原样重试保留首次实测的 HEAD。
        note["retired_run_ids"] = retired + [str(previous).strip()]
    note["tested"] = dict(snapshot=git["snapshot"], run_id=run, checks=checks, head=git["head"])


def patch_of(ctx, old, new, paths):
    """两个提交间指定文件的增删行摘要；忽略行号与上下文，使同一改动落在前进后的主干上仍可识别。"""
    done = subprocess.run(["git", "diff", "--binary", "-U0", "--no-color", "--no-ext-diff", "--no-textconv",
                           "--no-renames", "--relative", old, new, "--"] + paths,
                          cwd=str(ctx.root), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if done.returncode:
        return None
    return hashlib.sha256(b"\n".join(line for line in done.stdout.split(b"\n")
                                     if not line.startswith((b"index ", b"@@ ")))).hexdigest()


def same_change(ctx, old, new, exempt=()):
    """new 是否原样带入 old 所交付的改动：与合入提交自身的差异，或自分叉点以来的差异一致。

    exempt 中的收口文档会被后续卡继续改写，不参与比较；只改了这些文件时照常比较。
    """
    base = (ctx.git_out("merge-base", old, new) or "").strip()
    names = ctx.git_out("diff", "--no-ext-diff", "--no-renames", "--relative", "--name-only", "-z",
                        base, old, "--", ".") if base else None
    paths = [n for n in (names or "").split("\0") if n and implementation_file(n)]
    paths = [n for n in paths if n not in exempt] or paths
    if not paths or len(paths) > 1000:
        return False
    wanted = patch_of(ctx, base, old, paths)
    return wanted is not None and wanted in (patch_of(ctx, new + "^", new, paths), patch_of(ctx, base, new, paths))


def branch_tips(ctx, old, cid):
    """包含原提交的分支末端，以及其他卡的交付提交：squash 带入的是整条分支，不是单张卡。"""
    names = (ctx.git_out("for-each-ref", "--contains", old, "--format=%(objectname)",
                         "refs/heads", "refs/remotes") or "").split()
    for other, card in sorted(ctx.all_ids.items()):
        sync = card.get("sync") if other != cid and isinstance(card.get("sync"), dict) else {}
        moved = sync.get("relinked") if isinstance(sync.get("relinked"), list) else []
        names += [sync.get("commit")] + [r.get("from") for r in moved if isinstance(r, dict)]
    tips = []
    for name in names:
        tip = full_commit(ctx, name)
        if tip and tip != old and tip not in tips and (ctx.git_out("merge-base", old, tip) or "").strip() == old:
            tips.append(tip)
    return tips[:20]


def relink(ctx, card, cid, track, commit, quote):
    """squash 或 rebase 合入后，把终态卡重新关联到主干上的对应提交。"""
    if card["status"] not in CLOSED:
        raise ValueError("只有 closed/completed 卡需要重新关联提交")
    broken = seal_issue(card, track)
    if broken:
        raise ValueError("先处理封记问题：" + broken)
    sync = card.setdefault("sync", {})
    old = str(sync.get("commit") or "").strip()
    new = (ctx.git_out("rev-parse", "--verify", "--quiet", commit + "^{commit}") or "").strip()
    if not re.fullmatch(r"[0-9a-fA-F]{7,64}", commit) or not new.startswith(commit.lower()):
        raise ValueError("--relink 须为可解析的提交号，不接受 HEAD、分支或标签")
    if old and ctx.commit_state(old) == "ancestor":
        raise ValueError("现有 sync.commit 已在当前历史中，无需重新关联")
    if ctx.commit_state(new) != "ancestor":
        raise ValueError("目标提交不在当前历史中")
    origin = (ctx.git_out("rev-parse", "--verify", "--quiet", old + "^{commit}") or "").strip() if old else ""
    entry = {"from": old, "to": new, "date": ctx.today}
    whole = None
    if origin and not same_change(ctx, origin, new, closure_docs(ctx, card)):
        # 原提交是分支末端的祖先；末端整体被带入时，与普通合并让原提交成为祖先等价。
        whole = next((t for t in branch_tips(ctx, origin, cid) if same_change(ctx, t, new, {"CHANGELOG.md"})), "")
    if origin and whole is None:
        entry["basis"] = "同一改动"
    elif whole:
        entry.update(basis="所在分支整体合入", via=whole)
    elif str(quote or "").strip():
        entry.update(basis="人工确认", user_quote=quote.strip())
    else:
        raise ValueError("无法核对两个提交的改动一致（原提交不可见，或合入时改动有调整）。请用户核对合入结果，"
                         "取得确认后加 --confirm-quote 原话")
    sync["commit"] = new
    sync.setdefault("relinked", []).append(entry)
    seal(card, track, ctx.today)


def cancel(ctx, card, cid, reason, quote):
    """人工决定不再推进：保留卡号、理由与原话。已交付的卡不能取消。"""
    if not str(quote or "").strip():
        raise ValueError("取消须由用户决定，请取得确认后加 --confirm-quote 原话")
    card["cancellation"] = {"date": ctx.today, "from_status": card["status"], "reason": reason.strip(),
                            "user_quote": quote.strip()}
    card["status"] = CANCELLED
    card.pop("owner", None)


def write_notes(ctx, args):
    """写入成功后值得执行者知道、但不构成问题的事实。"""
    notes = []
    active = [(cid, c) for cid, c in sorted(ctx.all_ids.items())
              if cid != args.card and ctx.paths.get(cid, "").startswith("docs/devel/")]
    if args.claim:
        busy = [cid for cid, c in active if c.get("status") == "in_progress"]
        if busy:
            notes.append("同一工作树还有进行中的 %s：核对变动范围及组合实测，并行开发请为每卡建立独立 "
                         "git worktree" % "、".join(busy))
    if args.cancel:
        waiting = [cid for cid, c in active if any(e["id"] == args.card for e in dependencies(c))]
        if waiting:
            notes.append("%s 依赖本卡，须调整依赖后才能开工" % "、".join(waiting))
    return notes


def update_card(ctx, args):
    cid = args.card
    rel = ctx.paths[cid]
    track = "task" if "/task/" in rel else "change"
    card = copy.deepcopy(ctx.load_json(rel))
    owner = card.get("owner")
    actor = args.claim or args.unclaim or args.actor
    if args.relink:
        relink(ctx, card, cid, track, args.relink.strip(), args.confirm_quote)
    elif owner and actor != owner:
        raise ValueError("执行者不匹配，请先由原执行者交还")
    elif card["status"] in SETTLED:
        raise ValueError("终态卡不再接受协作写入")
    elif args.cancel:
        cancel(ctx, card, cid, args.cancel, args.confirm_quote)
        seal(card, track, ctx.today)
    elif args.unclaim:
        if not owner:
            raise ValueError("当前没有执行者")
        card.pop("owner")
    elif args.claim:
        row = progress(ctx, card, cid, track)
        why = row["reasons"] + (["存在待决定事项"] if row["phase"] == "decision" else [])
        if card["status"] not in ("pending", "in_progress", "draft", "rejected"):
            why.append("状态为 " + card["status"])
        if why:
            raise ValueError("依赖、状态或阻塞条件不允许领取：" + "、".join(why))
        branch = (ctx.git_out("symbolic-ref", "--short", "-q", "HEAD") or "").strip()
        if branch:
            conflict = other_claim(ctx, rel, cid)
            if conflict:
                raise ValueError("另一工作树已有领取者 %s，请先交还" % conflict)
            dedicated = (card.get("lane") == "major" or
                         (track == "task" and card.get("workflow") == 2
                          and card.get("lane", "standard") == "standard"))
            if dedicated and branch in MAINLINES:
                raise ValueError("标准任务和重大变更须在独立分支领取")
            card["branch"] = branch
        card["owner"] = args.claim
        card["status"] = "in_progress"
        if is_light(card) and not handoff_of(card).get("base"):  # 轻量卡关闭时据此核对实际改动
            card["handoff"] = dict(handoff_of(card), base=workspace(ctx)["head"])
        if "contract" in seal_of(card):
            card["seal"] = {"contract": card["seal"]["contract"]}
    elif args.checkpoint:
        fields = json.loads(Path(args.checkpoint).read_text(encoding="utf-8"))
        if not isinstance(fields, dict) or not fields or set(fields) - HANDOFF_FIELDS:
            raise ValueError("交接仅接收下一步、阻塞、未覆盖、已排除、待决定及实测流水")
        note = card.setdefault("handoff", {})
        if not isinstance(note, dict):
            raise ValueError("已有 handoff 与当前结构冲突")
        git = workspace(ctx)
        if "rejection" in fields:
            reason = fields.pop("rejection")
            if fields or not isinstance(reason, str) or not reason.strip() or card["status"] not in (
                    "in_progress", "verified", "rejected"):
                raise ValueError("驳回须单独提供具体理由，限未收口的实施或验收卡")
            proof = proof_of(card, track)
            card.setdefault("rejections", []).append(dict(date=ctx.today, reason=reason,
                                                         run_id=proof.get("run_id")))
            previous = note.pop("tested", {}) or {}
            if previous.get("run_id"):
                note.setdefault("retired_run_ids", []).append(str(previous["run_id"]).strip())
            group = note.get("integration")
            if isinstance(group, dict) and runid_ok(group.get("run_id")):
                note.setdefault("retired_integrations", []).append(str(group["run_id"]).strip())
            for key in ("accepted", "integration"):
                note.pop(key, None)
            proof.update(user_quote="", signoff="", signoff_run_id="", result=None, run_id="")
            for check in proof.get("checks") or []:
                check.update(result=None, evidence="")
                check.pop("gap", None)
            card.setdefault("sync", {})["commit"] = ""
            card["status"] = "rejected" if track == "change" else "in_progress"
            if "contract" in seal_of(card):
                card["seal"] = {"contract": card["seal"]["contract"]}
        if "evidence_run_id" in fields:
            bind_run(note, proof_of(card, track), fields.pop("evidence_run_id"), git)
        if "integration" in fields:
            info = fields.pop("integration")
            if (not isinstance(info, dict) or set(info) != {"members", "run_id", "evidence"}
                    or not runid_ok(info.get("run_id")) or not isinstance(info.get("evidence"), str)
                    or not info["evidence"].strip()):
                raise ValueError("integration 须提供 members、run_id 和真实联调与全量测试 evidence")
            if dependency_plan(ctx, card)["delivery"]:
                raise ValueError("依赖尚不满足集成条件")
            binding = combination(ctx, card, info["members"], git)
            previous = note.get("integration") or {}
            retired = note.get("retired_integrations", [])
            if not isinstance(previous, dict) or not isinstance(retired, list):
                raise ValueError("集成流水记录异常，请核对原始证据")
            key = str(info["run_id"]).strip()
            if key in retired:
                raise ValueError("不能复用已被替换的集成流水")
            if previous and str(previous.get("run_id")).strip() == key:
                if any(previous.get(k) != v for k, v in dict(info, **binding).items()):
                    raise ValueError("组合或证据变化须更换集成流水")
            else:
                if previous:
                    note["retired_integrations"] = retired + [str(previous.get("run_id")).strip()]
                # 旧签收只覆盖原交付组合。原样重试不改变确认，换组合或流水必须重新确认。
                proof = proof_of(card, track)
                if any(proof.get(k) for k in ("signoff_run_id", "signoff", "user_quote")):
                    note.setdefault("prior_signoffs", []).append({
                        "integration": previous.get("run_id"), "signoff_run_id": proof.get("signoff_run_id"),
                        "signoff": proof.get("signoff"), "user_quote": proof.get("user_quote")})
                    proof.update(signoff_run_id="", signoff="", user_quote="")
                note["integration"] = dict(info, head=git["head"], **binding)
        for key, value in fields.items():
            if key == "next_action":
                if not isinstance(value, str):
                    raise ValueError("next_action 须为文本")
            elif not isinstance(value, list) or not all(isinstance(v, str) for v in value):
                raise ValueError("交接清单须为字符串数组")
            note[key] = value
        note["checkpoint"] = {k: git[k] for k in ("branch", "head", "snapshot")}
    elif args.sync:
        git = workspace(ctx, closure_card=card if track == "change" else None)
        _, _, code = summarize(ctx)
        if code:
            raise ValueError("目标状态预检未通过（Exit %d），请先处理阻断或告警后再同步" % code)
        card["gate"] = build_gate(ctx, card, cid, rel, code, git, args.to)
        gaps = sync_gaps(ctx, card, cid, track, args.to, git)
        if gaps:
            raise ValueError("本卡仍有缺口，不能同步收口：" + "；".join(gaps))
        card["status"] = args.to
        if args.to == "verified":
            card["handoff"]["accepted"] = acceptance_digest(card, git)
        if args.to in CLOSED:
            card.pop("owner", None)
        seal(card, track, ctx.today)
    updates = {rel: card}
    if (card["status"] != ctx.load_json(rel)["status"]
            or card.get("branch") != ctx.load_json(rel).get("branch")):
        idx_rel = "docs/devel/%s/index.json" % track
        idx = copy.deepcopy(ctx.load_json(idx_rel))
        entry = ledger_cards(idx, track)[cid]
        entry["status"] = card["status"]
        if args.claim and card.get("branch"):
            entry["branch"] = card["branch"]
        idx["updated_at"] = ctx.today
        updates[idx_rel] = idx
    write_group(ctx, updates)


def build_gate(ctx, actual, cid, rel, code, git, target_status=None, selected=True):
    """按当前真实复核结果构造本卡 gate 记录，供 --record 与复合 --sync 共用。"""
    prev = actual.get("gate") if isinstance(actual.get("gate"), dict) else {}
    gate = {"tool": "adflow-verify", "version": VERSION,
            "ran_at": ctx.today, "exit_code": code}
    if actual.get("rejections"):
        gate["rejection_count"] = len(actual["rejections"])
    if target_status:
        gate["from_status"] = actual.get("status")
        gate["target_status"] = target_status
    signature = {k: prev[k] for k in ("signed_quote", "signed_rejection_count") if k in prev}
    quote = str((actual.get("verification") or {}).get("user_quote") or "").strip()
    stale = any(f["code"] == "SIGNOFF_STALE" and f["card"] == cid for f in ctx.findings)
    if "/devel/change/" in rel and quote and not stale:
        signature = {"signed_quote": quote,
                     "signed_rejection_count": len(actual.get("rejections") or [])}
    gate.update(signature)
    if selected:
        gate["input_digest"] = gate_digest(ctx, actual, git)
        gate["snapshot"] = git.get("snapshot")
        if code:
            failure = dict(gate, codes=code_counts(ctx.findings))
            if prev.get("exit_code") == 0 and not any(
                    f["card"] == cid and f["sev"] != "ADVISORY" for f in ctx.findings):
                gate = dict(prev, last_failure=failure)
            elif prev.get("exit_code") == 0:
                gate["last_success"] = {k: v for k, v in prev.items() if k != "last_failure"}
            elif prev.get("last_success"):
                gate["last_success"] = prev["last_success"]
    return gate


def record_gates(ctx, cards, selected=None, preflight_git=None):
    # 全局/其他卡违规同样阻断本次完整门禁，不把局部无错误伪装成整体通过。
    _, _, code = summarize(ctx)
    updates = {}
    git = (preflight_git or workspace(ctx)) if selected else {}
    for rel, card, cid in cards:
        if selected is not None and cid != selected:
            continue
        actual = copy.deepcopy(ctx.load_json(rel))
        target = card["status"] if cid == ctx.proposed_id else None
        actual["gate"] = build_gate(ctx, actual, cid, rel, code, git, target, selected=bool(selected))
        updates[rel] = actual
    write_group(ctx, updates)


# ---- --receipt：按固定格式输出卡片节点回执 ----
RECEIPT_TODO = {
    "未覆盖": "〈执行者填写：未验证的运行态、人工验收缺口或残余风险；没有写“无”〉",
    "需要你": "〈执行者填写：需要人类确认、授权或决策的事项；没有写“无”〉",
}


def render_receipt(ctx, card, cid, rel, track, code):
    """事实行全部取自卡片与本次复核；执行者只替换「未覆盖」「需要你」两行。"""
    gate = card.get("gate") if isinstance(card.get("gate"), dict) else {}
    status = card.get("status")
    head = status
    if gate.get("from_status") and gate.get("target_status") == status:
        head = "%s → %s" % (gate["from_status"], status)
    target = card.get("target") or {}
    doc = target.get("design_doc")
    proof = card.get("verification" if track == "change" else "acceptance")
    proof = proof if isinstance(proof, dict) else {}
    sync = card.get("sync") if isinstance(card.get("sync"), dict) else {}

    lines = ["### %s · %s · %s" % (cid, cell(card.get("title")), cell(head)),
             "批次 %s · 分支 %s · 设计 %s @%s" % (
                 cell(card.get("version")), cell(card.get("branch")),
                 cell(Path(doc).name if isinstance(doc, str) and doc else None),
                 cell(target.get("design_topic"))),
             "", "| 验收项 | 结果 | 证据 |", "|---|---|---|"]
    checks = checks_of(card)
    gaps = [] if is_light(card) else [c for c in checks if known_gap(c)]
    def labels(value):
        return "、".join(cell(item) for item in value) if isinstance(value, list) else cell(value)

    lines += ["| %s | %s | %s |" % ((labels(c["rule"]) + " " if c.get("rule") else "") + cell(c.get("item")), mark(c.get("result")) + (" 已知缺口" if c in gaps else ""),
                                    cell(c.get("evidence")) + ("；缺口：" + cell(known_gap(c)) if c in gaps else ""))
              for c in checks] or ["| （未定义验收项） | — | — |"]
    group = handoff_of(card).get("integration")
    if isinstance(group, dict):
        lines.append("\n- 集成：%s · %s · %s" % (labels(group.get("members")), cell(group.get("run_id")),
                                                 cell(group.get("evidence"))))
    if card.get("prototype"):
        lines.append("- 原型：" + cell(card.get("prototype")))
    lines.append("")

    gate_bits = ["复核 Exit %d" % code]
    if gate.get("exit_code") is not None:
        past = status not in CLOSED and len(card.get("rejections") or []) > gate.get("rejection_count", 0)
        gate_bits.append("gate 记录 Exit %s（%s%s）" % (gate.get("exit_code"), cell(gate.get("ran_at")),
                                                    "，驳回前" if past else ""))
    gate_bits += ["run_id %s" % cell(proof.get("run_id")), issue_summary(ctx, cid)]
    lines.append("- 门禁：" + " · ".join(gate_bits))

    # 收口前尚未到期的同步项显示“待…”，收口后仍缺失才显示为缺口。
    done = status in CLOSED
    commit = str(sync.get("commit") or "")
    if re.fullmatch(r"[0-9a-f]{8,40}", commit):
        commit = commit[:7]
    sync_bits = ["commit %s" % (cell(commit) if commit else "缺失" if done else "—" if status == CANCELLED else "待回填")]
    quote = str(proof.get("user_quote") or "").strip()
    if status == CANCELLED:
        note = card.get("cancellation") if isinstance(card.get("cancellation"), dict) else {}
        human = "已取消（%s）：%s「%s」" % (cell(note.get("date")), cell(note.get("reason")), cell(note.get("user_quote")))
    elif is_light(card) and not quote:
        on_main = card.get("branch") in MAINLINES
        if done:
            human = ("轻量卡，不单独签收；已在主干提交，推送与发布另须授权" if on_main else
                     "轻量卡，不单独签收；自动关闭不额外授予合入权限，合入与推送另须授权")
        else:
            human = ("轻量卡，用户要求先看时待其确认，否则实测后可直接关闭" if on_main else
                     "轻量卡，用户要求先看时待其确认，否则实测后可直接关闭；合入与推送另须授权")
    elif status == "rejected":
        human = "已驳回，返工后重新请求确认"
    elif quote:
        human = "「%s」— %s" % (cell(quote), cell(proof.get("signoff")))
        if str(proof.get("signoff_run_id") or "").strip():
            human += " · 确认流水 %s" % cell(proof.get("signoff_run_id"))
    else:
        human = "待人工确认"
    if gaps and status not in (CANCELLED, "rejected"):
        human += " · 含 %d 项已知缺口：%s" % (len(gaps), "、".join(cell(c.get("item")) for c in gaps))
    if status == CANCELLED or is_light(card):
        delta = "；".join(cell(c.get("after")) for c in card.get("changes") or []
                         if isinstance(c, dict) and c.get("after")) or cell(card.get("why") or card.get("goal"))
        if status == CANCELLED:
            delta = "未收口交付（取消前 %s）" % cell((card.get("cancellation") or {}).get("from_status"))
    elif track == "change":
        logged = mentions(ctx.read_text("CHANGELOG.md"), cid)
        sync_bits.append("CHANGELOG %s" % ("✓" if logged else "未登记" if done else "待登记"))
        design = card.get("design") if isinstance(card.get("design"), dict) else {}
        sync_bits.append("设计回写 %s" % ("不涉及" if design.get("modified") is False else
                                        "✓" if sync.get("design_pinned") is True else
                                        "未回写" if done else "待回写"))
        changes = [c.get("after") for c in card.get("changes") or [] if isinstance(c, dict) and c.get("after")]
        delta = "；".join(cell(a) for a in changes) or "（卡片未填写 changes）"
    else:
        deps = []
        for dep in card.get("depends_on") or []:
            dc = ctx.all_ids.get(dep)
            state = (dc or {}).get("status")
            deps.append("%s %s" % (dep, "✓" if state == "completed" else cell(state or "缺失")))
        for edge in dependencies(card):
            if edge["id"] not in (card.get("depends_on") or []):
                deps.append("%s %s" % (cell(edge["id"]), cell(edge["kind"])))
        sync_bits.append("依赖 %s" % (", ".join(deps) or "无"))
        tasks = [t for t in card.get("tasks") or [] if isinstance(t, dict)]
        delta = "；".join("%s %s %s" % (cell(t.get("id")), cell(t.get("title")), mark(t.get("done")))
                         for t in tasks) or "（卡片未填写 tasks）"
    if status not in TERMINAL and status != "verified":
        row = progress(ctx, card, cid, track)
        if row["phase"] in ("blocked", "decision", "evidence", "integration"):
            lines.append("- 等待：" + cell("、".join(row["reasons"]) or row["next"]))
        if card.get("branch") in MAINLINES and commit:
            lines.append("- 主干包含待验提交 %s，暂停包含本卡的推送与发布" % cell(commit))
    lines.append("- 同步：" + " · ".join(sync_bits))
    lines.append("- 人工：" + human)
    rejections = [r for r in card.get("rejections") or [] if isinstance(r, dict)]
    if rejections:
        last = rejections[-1]
        lines.append("- 驳回：共 %d 次，最近 %s：%s" % (len(rejections), cell(last.get("date")),
                                               cell(last.get("reason"))))
    done_light = light_delivery(ctx, card) if is_light(card) and not sync.get("relinked") else None
    if done_light:
        delta += "（实际 %d 个文件、%d 行）" % (len(done_light["files"]), done_light["lines"])
    lines.append("- 改动：" + delta)
    late = changed_after_close(ctx, card, cid)
    if late:
        lines.append("- 收口后改动：%s%s，不在本卡验收范围" % (
            "、".join(cell(n) for n in late[:5]), "等 %d 个文件" % len(late) if len(late) > 5 else ""))
    note = handoff_of(card)
    for key, field in (("未覆盖", "unverified"), ("需要你", "pending_decisions")):
        items = note.get(field)
        value = ("、".join(cell(v) for v in items) or "无") if isinstance(items, list) else RECEIPT_TODO[key]
        lines.append("- %s：%s" % (key, value))
    return "\n".join(lines)


def after_write(ctx, args, data, message):
    if ctx.capture is not None:  # 恢复重验只收集写入，不复核也不输出
        return 0
    fresh = Ctx(ctx.root)
    fresh.focus, fresh.compact = ctx.focus, ctx.compact
    audit(fresh)
    if (args.card and (args.sync or args.checkpoint)
            and args.card in fresh.all_ids and args.card in fresh.paths):
        rel = fresh.paths[args.card]
        track = "change" if "/devel/change/" in rel else "task"
        rcpt = render_receipt(fresh, fresh.all_ids[args.card], args.card, rel, track, summarize(fresh)[2])
        data = dict(data, receipt=rcpt)
        message = message + "\n\n" + rcpt
    return report(fresh, "process", args.json, False, payload=(data, message, []))

