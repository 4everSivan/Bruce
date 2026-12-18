"""稳定版探测、项目外缓存，以及显式清理。普通检查绝不下载源码。"""
from contextlib import contextmanager, ExitStack
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import ssl
import stat
import sys
import tempfile
import time
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import build_opener, HTTPRedirectHandler, HTTPSHandler, Request

from . import VERSION
from .core import CANNED_QUOTES, JOURNAL, TOOL_FILES, digest
from .ops import writer

REPO = "4everSivan/ad-flow"
SCHEMA = "adflow-update-cache-v1"
CACHE_KEYS = {"schema", "repo", "checked_at", "last_status", "last_error",
              "latest_version", "tag", "release_url", "tarball_url", "etag"}
DAY = 86400
PROBE_TIMEOUT = 3
PROTECTED = {"backup": "_adflow_backup", "local": "local"}
MARKER = ".adflow-owner"
NETWORK_ERRORS = (OSError, ValueError, http.client.HTTPException, RecursionError)


def version(value):
    if not isinstance(value, str) or not re.fullmatch(r"v?(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}", value):
        raise ValueError("需要稳定版本号 vX.Y.Z")
    return tuple(map(int, value.lstrip("v").split(".")))


def trusted(url):
    parts = urlsplit(url)
    if parts.scheme != "https" or parts.netloc not in ("github.com", "api.github.com", "codeload.github.com"):
        raise ValueError("拒绝非 GitHub HTTPS 来源")
    return url


class GitHubRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return super().redirect_request(req, fp, code, msg, headers, trusted(newurl))


def request(url, timeout, etag=None):
    headers = {"User-Agent": "ad-flow/" + VERSION}
    if etag:
        headers["If-None-Match"] = etag
    handlers = [GitHubRedirect()]
    if sys.platform == "darwin" and not {"SSL_CERT_FILE", "SSL_CERT_DIR"}.intersection(os.environ):
        # 部分 python.org 安装未配置 OpenSSL 默认信任库，保留主机名和证书验证。
        paths = ssl.get_default_verify_paths()
        if not paths.cafile and not paths.capath and Path("/etc/ssl/cert.pem").is_file():
            handlers.append(HTTPSHandler(context=ssl.create_default_context(cafile="/etc/ssl/cert.pem")))
    return build_opener(*handlers).open(Request(trusted(url), headers=headers), timeout=timeout)


def release(repo, ref="latest", etag=None):
    """只从已核对的仓库和标签构建链接，拒绝使用响应中提供的任意下载地址。"""
    url = "https://api.github.com/repos/%s/releases/%s" % (repo, ref)
    try:
        with request(url, 3, etag) as response:
            body = response.read(1024 * 1024 + 1)
            if len(body) > 1024 * 1024:
                raise ValueError("发布元数据过大")
            data = json.loads(body)
            token = response.headers.get("ETag")
    except HTTPError as exc:
        if exc.fp is not None:
            exc.close()
        if exc.code == 304 and etag:
            return None
        raise
    if not isinstance(data, dict) or data.get("draft") is not False or data.get("prerelease") is not False:
        raise ValueError("未取得正式发布")
    tag = data.get("tag_name")
    version(tag)
    if ref != "latest" and ref != "tags/" + tag:
        raise ValueError("发布标签不匹配")
    return dict(tag=tag, latest_version=tag.lstrip("v"), etag=token,
                release_url="https://github.com/%s/releases/tag/%s" % (repo, tag),
                tarball_url="https://api.github.com/repos/%s/tarball/%s" % (repo, tag))


def cache_dir(root):
    key = "LOCALAPPDATA" if os.name == "nt" else "XDG_CACHE_HOME"
    base = Path(os.environ.get(key) or Path.home() / ".cache")
    folder = base / "ad-flow"
    resolved = folder.resolve()
    if not base.is_absolute() or folder.is_symlink() or root == resolved or root in resolved.parents:
        raise ValueError("用户缓存必须独立于目标项目")
    return resolved


