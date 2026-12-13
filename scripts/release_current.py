#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""一键上线：检查当前工作树，然后触发 GitHub Actions 发布当前版本。

只做发布前的本地与远端校验，真正的构建和 Release 由 push tag 后的
GitHub Actions 完成；需要确认远端状态，所以不是纯离线操作。
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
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

VERSION_RE = re.compile(r"^version:\s*(\d+\.\d+\.\d+)(?:\+\S+)?\s*$", re.M)

# 检查类 git 命令 60 秒足够；发布命令可能长时间等待网络/推送，不设超时。
CHECK_TIMEOUT = 60

# timeout 为 None 表示不限制时长。
Runner = Callable[[Sequence[str], Path, int | None], subprocess.CompletedProcess]


class ReleaseError(Exception):
    """发布前检查或发布命令失败，消息直接展示给用户。"""


class AlreadyReleased(Exception):
    """当前版本已有标签，友好提示后正常结束。"""


class ReleaseFailed(ReleaseError):
    """发布命令本身失败，远端状态未知。"""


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


def parse_version(pubspec: str) -> str:
    match = VERSION_RE.search(pubspec)
    if not match:
        raise ReleaseError("pubspec.yaml 中没有找到稳定的 version: x.y.z+build。")
    return match.group(1)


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


def _git(runner: Runner, root: Path, *args: str) -> subprocess.CompletedProcess:
    return _run(runner, root, ["git", *args])


