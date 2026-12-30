#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""诊断码注册表与统一报告输出。"""
import json
import sys

from . import VERSION

# ---- 诊断码注册表 ----
# 单一来源：code -> (severity, meaning, hint)。severity 是常规模式（--warn-only 之前）
# 发出时的级别，退出行为仍由调用点决定；回归测试比对全部发出点与注册表，防止两处漂移。
# hint 是默认修复提示，调用点可传更具体的一条覆盖。--list-checks 与回归测试共用本表。
CHECKS = {
    "CARD_VERSION_DRIFT": (
        "ADVISORY", "卡片与登记版本不一致",
        "核对实际发布范围，同步卡片与总账的 version；冲突消除前不要发布。"),
    "TOPIC_ROUTE_MISSING": (
        "ADVISORY", "活跃卡无法从主主题定位",
        "核对主主题并补充总账条目 topic 或主题成员，保留其他主题和自定义字段。"),
    "CLOSURE_GAP": (
        "ADVISORY", "验收依据或状态流转有缺口",
        "核对分轨流程、真实证据与回写记录，补齐后重做预检，禁止代造验收结果。"),
    "GATE_RECHECK_FAILED": (
        "ADVISORY", "其他卡或全局问题导致最近复核失败",
        "核实上次失败原因和当前完整检查结果，收口前重新预检。"),
    "WRITE_REFUSED": (
        "ERROR", "本次显式写入不安全或前提不满足",
        "检查冲突与当前工作树，核对输入和授权后重试，不覆盖其他执行者的工作。"),
    "ARCHIVE_ID_COLLISION": (
        "ERROR", "未登记的归档卡与其他卡撞号",
        "为两张不同事项分配不同卡号，并同步依赖、主题与总账引用；未登记归档卡不作为依赖解析来源。"),
    "ARCHIVE_NON_TERMINAL": (
        "ERROR", "归档区存在非终态卡",
        "先把卡收口到 C 卡 closed / T 卡 completed，或经人工决定取消，再移入归档区；历史冻结卡按 "
        "docs/archive/README.md「历史批次账实修复」由人工定口径处置，升级不自动改写。"),
    "ARCHIVE_UNREGISTERED": (
        "ADVISORY", "归档卡未经总账路由",
        "把该卡登记到 docs/archive/<批次>/index.json（adflow-archive-batch-v1），file 指向归档路径；"
        "或确认它应留在活跃卡池。"),
    "BASE_FILE_MISSING": (
        "ERROR", "缺少基础治理文件或已登记规范",
        "按 finding 的 path 从技能包模板重新渲染缺失文件；不要手工空建占位文件，补齐后重跑 --mode init。"),
    "CHANGELOG_LINK_MISSING": (
        "WARN", "closed 卡号未出现在 CHANGELOG.md",
        "在 CHANGELOG.md 对应版本条目补该卡号的双向链接。"),
    "CHECKS_NOT_ALL_TRUE": (
        "ADVISORY", "验收项为空，或有未通过且未说明的项",
        "逐项核对真实结果。用户知情接受的未满足项保持 false 并写明 gap，再请用户确认；不要把未实测写成 true。"),
    "CHECK_RESULT_MISSING": (
        "ERROR", "存在 result 未裁决的验收项",
        "为每个 checks[] 项写入 result: true 或 false（二值契约），再根据结果决定是否收口。"),
    "COMMIT_EVIDENCE_GAP": (
        "ADVISORY", "交付提交与实测实现不一致",
        "把 sync.commit 改为包含已实测实现的真实提交号（建议完整 SHA，不用 HEAD/分支/标签或同名引用）；"
        "按 finding 列出的差异文件核对：实测时的未跟踪临时文件也计入快照，清理或忽略后须重新实测；"
        "实现在实测后又有变化时重新测试、绑定新流水并取得本轮确认，再重做目标预检。"),
    "COMMIT_MISSING": (
        "ERROR", "终态卡缺少 sync.commit",
        "补 sync.commit，填本次交付的真实提交 SHA（应为当前 HEAD 的祖先）。"),
    "COMMIT_NOT_ANCESTOR": (
        "ERROR", "sync.commit 不是 HEAD 祖先或无法解析",
        "经 squash 或 rebase 合入时用 --card <ID> --relink <主干上的提交> 重新关联；其他情况核对该提交真实存在、"
        "属于本次交付且已进入当前历史。未合入或不存在的提交不能作为终态证据。浅克隆先取回完整历史再重验。"),
    "COMMIT_SHALLOW_UNVERIFIED": (
        "WARN", "浅克隆缺少提交历史，无法核对 sync.commit 祖先",
        "先取回完整历史（git fetch --unshallow，或 fetch 该提交）后重跑；"
        "本项是环境受限的存疑证据，不能当作通过凭据。"),
    "COMMIT_SKIPPED_NO_GIT": (
        "WARN", "无 Git 环境，跳过 commit 祖先校验",
        "在目标项目的 Git 仓库内复核 sync.commit 与交付的关联；本项表示环境跳过，不是通过证据。"),
    "CONTRACT_INCOMPLETE": (
        "ERROR", "讨论、规则或验收契约不完整",
        "核对设计讨论依据、规则与检查，补齐 true_if 期望结果。false_if 可选。"),
    "CONTRACT_SYMMETRIC": (
        "ERROR", "true_if 与 false_if 相同",
        "分别写出通过条件与失败条件，不能复用同一段判据。"),
    "DECOUPLING_VIOLATION": (
        "WARN", "卡片硬编码源码物理路径",
        "卡片只声明 module/component/capability，具体文件变动通过 sync.commit 追溯。"),
    "DEP_CYCLE": (
        "ADVISORY", "依赖出现环路",
        "核对 depends_on 与 requires，解除互等条件；仅在汇合时需要对方的工作使用 integration。"),
    "DEP_DANGLING": (
        "ERROR", "depends_on 引用不存在的卡",
        "修正卡号；若依赖任务尚未建立，先建卡并登记总账，再重跑。"),
    "DEP_NOT_COMPLETED": (
        "ERROR", "前置任务尚未 completed",
        "按 dependency_plan 核对上游完成、可用实现与契约。不可用模拟结果代替联调。"),
    "DEP_NOT_READY": (
        "ADVISORY", "任务已开工但前置任务未完成",
        "先完成前置任务再推进本卡，或调整依赖与开工顺序并在卡内说明。"),
    "DESIGN_DOC_MISSING": (
        "ERROR", "缺少或找不到设计文档",
        "按 finding 的字段与路径处理：字段缺失则先写/改 docs/devel/design/ 下的基线设计并打 @topic 锚标；"
        "路径失效则修正 design_doc。禁止指向 README。"),
    "DESIGN_ROUTE_DRIFT": (
        "ADVISORY", "设计文档机器路由缺失或失效",
        "在 docs/devel/index.json 的 design 子系统 `designs` 数组登记 `{file, topic, status, title}`："
        "file 为项目根相对路径，topic 须在设计正文中存在对应 @topic 锚标；旧布局没有 designs 键时保持只读兼容。"),
    "DESIGN_TOPIC_MISSING": (
        "ADVISORY", "未声明 target.design_topic",
        "为卡片补 target.design_topic，并在对应基线设计中补匹配的 <!-- @topic: X --> 锚标。"),
    "EVIDENCE_QUOTE": (
        "ERROR", "缺少人类原话 user_quote",
        "在会话中取得人类明确确认后，把原话摘入 C 卡 verification.user_quote；"
        "确认缺失时保持当前状态，不要用套话代签。"),
    "EVIDENCE_RUNID": (
        "ERROR", "run_id 为空或格式非法",
        "填真实流水号：纯数字或 local-YYYYMMDD-HH；禁止内网 URL、空值与编造。"),
    "EVIDENCE_SIGNOFF": (
        "ERROR", "缺少 signoff",
        "取得真实人工确认后补 signoff（代签人标识），不要自导自演。"),
    "GATE_CLAIM_CONTRADICTION": (
        "ERROR", "声称 gate 通过但实测有硬违规",
        "先只读复核定位并修复根因；确认无剩余阻断、证据真实且符合状态流转后，再用 "
        "--card <ID> --to <状态> --record 回写。不要只改 gate 期望值。"),
    "GATE_EXIT_NONZERO": (
        "ERROR", "终态卡未记录 gate.exit_code==0",
        "修复 finding 中的根因后，运行 scripts/adflow-verify --card <ID> --to <状态> --record "
        "记录真实结果；不要手填 gate 块。"),
    "HOTFIX_PARALLEL": (
        "ADVISORY", "其他 Hotfix 仍在补票",
        "不阻断本次针对的卡；各 Hotfix 仍须在故障恢复后 24 小时内收口，普通复核仍报 HOTFIX_OPEN。"),
    "HOTFIX_OPEN": (
        "WARN", "hotfix 卡仍未闭环",
        "保留标志，本卡可领取、交接与交还，以 updated 确认写入。故障恢复后 24 小时内补齐核验、设计回写与 CHANGELOG 并收口；"
        "逾期或 created 未记录时会阻断其他卡的领取与同步。"),
    "ID_DUPLICATE": (
        "ERROR", "卡号重复",
        "为后建事项重新取号（scripts/adflow-verify --next-id <track>），并同步索引、依赖、主题与 "
        "CHANGELOG 引用；不要用后一张卡覆盖前一张。"),
    "INDEX_FILE_DEAD": (
        "ERROR", "索引 file 路径失效",
        "把 file 改为该卡实际路径；若卡已归档，改由 docs/archive/<批次>/index.json 路由并从活跃登记移除。"),
    "INDEX_FILE_DRIFT": (
        "ERROR", "索引 file 未指向该活跃卡",
        "把索引条目的 file 改为卡片实际相对路径（docs/devel/<track>/<ID>.json）。"),
    "INDEX_FILE_INVALID": (
        "ERROR", "索引 file 路径非法",
        "file 必须是目标项目内的相对路径；批次总账条目须指向本批次目录，活跃条目须指向所属轨道。"),
    "INDEX_FILE_MISSING": (
        "ERROR", "索引条目缺少 file",
        "为索引条目补非空 file，值为卡片在项目内的相对路径。"),
    "INDEX_ID_DRIFT": (
        "ERROR", "索引键与卡片 id 不一致",
        "统一索引键与卡片 id，并同步依赖、主题与 CHANGELOG 中的卡号引用。"),
    "INDEX_MISSING": (
        "ERROR", "缺少卡片总账索引",
        "创建对应轨道的 index.json（含 cards/tasks 与 topics），并登记现有活跃卡。"),
    "INDEX_MISSING_CARD": (
        "ERROR", "卡片未登记到总账",
        "在 finding 指向的 index.json 对应轨道补登记：卡号 → {status: 当前状态, file: 卡片相对路径}。"),
    "INDEX_STATUS_DRIFT": (
        "ERROR", "索引状态与卡片不一致",
        "先确认真实状态，再把索引条目 status 同步为卡片当前状态；收口时卡片与索引同改。"),
    "INDEX_TOPIC_README": (
        "ERROR", "topics design_doc 指向 README",
        "改指基线设计文档（00-系统总体设计.md 或 01~99-*.md），并在其中补匹配的 @topic 锚标。"),
    "JSON_PARSE": (
        "ERROR", "JSON 文件无法解析",
        "按 finding 的 path 与解析位置修复 JSON（常见为逗号、引号、重复键），保留既有登记，"
        "修好后重跑原命令。"),
    "JSON_TYPE": (
        "ERROR", "JSON 字段类型不符合契约",
        "按 finding 指出的字段改为模板要求的类型（对象/数组/字符串/数字），保留其他字段后重跑。"),
    "LIGHT_SCOPE": (
        "ERROR", "轻量卡超出适用范围",
        "改动较大时请用户看过回执后确认并记录签署字段；涉及设计规则或故障抢修时取消本卡，另建标准 C 卡。"),
    "LEGACY_SCHEMA_URL": (
        "ADVISORY", "JSON 文件仍使用已废弃的外部占位 $schema URL",
        "将 $schema 替换为纯字符标识（adflow-{task,change}-{card,index}-v1）或运行升级流程自动修复，"
        "避免编辑器向外部域名发起请求。"),
    "LEGACY_TEMPLATE_EXISTS": (
        "ERROR", "仍存在旧模板副本",
        "先确认快照、规范模板自定义字段与引用已迁移，再按已授权的升级流程退役 "
        "docs/devel/{change,task}/template.json。"),
    "LEDGER_ARCHIVED_ENTRIES": (
        "ADVISORY", "现行总账仍登记归档卡",
        "按 docs/archive/README.md「现行总账瘦身」把归档登记迁入 docs/archive/<批次>/index.json；"
        "旧布局仍有效，可择机整理。"),
    "KNOWN_GAP": (
        "ADVISORY", "随验收接受的已知缺口",
        "发版说明与交接中如实写明；补测或补齐后另建卡记录，不要改写已收口的验收项。"),
    "LEDGER_DUPLICATE_KEY": (
        "ERROR", "总账内卡号重名",
        "同一卡号只保留一条登记；合并冲突时修正卡号与引用，不要两侧都留（JSON 重名键只保留最后一条）。"),
    "MILESTONE_STATUS_DRIFT": (
        "ADVISORY", "里程碑状态与成员任务不一致",
        "把里程碑状态与成员任务对齐：任务未全部完成时不要把里程碑标记为 completed。"),
    "NO_README_AS_DESIGN_DOC": (
        "ERROR", "design_doc 指向 README",
        "改指 docs/devel/design/ 下的基线设计（00-系统总体设计.md 或 01~99-*.md），并在该文档补匹配的 "
        "<!-- @topic: X -->；禁止指向任何 README。"),
    "PLACEHOLDER_DESIGN_EXISTS": (
        "ERROR", "存在禁用的占位设计文档",
        "删除 docs/devel/design/01-系统设计方案.md，用实际成立的基线设计取代。"),
    "PLACEHOLDER_UNRENDERED": (
        "ADVISORY", "模板占位符未渲染",
        "用真实项目名与初始化日期替换 MyProject/YYYY-MM-DD；正文中的格式示例保持原样。"),
    "REJECTION_NO_AUDIT": (
        "ERROR", "驳回或取消缺少审计记录",
        "驳回：在 rejections[] 补 reason（及返工动作），返工后重新取证并取得新确认。"
        "取消：用 --card <ID> --cancel 理由 --confirm-quote 原话 写入，不要手改状态。"),
    "RELEASE_BATCH_EMPTY": (
        "ADVISORY", "未找到该批次的卡片",
        "核对版本拼写；确认本批次确无卡片时在发布记录中显式说明。"),
    "RELEASE_NOT_TERMINAL": (
        "ERROR", "发布批次内存在非终态卡",
        "先收口本批次卡片（C closed / T completed），或显式延后到下一批次，再重跑 --release。"),
    "RELEASE_SCOPE_UNKNOWN": (
        "WARN", "未收口卡未填写 version",
        "为该卡补真实发布批次 version，或显式移出本批次，再重跑 --release。"),
    "RELEASE_STRANDED": (
        "ADVISORY", "终态卡所在位置与实际交付版本不符",
        "核对该卡随哪个版本交付：已发布的，按 docs/archive/README.md「补入已发布的批次」补入；"
        "未发布的，随本批次或下一批次归档。卡片 version 保持原值。"),
    "SIGNOFF_STALE": (
        "ADVISORY", "沿用驳回前的确认原话",
        "驳回后清空旧 user_quote/signoff；返工完成并取得新的人工确认后再写入。"),
    "SEAL_BROKEN": (
        "ERROR", "终态未经受管写入，或同步后内容被改动",
        "把状态恢复到同步前，按真实证据重新预检并 --sync；已同步的验收内容需更正时另建卡说明，不要手改封记。"),
    "STANDARD_ROUTE": (
        "ERROR", "docs/index.json.standards 路由不符",
        "只登记 canonical 三路径（docs/standards/{coding,change-template,task-template}.json），"
        "并确认文件存在且可解析。"),
    "STATUS_INVALID": (
        "ERROR", "状态不在该轨允许集合",
        "按轨道修正 status：change 为 draft/pending/in_progress/rejected/verified/closed/cancelled，"
        "task 为 pending/in_progress/completed/cancelled。"),
    "TAG_DUPLICATE": (
        "ADVISORY", "存在多个版本不同的初始化标签",
        "升级后只保留当前版本的 <!-- @ad-flow: initialized vX.Y.Z --> 标签，删除旧标签。"),
    "TAG_MISSING": (
        "ERROR", "缺少初始化版本标签",
        "在 AGENTS.md 首部补 <!-- @ad-flow: initialized v<当前治理版本> -->。"),
    "TASK_SIGNOFF_MISSING": (
        "ADVISORY", "completed 任务卡缺少人工确认",
        "取得人类明确确认后，把原话写入 acceptance.user_quote 并补 signoff。"),
    "TASKS_NOT_ALL_DONE": (
        "ADVISORY", "completed 任务卡仍有未完成能力单元",
        "把 tasks[].done 与真实完成情况对齐；未全部完成时不要把任务卡置为 completed。"),
    "TOOL_FILE_INVALID": (
        "ERROR", "校验器文件损坏、为空、混装或不可执行",
        "从技能包按 workflow.yaml 的 verifier-files 逐字重新复制 finding 指出的文件并恢复包装脚本执行位，"
        "再用技能包校验器对目标运行 --mode init 复核；不要手工修补单个模块。"),
    "TOOL_VERSION_DRIFT": (
        "ERROR", "校验器副本版本与治理版本不一致",
        "用技能包的 scripts/adflow_verify.py 与 scripts/adflow-verify 覆盖安装副本，使其 VERSION 与 "
        "docs/index.json.adflow_version 一致。"),
    "TOPIC_ANCHOR_MISSING": (
        "ERROR", "设计文档缺少匹配的 @topic 锚标",
        "在 finding 指出的设计文档补 <!-- @topic: <主题> -->，或修正卡内 design_topic 与实际锚标一致。"),
    "TOPIC_EMPTY": (
        "ADVISORY", "未找到该主题的登记或卡片",
        "核对主题拼写，或先在设计文档补 @topic 并在总账 topics 登记。"),
    "TRANSITION_CARD": (
        "ERROR", "目标卡不在活跃卡池",
        "确认卡号拼写正确且属于当前活跃卡池（未被归档），再重试。"),
    "TRANSITION_STATE": (
        "ERROR", "目标状态不被该轨支持",
        "按轨道选择目标状态：change 用 verified/closed，轻量 C 卡直接用 closed，task 用 completed。"),
    "UPDATE_AVAILABLE": (
        "ADVISORY", "发现更新的 ad-flow 正式版本",
        "向用户说明本地版本、最新版本和发布链接，明确确认后才对当前项目升级。"),
    "VERSION_DRIFT": (
        "ERROR", "AGENTS 标签与 index 版本不一致",
        "统一 AGENTS.md 标签与 docs/index.json.adflow_version；以 scripts/adflow_verify.py 的 VERSION 为准。"),
    "VERSION_MISSING": (
        "ERROR", "缺少 adflow_version",
        "在 docs/index.json 补 adflow_version（字符串形式的当前治理版本）。"),
    "ZERO_SEDIMENT_VIOLATION": (
        "ERROR", "todo 残留已建卡事项",
        "按 finding 的文件与行号在 now.md/future.md 核对事项，确认已建卡后物理删除该行。"),
}


