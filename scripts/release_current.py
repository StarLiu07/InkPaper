#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""一键上线：自动准备版本与日志，验证通过后提交、推送并触发发布。

默认流程：
1. 以 origin/main 与远端稳定版本标签（annotated 标签解引用到提交）判断版本；
2. 当前版本已发布且 HEAD 有后续提交时 patch/build 各 +1；
   没有新提交则直接成功跳过；已准备但未发布的版本原样续发；
3. 交互运行时先展示上次稳定版与建议版本，可直接回车或输入更高的 x.y.z；
   非交互调用（无 TTY、--dry-run 或 --version）自动采用建议值；
4. 按 CHANGELOG 写作规范生成中文分类日志；
5. 同步 pubspec.yaml、CHANGELOG.md、README.md、README.en.md；
6. 验证（store-check + verify）通过才提交、推送 main，再调用既有 release
   命令并核实标签。

--dry-run 只读展示版本计划与生成日志，不修改文件、不执行验证/提交/推送。
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from datetime import date
from pathlib import Path
from typing import Callable, Sequence, TextIO

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import release_notes  # noqa: E402

REPO_ROOT = SCRIPT_DIR.parent
GITHUB_REPO = "https://github.com/StarLiu07/InkPaper"
OWNER_REPO = "StarLiu07/InkPaper"
ACTIONS_URL = f"{GITHUB_REPO}/actions"

VERSION_RE = re.compile(
    r"^version:[ \t]*(?P<major>\d+)\.(?P<minor>\d+)\.(?P<patch>\d+)"
    r"\+(?P<build>\d+)[ \t]*$",
    re.M,
)
VERSION_LINE_RE = re.compile(
    r"^version:[ \t]*\d+\.\d+\.\d+\+\d+[ \t]*$", re.M
)
TAG_RE = re.compile(r"^v(?P<major>\d+)\.(?P<minor>\d+)\.(?P<patch>\d+)$")
REQUESTED_RE = re.compile(
    r"^v?(?P<major>\d+)\.(?P<minor>\d+)\.(?P<patch>\d+)$", re.I
)

# README 顶部的版本入口必须与 pubspec 同步，store-check 会强制校验。
README_SECTIONS = (
    ("README.md", "## 当前版本"),
    ("README.en.md", "## Current Version"),
)
# 发版只提交这些文件，避免把无关改动带进发布提交。
RELEASE_FILES = ("pubspec.yaml", "CHANGELOG.md", "README.md", "README.en.md")

# 检查类 git 命令 60 秒足够；verify / release / push 不设超时。
CHECK_TIMEOUT = 60

CATEGORY_ORDER = ["新增", "变更", "优化", "修复", "移除"]
FIX_LINE = "修复已知问题，提升软件稳定性，优化软件运行效率。"

CONVENTIONAL_RE = re.compile(
    r"^(?P<type>[A-Za-z]+)(?:\((?P<scope>[^)]*)\))?!?:\s*(?P<desc>.+)$"
)
ENGINEERING_TYPES = {
    "build",
    "chore",
    "ci",
    "deps",
    "doc",
    "docs",
    "infra",
    "merge",
    "refactor",
    "release",
    "test",
    "tests",
    "workflow",
}
ENGINEERING_SCOPES = {
    "build",
    "ci",
    "deps",
    "docs",
    "infra",
    "release",
    "test",
    "tests",
    "tool",
    "tooling",
    "workflow",
}

# timeout 为 None 表示不限制时长。
Runner = Callable[[Sequence[str], Path, int | None], subprocess.CompletedProcess]


class ReleaseError(Exception):
    """发布前检查或发布命令失败，消息直接展示给用户。"""


class ReleaseFailed(ReleaseError):
    """发布命令本身失败，远端状态未知。"""


class ReleaseCancelled(Exception):
    """用户在选版本阶段取消；此时还没有任何文件改动。"""