@contextmanager
def cache_lock(folder):
    if os.name != "nt":
        with writer(folder):
            yield
        return
    # 版本检查也支持 Windows。受保护的项目写入仍使用现有 POSIX 协作锁。
    import msvcrt
    with (folder / ".check.lock").open("a+b") as lock:
        lock.seek(0)
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        yield


def probe(repo, etag):
    """socket 超时不能约束 DNS 和多次重定向。限时等待，仅调用者持锁并写入缓存。"""
    from queue import Empty, Queue
    from threading import Thread
    replies = Queue()

    def query():
        try:
            replies.put(release(repo, etag=etag))
        except Exception as exc:
            replies.put(exc)

    Thread(target=query, daemon=True).start()
    try:
        response = replies.get(timeout=PROBE_TIMEOUT)
    except Empty:
        raise TimeoutError("版本检查超时")
    if isinstance(response, Exception):
        raise response
    return response


def read_cache(path, repo):
    try:
        if path.is_symlink() or not path.is_file() or path.stat().st_size > 16384:
            return {}
        data = json.loads(path.read_bytes())
        if (not isinstance(data, dict) or set(data) - CACHE_KEYS or data.get("schema") != SCHEMA
                or data.get("repo") != repo or not isinstance(data.get("last_error") or "", str)
                or type(data.get("checked_at")) is not int or data.get("last_status") not in ("ok", "error")):
            return {}
        if data.get("tag") is not None:
            tag = data["tag"]
            version(tag)
            if (data.get("latest_version") != tag.lstrip("v")
                    or data.get("release_url") != "https://github.com/%s/releases/tag/%s" % (repo, tag)
                    or data.get("tarball_url") != "https://api.github.com/repos/%s/tarball/%s" % (repo, tag)):
                return {}
        elif data.get("last_status") != "error" or data.get("latest_version") or data.get("etag"):
            return {}
        if not re.fullmatch(r'[\x20-\x7e]{0,512}', str(data.get("etag") or "")):
            return {}
        return data
    except (ValueError, OSError, RecursionError):
        return {}


def save_cache(path, data):
    temp = tempfile.NamedTemporaryFile(dir=str(path.parent), prefix=".update-check-", delete=False)
    try:
        with temp:
            temp.write(json.dumps(data).encode())
        os.replace(temp.name, str(path))
    finally:
        if os.path.exists(temp.name):
            os.unlink(temp.name)


def check_update(root, force=False):
    repo = os.environ.get("ADFLOW_UPDATE_REPO", REPO)
    result = dict(current_version=VERSION, repo=repo, available=False, cached=False)
    if os.environ.get("ADFLOW_NO_UPDATE_CHECK") == "1":
        return dict(result, disabled=True)
    if not re.fullmatch(r"[A-Za-z0-9_-]+/[A-Za-z0-9_-][A-Za-z0-9_.-]*", repo):
        return dict(result, error="无效的 GitHub 仓库名")
    try:
        folder = cache_dir(root)
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        path = folder / "update-check.json"
        with cache_lock(folder):
            if path.is_symlink():
                raise ValueError("拒绝写入缓存链接")
            data = read_cache(path, repo)
            now = int(time.time())
            if not force and data and 0 <= now - data["checked_at"] < DAY:
                result["cached"] = True
            else:
                try:
                    latest = probe(repo, str(data.get("etag") or ""))
                    if latest:
                        data = latest
                    data.update(last_status="ok", last_error=None)
                except NETWORK_ERRORS as exc:
                    data.update(last_status="error", last_error=str(exc)[:250])
                data.update(schema=SCHEMA, repo=repo, checked_at=now)
                save_cache(path, data)
            result.update(data)
            if data.get("last_status") == "error":
                result["error"] = data.get("last_error") or "上次检查失败"
            elif data.get("tag"):
                result["available"] = version(data["tag"]) > version(VERSION)
    except (OSError, ValueError, RuntimeError) as exc:
        result["error"] = str(exc)
    return result