# ADVISORY 不改变退出码，其中与收口依据直接相关的仍会拒绝本卡 --sync；其余只作提示。
SYNC_BLOCKERS = {
    "CARD_VERSION_DRIFT", "CHECKS_NOT_ALL_TRUE", "CLOSURE_GAP", "COMMIT_EVIDENCE_GAP",
    "DEP_CYCLE", "DEP_NOT_READY", "DESIGN_TOPIC_MISSING", "GATE_RECHECK_FAILED",
    "SIGNOFF_STALE", "TASK_SIGNOFF_MISSING", "TASKS_NOT_ALL_DONE", "TOPIC_ROUTE_MISSING",
}


def check_catalog():
    """按 code 排序输出注册表条目，供 --list-checks 与回归测试共用。"""
    return [{"code": code, "severity": CHECKS[code][0], "meaning": CHECKS[code][1],
             "hint": CHECKS[code][2], "blocks_sync": CHECKS[code][0] != "ADVISORY" or code in SYNC_BLOCKERS}
            for code in sorted(CHECKS)]


def grouped_findings(ctx, cid):
    deps = set((getattr(ctx, "all_ids", {}).get(cid) or {}).get("depends_on") or [])
    groups = {}
    for f in ctx.findings:
        scope = ("card" if cid and cid == f["card"] else
                 "dependency" if f["card"] in deps else "global")
        key = (scope, f["code"], f["sev"])
        group = groups.setdefault(key, dict(f, scope=scope, count=0))
        group["count"] += 1
    return list(groups.values())