@dataclass(frozen=True)
class Version:
    major: int
    minor: int
    patch: int
    build: int

    @property
    def release(self) -> tuple[int, int, int]:
        return (self.major, self.minor, self.patch)

    @property
    def text(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"

    @property
    def full(self) -> str:
        return f"{self.text}+{self.build}"

    @property
    def tag(self) -> str:
        return f"v{self.text}"

    def bumped(self) -> "Version":
        return Version(self.major, self.minor, self.patch + 1, self.build + 1)


@dataclass
class RemoteState:
    main: str | None
    # 稳定标签名 -> 标签真正指向的提交（annotated 标签已解引用）。
    tags: dict[str, str]
    raw_tags: set[str]


@dataclass
class Plan:
    current: Version
    target: Version
    new_commits: int
    notes: str
    latest_tag: str | None = None
    suggestion: Version | None = None
    skip: bool = False
    preserve_notes: bool = False


def _default_runner(
    args: Sequence[str], cwd: Path, timeout: int | None
) -> subprocess.CompletedProcess:
    return subprocess.run(
        list(args),
        cwd=cwd,
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=True,
        timeout=timeout,
        check=False,
    )


def find_dart() -> str:
    """Windows 上 dart 通常是 dart.bat，subprocess 需要完整路径。"""
    for name in ("dart", "dart.bat", "dart.exe"):
        found = shutil.which(name)
        if found:
            return found
    raise ReleaseError("找不到 dart 命令，请确认 Flutter SDK 已加入 PATH。")


def parse_version(pubspec: str) -> Version:
    match = VERSION_RE.search(pubspec)
    if not match:
        raise ReleaseError("pubspec.yaml 中没有找到稳定的 version: x.y.z+build。")
    return Version(
        int(match.group("major")),
        int(match.group("minor")),
        int(match.group("patch")),
        int(match.group("build")),
    )


def parse_tag_version(tag: str) -> tuple[int, int, int] | None:
    match = TAG_RE.fullmatch(tag)
    if not match:
        return None
    return (
        int(match.group("major")),
        int(match.group("minor")),
        int(match.group("patch")),
    )


def parse_requested(text: str) -> tuple[int, int, int]:
    """解析用户输入的版本号，允许 x.y.z 或 vx.y.z。"""
    match = REQUESTED_RE.fullmatch(text.strip())
    if not match:
        raise ReleaseError("版本号格式无效，请用 x.y.z 或 vx.y.z。")
    return (
        int(match.group("major")),
        int(match.group("minor")),
        int(match.group("patch")),
    )


def _release_text(release: tuple[int, int, int]) -> str:
    return ".".join(str(part) for part in release)


def _next_build(current: Version, release: tuple[int, int, int]) -> int:
    """同一版本重试沿用构建号，改版本才 +1。"""
    return current.build if release == current.release else current.build + 1


def _choice_problem(
    release: tuple[int, int, int],
    current: Version,
    latest_version: tuple[int, int, int] | None,
    latest_tag: str,
) -> str | None:
    """校验用户选择；返回给用户看的原因，None 表示可用。"""
    if latest_version is not None and release <= latest_version:
        return f"版本必须高于上次稳定版 {latest_tag}。"
    if release < current.release:
        return f"版本不能低于当前版本 {current.text}。"
    if (
        latest_version is not None
        and current.release > latest_version
        and release != current.release
    ):
        return (
            f"当前已准备版本 {current.text}，请直接发布它；"
            "如需改版本，请先手动回退 pubspec.yaml 与 CHANGELOG.md。"
        )
    return None


def is_correct_origin(url: str) -> bool:
    normalized = url.strip().rstrip("/")
    if normalized.endswith(".git"):
        normalized = normalized[:-4]
    expected = {
        f"https://github.com/{OWNER_REPO}",
        f"git@github.com:{OWNER_REPO}",
        f"ssh://git@github.com/{OWNER_REPO}",
    }
    return normalized.lower() in {item.lower() for item in expected}


def _read_text(path: Path, label: str) -> str:
    try:
        return path.read_text(encoding="utf-8")
    except OSError as exc:
        raise ReleaseError(f"读取 {label} 失败：{exc}") from exc


def _read_bytes(path: Path, label: str) -> bytes:
    try:
        return path.read_bytes()
    except OSError as exc:
        raise ReleaseError(f"读取 {label} 失败：{exc}") from exc


def _decode(data: bytes, label: str) -> str:
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ReleaseError(f"读取 {label} 失败：不是有效的 UTF-8 文本（{exc}）") from exc
    # 与 read_text 的通用换行保持一致，避免 re.M 的 $ 被 \r 挡住。
    return text.replace("\r\n", "\n").replace("\r", "\n")


def _run(
    runner: Runner,
    root: Path,
    args: Sequence[str],
    timeout: int | None = CHECK_TIMEOUT,
) -> subprocess.CompletedProcess:
    try:
        return runner(list(args), root, timeout)
    except (OSError, subprocess.SubprocessError) as exc:
        raise ReleaseError(f"执行命令失败：{' '.join(args)}（{exc}）") from exc


def _git(
    runner: Runner,
    root: Path,
    *args: str,
    timeout: int | None = CHECK_TIMEOUT,
) -> subprocess.CompletedProcess:
    return _run(runner, root, ["git", *args], timeout)


def _detail(result: subprocess.CompletedProcess) -> str:
    return (
        result.stderr.strip()
        or result.stdout.strip()
        or f"退出码 {result.returncode}"
    )


def _origin_urls(runner: Runner, root: Path, *, push: bool) -> list[str]:
    command = ["git", "remote", "get-url"]
    if push:
        command.append("--push")
    command.extend(["--all", "origin"])
    result = _run(runner, root, command)
    if result.returncode != 0:
        raise ReleaseError(
            "无法读取 origin 的 git remote 地址，请检查配置：\n"
            f"  {_detail(result)}"
        )
    return [line.strip() for line in result.stdout.splitlines() if line.strip()]


def _check_origin(runner: Runner, root: Path, say: Callable[[str], None]) -> None:
    expected = (
        f"https://github.com/{OWNER_REPO}.git 或 git@github.com:{OWNER_REPO}.git"
    )
    urls: dict[str, list[str]] = {
        "拉取": _origin_urls(runner, root, push=False),
        "推送": _origin_urls(runner, root, push=True),
    }
    for label, items in urls.items():
        if len(items) != 1:
            shown = "\n".join(f"  {item}" for item in items) or "  (空)"
            raise ReleaseError(
                f"origin 的{label}地址必须唯一且正确，当前有 {len(items)} 个：\n"
                f"{shown}\n  应为：{expected}"
            )
        if not is_correct_origin(items[0]):
            raise ReleaseError(
                f"origin 的{label}地址不正确：\n"
                f"  当前：{items[0]}\n"
                f"  应为：{expected}"
            )
    say(
        f"[2/6] origin 地址：拉取 {urls['拉取'][0]}；推送 {urls['推送'][0]}"
    )


def _remote_state(runner: Runner, root: Path) -> RemoteState:
    try:
        result = runner(["git", "ls-remote", "origin"], root, CHECK_TIMEOUT)
    except (OSError, subprocess.SubprocessError) as exc:
        raise ReleaseError(f"访问 GitHub 远端失败（网络错误）：{exc}") from exc
    if result.returncode != 0:
        raise ReleaseError(
            "访问 GitHub 远端失败（网络错误），请检查网络或代理后重试：\n"
            f"  {_detail(result)}"
        )

    main: str | None = None
    direct_tags: dict[str, str] = {}
    peeled_tags: dict[str, str] = {}
    raw_tags: set[str] = set()
    for line in result.stdout.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        sha, ref = parts[0], parts[1]
        if ref == "refs/heads/main":
            main = sha
            continue
        if not ref.startswith("refs/tags/"):
            continue
        name = ref[len("refs/tags/") :]
        if name.endswith("^{}"):
            name = name[:-3]
            peeled_tags[name] = sha
        else:
            direct_tags[name] = sha
        raw_tags.add(name)

    tags = dict(direct_tags)
    tags.update(peeled_tags)
    stable = {
        name: commit
        for name, commit in tags.items()
        if parse_tag_version(name) is not None
    }
    return RemoteState(main=main, tags=stable, raw_tags=raw_tags)


def _head(runner: Runner, root: Path) -> str:
    result = _git(runner, root, "rev-parse", "HEAD")
    if result.returncode != 0:
        raise ReleaseError(f"读取 HEAD 失败：\n  {_detail(result)}")
    return result.stdout.strip()


def _is_ancestor(
    runner: Runner, root: Path, commit: str, descendant: str = "HEAD"
) -> bool:
    exists = _git(runner, root, "cat-file", "-e", f"{commit}^{{commit}}")
    if exists.returncode != 0:
        return False
    result = _git(runner, root, "merge-base", "--is-ancestor", commit, descendant)
    if result.returncode not in (0, 1):
        raise ReleaseError(
            f"检查提交关系失败（{commit[:12]}）：\n  {_detail(result)}"
        )
    return result.returncode == 0


def _count_commits(
    runner: Runner, root: Path, base: str | None
) -> int:
    spec = f"{base}..HEAD" if base else "HEAD"
    result = _git(runner, root, "rev-list", "--count", spec)
    if result.returncode != 0:
        raise ReleaseError(f"统计新提交失败：\n  {_detail(result)}")
    return int(result.stdout.strip() or "0")


def _commit_subjects(
    runner: Runner, root: Path, base: str | None
) -> list[str]:
    spec = f"{base}..HEAD" if base else "HEAD"
    result = _git(runner, root, "log", "--no-merges", "--format=%s", spec)
    if result.returncode != 0:
        raise ReleaseError(f"读取提交记录失败：\n  {_detail(result)}")
    subjects = [line.strip() for line in result.stdout.splitlines() if line.strip()]
    subjects.reverse()
    return subjects


def _known_entry(subject: str) -> tuple[str, str] | None:
    """已知的当前改动写成用户能感知的具体描述。"""
    lowered = subject.lower()
    is_splash = "splash" in lowered
    if is_splash and (
        "ripple" in lowered
        or "zen" in lowered
        or "ink" in lowered
        or "涟漪" in subject
        or "水墨" in subject
    ):
        return (
            "优化",
            "**启动画面**：启动封面改为水墨涟漪样式，开场更安静自然。",
        )
    if "periodic-review" in lowered or "periodic_review" in lowered:
        if (
            "paper" in lowered
            or "glass" in lowered
            or "surface" in lowered
            or "纸" in subject
            or "玻璃" in subject
        ):
            return (
                "优化",
                "**周期回顾**：回顾卡片改用纸面质感，翻看与阅读更清爽。",
            )
    return None


def _classify(subject: str) -> tuple[str, str] | None:
    """把一条提交映射到 CHANGELOG 分类；工程提交返回 None。"""
    text = subject.strip()
    lowered = text.lower()
    if lowered.startswith(("merge ", "merge:", "revert ")):
        return None

    match = CONVENTIONAL_RE.match(text)
    if match:
        commit_type = match.group("type").lower()
        scope = (match.group("scope") or "").strip().lower()
        desc = match.group("desc").strip()
    else:
        commit_type = ""
        scope = ""
        desc = text

    if commit_type in ENGINEERING_TYPES or scope in ENGINEERING_SCOPES:
        return None

    if "启动" in desc and any(word in desc for word in ("涟漪", "水墨", "封面")):
        return (
            "优化",
            "**启动画面**：启动封面改为水墨涟漪样式，开场更安静自然。",
        )
    if "回顾" in desc and any(word in desc for word in ("纸", "玻璃", "卡片")):
        return (
            "优化",
            "**周期回顾**：回顾卡片改用纸面质感，翻看与阅读更清爽。",
        )

    known = _known_entry(text)
    if known:
        return known

    if commit_type in {"feat", "feature"}:
        return ("新增", "**新增功能**：新增一项功能，使用体验更完整。")
    if commit_type == "fix":
        return ("修复", FIX_LINE)
    if commit_type == "perf":
        return ("优化", "**运行体验**：优化了部分场景的响应与流畅度。")
    if commit_type in {"style", "ui", "ux"}:
        return ("优化", "**界面样式**：调整了界面细节，观感更统一。")
    if commit_type in {"remove", "drop"}:
        return ("移除", "**功能精简**：移除了部分冗余内容，界面更清爽。")
    if not commit_type:
        return ("优化", "**体验优化**：调整了部分使用细节，体验更完整。")
    return ("优化", "**体验优化**：调整了部分功能细节，使用更顺手。")


def generate_notes(subjects: Sequence[str]) -> str:
    buckets: dict[str, list[str]] = {name: [] for name in CATEGORY_ORDER}
    seen: set[str] = set()
    for subject in subjects:
        entry = _classify(subject)
        if entry is None:
            continue
        category, line = entry
        if line in seen:
            continue
        seen.add(line)
        buckets[category].append(line)

    if not any(buckets.values()):
        return "本次为内部维护更新，使用体验无变化。"

    parts: list[str] = []
    for category in CATEGORY_ORDER:
        items = buckets[category]
        if not items:
            continue
        if category == "修复" and items == [FIX_LINE]:
            parts.append(f"### 修复\n\n{FIX_LINE}")
        else:
            parts.append(
                f"### {category}\n\n"
                + "\n".join(f"- {item}" for item in items)
            )
    return "\n\n".join(parts)


def _section_text(version: Version, today: str, notes: str) -> str:
    return f"## [{version.text}] - {today}\n\n{notes.strip()}\n"


def _insert_section(changelog: str, section: str) -> str:
    separator = re.search(r"^---\s*$", changelog, re.M)
    if separator:
        before = changelog[: separator.end()].rstrip() + "\n\n"
        after = changelog[separator.end() :].lstrip("\n")
        return before + section + ("\n" + after if after else "")

    first_version = re.search(r"^## \[", changelog, re.M)
    if first_version:
        before = changelog[: first_version.start()].rstrip() + "\n\n"
        return before + section + "\n" + changelog[first_version.start() :]
    return changelog.rstrip() + "\n\n" + section


def _replace_version(
    text: str, version: Version, label: str = "pubspec.yaml"
) -> str:
    updated, count = VERSION_LINE_RE.subn(
        f"version: {version.full}", text, count=1
    )
    if count != 1:
        raise ReleaseError(
            f"{label} 中没有找到可更新的 version: x.y.z+build。"
        )
    return updated


def _replace_declared_version(
    text: str, heading: str, version: Version, label: str
) -> str:
    """替换 README「当前版本」小节里的第一个反引号版本号。"""
    lines = text.split("\n")
    start = next(
        (index for index, line in enumerate(lines) if line.strip() == heading),
        None,
    )
    if start is None:
        raise ReleaseError(f"{label} 缺少「{heading}」小节。")
    for index in range(start + 1, len(lines)):
        line = lines[index]
        if line.strip().startswith("## "):
            break
        match = re.search(r"`([^`]*)`", line)
        if match is None:
            continue
        lines[index] = (
            f"{line[: match.start(1)]}{version.text}"
            f"{line[match.end(1):]}"
        )
        return "\n".join(lines)
    raise ReleaseError(f"{label} 的「{heading}」小节里没有写版本号。")


def _update_readme(
    text: str, heading: str, version: Version, label: str
) -> str:
    """同步 README 的版本小节与示例 version: 行。"""
    updated = _replace_declared_version(text, heading, version, label)
    return _replace_version(updated, version, label)


def _tag_conflict(
    runner: Runner, root: Path, remote: RemoteState, target: Version
) -> str | None:
    """返回目标版本不可用的原因，None 表示标签可用。"""
    if target.tag in remote.raw_tags:
        return f"远端已存在标签 {target.tag}，请先确认是否需要删除后重发。"
    local_tag = _git(
        runner, root, "rev-parse", "-q", "--verify", f"refs/tags/{target.tag}"
    )
    if local_tag.returncode == 0:
        return (
            f"本地存在标签 {target.tag}，但远端没有；为避免重复或误发布，"
            "本次不执行。\n"
            f"请确认该标签是否还需要；如确认无用，可删除后重试：\n"
            f"  git tag -d {target.tag}"
        )
    return None


def _prompt_target(
    ask: Callable[[str], str],
    say: Callable[[str], None],
    current: Version,
    suggestion: Version,
    latest_version: tuple[int, int, int] | None,
    latest_tag: str,
    conflict: Callable[[Version], str | None],
) -> Version:
    """交互选版本：回车用建议值，非法/倒退/已占用重输，EOF/Ctrl+C 取消。"""
    say("")
    if latest_version is None:
        say("[选择] 远端还没有稳定版本标签，本次是首次发布。")
    else:
        say(f"[选择] 上次远端稳定版：{latest_tag}")
    say(f"[选择] 自动建议：{suggestion.text}（构建号 {suggestion.build}）")
    prompt = f"版本号（回车用 {suggestion.text}，或输入更高的 x.y.z / vx.y.z）："
    while True:
        try:
            answer = ask(prompt)
        except EOFError as exc:
            raise ReleaseCancelled("输入结束（EOF），已取消发布。") from exc
        except KeyboardInterrupt as exc:
            raise ReleaseCancelled("已按 Ctrl+C 取消发布。") from exc

        text = answer.strip()
        if not text:
            target = suggestion
        else:
            try:
                release = parse_requested(text)
            except ReleaseError as exc:
                say(f"[重输] {exc}")
                continue
            problem = _choice_problem(
                release, current, latest_version, latest_tag
            )
            if problem:
                say(f"[重输] {problem}")
                continue
            target = Version(*release, _next_build(current, release))

        problem = conflict(target)
        if problem:
            say(f"[重输] {problem}")
            continue
        return target


def _plan_reason(
    target: Version,
    suggestion: Version,
    current: Version,
    latest_tag: str | None,
    latest_version: tuple[int, int, int] | None,
    new_commits: int,
) -> str:
    if target.text == current.text:
        if latest_version is None:
            return f"没有远端稳定标签，按首次发布处理 {target.full}"
        return f"续发已准备但未发布的版本 {target.full}"
    if target == suggestion and latest_version is not None:
        return (
            f"{latest_tag} 已发布，检测到 {new_commits} 个新提交，"
            f"版本提升到 {target.full}"
        )
    if latest_tag is None:
        return f"按指定版本首次发布 {target.full}"
    return f"按选择发布 {target.full}（上次稳定版 {latest_tag}）"


def _build_plan(
    root: Path,
    runner: Runner,
    say: Callable[[str], None],
    *,
    requested: tuple[int, int, int] | None = None,
    ask: Callable[[str], str] | None = None,
) -> Plan:
    pubspec = _read_text(root / "pubspec.yaml", "pubspec.yaml")
    current = parse_version(pubspec)
    say(f"[1/6] 当前版本：{current.full}")

    _check_origin(runner, root, say)

    branch_result = _git(runner, root, "branch", "--show-current")
    branch = branch_result.stdout.strip()
    if branch != "main":
        raise ReleaseError(
            f"当前分支是 {branch or '(未知)'}，只能在 main 上发布。"
        )
    say("[3/6] 分支：main")

    status = _git(runner, root, "status", "--porcelain=v1")
    if status.returncode != 0:
        raise ReleaseError("读取工作区状态失败。")
    dirty = [line for line in status.stdout.splitlines() if line.strip()]
    if dirty:
        shown = "\n".join(f"  {line}" for line in dirty[:8])
        extra = f"\n  …还有 {len(dirty) - 8} 条" if len(dirty) > 8 else ""
        raise ReleaseError(
            "工作区不干净（含未跟踪文件），请先提交或清理：\n"
            + shown
            + extra
        )
    say("[4/6] 工作区：干净")

    head = _head(runner, root)
    remote = _remote_state(runner, root)
    if not remote.main:
        raise ReleaseError("远端 origin 没有 main 分支，请先推送 main。")
    if remote.main != head and not _is_ancestor(runner, root, remote.main, head):
        raise ReleaseError(
            "远端 main 不是本地 HEAD 的祖先，无法快进推送：\n"
            f"  本地 HEAD：{head}\n"
            f"  远端 main：{remote.main}\n"
            "请先 pull/rebase 到同一历史后再发布。"
        )
    say("[5/6] 远端 main 可快进")

    latest_tag: str | None = None
    latest_version: tuple[int, int, int] | None = None
    latest_commit: str | None = None
    if remote.tags:
        latest_tag = max(
            remote.tags,
            key=lambda tag: parse_tag_version(tag) or (0, 0, 0),
        )
        latest_commit = remote.tags[latest_tag]
        latest_version = parse_tag_version(latest_tag)
        if latest_version and current.release < latest_version:
            raise ReleaseError(
                f"本地版本 {current.full} 低于远端最新稳定标签 {latest_tag}，"
                "请先同步版本。"
            )
        if not _is_ancestor(runner, root, latest_commit, head):
            raise ReleaseError(
                f"远端最新标签 {latest_tag} 不在当前 main 历史中，请先同步。"
            )
        new_commits = _count_commits(runner, root, latest_commit)
    else:
        new_commits = _count_commits(runner, root, None)

    if (
        latest_version is not None
        and current.release == latest_version
        and new_commits == 0
    ):
        return Plan(
            current=current,
            target=current,
            new_commits=0,
            notes="",
            latest_tag=latest_tag,
            suggestion=current,
            skip=True,
        )

    if latest_version is None:
        suggestion = current
    elif current.release == latest_version:
        suggestion = current.bumped()
    else:
        suggestion = current

    def conflict(version: Version) -> str | None:
        return _tag_conflict(runner, root, remote, version)

    if requested is not None:
        problem = _choice_problem(
            requested, current, latest_version, latest_tag or ""
        )
        if problem:
            raise ReleaseError(
                f"指定版本 v{_release_text(requested)} 不可用：{problem}"
            )
        target = Version(*requested, _next_build(current, requested))
        problem = conflict(target)
        if problem:
            raise ReleaseError(problem)
    elif ask is not None:
        target = _prompt_target(
            ask,
            say,
            current,
            suggestion,
            latest_version,
            latest_tag or "",
            conflict,
        )
    else:
        target = suggestion
        problem = conflict(target)
        if problem:
            raise ReleaseError(problem)

    changelog = _read_text(root / "CHANGELOG.md", "CHANGELOG.md")
    sections = release_notes.parse_sections(changelog)
    if target.text in sections:
        existing = sections[target.text].strip()
        if not existing:
            raise ReleaseError(
                f"CHANGELOG.md 中 {target.text} 段落为空，请先补充或删除。"
            )
        notes = existing
        preserve = True
        notes_label = "保留已有 CHANGELOG 段落"
    else:
        notes = generate_notes(_commit_subjects(runner, root, latest_commit))
        preserve = False
        notes_label = "将生成中文日志"

    reason = _plan_reason(
        target, suggestion, current, latest_tag, latest_version, new_commits
    )
    say(f"[6/6] 版本计划：{reason}；{notes_label}")

    return Plan(
        current=current,
        target=target,
        new_commits=new_commits,
        notes=notes,
        latest_tag=latest_tag,
        suggestion=suggestion,
        preserve_notes=preserve,
    )


def _show_dry_run(plan: Plan, say: Callable[[str], None], today: str) -> None:
    if plan.skip:
        say(
            f"[跳过] 当前版本 {plan.current.tag} 已发布且没有新提交，"
            "无需发布。"
        )
        return
    say("")
    suggested = plan.suggestion or plan.target
    if plan.latest_tag is None:
        say(f"[版本] 远端没有稳定版本标签；自动建议：{suggested.text}")
    else:
        say(
            f"[版本] 上次远端稳定版：{plan.latest_tag}；"
            f"自动建议：{suggested.text}"
        )
    say(
        f"[计划] {plan.current.full} -> {plan.target.full}"
        f"（{plan.new_commits} 个新提交）"
    )
    if plan.preserve_notes:
        say("[日志] CHANGELOG.md 已有该版本段落，将原样保留：")
        say("")
        say(f"## [{plan.target.text}] - {today}")
        say("")
        say(plan.notes)
    else:
        say("[日志] CHANGELOG.md 将新增以下段落：")
        say("")
        say(_section_text(plan.target, today, plan.notes).rstrip())
    say("")
    say(
        "[计划] 通过后仅提交 pubspec.yaml、CHANGELOG.md、README.md 与 "
        f"README.en.md，推送 main，再执行 release {plan.target.tag}。"
    )
    say("[试运行] 未修改文件、未执行验证、未提交、未推送、未创建标签。")


def _restore_files(originals: dict[Path, bytes]) -> list[str]:
    """逐个写回原始字节；返回未能恢复的路径与原始错误。

    按字节写回才能保住 CRLF 等换行差异，不能用文本模式往返。
    """
    problems: list[str] = []
    for path, content in originals.items():
        try:
            path.write_bytes(content)
        except OSError as exc:
            problems.append(f"{path}：{exc}")
    return problems


def _restore_failure_text(
    problems: Sequence[str], failure: BaseException | None
) -> str:
    lines = [
        "回滚未完成：以下文件未能恢复为发布前的字节内容，工作区可能残留本次改动：",
        *(f"  {problem}" for problem in problems),
    ]
    if failure is not None:
        lines.extend(["本次失败原因：", f"  {failure}"])
    lines.append(
        "请手工核对并取回原内容："
        "git restore --source=HEAD -- " + " ".join(RELEASE_FILES)
    )
    return "\n".join(lines)


def _unstage_release_files(runner: Runner, root: Path) -> str | None:
    """只取消发布文件的暂存，保留用户已暂存的其他路径。"""
    reset = _git(runner, root, "reset", "-q", "--", *RELEASE_FILES)
    if reset.returncode != 0:
        return _detail(reset)
    return None


def _unstage_note(stuck: str | None) -> str:
    if stuck is None:
        return "  已取消本次发布文件的暂存，未影响其他文件。"
    return (
        "  取消本次暂存失败，请手工执行：git reset -q -- "
        + " ".join(RELEASE_FILES)
        + f"\n  {stuck}"
    )


def _commit_release(
    runner: Runner, root: Path, target: Version
) -> bool:
    add = _git(runner, root, "add", "--", *RELEASE_FILES)
    if add.returncode != 0:
        stuck = _unstage_release_files(runner, root)
        raise ReleaseError(
            f"暂存版本、日志与 README 失败：\n  {_detail(add)}\n"
            + _unstage_note(stuck)
        )

    staged = _git(runner, root, "diff", "--cached", "--name-only")
    if staged.returncode != 0:
        raise ReleaseError(f"读取暂存文件失败：\n  {_detail(staged)}")
    names = sorted(
        line.strip() for line in staged.stdout.splitlines() if line.strip()
    )
    if not names:
        return False
    allowed = set(RELEASE_FILES)
    if any(name not in allowed for name in names):
        stuck = _unstage_release_files(runner, root)
        raise ReleaseError(
            "暂存内容不是预期的版本、日志与 README，已取消提交：\n  "
            + "\n  ".join(names)
            + "\n"
            + _unstage_note(stuck)
        )

    commit = _git(runner, root, "commit", "-m", f"chore(release): {target.tag}")
    if commit.returncode != 0:
        stuck = _unstage_release_files(runner, root)
        raise ReleaseError(
            f"提交版本、日志与 README 失败：\n  {_detail(commit)}\n"
            + _unstage_note(stuck)
        )
    return True


def _verify_remote_main(runner: Runner, root: Path, head: str) -> None:
    state = _remote_state(runner, root)
    if state.main != head:
        raise ReleaseError(
            "推送后核实远端 main 失败：\n"
            f"  本地 HEAD：{head}\n"
            f"  远端 main：{state.main or '(缺失)'}\n"
            "请检查网络或远端分支状态。"
        )


def _verify_remote_tag(runner: Runner, root: Path, tag: str, head: str) -> None:
    state = _remote_state(runner, root)
    if tag not in state.tags:
        raise ReleaseFailed(
            f"release 命令返回成功，但远端没有标签 {tag}。\n"
            f"请核实：git ls-remote --tags origin {tag}"
        )
    if state.tags[tag] != head:
        raise ReleaseFailed(
            f"远端标签 {tag} 未指向本次提交：\n"
            f"  本次 HEAD：{head}\n"
            f"  标签提交：{state.tags[tag]}\n"
            "请确认标签是否被其他流程改写。"
        )


def _execute(
    plan: Plan,
    root: Path,
    runner: Runner,
    say: Callable[[str], None],
    dart_cmd: Sequence[str],
    today: str,
) -> None:
    originals: dict[Path, bytes] = {}
    texts: dict[Path, str] = {}
    for name in RELEASE_FILES:
        path = root / name
        originals[path] = _read_bytes(path, name)
        texts[path] = _decode(originals[path], name)
    pubspec_path = root / "pubspec.yaml"
    changelog_path = root / "CHANGELOG.md"
    generated = False
    committed = False
    failure: BaseException | None = None

    try:
        say("")
        say(f"[执行] 写入版本 {plan.target.full} 与 CHANGELOG.md、README 版本小节")
        generated = True
        try:
            pubspec_path.write_text(
                _replace_version(texts[pubspec_path], plan.target),
                encoding="utf-8",
            )
            if plan.preserve_notes:
                changelog = texts[changelog_path]
            else:
                section = _section_text(plan.target, today, plan.notes)
                changelog = _insert_section(texts[changelog_path], section)
            changelog_path.write_text(changelog, encoding="utf-8")
            for name, heading in README_SECTIONS:
                path = root / name
                path.write_text(
                    _update_readme(
                        texts[path], heading, plan.target, name
                    ),
                    encoding="utf-8",
                )
        except OSError as exc:
            raise ReleaseError(
                f"写入版本、日志或 README 失败：{exc}"
            ) from exc

        say(f"[检查] {' '.join(dart_cmd)} tool/inkpaper.dart store-check")
        store = _run(
            runner,
            root,
            [*dart_cmd, "tool/inkpaper.dart", "store-check"],
            timeout=None,
        )
        if store.returncode != 0:
            raise ReleaseError(
                "dart tool/inkpaper.dart store-check 未通过。\n"
                f"  {_detail(store)}"
            )

        say(f"[验证] {' '.join(dart_cmd)} tool/inkpaper.dart verify")
        verify = _run(
            runner,
            root,
            [*dart_cmd, "tool/inkpaper.dart", "verify"],
            timeout=None,
        )
        if verify.returncode != 0:
            raise ReleaseError(
                "dart tool/inkpaper.dart verify 未通过。\n"
                f"  {_detail(verify)}"
            )

        say(f"[提交] chore(release): {plan.target.tag}（仅版本、日志与 README）")
        if _commit_release(runner, root, plan.target):
            committed = True
        else:
            say("[提交] 版本、日志与 README 已是目标内容，无需新提交")

        say("[推送] git push origin main")
        push = _git(runner, root, "push", "origin", "main", timeout=None)
        if push.returncode != 0:
            raise ReleaseError(
                "推送 main 失败。版本提交已保留在本地，可修复后手动继续：\n"
                "  git push origin main\n"
                f"  {' '.join(dart_cmd)} tool/inkpaper.dart release "
                f"{plan.target.tag}\n"
                f"  {_detail(push)}"
            )
        head = _head(runner, root)
        _verify_remote_main(runner, root, head)

        say(
            f"[发布] {' '.join(dart_cmd)} tool/inkpaper.dart release "
            f"{plan.target.tag}"
        )
        release = _run(
            runner,
            root,
            [*dart_cmd, "tool/inkpaper.dart", "release", plan.target.tag],
            timeout=None,
        )
        if release.returncode != 0:
            raise ReleaseFailed(
                f"发布命令退出码 {release.returncode}：\n  {_detail(release)}"
            )

        _verify_remote_tag(runner, root, plan.target.tag, head)
        say("")
        say(f"[完成] 已发布 {plan.target.tag}，远端 main 与标签均已核实。")
        say(f"GitHub Actions：{ACTIONS_URL}")
        say("注意：这里只代表标签已推送，Actions 构建结果请打开上面的链接确认。")
    except BaseException as exc:
        failure = exc
        raise
    finally:
        if generated and not committed:
            problems = _restore_files(originals)
            if problems:
                raise ReleaseError(
                    _restore_failure_text(problems, failure)
                ) from failure
            if failure is not None:
                say("[回滚] 已恢复发布前的文件内容。")


def _is_tty(reader: TextIO) -> bool:
    isatty = getattr(reader, "isatty", None)
    if not callable(isatty):
        return False
    try:
        return bool(isatty())
    except (OSError, ValueError):
        return False


def _make_ask(reader: TextIO, writer: TextIO) -> Callable[[str], str]:
    """交互读取一行；EOF 抛 EOFError，供选版本阶段安全取消。"""

    def ask(prompt: str) -> str:
        print(prompt, file=writer, end="", flush=True)
        line = reader.readline()
        if line == "":
            raise EOFError
        return line.rstrip("\r\n")

    return ask


def main(
    argv: Sequence[str] | None = None,
    *,
    runner: Runner | None = None,
    root: Path | None = None,
    stream: TextIO | None = None,
    stdin: TextIO | None = None,
    dart_cmd: Sequence[str] | None = None,
    today: str | None = None,
    interactive: bool | None = None,
) -> int:
    parser = argparse.ArgumentParser(
        description="自动准备版本与日志，验证后提交、推送并触发发布。"
    )
    parser.add_argument(
        "--version",
        metavar="x.y.z",
        help="指定发布版本（可带 v 前缀）；省略时使用自动建议。",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="只读展示版本计划与生成日志，不修改文件、不提交、不推送。",
    )
    options = parser.parse_args(list(argv) if argv is not None else None)

    repo_root = Path(root) if root is not None else REPO_ROOT
    run = runner or _default_runner
    output = stream or sys.stdout
    reader = stdin if stdin is not None else sys.stdin
    release_date = today or date.today().isoformat()

    def say(message: str = "") -> None:
        print(message, file=output)

    requested: tuple[int, int, int] | None = None
    if options.version is not None:
        try:
            requested = parse_requested(options.version)
        except ReleaseError as exc:
            say(f"[失败] {exc}")
            return 1

    if interactive is None:
        interactive = not options.dry_run and _is_tty(reader)
    ask = None
    if interactive and not options.dry_run and requested is None:
        ask = _make_ask(reader, output)

    target_tag = ""
    try:
        plan = _build_plan(
            repo_root, run, say, requested=requested, ask=ask
        )
        target_tag = plan.target.tag
        if plan.skip:
            say(
                f"[跳过] 当前版本 {plan.current.tag} 已发布且没有新提交，"
                "无需发布。"
            )
            if requested is not None:
                say("[跳过] 没有新提交，--version 指定的版本未使用。")
            return 0

        if options.dry_run:
            _show_dry_run(plan, say, release_date)
            return 0

        commands = tuple(dart_cmd) if dart_cmd is not None else (find_dart(),)
        _execute(plan, repo_root, run, say, commands, release_date)
        return 0
    except ReleaseCancelled as exc:
        say("")
        say(f"[取消] {exc}")
        say("未修改任何文件，也未提交、推送或发布。")
        return 1
    except ReleaseFailed as exc:
        say("")
        say("[失败] 发布命令执行失败，发布状态未知（可能已创建标签或触发 Actions）。")
        say(f"  {exc}")
        say(f"请先检查本地标签：git tag -l {target_tag}")
        say(f"再打开 Actions 确认是否已触发：{ACTIONS_URL}")
        say("不要自动重试；确认标签与 Actions 状态后再决定下一步。")
        return 1
    except ReleaseError as exc:
        say(f"[失败] {exc}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
