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
import tempfile

from . import VERSION
from .audit import audit, closure_gaps
from .catalog import code_counts, report, summarize
from .core import (
    ACCEPTANCE_STATE, CLOSED, Ctx, JOURNAL, TERMINAL, WRITABLE,
    cell, checks_of, digest, encoded, handoff_of, issue_summary,
    ledger_cards, ledger_rel, mark, mentions, own_hotfix_warning, proof_of, runid_ok,
)
from .views import (
    CLOSURE_RECHECK, acceptance_digest, closure_matches, evidence_state, progress, signoff_matches, workspace,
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
                  "evidence_run_id"}


def require_clean(ctx, cid=None, *, hotfix_id=None, creating=False):
    """状态与总账写入要求全局无阻断。

    cid 仅用于只写本卡的交接与交还：其他卡的错误不阻断记录现场，
    补票仅豁免本卡 HOTFIX_OPEN，卡号冲突、全局错误及本卡其他问题仍拒绝写入。
    creating 用于 A6 建卡：未闭环 Hotfix 的告警不阻断登记新卡（含另一起故障的补卡），
    新卡在补票完成前仍不能领取或同步。
    """
    blocking = [f for f in ctx.findings if f["sev"] != "ADVISORY"
                and not own_hotfix_warning(f, hotfix_id)
                and not (creating and f["sev"] == "WARN" and f["code"] == "HOTFIX_OPEN")]
    if cid is not None:
        blocking = [f for f in blocking if f["card"] in (None, cid)]
    collisions = [f for f in ctx.findings if f["code"] in COLLISIONS]
    if blocking or collisions:
        codes = sorted({f["code"] for f in blocking + collisions})
        raise ValueError("先处理全局阻断或撞号，再重新检查：" + "、".join(codes))


def sync_gaps(ctx, card, cid, track, target, git):
    """同步前逐项列出未满足条件，供执行者直接定位缺口。"""
    proof = proof_of(card, track)
    checks = proof.get("checks") or []
    note = handoff_of(card)
    gaps = []
    if not git["snapshot"]:
        gaps.append("工作区快照不可核对")
    elif target == "closed" and not closure_matches(card, git):
        gaps.append(CLOSURE_RECHECK)
    elif target == ACCEPTANCE_STATE[track]:
        state = evidence_state(card, track, git)
        if state != "match":
            gaps.append("实测%s，测试后用 --checkpoint 的 evidence_run_id 绑定当前实现"
                        % ("已过期" if state == "stale" else "未绑定"))
    if (not checks or proof.get("result") is not True
            or any(c.get("result") is not True for c in checks)):
        gaps.append("验收项或总结果未全部为 true")
    if not all(str(proof.get(k) or "").strip() for k in ("user_quote", "signoff")):
        gaps.append("缺少人工确认原话或签署人")
    elif target == ACCEPTANCE_STATE[track] and not signoff_matches(proof):
        # 验收轮次以实测流水区分：换绑新流水后须取得并记录本轮确认，原话可以相同。
        gaps.append("人工确认未对应当前实测流水，取得本轮确认后将 signoff_run_id 记为 %s"
                    % (str(proof.get("run_id") or "").strip() or "当前 run_id"))
    if track == "task" and not card.get("tasks"):
        gaps.append("缺少工作项")
    if note.get("blockers"):
        gaps.append("存在交接阻塞")
    if note.get("pending_decisions"):
        gaps.append("存在待决定事项")
    codes = sorted({f["code"] for f in ctx.findings if f["card"] == cid and f["sev"] == "ADVISORY"})
    if codes:
        gaps.append("本卡提示 " + "、".join(codes))
    return gaps


def gate_digest(ctx, card, git):
    fields = {k: v for k, v in card.items() if k != "gate"}
    doc = (card.get("target") or {}).get("design_doc")
    return digest([fields, ctx.read_text(doc) if doc else None, git.get("snapshot"),
                   git.get("branch"), git.get("head")])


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