def update_notice(ctx, force=False):
    data = check_update(ctx.root, force)
    if data["available"]:
        ctx.advisory("UPDATE_AVAILABLE", None, "-", "当前 v%s，可用 %s：%s" %
                     (VERSION, data["tag"], data["release_url"]))
    return data


def confirmed(quote, action):
    text = (quote or "").strip().lower()
    intent = r"清理|删除|清空|\b(?:delete|clean|remove)\b" if action == "clean" else r"升级|更新|\b(?:upgrade|update)\b"
    return bool(text and text not in CANNED_QUOTES and len(text) >= 4
                and re.search(r"确认|同意|批准|允许|\b(?:confirm|approve|proceed)\b|" + intent, text)
                and not re.search(r"不要|拒绝|取消|不同意|不确认|暂不|禁止|别删|不允许|不删|不升级|原话|[?？]"
                                  r"|\b(?:no|not|cancel|don't|never)\b", text))


def safe_path(root, rel):
    """只接受目标内的普通路径。包括不存在的末端，以及断开的符号链接。"""
    if Path(rel).is_absolute() or ".." in Path(rel).parts:
        raise ValueError("路径越界 " + rel)
    path = root
    for part in Path(rel).parts:
        path = path / part
        if path.is_symlink() or path.is_mount():
            raise ValueError("拒绝链接或挂载点 " + str(path))
    return path


def cache_candidates(root, locks):
    """仅枚举具有明确归属的缓存，目录锁与下载和检查共用。"""
    folder = cache_dir(root)
    if folder.is_dir():
        locks.enter_context(cache_lock(folder))
        for item in sorted(folder.iterdir()):
            if item.name == "update-check.json" or re.fullmatch(r"\.update-check-[a-z0-9_]{8}", item.name):
                if item.is_symlink() or not item.is_file():
                    raise ValueError("缓存路径异常 " + str(item))
                yield item
    for rel in TOOL_FILES:
        if not rel.endswith(".py"):
            continue
        script = safe_path(root, rel)
        if not script.is_file():
            continue
        pool = safe_path(root, str(Path(rel).parent / "__pycache__"))
        if pool.is_dir():
            for item in sorted(pool.glob(script.stem + ".*.pyc")):
                if re.fullmatch(re.escape(script.stem) + r"\.(?:cpython|pypy)-\d+(?:\.opt-\d+)?\.pyc", item.name):
                    if item.is_symlink() or not item.is_file():
                        raise ValueError("字节码路径异常 " + str(item))
                    yield item
    tmp = Path(tempfile.gettempdir()).resolve()
    if tmp == root or root in tmp.parents:
        return
    for item in sorted(tmp.glob("adflow-upgrade-*")):
        if (item.is_symlink() or not item.is_dir() or item.is_mount()
                or not re.fullmatch(r"adflow-upgrade-[a-z0-9_]{8}", item.name)):
            continue
        try:
            info = item.stat()
            if info.st_uid != os.getuid() or info.st_mode & 0o077:
                continue
            locks.enter_context(writer(item))
            marker = item / MARKER
            if (not marker.is_symlink() and marker.is_file() and marker.stat().st_size < 4096
                    and marker.read_bytes() == str(root).encode()):
                yield item
        except (OSError, ValueError):
            continue


