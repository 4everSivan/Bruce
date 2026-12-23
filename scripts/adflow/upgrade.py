"""从官方正式发布比对受管文件。先在项目外校验和合并，再快照、写入并复核。"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
import uuid
import zlib

from .core import (BASE_FILES, JOURNAL, LEGACY_SCHEMA_MAP, STANDARD_FILES, TAG_COMMENT_RE, TOOL_VERSION_RE, encoded)
from .maintenance import MARKER, NETWORK_ERRORS, REPO, confirmed, release, request, safe_path, version
from .ops import file_hash, put_file, writer

AGENTS = "AGENTS.md"
INDEX = "docs/index.json"
ENTRY = "scripts/adflow_verify.py"
WRAPPER = "scripts/adflow-verify"
PACKAGE = "scripts/adflow/__init__.py"
READMES = {name for name in BASE_FILES if name.endswith("/README.md")}
TEMPLATES = {STANDARD_FILES["task_template"], STANDARD_FILES["change_template"]}
MAX_BYTES = 32 * 1024 * 1024
MAX_FILES = 4096


def unpack(archive, dest):
    """不调用 extractall。两个源码模板链接只校验，不在磁盘重建。"""
    seen, total, prefix = set(), 0, None
    with tarfile.open(str(archive), mode="r:gz") as stream:
        for member in stream:
            parts = member.name.split("/")
            total += member.size
            if (any(p in ("", ".", "..") or "\\" in p or ":" in p for p in parts)
                    or parts[0] != (prefix or parts[0]) or member.name in seen
                    or len(seen) >= MAX_FILES or member.size < 0 or total > MAX_BYTES):
                raise ValueError("发布包路径、大小或数量异常")
            seen.add(member.name)
            prefix = parts[0]
            rel = "/".join(parts[1:])
            if member.isdir():
                continue
            if (member.issym() and rel in TEMPLATES
                    and member.linkname == "../../templates/" + rel + ".tpl"):
                continue
            if not member.isfile() or not rel or member.issparse():
                raise ValueError("拒绝发布包链接或特殊成员 " + rel)
            if rel != "workflow.yaml" and not rel.startswith(("templates/", "scripts/")):
                continue
            path = dest / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            with stream.extractfile(member) as src, path.open("xb") as target:
                target.write(src.read())
            path.chmod(0o755 if member.mode & 0o111 else 0o644)


def manifest(text, name):
    pattern = r"(?ms)^ +# @adflow:manifest-begin %s\n(.*?)^ +# @adflow:manifest-end %s$" % (name, name)
    hits = re.findall(pattern, text)
    if len(hits) != 1:
        raise ValueError("发布清单缺失或重复 " + name)
    return json.loads(hits[0])


def is_skill_package(root):
    """ad-flow 技能包自身：workflow.yaml 带升级清单。其他技能项目也可能有同名文件，不能只看文件名。"""
    path = root / "workflow.yaml"
    return path.is_file() and b"@adflow:manifest-begin upgrade-targets" in path.read_bytes()


def legacy_sources(folder, number, new_folder, new):
    """v1.10 之前的发布包没有完整升级清单，但模板位置未变：按新版映射逐项定位旧模板，作为合并基准。"""
    workflow = (folder / "workflow.yaml").read_text(encoding="utf-8")
    if re.findall(r'^version: "([^"]+)"$', workflow, re.M) != [number]:
        raise ValueError("workflow.yaml 与发布版本不符")
    found = {rel: folder / path.relative_to(new_folder) for rel, path in new.items()}
    found = {rel: path for rel, path in found.items() if path.is_file()}
    missing = [rel for rel in new if rel not in found and not rel.startswith("scripts/adflow/")]
    if missing:
        raise ValueError("旧版缺少合并基准 " + missing[0])
    if TOOL_VERSION_RE.findall(found[ENTRY].read_text(encoding="utf-8")) != [number]:
        raise ValueError("校验器版本不匹配 " + ENTRY)
    return found


def sources(folder, number):
    workflow = (folder / "workflow.yaml").read_text(encoding="utf-8")
    if re.findall(r'^version: "([^"]+)"$', workflow, re.M) != [number]:
        raise ValueError("workflow.yaml 与发布版本不符")
    tools = set(manifest(workflow, "verifier-files"))
    if (not {ENTRY, WRAPPER} <= tools or
            any(p not in (ENTRY, WRAPPER) and not re.fullmatch(r"scripts/adflow/[a-z_][a-z0-9_]*\.py", p)
                for p in tools)):
        raise ValueError("非法校验器清单")
    mapped = {AGENTS: manifest(workflow, "upgrade-agents")}
    for row in manifest(workflow, "install-readmes"):
        mapped[row["readme"].replace("${target_dir}/", "")] = row["template"]
    if set(mapped) != READMES | {AGENTS} or set(manifest(workflow, "upgrade-readmes")) != READMES:
        raise ValueError("README 升级清单不一致")
    targets = manifest(workflow, "upgrade-targets")
    if (len(targets) != len(tools) + len(STANDARD_FILES)
            or {r["dest"] for r in targets} != tools | set(STANDARD_FILES.values())):
        raise ValueError("升级清单与受管文件不一致")
    for row in targets:
        mapped[row["dest"]] = row["template"]
    for rel, source in mapped.items():
        if rel in tools:
            if source != rel:
                raise ValueError("校验器来源异常 " + rel)
        elif not source.startswith("templates/") or not source.endswith(".tpl") or ".." in Path(source).parts:
            raise ValueError("模板来源异常 " + rel)
        path = folder / source
        if not path.is_file() or not path.stat().st_size:
            raise ValueError("缺少受管源 " + rel)
        if rel in (ENTRY, PACKAGE) and TOOL_VERSION_RE.findall(path.read_text(encoding="utf-8")) != [number]:
            raise ValueError("校验器版本不匹配 " + rel)
        if rel == WRAPPER and not os.access(str(path), os.X_OK):
            raise ValueError("包装脚本不可执行")
        mapped[rel] = path
    return mapped


def base_sources(folder, number, new):
    """旧版合并基准；新版来源只用来确定相对位置。"""
    if version(number) >= (1, 10, 0):
        return sources(folder, number)
    return legacy_sources(folder, number, new[WRAPPER].parents[1], new)


def fetch(tmp, number, like=None):
    info = release(REPO, "tags/v" + number)
    dest = tmp / number
    archive = tmp / (number + ".tar.gz")
    with request(info["tarball_url"], 15) as response, archive.open("xb") as out:
        while True:
            chunk = response.read(131072)
            if not chunk:
                break
            if out.tell() + len(chunk) > MAX_BYTES:
                raise ValueError("发布包超出下载限制")
            out.write(chunk)
    unpack(archive, dest)
    return base_sources(dest, number, like) if like else sources(dest, number)


def unique(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("拒绝合并含重复键的 JSON")
    return obj


def merge_fields(base, local, new, rel):
    """字典按键合并，自定义值与新默认值同时变化时报告冲突。"""
    if (isinstance(local, dict) and isinstance(new, dict)
            and local.get("$schema") in LEGACY_SCHEMA_MAP
            and new.get("$schema") == LEGACY_SCHEMA_MAP[local["$schema"]]):
        local = dict(local)
        local["$schema"] = new["$schema"]
    if rel.endswith(".$schema") and local in LEGACY_SCHEMA_MAP and new == LEGACY_SCHEMA_MAP[local]:
        return new
    if local == base:
        return new
    if new == base or local == new:
        return local
    if all(isinstance(v, dict) for v in (local, base, new)):
        absent = object()
        merged = {}
        for key in dict.fromkeys(list(new) + list(local) + list(base)):
            value = merge_fields(base.get(key, absent), local.get(key, absent),
                                 new.get(key, absent), rel + "." + key)
            if value is not absent:
                merged[key] = value
        return merged
    raise ValueError("模板自定义字段冲突 " + rel)


def split_tail(base, local):
    """分离项目在文末追加的内容。它紧邻末段，直接三方合并会把末段的正常更新判为冲突。

    以 base 的末行定位；末行被项目改写或不唯一时不分离，照常比较整份文件。
    """
    last = base.rstrip().rsplit(b"\n", 1)[-1]
    lines = local.split(b"\n")
    if not last or lines.count(last) != 1:
        return local, b""
    at = lines.index(last) + 1
    tail = b"\n".join(lines[at:])
    return (b"\n".join(lines[:at]) + b"\n", tail) if tail.strip() else (local, b"")


def merge_document(tmp, rel, base, local, new):
    if base == new or local == new:
        return local
    if local == base:
        return new
    if rel in TEMPLATES:
        values = [json.loads(data, object_pairs_hook=unique) for data in (base, local, new)]
        return encoded(merge_fields(*values, rel)).encode()
    local, tail = split_tail(base, local)
    # git merge-file 只读三份临时输入，冲突标记永不写入项目。
    inputs = []
    for name, data in (("local", local), ("base", base), ("new", new)):
        (tmp / name).write_bytes(data)
        inputs.append(name)
    result = subprocess.run(["git", "merge-file", "-p"] + inputs, cwd=str(tmp), capture_output=True)
    if result.returncode:
        ours = result.stdout.partition(b"<<<<<<< ")[2].split(b"\n")[1:2]
        raise ValueError("项目规则或正文无法安全合并 %s，冲突始于：%s。新版也改了这一段：先按新版改写，项目内容移到文末自有章节，再重试"
                         % (rel, ours[0].decode("utf-8", "replace").strip()[:60] if ours else "未知"))
    return result.stdout.rstrip(b"\n") + b"\n" + tail if tail else result.stdout


def read_target(root, rel):
    path = safe_path(root, rel)
    if not path.exists():
        return None
    if not path.is_file() or path.stat().st_nlink != 1:
        raise ValueError("受管文件路径异常 " + rel)
    return path.read_bytes()


def schema_repair_candidates(root):
    """收集升级期间需要检查旧外部占位 $schema URL 的受管/治理 JSON 路径。"""
    candidates = []
    for rel in (STANDARD_FILES["task_template"], STANDARD_FILES["change_template"],
                "docs/devel/task/index.json", "docs/devel/change/index.json"):
        candidates.append(rel)
    for track in ("task", "change"):
        folder = root / "docs" / "devel" / track
        if folder.is_dir():
            for path in sorted(folder.glob("*.json")):
                if path.name != "index.json" and not path.is_symlink():
                    candidates.append("docs/devel/%s/%s" % (track, path.name))
    archive = root / "docs" / "archive"
    if archive.is_dir():
        for path in sorted(archive.rglob("*.json")):
            if path.is_symlink():
                continue
            rel = path.relative_to(root).as_posix()
            parts = path.relative_to(root).parts
            if len(parts) >= 5 and path.parent.name in ("task", "change") and path.name != "index.json":
                candidates.append(rel)
    return list(dict.fromkeys(candidates))


def plan_schema_repairs(root, before, changes):
    """检测并仅原地修复旧版外部占位 $schema URL，不改动其他任何字段。"""
    repaired = []
    for rel in schema_repair_candidates(root):
        if rel in changes:
            raw = changes[rel]
            original = before.get(rel)
        else:
            raw = read_target(root, rel)
            original = raw
        if raw is None:
            continue
        try:
            obj = json.loads(raw, object_pairs_hook=unique)
        except (ValueError, UnicodeDecodeError):
            continue
        if not isinstance(obj, dict):
            continue
        old_val = obj.get("$schema")
        if old_val in LEGACY_SCHEMA_MAP:
            target = LEGACY_SCHEMA_MAP[old_val]
            obj["$schema"] = target
            if rel not in before:
                before[rel] = original
            changes[rel] = encoded(obj).encode()
            repaired.append({"path": rel, "from": old_val, "to": target})
    return repaired


def plan_upgrade(root, tmp, index, old, new, number):
    before, changes = {}, {}
    if old.keys() - new.keys():
        raise ValueError("新版退役了受管路径，需核对迁移方案")

    def render(data):
        lines = data.replace(b"MyProject", index["project"].encode()).splitlines(keepends=True)
        for i, line in enumerate(lines[:5]):
            if line.startswith(b"> **created**"):
                lines[i] = line.replace(b"YYYY-MM-DD", index["created"].encode())
        return b"".join(lines)

    for rel, source in new.items():
        current = before[rel] = read_target(root, rel)
        if current is None and rel in old:
            raise ValueError("缺少受管文件，请先按技能核对旧布局 " + rel)
        if rel == STANDARD_FILES["coding"]:
            continue
        previous = old[rel].read_bytes() if rel in old else None
        incoming = source.read_bytes()
        if rel.startswith("scripts/"):
            if current != previous and current != incoming:
                raise ValueError("检测到本地校验器改动，保留原件 %s。确认这些改动可以放弃后，用 v%s 的同名文件还原再重试"
                                 % (rel, index["adflow_version"]))
            merged = incoming
        else:
            merged = merge_document(tmp, rel, render(previous), current, render(incoming))
        if merged != current:
            changes[rel] = merged
    if TAG_COMMENT_RE.findall(changes.get(AGENTS, before[AGENTS]).decode()) != [number]:
        raise ValueError("新版项目标记不一致")
    before[INDEX] = read_target(root, INDEX)
    if json.loads(before[INDEX], object_pairs_hook=unique) != index:
        raise ValueError("升级准备期间索引发生变化")
    standards = index.setdefault("standards", {})
    for key, value in STANDARD_FILES.items():
        if standards.setdefault(key, value) != value:
            raise ValueError("自定义规范路径冲突 " + key)
    index["adflow_version"] = number
    changes[INDEX] = encoded(index).encode()
    repaired = plan_schema_repairs(root, before, changes)
    return before, changes, repaired


def backup(root, before, result):
    """忽略规则先于快照，快照不复用，不参与回滚写入。"""
    def git(*args):
        return subprocess.run(["git", *args], cwd=str(root), capture_output=True)

    is_git = git("rev-parse", "--is-inside-work-tree").stdout.strip() == b"true"
    if (root / ".git").exists() and not is_git:
        raise ValueError("无法核对目标 Git 工作树")
    name = "_adflow_backup/upgrade_snapshot/" + uuid.uuid4().hex
    directory = safe_path(root, name)
    probes = ("_adflow_backup/README.md", name + "/scripts/adflow_verify.py")

    def ignored():
        return all(git("check-ignore", "--no-index", path).returncode == 0 for path in probes)

    original = read_target(root, ".gitignore")
    raw = original or b""
    if not (ignored() if is_git else raw.rstrip().splitlines()[-1:] == [b"/_adflow_backup/"]):
        suffix = b"\n" if raw and not raw.endswith(b"\n") else b""
        put_file(root / ".gitignore", raw + suffix + b"/_adflow_backup/\n", file_hash(original))
    if is_git:
        tracked = git("ls-files", "--", "_adflow_backup/")
        if tracked.returncode or not ignored():
            raise ValueError("备份忽略规则未生效或无法核对已跟踪文件")
        result["tracked_backup"] = tracked.stdout.decode(errors="replace").splitlines()
    directory.mkdir(mode=0o700, parents=True)
    result["snapshot"] = name
    for rel, data in before.items():
        if data is not None:
            saved = directory / rel
            saved.parent.mkdir(parents=True, exist_ok=True)
            with saved.open("xb") as stream:
                stream.write(data)
            saved.chmod((root / rel).stat().st_mode & 0o777)
    result["new_files"] = [k for k, v in before.items() if v is None]


def verify(root, new, result):
    installed = [str(root / WRAPPER)]
    external = [sys.executable, "-I", "-B", str(new[ENTRY]), str(root)]
    for label, command in (("init", installed + ["--mode", "init"]),
                           ("source_init", external + ["--mode", "init"]), ("process", installed)):
        run = subprocess.run(command + ["--json"], cwd=str(root), capture_output=True,
                             env=dict(os.environ, ADFLOW_NO_UPDATE_CHECK="1", PYTHONDONTWRITEBYTECODE="1"),
                             timeout=120)
        if not run.stdout:
            raise ValueError("升级复核无法运行 " + label)
        report = json.loads(run.stdout)
        result[label] = dict(exit_code=run.returncode, findings=report["findings"])
        if run.returncode != 0 and (label != "process" or run.returncode not in (4, 6)):
            raise ValueError("升级复核失败 " + label)


def apply_upgrade(root, new, before, changes, result):
    """U1–U6。提交版本锚点前完成其他写入，失败时只撤回本轮且内容未变的文件。"""
    if any(read_target(root, rel) != data for rel, data in before.items()):
        raise ValueError("计划生成后目标已变化")
    backup(root, before, result)
    written, modes, created = [], {}, []
    try:
        for rel in sorted(changes, key=lambda item: (item in (AGENTS, INDEX), item == INDEX)):
            path = safe_path(root, rel)
            if not path.parent.exists():
                path.parent.mkdir()
                created.append(path.parent)
            modes[rel] = path.stat().st_mode & 0o777 if before[rel] is not None else 0o644
            put_file(path, changes[rel], file_hash(before[rel]))
            written.append(rel)
            path.chmod((new[rel].stat().st_mode & 0o755) if rel.startswith("scripts/") else modes[rel])
        verify(root, new, result)
    except BaseException:
        conflicts = []
        for rel in reversed(written):
            try:
                path = safe_path(root, rel)
                if read_target(root, rel) != changes[rel]:
                    conflicts.append(rel)
                elif before[rel] is None:
                    path.unlink()
                else:
                    put_file(path, before[rel], file_hash(changes[rel]))
                    path.chmod(modes[rel])
            except (OSError, ValueError):
                conflicts.append(rel)
        for directory in reversed(created):
            try:
                directory.rmdir()
            except OSError:
                conflicts.append(str(directory))
        result["rollback_conflicts"] = conflicts
        raise
    result.update(updated=written, applied=True)


def upgrade(ctx, target, quote, result):
    root = ctx.root
    result["applied"] = False
    if not confirmed(quote, "upgrade"):
        raise ValueError("升级前须取得用户明确确认并传入原话")
    version(target)
    number = target.lstrip("v")
    tmp_root = Path(tempfile.gettempdir()).resolve()
    if root == tmp_root or root in tmp_root.parents:
        raise ValueError("暂存位置必须在项目之外")
    try:
        with writer(root):
            if (root / JOURNAL).exists() or (root / JOURNAL).is_symlink():
                raise ValueError("存在未完成的受管写入")
            if is_skill_package(root):
                raise ValueError("拒绝原地修改技能包")
            if any(safe_path(root, rel).exists() for rel in
                   ("docs/devel/change/template.json", "docs/devel/task/template.json",
                    "docs/devel/coding-standards.json")):
                raise ValueError("检测到旧模板或规范，请先按技能保留式流程核对迁移")
            index = json.loads(read_target(root, INDEX) or b"{}", object_pairs_hook=unique)
            current = index["adflow_version"]
            if version(current) >= version(number):
                raise ValueError("仅允许升级到更高版本")
            if TAG_COMMENT_RE.findall((read_target(root, AGENTS) or b"").decode()) != [current]:
                raise ValueError("当前项目版本锚点不一致")
            if not all(isinstance(index.get(k), str) and index[k].strip() for k in ("project", "created")):
                raise ValueError("项目名称或初始化日期缺失")
            result.update(previous=current, requested=number)
            with tempfile.TemporaryDirectory(prefix="adflow-upgrade-", dir=str(tmp_root)) as name:
                tmp = Path(name)
                with writer(tmp):
                    (tmp / MARKER).write_bytes(str(root).encode())
                    new = fetch(tmp, number)
                    old = fetch(tmp, current, like=new)
                    before, changes, repaired = plan_upgrade(root, tmp, index, old, new, number)
                    result["schema_repaired"] = repaired
                    apply_upgrade(root, new, before, changes, result)
            # 已有流程发现需如实报告，绝不为通过复核而重写任何卡片。
            for item in result["process"]["findings"]:
                ctx.add(item["sev"], item["code"], item.get("card"), item["path"], item["msg"], item.get("hint"))
    except NETWORK_ERRORS + (KeyError, AttributeError, TypeError, EOFError, tarfile.TarError, zlib.error,
                             subprocess.SubprocessError) as exc:
        raise ValueError("升级未通过: %s" % exc) from exc
