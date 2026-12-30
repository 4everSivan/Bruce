#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""adflow-verify —— ad-flow 流程纪律的可执行校验层入口。

核心实现按职责拆分为纯标准库包 scripts/adflow/，本文件仅保留 CLI 参数解析、
按命令懒加载分发以及对外兼容符号导出。
"""
import argparse
from contextlib import redirect_stdout
import io
import json
import sys
from pathlib import Path

# 只读命令不得在项目内留下字节码（会改变实测快照）。解释器未配置外部缓存目录时禁写 .pyc，
# 已存在的有效缓存照常读取；配置了 PYTHONPYCACHEPREFIX 等外部目录时沿用原缓存。
if not getattr(sys, "pycache_prefix", None):
    sys.dont_write_bytecode = True

_SCRIPT_DIR = str(Path(__file__).resolve().parent)
if _SCRIPT_DIR not in sys.path:
    sys.path.insert(0, _SCRIPT_DIR)

VERSION = "1.13.0"

from adflow.catalog import CHECKS, check_catalog, report, summarize  # noqa: E402
from adflow.core import (  # noqa: E402
    BASE_FILES, Ctx, HERE, JOURNAL, LEGACY_FILES, PLACEHOLDER,
    STANDARD_FILES, TOOL_FILES, TOPIC_NAME_RE,
    cell, digest, encoded, issue_summary, norm_version,
)
from adflow.ops import put_file, writer  # noqa: E402


# 受管写入清单记录的操作输入：恢复时据此重算原命令，核对前提仍然成立。
OP_KEYS = ("record", "card", "to", "actor", "claim", "unclaim", "sync", "scaffold", "apply",
           "track", "design_topic", "title", "card_version", "branch", "design_doc", "todo",
           "milestone", "batch_items", "light", "cancel", "relink", "confirm_quote")


def build_parser():
    ap = argparse.ArgumentParser(description="ad-flow 流程纪律可执行校验层（方案 W）", allow_abbrev=False)
    ap.add_argument("target_dir", nargs="?", default=".", help="目标工程根目录，默认当前目录")
    ap.add_argument("--json", action="store_true", help="JSON 输出，供 CI/Agent 消费")
    ap.add_argument("--warn-only", action="store_true", help="全部降级为告警，不阻断（试点期）")
    ap.add_argument("--mode", choices=["process", "init"], default="process",
                    help="process=流程门禁(默认)；init=初始化 DoD")
    ap.add_argument("--record", action="store_true", help="把本次各卡真实结果回写进卡片 gate 块")
    ap.add_argument("--card", help="限定 --record 的卡号；搭配 --to 预检该卡拟转入状态")
    ap.add_argument("--to", choices=["verified", "closed", "completed"], help="仅在内存预检目标状态")
    ap.add_argument("--release", metavar="VERSION",
                    help="发版/归档前只读预检：该批次活跃卡须全部 closed/completed")
    ap.add_argument("--receipt", action="store_true",
                    help="状态同步后只读复核，并按固定格式输出 --card 指定卡的节点回执")
    ap.add_argument("--next-id", choices=["change", "task"],
                    help="只读查询：跨现行总账与归档批次输出该轨下一个卡号")
    ap.add_argument("--topic", metavar="NAME",
                    help="只读查询：列出主题在现行总账与归档批次中的全部卡片")
    ap.add_argument("--scope", choices=["active", "history"],
                    help="与 --topic 搭配：active 只读现行总账；history 只读批次总账与旧布局归档登记")
    ap.add_argument("--list-checks", action="store_true",
                    help="只读查询：列出全部诊断码、默认严重级别、释义与修复提示（不依赖目标项目）")
    ap.add_argument("--scaffold", choices=["new-card"],
                    help="建卡预览 --plan，或以相同输入和 --apply 摘要落盘")
    ap.add_argument("--plan", action="store_true", help="与 --scaffold new-card 搭配：只输出计划")
    ap.add_argument("--track", choices=["change", "task"], help="scaffold 计划的目标轨道，缺省 change")
    ap.add_argument("--design-topic", metavar="NAME", help="scaffold 计划挂接的设计主题")
    ap.add_argument("--title", help="scaffold 计划中的卡片标题")
    ap.add_argument("--card-version", metavar="VERSION", help="scaffold 计划中的发布批次 version")
    ap.add_argument("--branch", help="scaffold 计划中的执行分支")
    ap.add_argument("--design-doc", metavar="PATH", help="scaffold 计划挂接的设计文档；缺省按主题查找")
    ap.add_argument("--todo", metavar="TEXT", help="scaffold 计划拟从待办池删除的事项文本")
    ap.add_argument("--milestone", metavar="NAME", help="任务卡 scaffold 计划中的里程碑")
    ap.add_argument("--light", action="store_true", help="建轻量 C 卡：不挂设计、不单独签收，实测后直接 closed")
    views = ap.add_mutually_exclusive_group()
    views.add_argument("--context", metavar="ID", help="按卡定位目标、设计、规则与验收条件")
    views.add_argument("--resume", metavar="ID", help="恢复执行上下文并比对实际工作区")
    views.add_argument("--review", metavar="ID", help="检查实际变更范围、验收和风险")
    views.add_argument("--ready", action="store_true", help="列出可开工的活跃卡")
    views.add_argument("--board", action="store_true", help="列出活跃卡进度与阻塞原因")
    ap.add_argument("--base", help="审查的 Git 基准提交或引用")
    ap.add_argument("--compact", action="store_true", help="精简 JSON，按范围和诊断码聚合，省略计划模板")
    ap.add_argument("--check-code", choices=sorted(CHECKS), metavar="CODE", help="限定诊断目录中的单个码")
    ap.add_argument("--batch", metavar="FILE", help="批量建卡 JSON 数组")
    ap.add_argument("--apply", metavar="PLAN_ID", help="重算后应用指定摘要的计划")
    ap.add_argument("--actor", help="声明已领取卡片的执行者")
    action = ap.add_mutually_exclusive_group()
    action.add_argument("--claim", metavar="NAME", help="领取本卡并开始工作")
    action.add_argument("--unclaim", metavar="NAME", help="交还本卡")
    action.add_argument("--checkpoint", metavar="FILE", help="按 JSON 输入保存交接信息")
    action.add_argument("--sync", action="store_true", help="使用已记录的成功预检同步本卡与总账状态")
    action.add_argument("--cancel", metavar="REASON", help="经用户决定取消本卡，保留卡号与理由；须 --confirm-quote")
    action.add_argument("--relink", metavar="COMMIT",
                        help="squash/rebase 合入后把终态卡关联到主干提交；改动无法核对时须 --confirm-quote")
    action.add_argument("--recover", metavar="DIGEST", help="核对摘要并重验原操作前提后继续被中断的受管写入")
    ap.add_argument("--rollback", action="store_true",
                    help="与 --recover 搭配：撤回被中断操作已写入的文件并作废清单")
    maintenance = ap.add_mutually_exclusive_group()
    maintenance.add_argument("--check-update", action="store_true", help="查询最新稳定版，不下载源码")
    maintenance.add_argument("--upgrade", metavar="VERSION", help="经用户确认后按指定正式版本升级目标项目")
    maintenance.add_argument("--clean", action="store_true", help="清理缓存，受保护目标先 --plan 再确认")
    ap.add_argument("--force", action="store_true", help="仅 --check-update 跳过 24 小时冷却")
    ap.add_argument("--target", action="append", help="--clean 目标 cache、backup、local，可重复或逗号分隔")
    ap.add_argument("--confirm-quote", help="升级、受保护清理、取消或重新关联提交的用户确认原话")
    return ap


def edit_action(args):
    return args.claim or args.unclaim or args.checkpoint or args.sync or args.cancel or args.relink


def main(argv=None):
    ap = build_parser()
    args = ap.parse_args(argv)
    args.view = args.context or args.resume or args.review or args.ready or args.board
    args.edit = edit_action(args)
    if any(v is not None and isinstance(v, str) and not v.strip()
           for k, v in vars(args).items() if k not in ("todo", "title", "design_topic", "card_version",
                                                         "branch", "milestone", "design_doc")):
        ap.error("选项值不能为空")
    exclusive = (args.view, args.scaffold, args.list_checks, args.topic is not None, args.next_id,
                 args.mode == "init", args.release is not None, args.recover,
                 args.card or args.record or args.to or args.receipt or args.edit)
    if sum(map(bool, exclusive)) > 1:
        ap.error("请选择单一查询、预检或写入操作")
    if args.compact and not args.json:
        ap.error("--compact 需要 --json")
    if args.base and not args.review:
        ap.error("--base 仅用于 --review")
    if args.check_code and not args.list_checks:
        ap.error("--check-code 需要 --list-checks")
    if args.force and not args.check_update or args.target and not args.clean:
        ap.error("--force 仅用于 --check-update，--target 仅用于 --clean")
    if args.confirm_quote and not (args.upgrade or (args.clean and args.apply) or args.cancel or args.relink):
        ap.error("--confirm-quote 仅用于 --upgrade、--clean --apply、--cancel 或 --relink")
    if args.check_update or args.upgrade or args.clean:
        permitted = {"json", "compact", "target_dir", "check_update", "clean", "upgrade",
                     "force", "target", "confirm_quote"}
        if args.clean:
            permitted.update(("plan", "apply"))
        defaults = vars(ap.parse_args([]))
        if any(k not in permitted and vars(args)[k] != value for k, value in defaults.items()):
            ap.error("维护命令不可混用其他操作")
        if args.plan and args.apply:
            ap.error("--plan 与 --apply 互斥")
        if any(t.strip() not in {"cache", "local", "backup"} for group in args.target or []
               for t in group.split(",")):
            ap.error("无效清理目标")
        return maintenance_command(args)
    if (args.batch or args.apply) and not args.scaffold:
        ap.error("--batch/--apply 需要 --scaffold")
    if args.edit and (not args.card or args.receipt or args.record or bool(args.to) != args.sync):
        ap.error("协作写入需要 --card，只有 --sync 必须搭配 --to，且不能同时 --receipt/--record")
    if args.actor and not (args.sync or args.checkpoint or args.cancel or (args.record and args.card)):
        ap.error("--actor 仅用于本卡 --record/--checkpoint/--sync/--cancel")
    if args.warn_only and (args.view or args.edit or args.recover or args.list_checks
                           or args.next_id or args.topic is not None or args.scaffold):
        ap.error("协作查询及写入不支持 --warn-only")
    scaffold_args = (args.track, args.design_topic, args.title, args.card_version,
                     args.branch, args.design_doc, args.todo, args.milestone)
    if args.scaffold:
        if args.plan == bool(args.apply) or (args.batch and (any(scaffold_args) or args.light)):
            ap.error("--scaffold 选择 --plan 或 --apply 摘要，--batch 不与单卡参数混用")
    elif args.plan:
        ap.error("--plan 需要 --scaffold new-card")
    elif args.light or any(a is not None for a in scaffold_args):
        ap.error("--track/--design-topic/--title/--card-version/--branch/--design-doc/--todo/"
                 "--milestone/--light 仅在 --scaffold 下使用")
    if args.scope and args.topic is None:
        ap.error("--scope 需要 --topic")
    if args.rollback and not args.recover:
        ap.error("--rollback 需要 --recover")
    if args.list_checks:
        catalog = [c for c in check_catalog() if not args.check_code or c["code"] == args.check_code]
        if args.json:
            print(json.dumps({"tool": "adflow-verify", "version": VERSION,
                              "checks": catalog}, ensure_ascii=False, indent=2))
        else:
            print("adflow-verify v%s  checks=%d" % (VERSION, len(catalog)))
            for item in catalog:
                also = "（同时拒绝本卡 --sync）" if item["severity"] == "ADVISORY" and item["blocks_sync"] else ""
                print("%-24s %-9s %s%s" % (item["code"], item["severity"], item["meaning"], also))
                print("    ↳ 修复: %s" % item["hint"])
        return 0
    if args.topic is not None and not TOPIC_NAME_RE.fullmatch(args.topic):
        ap.error("--topic 需要设计锚标中的主题名，如 MarketService")
    if args.to and not args.card:
        ap.error("--to 需要 --card")
    if args.warn_only and args.record:
        ap.error("--warn-only 不可与 --record 合用；试点降级不得写入正式 gate")
    if args.receipt:
        if not args.card:
            ap.error("--receipt 需要 --card")
        if args.to or args.record or args.warn_only:
            ap.error("--receipt 在状态同步后只读复核，不可与 --to/--record/--warn-only 合用")
    if args.release is not None:
        if not norm_version(args.release):
            ap.error("--release 需要非空版本号，如 v0.1.0")

    ctx = Ctx(args.target_dir)
    ctx.compact = args.compact or bool(args.view)
    ctx.focus = args.card or args.context or args.resume or args.review
    mutating = args.record or args.edit or args.apply or args.recover
    try:
        if mutating:
            with writer(ctx.root):
                journal = ctx.root / JOURNAL
                if args.recover:
                    from adflow.ops import after_write, recover
                    data, message = recover(ctx, args.recover, replay, args.rollback)
                    return after_write(ctx, args, data, message)
                if journal.exists():
                    data = json.loads(journal.read_text(encoding="utf-8"))
                    raise ValueError("存在未完成写入，先核对 %s，再 --recover %s（输入已变时加 --rollback 撤回）"
                                     % (JOURNAL, digest(data)))
                if args.batch:
                    args.batch_items = json.loads(Path(args.batch).read_text(encoding="utf-8"))
                ctx.op = {k: getattr(args, k) for k in OP_KEYS
                          if getattr(args, k, None) not in (None, False)}
                return execute(ctx, args)
        return execute(ctx, args)
    except (ImportError, SyntaxError) as exc:
        # 已安装副本的延迟加载模块缺失、为空或混装：给出可定位的结构化结果，不输出 traceback。
        name = getattr(exc, "name", None) or ""
        where = getattr(exc, "filename", None) or (
            "scripts/" + name.replace(".", "/") + ".py" if name.startswith("adflow") else "scripts/adflow/")
        ctx.hard("TOOL_FILE_INVALID", None, str(where), "校验器模块无法加载: %s" % exc)
        return report(ctx, "process", args.json, False)
    except (OSError, ValueError) as exc:
        if not mutating:
            ap.error(str(exc))
        ctx.hard("WRITE_REFUSED", args.card, "-", str(exc))
        return report(ctx, "process", args.json, False)


def maintenance_command(args):
    ctx = Ctx(args.target_dir)
    ctx.compact, ctx.focus = args.compact, None
    mode = "clean" if args.clean else "upgrade" if args.upgrade else "update"
    data = {}
    try:
        if args.clean:
            from adflow.maintenance import clean
            clean(ctx.root, args, data)
        elif args.upgrade:
            from adflow.upgrade import upgrade
            upgrade(ctx, args.upgrade, args.confirm_quote, data)
        else:
            from adflow.maintenance import update_notice
            data = update_notice(ctx, args.force)
    except (ImportError, SyntaxError) as exc:
        ctx.hard("TOOL_FILE_INVALID", None, "scripts/adflow/", str(exc))
    except (OSError, ValueError, RuntimeError) as exc:
        ctx.hard("WRITE_REFUSED", None, "-", str(exc))
        data["error"] = str(exc)
    return report(ctx, mode, args.json, False, payload=({mode: data}, encoded(data).rstrip(), []))


def replay(shadow, op):
    """在恢复视图中按原命令重算受管写入：与正常执行共用同一条检查路径，只收集不落盘。"""
    args = build_parser().parse_args([])
    for key, value in op.items():
        if key in OP_KEYS:
            setattr(args, key, value)
    args.view = None
    args.edit = edit_action(args)
    shadow.focus = args.card
    shadow.compact = False
    with redirect_stdout(io.StringIO()):
        execute(shadow, args)




def execute(ctx, args):
    from adflow.audit import audit, check_release, run_init

    payload = None
    if args.mode == "init":
        run_init(ctx)
    elif args.topic is not None and args.scope:
        from adflow.query import scoped_topic_query
        data, text = scoped_topic_query(ctx, args.topic, args.scope)
        payload = ({"topic": data}, text, [])
        return report(ctx, "query", args.json, False, None, payload)
    else:
        cards = audit(ctx, args)
        if not (args.view or args.card or args.record or args.release or args.next_id or args.topic
                or args.scaffold or args.warn_only or args.recover):
            from adflow.maintenance import update_notice
            update_notice(ctx)
        if args.release is not None:
            check_release(ctx, cards, args.release)
        if args.view:
            from adflow.views import work_view
            key, data = work_view(ctx, cards, args)
            text = encoded(data).rstrip()
            if key in ("ready", "board"):
                lines = ["| 卡号 | 标题 | 状态 | 阶段 | 执行者 | 下一步或阻塞 |", "|---|---|---|---|---|---|"]
                for row in data["cards"]:
                    values = [row[k] for k in ("id", "title", "status", "phase", "owner")]
                    values.append("、".join(row["reasons"]) or row["next"])
                    lines.append("| " + " | ".join(cell(v) for v in values) + " |")
                text = "\n".join(lines + [data["scope"]])
            payload = ({key: data}, text + "\n" + issue_summary(ctx, ctx.focus), [])
        preflight_git = None
        if args.to == "closed" and ctx.proposed_id:
            from adflow.views import CLOSURE_RECHECK, closure_matches, workspace
            rel = ctx.paths[args.card]
            actual = ctx.load_json(rel)
            if actual.get("status") == "verified":
                preflight_git = workspace(ctx, closure_card=actual)
                if not closure_matches(actual, preflight_git):
                    ctx.advisory("CLOSURE_GAP", args.card, rel, CLOSURE_RECHECK)
        if args.edit:
            from adflow.ops import after_write, require_card_clean, update_card, write_notes
            require_card_clean(ctx, args)
            update_card(ctx, args)
            notes = write_notes(ctx, args)
            return after_write(ctx, args, dict({"updated": args.card}, **({"notes": notes} if notes else {})),
                               "\n".join(["已更新 " + args.card] + notes))
        if args.record and not any(f["code"] in {"TRANSITION_CARD", "TRANSITION_STATE", "ID_DUPLICATE"}
                                   for f in ctx.findings):
            from adflow.ops import record_gates
            if any(card.get("owner") and card["owner"] != args.actor
                   for _, card, cid in cards if cid in ctx.record_ids):
                raise ValueError("请指定与领取者一致的 --actor 并限定本卡")
            record_gates(ctx, cards, args.card, preflight_git)
        if args.receipt:
            from adflow.ops import render_receipt
            ids = args.card.split(",")
            receipts = []
            for key in ids:
                matches = [(rel, card) for rel, card, cid in cards if cid == key]
                if len(matches) == 1:
                    rel, card = matches[0]
                    track = "change" if "/devel/change/" in rel else "task"
                    receipts.append(render_receipt(ctx, card, key, rel, track, summarize(ctx)[2]))
            if len(receipts) == len(ids) == len(set(ids)):
                receipt = "\n\n".join(receipts)
                payload = ({"receipt": receipt}, receipt, [])
        if args.next_id:
            from adflow.query import next_id
            nid, basis = next_id(ctx, args.next_id)
            notes = [] if not basis["max"] or HERE in basis["found_in"] else [
                "最大卡号 %s 位于 %s，不在当前工作区" % (basis["max"], "、".join(basis["found_in"]))]
            payload = ({"next_id": nid, "next_id_basis": basis}, nid, notes)
        elif args.topic is not None:
            from adflow.query import topic_history
            data, text = topic_history(ctx, cards, args.topic)
            payload = ({"topic": data}, text, [])
        elif args.scaffold:
            from adflow.ops import after_write
            from adflow.scaffold import prepare_scaffolds
            data, text = prepare_scaffolds(ctx, args)
            if args.apply:
                return after_write(ctx, args, data, text)
            payload = ({"scaffold": data}, text, [])

    code = report(ctx, args.mode, args.json, args.warn_only, args.release, payload)
    return code


if __name__ == "__main__":
    sys.exit(main())