# ---- 报告 ----
def summarize(ctx):
    errs = [f for f in ctx.findings if f["sev"] == "ERROR"]
    warns = [f for f in ctx.findings if f["sev"] == "WARN"]
    code = 4 if errs else (6 if warns else 0)
    return errs, warns, code


def code_counts(findings):
    """按诊断码汇总最终 findings 的级别计数；供 --json summary.codes 使用。"""
    out = {}
    for f in findings:
        bucket = out.setdefault(f["code"], {})
        bucket[f["sev"]] = bucket.get(f["sev"], 0) + 1
    return {code: dict(sorted(out[code].items())) for code in sorted(out)}


def report(ctx, mode, as_json, warn_only, release=None, payload=None):
    """payload=(JSON 字段, 文本, 提示)：回执与路由查询在文本模式只输出文本本身，便于原样转交或取用。"""
    errs, warns, code = summarize(ctx)
    if warn_only:
        for f in ctx.findings:
            if f["sev"] == "ERROR":
                f["sev"] = "WARN"
        errs, warns, code = summarize(ctx)
    advisories = [f for f in ctx.findings if f["sev"] == "ADVISORY"]
    if as_json:
        out = {"tool": "adflow-verify", "version": VERSION, "mode": mode,
               "target": str(ctx.root), "exit_code": code,
               "summary": {"errors": len(errs), "warnings": len(warns),
                           "advisories": len(advisories), "codes": code_counts(ctx.findings)},
               "findings": ctx.findings}
        if release:
            out["release"] = release
            out["members"] = ctx.release_members
            out["version_conflicts"] = ctx.release_conflicts
            if getattr(ctx, "release_uncarded", None):
                out["uncarded_commits"] = ctx.release_uncarded
        if payload:
            out.update(payload[0])
        if getattr(ctx, "compact", False):
            out["findings"] = grouped_findings(ctx, ctx.focus)
        print(json.dumps(out, ensure_ascii=False, indent=None if getattr(ctx, "compact", False) else 2))
    elif payload:
        # 问题明细用 --json 查看；回执自带复核退出码，查询结果另在 stderr 提示非零复核。
        print(payload[1])
        for note in payload[2]:
            print("adflow-verify: " + note, file=sys.stderr)
        if code and "receipt" not in payload[0]:
            print("adflow-verify: 普通复核 Exit %d，问题明细见 --json" % code, file=sys.stderr)
    else:
        print("adflow-verify v%s  mode=%s%s  target=%s"
              % (VERSION, mode, "  release=%s" % release if release else "", ctx.root))
        for f in ctx.findings:
            loc = f["path"] if f["card"] in (None, "-") else "%s [%s]" % (f["path"], f["card"])
            print("  [%s] %-24s %s: %s" % (f["sev"], f["code"], loc, f["msg"]))
            if f.get("hint"):
                print("      ↳ 修复: %s" % f["hint"])
        print("summary: %d error(s), %d warning(s), %d advisory item(s)" %
              (len(errs), len(warns), len(advisories)))
        print("exit code: %d" % code)
    return code