def update_card(ctx, args):
    cid = args.card
    rel = ctx.paths[cid]
    track = "task" if "/task/" in rel else "change"
    card = copy.deepcopy(ctx.load_json(rel))
    owner = card.get("owner")
    actor = args.claim or args.unclaim or args.actor
    if owner and actor != owner:
        raise ValueError("执行者不匹配，请先由原执行者交还")
    if card["status"] in CLOSED:
        raise ValueError("终态卡不再接受协作写入")
    if args.unclaim:
        if not owner:
            raise ValueError("当前没有执行者")
        card.pop("owner")
    elif args.claim:
        row = progress(ctx, card, cid, track)
        if (row["reasons"] or row["phase"] == "decision"
                or card["status"] not in ("pending", "in_progress", "draft", "rejected")
                or not args.claim.strip()):
            raise ValueError("依赖、状态或阻塞条件不允许领取")
        card["owner"] = args.claim
        card["status"] = "in_progress"
    elif args.checkpoint:
        fields = json.loads(Path(args.checkpoint).read_text(encoding="utf-8"))
        if not isinstance(fields, dict) or not fields or set(fields) - HANDOFF_FIELDS:
            raise ValueError("交接仅接收下一步、阻塞、未覆盖、已排除、待决定及实测流水")
        note = card.setdefault("handoff", {})
        if not isinstance(note, dict):
            raise ValueError("已有 handoff 与当前结构冲突")
        git = workspace(ctx)
        if "evidence_run_id" in fields:
            bind_run(note, proof_of(card, track), fields.pop("evidence_run_id"), git)
        for key, value in fields.items():
            if key == "next_action":
                if not isinstance(value, str):
                    raise ValueError("next_action 须为文本")
            elif not isinstance(value, list) or not all(isinstance(v, str) for v in value):
                raise ValueError("交接清单须为字符串数组")
            note[key] = value
        note["checkpoint"] = {k: git[k] for k in ("branch", "head", "snapshot")}
    elif args.sync:
        gate = card.get("gate") or {}
        git = workspace(ctx, closure_card=card if track == "change" else None)
        if (gate.get("exit_code") != 0 or gate.get("last_failure")
                or gate.get("from_status") != card["status"] or gate.get("target_status") != args.to
                or gate.get("input_digest") != gate_digest(ctx, card, git)):
            raise ValueError("缺少匹配当前卡、设计和工作区的成功预检，请重新核对后记录")
        gaps = sync_gaps(ctx, card, cid, track, args.to, git)
        if gaps:
            raise ValueError("本卡仍有缺口，不能同步收口：" + "；".join(gaps))
        card["status"] = args.to
        if args.to == "verified":
            card["handoff"]["accepted"] = acceptance_digest(card, git)
        if args.to in CLOSED:
            card.pop("owner", None)
    updates = {rel: card}
    if card["status"] != ctx.load_json(rel)["status"]:
        idx_rel = "docs/devel/%s/index.json" % track
        idx = copy.deepcopy(ctx.load_json(idx_rel))
        ledger_cards(idx, track)[cid]["status"] = card["status"]
        idx["updated_at"] = ctx.today
        updates[idx_rel] = idx
    write_group(ctx, updates)


def record_gates(ctx, cards, selected=None, preflight_git=None):
    # 全局/其他卡违规同样阻断本次完整门禁，不把局部无错误伪装成整体通过。
    _, _, code = summarize(ctx)
    updates = {}
    git = (preflight_git or workspace(ctx)) if selected else {}
    for rel, card, cid in cards:
        if selected is not None and cid != selected:
            continue
        actual = copy.deepcopy(ctx.load_json(rel))
        prev = actual.get("gate") if isinstance(actual.get("gate"), dict) else {}
        gate = {"tool": "adflow-verify", "version": VERSION,
                "ran_at": ctx.today, "exit_code": code}
        if cid == ctx.proposed_id:
            # 同时记下预检时的真实状态，回执据此显示 from → to，不靠推断。
            gate["from_status"] = actual.get("status")
            gate["target_status"] = card["status"]
        # 代签指纹：记下本次依据的确认原话与当时的驳回次数，供驳回后识别沿用旧原话。
        # 已判定过期时保留旧指纹，SIGNOFF_STALE 持续可见，直到写入新的确认原话。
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
        actual["gate"] = gate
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
    lines += ["| %s | %s | %s |" % (cell(c.get("item")), mark(c.get("result")), cell(c.get("evidence")))
              for c in checks] or ["| （未定义验收项） | — | — |"]
    lines.append("")

    gate_bits = ["复核 Exit %d" % code]
    if gate.get("exit_code") is not None:
        gate_bits.append("gate 记录 Exit %s（%s）" % (gate.get("exit_code"), cell(gate.get("ran_at"))))
    gate_bits += ["run_id %s" % cell(proof.get("run_id")), issue_summary(ctx, cid)]
    lines.append("- 门禁：" + " · ".join(gate_bits))

    # 收口前尚未到期的同步项显示“待…”，收口后仍缺失才显示为缺口。
    done = status in CLOSED
    commit = str(sync.get("commit") or "")
    if re.fullmatch(r"[0-9a-f]{8,40}", commit):
        commit = commit[:7]
    sync_bits = ["commit %s" % (cell(commit) if commit else "缺失" if done else "待回填")]
    quote = str(proof.get("user_quote") or "").strip()
    if status == "rejected":
        human = "已驳回，返工后重新请求确认"
    elif quote:
        human = "「%s」— %s" % (cell(quote), cell(proof.get("signoff")))
        if str(proof.get("signoff_run_id") or "").strip():
            human += " · 确认流水 %s" % cell(proof.get("signoff_run_id"))
    else:
        human = "待人工确认"
    if track == "change":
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
        sync_bits.append("依赖 %s" % (", ".join(deps) or "无"))
        tasks = [t for t in card.get("tasks") or [] if isinstance(t, dict)]
        delta = "；".join("%s %s %s" % (cell(t.get("id")), cell(t.get("title")), mark(t.get("done")))
                         for t in tasks) or "（卡片未填写 tasks）"
    lines.append("- 同步：" + " · ".join(sync_bits))
    lines.append("- 人工：" + human)
    rejections = [r for r in card.get("rejections") or [] if isinstance(r, dict)]
    if rejections:
        last = rejections[-1]
        lines.append("- 驳回：共 %d 次，最近 %s：%s" % (len(rejections), cell(last.get("date")),
                                               cell(last.get("reason"))))
    lines.append("- 改动：" + delta)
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
    return report(fresh, "process", args.json, False, payload=(data, message, []))