def _remote_refs(runner: Runner, root: Path, tag: str) -> dict[str, str]:
    try:
        result = runner(
            [
                "git",
                "ls-remote",
                "origin",
                "refs/heads/main",
                f"refs/tags/{tag}",
            ],
            root,
            CHECK_TIMEOUT,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise ReleaseError(f"访问 GitHub 远端失败（网络错误）：{exc}") from exc
    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        detail = detail or f"退出码 {result.returncode}"
        raise ReleaseError(
            "访问 GitHub 远端失败（网络错误），请检查网络或代理后重试：\n"
            f"  {detail}"
        )
    refs: dict[str, str] = {}
    for line in result.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            refs[parts[1]] = parts[0]
    return refs


def _origin_urls(runner: Runner, root: Path, *, push: bool) -> list[str]:
    command = ["git", "remote", "get-url"]
    if push:
        command.append("--push")
    command.extend(["--all", "origin"])
    result = _run(runner, root, command)
    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        raise ReleaseError(
            "无法读取 origin 的 git remote 地址，请检查配置：\n"
            f"  {detail or f'退出码 {result.returncode}'}"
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
    say(f"[2/6] origin 地址：拉取 {urls['拉取'][0]}；推送 {urls['推送'][0]}")


def _already_message(tag: str) -> str:
    return (
        f"版本 {tag} 已存在标签，可能已经上线，本次不重复发布。\n"
        f"如不确定是否已触发，可查看 Actions：{ACTIONS_URL}\n"
        "如需重新发布，请先确认并删除本地与远端的同名标签。"
    )


def _check(
    root: Path, runner: Runner, say: Callable[[str], None]
) -> str:
    pubspec = _read_text(root / "pubspec.yaml", "pubspec.yaml")
    version = parse_version(pubspec)
    tag = f"v{version}"
    say("== 小纸一键上线：发布前检查 ==")
    say(f"[1/6] 当前版本：{version}")

    _check_origin(runner, root, say)

    branch = _git(runner, root, "branch", "--show-current").stdout.strip()
    if branch != "main":
        raise ReleaseError(f"当前分支是 {branch or '(未知)'}，只能在 main 上发布。")
    say("[3/6] 分支：main")

    status = _git(runner, root, "status", "--porcelain=v1")
    if status.returncode != 0:
        raise ReleaseError("读取工作区状态失败。")
    dirty = [line for line in status.stdout.splitlines() if line.strip()]
    if dirty:
        shown = "\n".join(f"  {line}" for line in dirty[:8])
        extra = f"\n  …还有 {len(dirty) - 8} 条" if len(dirty) > 8 else ""
        raise ReleaseError(
            "工作区不干净（含未跟踪文件），请先提交或清理：\n" + shown + extra
        )
    say("[4/6] 工作区：干净")

    head = _git(runner, root, "rev-parse", "HEAD").stdout.strip()
    refs = _remote_refs(runner, root, tag)

    # 远端已有标签优先于 main 差异检查，直接友好退出。
    if f"refs/tags/{tag}" in refs:
        raise AlreadyReleased(_already_message(tag))

    local_tag = _git(runner, root, "rev-parse", "-q", "--verify", f"refs/tags/{tag}")
    if local_tag.returncode == 0:
        raise ReleaseError(
            f"本地存在标签 {tag}，但远端没有；为避免重复或误发布，本次不执行。\n"
            "请确认该标签是否还需要；如确认无用，可删除后重试：\n"
            f"  git tag -d {tag}"
        )
    say("[5/6] 版本标签未被占用（本地/远端）")

    remote_main = refs.get("refs/heads/main")
    if not remote_main:
        raise ReleaseError("远端 origin 没有 main 分支，请先推送 main。")
    if remote_main != head:
        raise ReleaseError(
            "远端 main 与本地 HEAD 不一致，请先 push 或 pull 到同一提交：\n"
            f"  本地 HEAD：{head}\n"
            f"  远端 main：{remote_main}"
        )
    say("[6/6] 远端 main 与本地 HEAD 一致")

    changelog = _read_text(root / "CHANGELOG.md", "CHANGELOG.md")
    sections = release_notes.parse_sections(changelog)
    if not sections.get(version, "").strip():
        raise ReleaseError(
            f"CHANGELOG.md 中没有 {version} 的中文发布说明，请先补上对应版本段落。"
        )
    say(f"[通过] CHANGELOG.md 已包含 {version} 的发布说明")
    return version


def _run_release(
    runner: Runner, root: Path, args: Sequence[str]
) -> subprocess.CompletedProcess:
    # 发布命令不设超时：超时中断会留下未知的标签/推送状态。
    try:
        return runner(list(args), root, None)
    except (OSError, subprocess.SubprocessError) as exc:
        raise ReleaseFailed(f"执行命令异常：{' '.join(args)}（{exc}）") from exc


def main(
    argv: Sequence[str] | None = None,
    *,
    runner: Runner | None = None,
    root: Path | None = None,
    stream: TextIO | None = None,
) -> int:
    parser = argparse.ArgumentParser(
        description="检查当前版本并触发 GitHub Actions 发布。"
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="只做检查，不创建标签、不推送、不触发发布。",
    )
    options = parser.parse_args(list(argv) if argv is not None else None)

    repo_root = Path(root) if root is not None else REPO_ROOT
    run = runner or _default_runner
    output = stream or sys.stdout

    def say(message: str = "") -> None:
        print(message, file=output)

    tag = ""
    try:
        version = _check(repo_root, run, say)
        tag = f"v{version}"

        if options.dry_run:
            say("")
            say(f"[试运行] 检查全部通过，将执行：dart tool/inkpaper.dart release {tag}")
            say("[试运行] 未创建标签、未推送、未触发 GitHub Actions。")
            return 0

        dart = find_dart()
        say("")
        say(f"检查通过，正在触发发布：dart tool/inkpaper.dart release {tag}")
        result = _run_release(run, repo_root, [dart, "tool/inkpaper.dart", "release", tag])
        if result.returncode != 0:
            detail = result.stderr.strip() or result.stdout.strip()
            detail = detail or f"退出码 {result.returncode}"
            raise ReleaseFailed(
                f"发布命令退出码 {result.returncode}：\n  {detail}"
            )

        say(f"[完成] 已执行：dart tool/inkpaper.dart release {tag}")
        say(f"GitHub Actions：{ACTIONS_URL}")
        say("注意：这里只是触发了 Actions 构建/发布，不等于发布成功；")
        say("      请打开上面的链接查看运行结果。")
        return 0
    except AlreadyReleased as exc:
        say(str(exc))
        return 0
    except ReleaseFailed as exc:
        say("")
        say("[失败] 发布命令执行失败，发布状态未知（可能已创建标签或触发 Actions）。")
        say(f"  {exc}")
        say(f"请先检查本地标签：git tag -l {tag}")
        say(f"再打开 Actions 确认是否已触发：{ACTIONS_URL}")
        say("不要自动重试；确认标签与 Actions 状态后再决定下一步。")
        return 1
    except ReleaseError as exc:
        say(f"[失败] {exc}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