def fingerprint(path):
    meta = path.lstat()
    row = {"path": str(path), "device": meta.st_dev, "inode": meta.st_ino}
    if stat.S_ISDIR(meta.st_mode) and not path.is_mount():
        return dict(row, kind="dir", size=0)
    if not stat.S_ISREG(meta.st_mode) or meta.st_nlink != 1:
        raise ValueError("拒绝链接、特殊文件或挂载点 " + str(path))
    hasher = hashlib.sha256()
    with os.fdopen(os.open(str(path), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as src:
        for chunk in iter(lambda: src.read(131072), b""):
            hasher.update(chunk)
    return dict(row, kind="file", size=meta.st_size, sha256=hasher.hexdigest())


def inventory(path):
    row = fingerprint(path)
    if row["kind"] == "dir":
        for child in sorted(path.iterdir()):
            yield from inventory(child)
    yield row


def remove_entry(row):
    """逐级打开无链接目录，用父目录描述符定位，不递归删除盘点以外的文件。"""
    path = Path(row["path"])
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open(path.anchor, flags)
    try:
        for part in path.parts[1:-1]:
            child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        meta = os.stat(path.name, dir_fd=fd, follow_symlinks=False)
        if (meta.st_dev, meta.st_ino) != (row["device"], row["inode"]) or fingerprint(path) != row:
            raise ValueError("清单项已变化 " + str(path))
        operation = os.rmdir if row["kind"] == "dir" else os.unlink
        operation(path.name, dir_fd=fd)
    finally:
        os.close(fd)


def clean(root, args, result):
    targets = sorted({part.strip() for group in args.target or ["cache"] for part in group.split(",")})
    protected = [PROTECTED[k] for k in targets if k in PROTECTED]
    if protected:
        agents = safe_path(root, "AGENTS.md")
        index = safe_path(root, "docs/index.json")
        metadata = json.loads(index.read_bytes()) if index.is_file() else None
        if (not agents.is_file() or not isinstance(metadata, dict)
                or "@ad-flow: initialized" not in agents.read_text(encoding="utf-8")
                or not metadata.get("adflow_version")):
            raise ValueError("受保护目录仅允许在已初始化项目内盘点")
    with ExitStack() as locks:
        locks.enter_context(writer(root))
        if (root / JOURNAL).exists() or (root / JOURNAL).is_symlink():
            raise ValueError("存在中断写入，先核对恢复清单")
        paths = [safe_path(root, name) for name in protected]
        if "cache" in targets:
            paths.extend(cache_candidates(root, locks))
        def collect():
            entries = []
            for path in paths:
                if path.is_symlink():
                    raise ValueError("拒绝链接 " + str(path))
                if path.exists():
                    if path.name in protected and not path.is_dir():
                        raise ValueError("受保护目标不是目录")
                    entries.extend(inventory(path))
            if "cache" in targets:
                folder = cache_dir(root)
                if folder.is_dir() and all(item in paths for item in folder.iterdir()):
                    # 仅尝试 rmdir，后出现的未知文件不纳入清单。
                    entries.append(fingerprint(folder))
            return entries

        rows = collect()
        plan = digest([str(root), targets, rows])
        result.update(targets=targets, plan_id=plan, entries=rows, files=sum(r["kind"] == "file" for r in rows),
                      bytes=sum(r["size"] for r in rows), removed=[])
        if args.plan:
            return
        if protected and not args.apply:
            raise ValueError("请先用 --plan 展示完整清单，用户确认后再 --apply PLAN_ID")
        if args.apply and args.apply != plan:
            raise ValueError("计划或目录内容已变，请重新预览")
        if protected:
            if not args.confirm_quote and sys.stdin.isatty():
                phrase = " ".join(protected)
                print(json.dumps(result, ensure_ascii=False), file=sys.stderr)
                print("确认删除请输入 " + phrase, file=sys.stderr)
                if sys.stdin.readline().strip() != phrase:
                    raise ValueError("确认不匹配")
            elif not confirmed(args.confirm_quote, "clean"):
                raise ValueError("缺少明确的删除确认原话")
        # 确认期间可能有非协作写入。第二次完整盘点通过后才开始删除。
        if rows != collect():
            raise ValueError("确认期间清单已变化")
        for row in rows:
            remove_entry(row)
            result["removed"].append(row["path"])
