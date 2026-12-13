#!/usr/bin/env python3
"""release_current 的隔离端到端测试。

所有测试都在临时目录里建真实的本地 git 仓库与 bare origin（通过
url.<file>.insteadOf 把官方 GitHub 地址重写到临时仓库），远端写入不会
离开本机；dart 用本地假脚本替代，只记录调用并在需要时模拟失败。
假 store-check 复刻真实命令的 README 版本小节校验，README 没同步就会失败。
"""

from __future__ import annotations

import io
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import release_current  # noqa: E402

GITHUB = "https://github.com/StarLiu07/InkPaper.git"
VERSION = "1.1.168"
TAG = f"v{VERSION}"
TODAY = "2026-12-13"

CHANGELOG_HEADER = """# 更新日志

InkPaper 的版本变更记录，面向使用者。

## 写作规则

1. 只写用户能感知的变化。

---

"""

README_ZH = """# InkPaper

## 当前版本

`1.1.168`

## 功能

- 本地笔记。

## 构建版本

```yaml
version: 1.1.168+10271
```
"""

README_EN = """# InkPaper

## Current Version

`1.1.168`

## Features

- Local notes.

## Build version

```yaml
version: 1.1.168+10271
```
"""

FAKE_DART = '''#!/usr/bin/env python3
import re
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
CONTROL = BASE / "control"


def log(kind, args):
    with (BASE / "calls.log").open("a", encoding="utf-8") as handle:
        handle.write(kind + " " + " ".join(args) + "\\n")


def declared_version():
    for line in Path("pubspec.yaml").read_text(encoding="utf-8").splitlines():
        if line.startswith("version:"):
            return line.split(":", 1)[1].strip().split("+")[0]
    return ""


def stage_extra():
    """模拟用户在发布执行期间暂存了与发布无关的文件。"""
    if not (CONTROL / "stage-extra").exists():
        return
    Path("tool/extra.txt").write_text("v2\\n", encoding="utf-8")
    subprocess.run(["git", "add", "--", "tool/extra.txt"], check=True)


def store_check():
    log("store-check", ARGS)
    if (CONTROL / "storecheck.fail").exists():
        sys.exit(1)
    version = declared_version()
    for name, heading in (
        ("README.md", "## 当前版本"),
        ("README.en.md", "## Current Version"),
    ):
        lines = Path(name).read_text(encoding="utf-8").split("\\n")
        stripped = [line.strip() for line in lines]
        if heading not in stripped:
            print(name + " missing " + heading, file=sys.stderr)
            sys.exit(1)
        start = stripped.index(heading)
        declared = ""
        for line in lines[start + 1:]:
            if line.strip().startswith("## "):
                break
            match = re.search("`([^`]+)`", line)
            if match:
                declared = match.group(1).strip()
                break
        if declared != version:
            print(
                name + " version " + declared + " != " + version,
                file=sys.stderr,
            )
            sys.exit(1)
    stage_extra()
    sys.exit(0)


ARGS = sys.argv[1:]
if ARGS[:2] == ["tool/inkpaper.dart", "store-check"]:
    store_check()
if ARGS[:2] == ["tool/inkpaper.dart", "verify"]:
    log("verify", ARGS)
    sys.exit(1 if (CONTROL / "verify.fail").exists() else 0)
if len(ARGS) >= 3 and ARGS[:2] == ["tool/inkpaper.dart", "release"]:
    tag = ARGS[2]
    log("release", ARGS)
    if (CONTROL / "release.fail").exists():
        sys.exit(1)
    subprocess.run(["git", "tag", "-a", tag, "-m", "InkPaper " + tag], check=True)
    if not (CONTROL / "release.skip_push").exists():
        subprocess.run(["git", "push", "origin", tag], check=True)
    sys.exit(0)
print("unexpected fake dart args: " + " ".join(ARGS), file=sys.stderr)
sys.exit(2)
'''

RELEASE_FILES = ("CHANGELOG.md", "README.en.md", "README.md", "pubspec.yaml")


class _InterruptingInput:
    """模拟用户在版本输入阶段按 Ctrl+C。"""

    def readline(self):
        raise KeyboardInterrupt

    def isatty(self):
        return True


class _UnreadableInput:
    """非交互场景不应读取 stdin；读到就立刻失败。"""

    def readline(self):
        raise AssertionError("non-interactive run must not read stdin")

    def isatty(self):
        return True


class ReleaseCurrentEndToEndTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.base = Path(self.temp.name)
        self.origin = self.base / "origin.git"
        self.work = self.base / "work"
        self.fake_dir = self.base / "fake_dart"
        self.control = self.fake_dir / "control"

        subprocess.run(
            ["git", "init", "--bare", str(self.origin)],
            check=True,
            capture_output=True,
        )
        self.git("symbolic-ref", "HEAD", "refs/heads/main", cwd=self.origin)

        self.work.mkdir()
        self.git("init", "-b", "main", cwd=self.work)
        self.git("config", "user.email", "release-test@example.com", cwd=self.work)
        self.git("config", "user.name", "Release Test", cwd=self.work)
        self.git("remote", "add", "origin", GITHUB, cwd=self.work)
        # 只在本仓库把官方地址重写到本地 bare origin，保证测试绝不访问网络。
        self.git(
            "config",
            f"url.{self.origin.as_uri()}.insteadOf",
            GITHUB,
            cwd=self.work,
        )

        self.write("pubspec.yaml", f"name: inkpaper\nversion: {VERSION}+10271\n")
        self.write(
            "CHANGELOG.md",
            CHANGELOG_HEADER
            + f"## [{VERSION}] - 2026-12-13\n\n"
            "### 优化\n\n- **标签样式**：改为素纸胶囊。\n",
        )
        self.write("README.md", README_ZH)
        self.write("README.en.md", README_EN)
        self.write("tool/inkpaper.dart", "// fake tool for release tests\n")
        self.write("tool/extra.txt", "v1\n")
        self.fail_add = False
        self.commit_all("chore: init")
        self.git("tag", "-a", TAG, "-m", f"InkPaper {TAG}", cwd=self.work)
        self.git("push", "-u", "origin", "main", cwd=self.work)
        self.git("push", "origin", TAG, cwd=self.work)

        self.fake_dir.mkdir(parents=True)
        self.control.mkdir()
        self.fake = self.fake_dir / "dart.py"
        self.fake.write_text(FAKE_DART, encoding="utf-8")

    def tearDown(self):
        self.temp.cleanup()

    # ---- helpers ---------------------------------------------------------

    def git(self, *args, cwd=None, check=True):
        result = subprocess.run(
            ["git", *args],
            cwd=str(cwd or self.work),
            text=True,
            encoding="utf-8",
            errors="replace",
            capture_output=True,
            check=False,
        )
        if check and result.returncode != 0:
            raise AssertionError(
                f"git {' '.join(args)} failed: {result.stderr or result.stdout}"
            )
        return result

    def write(self, relpath, content):
        path = self.work / relpath
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def read(self, relpath):
        return (self.work / relpath).read_text(encoding="utf-8")

    def read_bytes(self, relpath):
        return (self.work / relpath).read_bytes()

    def write_bytes(self, relpath, content):
        path = self.work / relpath
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)

    def snapshot(self):
        return {name: self.read(name) for name in RELEASE_FILES}

    def snapshot_bytes(self):
        return {name: self.read_bytes(name) for name in RELEASE_FILES}

    def commit_all(self, message):
        self.git("add", "-A")
        self.git("commit", "-m", message)

    def add_user_changes(self):
        self.write("lib/splash.md", "ripple\n")
        self.commit_all("feat(splash): redesign launch screen with Zen Ink Ripple style")
        self.write("lib/periodic.md", "paper\n")
        self.commit_all(
            "fix(periodic-review): replace scrolled liquid glass with paper surfaces"
        )
        self.write(".github/workflows/ci.yml", "name: ci\n")
        self.commit_all("chore(ci): skip docs job")

    def head(self):
        return self.git("rev-parse", "HEAD").stdout.strip()

    def status(self):
        return self.git("status", "--porcelain=v1").stdout

    def remote_refs(self):
        result = self.git("ls-remote", "origin")
        refs = {}
        for line in result.stdout.splitlines():
            parts = line.split()
            if len(parts) >= 2:
                refs[parts[1]] = parts[0]
        return refs

    def remote_tag_commit(self, tag):
        refs = self.remote_refs()
        return refs.get(f"refs/tags/{tag}^{{}}", refs.get(f"refs/tags/{tag}"))

    def local_tag_exists(self, tag):
        return (
            self.git("rev-parse", "-q", "--verify", f"refs/tags/{tag}", check=False)
            .returncode
            == 0
        )

    def fake_calls(self):
        path = self.fake_dir / "calls.log"
        if not path.exists():
            return []
        return path.read_text(encoding="utf-8").splitlines()

    def fail_verify(self):
        (self.control / "verify.fail").write_text("1", encoding="utf-8")

    def fail_store_check(self):
        (self.control / "storecheck.fail").write_text("1", encoding="utf-8")

    def fail_release(self):
        (self.control / "release.fail").write_text("1", encoding="utf-8")

    def skip_release_push(self):
        (self.control / "release.skip_push").write_text("1", encoding="utf-8")

    def reject_push(self):
        hook = self.origin / "hooks" / "pre-receive"
        hook.write_text(
            "#!/bin/sh\necho 'rejected by test' >&2\nexit 1\n",
            encoding="utf-8",
        )
        hook.chmod(0o755)
        return hook

    def changed_files(self):
        result = self.git("show", "--pretty=format:", "--name-only", "HEAD")
        return sorted(line for line in result.stdout.splitlines() if line.strip())

    def assert_readme_synced(self, version, build):
        expected = f"`{version}`"
        for name, heading in (
            ("README.md", "## 当前版本"),
            ("README.en.md", "## Current Version"),
        ):
            content = self.read(name)
            lines = content.split("\n")
            stripped = [line.strip() for line in lines]
            self.assertIn(heading, stripped, name)
            start = stripped.index(heading)
            declared = ""
            for line in lines[start + 1 :]:
                if line.strip().startswith("## "):
                    break
                match = re.search(r"`([^`]+)`", line)
                if match:
                    declared = match.group(1).strip()
                    break
            self.assertEqual(declared, version, name)
            self.assertIn(expected, content, name)
            self.assertIn(f"version: {version}+{build}", content, name)
            self.assertNotIn(f"version: {VERSION}+10271", content, name)

    def runner(self, args, cwd, timeout):
        # 测试仓库用 url.<file>.insteadOf 把官方地址指到本地 bare origin。
        # git remote get-url 会返回展开后的 file:// 地址，这里改读原始配置，
        # 让被测的 origin 校验仍然看到官方地址；错误地址会原样返回。
        args = list(args)
        if self.fail_add and args[:3] == ["git", "add", "--"]:
            # 模拟部分文件已暂存后 git add 失败。
            subprocess.run(
                ["git", "add", "--", "pubspec.yaml", "CHANGELOG.md"],
                cwd=str(cwd),
                check=True,
                capture_output=True,
            )
            return subprocess.CompletedProcess(
                args, 1, "", "fatal: 模拟暂存失败"
            )
        if args[:3] == ["git", "remote", "get-url"]:
            push = "--push" in args
            keys = ["remote.origin.pushurl", "remote.origin.url"] if push else [
                "remote.origin.url"
            ]
            for key in keys:
                result = subprocess.run(
                    ["git", "config", "--get-all", key],
                    cwd=str(cwd),
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    capture_output=True,
                    check=False,
                )
                if result.returncode == 0 and result.stdout.strip():
                    return result
            return subprocess.CompletedProcess(args, 1, "", "")
        return release_current._default_runner(args, cwd, timeout)

    def run_release(
        self, *argv, stdin_text="", interactive=False, stdin=None, work=None
    ):
        stream = io.StringIO()
        code = release_current.main(
            list(argv),
            root=work or self.work,
            runner=self.runner,
            stream=stream,
            stdin=stdin if stdin is not None else io.StringIO(stdin_text),
            interactive=interactive,
            dart_cmd=(sys.executable, str(self.fake)),
            today=TODAY,
        )
        return code, stream.getvalue()

    # ---- happy path ------------------------------------------------------

    def test_auto_bumps_patch_and_build_then_repeat_skips(self):
        self.assertEqual(self.git("cat-file", "-t", TAG).stdout.strip(), "tag")
        self.add_user_changes()

        code, output = self.run_release()
        self.assertEqual(code, 0, output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272"
        )

        changelog = self.read("CHANGELOG.md")
        self.assertIn("## [1.1.169] - 2026-12-13", changelog)
        self.assertIn(
            "**启动画面**：启动封面改为水墨涟漪样式，开场更安静自然。",
            changelog,
        )
        self.assertIn(
            "**周期回顾**：回顾卡片改用纸面质感，翻看与阅读更清爽。",
            changelog,
        )
        self.assertNotIn("skip docs job", changelog)
        self.assertNotIn("chore(ci)", changelog)
        self.assert_readme_synced("1.1.169", 10272)

        self.assertEqual(self.changed_files(), list(RELEASE_FILES))
        self.assertEqual(self.status(), "")
        self.assertEqual(self.remote_refs()["refs/heads/main"], self.head())
        self.assertEqual(self.remote_tag_commit("v1.1.169"), self.head())
        self.assertEqual(
            self.fake_calls(),
            [
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
                "release tool/inkpaper.dart release v1.1.169",
            ],
        )

        before = self.head()
        code, output = self.run_release()
        self.assertEqual(code, 0, output)
        self.assertIn("已发布且没有新提交", output)
        self.assertEqual(self.head(), before)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272"
        )
        self.assertEqual(
            self.fake_calls()[-1], "release tool/inkpaper.dart release v1.1.169"
        )
        self.assertEqual(len(self.fake_calls()), 3)

    def test_dry_run_is_read_only_and_shows_notes(self):
        self.add_user_changes()
        before_head = self.head()
        before = self.snapshot()
        before_remote = self.remote_refs()

        code, output = self.run_release("--dry-run")
        self.assertEqual(code, 0, output)
        self.assertIn("试运行", output)
        self.assertIn("1.1.168+10271 -> 1.1.169+10272", output)
        self.assertIn("上次远端稳定版：v1.1.168", output)
        self.assertIn("自动建议：1.1.169", output)
        self.assertIn("启动画面", output)
        self.assertIn("周期回顾", output)
        self.assertIn("release v1.1.169", output)
        self.assertIn("未修改文件", output)

        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertFalse(self.local_tag_exists("v1.1.169"))
        self.assertEqual(self.fake_calls(), [])
        self.assertEqual(self.status(), "")

    def test_dry_run_with_version_is_read_only_and_never_prompts(self):
        self.add_user_changes()
        before = self.snapshot()
        before_head = self.head()

        code, output = self.run_release(
            "--dry-run",
            "--version",
            "1.1.172",
            interactive=True,
            stdin=_UnreadableInput(),
        )
        self.assertEqual(code, 0, output)
        self.assertIn("1.1.168+10271 -> 1.1.172+10272", output)
        self.assertIn("试运行", output)
        self.assertNotIn("版本号（回车用", output)
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.fake_calls(), [])

    def test_prepared_unpublished_version_keeps_existing_notes(self):
        custom = (
            CHANGELOG_HEADER
            + "## [1.1.169] - 2026-12-01\n\n"
            "### 新增\n\n- **自定义日志**：这段必须保留。\n\n"
            f"## [{VERSION}] - 2026-12-13\n\n"
            "### 优化\n\n- **标签样式**：改为素纸胶囊。\n"
        )
        self.write("pubspec.yaml", "name: inkpaper\nversion: 1.1.169+10272\n")
        self.write("CHANGELOG.md", custom)
        self.commit_all("chore(release): prepare v1.1.169")

        code, output = self.run_release("--dry-run")
        self.assertEqual(code, 0, output)
        self.assertIn("原样保留", output)
        self.assertIn("**自定义日志**：这段必须保留。", output)
        self.assertEqual(self.read("CHANGELOG.md"), custom)

        code, output = self.run_release()
        self.assertEqual(code, 0, output)
        self.assertIn("续发已准备但未发布的版本", output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272"
        )
        self.assertEqual(self.read("CHANGELOG.md"), custom)
        self.assert_readme_synced("1.1.169", 10272)
        self.assertEqual(self.remote_tag_commit("v1.1.169"), self.head())
        self.assertEqual(self.remote_refs()["refs/heads/main"], self.head())

    def test_unknown_change_gets_conservative_entry(self):
        self.write("lib/calendar.md", "calendar\n")
        self.commit_all("feat: add calendar heatmap")
        code, output = self.run_release()
        self.assertEqual(code, 0, output)
        changelog = self.read("CHANGELOG.md")
        self.assertIn("### 新增", changelog)
        self.assertIn("**新增功能**：新增一项功能，使用体验更完整。", changelog)
        self.assertNotIn("calendar heatmap", changelog)

    # ---- version selection ----------------------------------------------

    def test_interactive_enter_uses_suggestion(self):
        self.add_user_changes()

        code, output = self.run_release(stdin_text="\n", interactive=True)
        self.assertEqual(code, 0, output)
        self.assertIn("[选择] 上次远端稳定版：v1.1.168", output)
        self.assertIn("[选择] 自动建议：1.1.169（构建号 10272）", output)
        self.assertIn("版本号（回车用 1.1.169", output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272"
        )
        self.assert_readme_synced("1.1.169", 10272)
        self.assertEqual(self.remote_tag_commit("v1.1.169"), self.head())
        self.assertEqual(self.changed_files(), list(RELEASE_FILES))

    def test_interactive_accepts_custom_version_with_v_prefix(self):
        self.add_user_changes()

        code, output = self.run_release(stdin_text="v1.2.0\n", interactive=True)
        self.assertEqual(code, 0, output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.2.0+10272"
        )
        self.assertIn("## [1.2.0] - 2026-12-13", self.read("CHANGELOG.md"))
        self.assert_readme_synced("1.2.0", 10272)
        self.assertEqual(self.remote_tag_commit("v1.2.0"), self.head())
        self.assertEqual(
            self.fake_calls(),
            [
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
                "release tool/inkpaper.dart release v1.2.0",
            ],
        )

    def test_interactive_reprompts_until_valid_choice(self):
        self.add_user_changes()
        self.git("tag", "-a", "v1.1.169", "-m", "stale local tag")

        code, output = self.run_release(
            stdin_text="oops\n1.1.168\n\n1.1.170\n", interactive=True
        )
        self.assertEqual(code, 0, output)
        self.assertIn("格式无效", output)
        self.assertIn("必须高于上次稳定版 v1.1.168", output)
        self.assertIn("本地存在标签 v1.1.169", output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.170+10272"
        )
        self.assert_readme_synced("1.1.170", 10272)
        self.assertEqual(self.remote_tag_commit("v1.1.170"), self.head())
        self.assertTrue(self.local_tag_exists("v1.1.169"))

    def test_interactive_eof_cancels_without_changes(self):
        self.add_user_changes()
        before = self.snapshot()
        before_head = self.head()
        before_remote = self.remote_refs()

        code, output = self.run_release(stdin_text="", interactive=True)
        self.assertEqual(code, 1)
        self.assertIn("[取消]", output)
        self.assertIn("未修改任何文件", output)
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertEqual(self.fake_calls(), [])
        self.assertEqual(self.status(), "")

    def test_interactive_ctrl_c_cancels_without_changes(self):
        self.add_user_changes()
        before = self.snapshot()
        before_head = self.head()

        code, output = self.run_release(
            interactive=True, stdin=_InterruptingInput()
        )
        self.assertEqual(code, 1)
        self.assertIn("[取消]", output)
        self.assertIn("Ctrl+C", output)
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.fake_calls(), [])

    def test_version_flag_uses_requested_version_without_prompt(self):
        self.add_user_changes()

        code, output = self.run_release("--version", "v1.1.171")
        self.assertEqual(code, 0, output)
        self.assertNotIn("[选择] 上次远端稳定版", output)
        self.assertNotIn("版本号（回车用", output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.171+10272"
        )
        self.assert_readme_synced("1.1.171", 10272)
        self.assertEqual(self.remote_tag_commit("v1.1.171"), self.head())

    def test_version_flag_rejects_invalid_regressed_and_occupied(self):
        self.add_user_changes()
        before = self.snapshot()
        before_head = self.head()

        code, output = self.run_release("--version", "1.1")
        self.assertEqual(code, 1)
        self.assertIn("格式无效", output)

        code, output = self.run_release("--version", "1.1.168")
        self.assertEqual(code, 1)
        self.assertIn("必须高于上次稳定版 v1.1.168", output)

        self.git("tag", "-a", "v1.1.169", "-m", "stale local tag")
        code, output = self.run_release("--version", "1.1.169")
        self.assertEqual(code, 1)
        self.assertIn("本地存在标签 v1.1.169", output)

        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.fake_calls(), [])
        self.assertEqual(self.status(), "")

    def test_auto_mode_without_tty_uses_suggestion(self):
        self.add_user_changes()
        code, output = self.run_release(stdin=_UnreadableInput())
        self.assertEqual(code, 0, output)
        self.assertNotIn("[选择]", output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272"
        )
        self.assert_readme_synced("1.1.169", 10272)

    def test_prepared_custom_version_retry_keeps_build(self):
        self.add_user_changes()
        hook = self.reject_push()

        code, output = self.run_release(stdin_text="1.1.171\n", interactive=True)
        self.assertEqual(code, 1)
        self.assertIn("推送 main 失败", output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.171+10272"
        )
        self.assert_readme_synced("1.1.171", 10272)
        self.assertNotIn("refs/tags/v1.1.171", self.remote_refs())

        hook.unlink()
        code, output = self.run_release()
        self.assertEqual(code, 0, output)
        self.assertIn("续发已准备但未发布的版本 1.1.171+10272", output)
        self.assertEqual(
            self.read("pubspec.yaml").splitlines()[1], "version: 1.1.171+10272"
        )
        self.assert_readme_synced("1.1.171", 10272)
        self.assertEqual(self.remote_tag_commit("v1.1.171"), self.head())
        self.assertEqual(
            self.fake_calls(),
            [
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
                "release tool/inkpaper.dart release v1.1.171",
            ],
        )

    # ---- protection / failure paths -------------------------------------

    def test_wrong_origin_is_rejected(self):
        self.add_user_changes()
        self.git("remote", "set-url", "origin", "https://github.com/evil/InkPaper.git")
        before = self.head()
        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("origin", output)
        self.assertIn("StarLiu07/InkPaper", output)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.fake_calls(), [])

    def test_dirty_tree_is_rejected(self):
        self.write("notes.txt", "untracked\n")
        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("工作区不干净", output)
        self.assertEqual(self.fake_calls(), [])

    def test_non_main_branch_is_rejected(self):
        self.git("checkout", "-b", "feature")
        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("只能在 main", output)
        self.assertEqual(self.fake_calls(), [])

    def test_remote_main_must_be_fast_forwardable(self):
        other = self.base / "other"
        self.git("clone", str(self.origin), str(other), cwd=self.base)
        self.git("config", "user.email", "other@example.com", cwd=other)
        self.git("config", "user.name", "Other", cwd=other)
        (other / "diverged.txt").write_text("diverged\n", encoding="utf-8")
        self.git("add", "-A", cwd=other)
        self.git("commit", "-m", "feat: remote only change", cwd=other)
        self.git("push", "origin", "main", cwd=other)

        self.add_user_changes()
        before = self.head()
        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("快进", output)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.fake_calls(), [])

    def test_existing_local_tag_stops_before_verify(self):
        self.add_user_changes()
        self.git("tag", "-a", "v1.1.169", "-m", "conflict")
        before = self.head()
        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("本地存在标签", output)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.fake_calls(), [])

    def test_store_check_failure_restores_files_and_stops_before_push(self):
        self.add_user_changes()
        before = self.snapshot()
        before_head = self.head()
        before_remote = self.remote_refs()
        self.fail_store_check()

        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("store-check 未通过", output)
        self.assertIn("已恢复", output)
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertFalse(self.local_tag_exists("v1.1.169"))
        self.assertEqual(self.status(), "")
        self.assertEqual(
            self.fake_calls(), ["store-check tool/inkpaper.dart store-check"]
        )

    def test_verify_failure_restores_generated_files(self):
        self.add_user_changes()
        before = self.snapshot()
        before_head = self.head()
        before_remote = self.remote_refs()
        self.fail_verify()

        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("verify 未通过", output)
        self.assertIn("已恢复", output)
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertFalse(self.local_tag_exists("v1.1.169"))
        self.assertEqual(self.status(), "")
        self.assertEqual(
            self.fake_calls(),
            [
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
            ],
        )

    def test_restore_failure_is_reported_and_exits_nonzero(self):
        self.add_user_changes()
        before = self.snapshot_bytes()
        before_head = self.head()
        before_remote = self.remote_refs()
        self.fail_verify()

        real_write_bytes = Path.write_bytes

        def failing_write_bytes(path, data):
            if path.name == "CHANGELOG.md":
                raise PermissionError(13, "拒绝访问", str(path))
            return real_write_bytes(path, data)

        with mock.patch.object(Path, "write_bytes", failing_write_bytes):
            code, output = self.run_release()

        self.assertEqual(code, 1)
        self.assertIn("回滚未完成", output)
        self.assertIn("CHANGELOG.md", output)
        self.assertIn("拒绝访问", output)
        self.assertNotIn("已恢复", output)
        current = self.snapshot_bytes()
        self.assertNotEqual(current["CHANGELOG.md"], before["CHANGELOG.md"])
        for name in ("pubspec.yaml", "README.md", "README.en.md"):
            self.assertEqual(current[name], before[name], name)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertFalse(self.local_tag_exists("v1.1.169"))
        self.assertIn(" M CHANGELOG.md", self.status())

    def test_restore_keeps_line_endings_byte_exact(self):
        # 真实仓库里文件可能带 CRLF 或混合换行，回滚必须逐字节一致。
        # 与仓库一致的 .gitattributes 让 git status 认为干净，掩盖字节差异。
        self.write(".gitattributes", "* text=auto eol=lf\n")
        self.write_bytes(
            "CHANGELOG.md",
            self.read_bytes("CHANGELOG.md")
            .replace(b"\r\n", b"\n")
            .replace(b"\n", b"\r\n"),
        )
        self.write_bytes(
            "pubspec.yaml",
            self.read_bytes("pubspec.yaml")
            .replace(b"\r\n", b"\n")
            .replace(b"name: inkpaper\n", b"name: inkpaper\r\n", 1),
        )
        self.commit_all("chore: keep line endings out of the release diff")
        self.assertEqual(self.status(), "")
        self.add_user_changes()
        before = self.snapshot_bytes()
        self.assertIn(b"\r\n", before["CHANGELOG.md"])
        self.assertIn(b"name: inkpaper\r\n", before["pubspec.yaml"])
        self.assertIn(b"version: 1.1.168+10271\n", before["pubspec.yaml"])
        self.fail_verify()

        code, output = self.run_release()

        self.assertEqual(code, 1, output)
        self.assertIn("已恢复", output)
        self.assertEqual(self.snapshot_bytes(), before)
        self.assertEqual(self.status(), "")

    def test_staging_failure_unstages_release_files_only(self):
        self.add_user_changes()
        before = self.snapshot_bytes()
        before_head = self.head()
        before_remote = self.remote_refs()
        self.fail_add = True
        (self.control / "stage-extra").write_text("1", encoding="utf-8")

        code, output = self.run_release()

        self.assertEqual(code, 1, output)
        self.assertEqual(
            self.git("diff", "--cached", "--name-only").stdout.split(),
            ["tool/extra.txt"],
        )
        self.assertIn("暂存版本、日志与 README 失败", output)
        self.assertIn("已取消本次发布文件的暂存", output)
        self.assertEqual(self.snapshot_bytes(), before)
        staged_extra = self.git("show", ":tool/extra.txt").stdout
        self.assertNotEqual(
            staged_extra, self.git("show", "HEAD:tool/extra.txt").stdout
        )
        self.assertEqual(self.read("tool/extra.txt"), staged_extra)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertFalse(self.local_tag_exists("v1.1.169"))

    def test_push_failure_keeps_commit_for_recovery(self):
        self.add_user_changes()
        before_head = self.head()
        before_remote_main = self.remote_refs()["refs/heads/main"]
        self.reject_push()

        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("推送 main 失败", output)
        self.assertIn("git push origin main", output)
        self.assertNotEqual(self.head(), before_head)
        self.assertEqual(
            self.remote_refs()["refs/heads/main"], before_remote_main
        )
        self.assertNotIn("refs/tags/v1.1.169", self.remote_refs())
        self.assertEqual(self.status(), "")
        self.assertEqual(
            self.fake_calls(),
            [
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
            ],
        )

    def test_missing_remote_tag_is_reported(self):
        self.add_user_changes()
        self.skip_release_push()

        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("远端没有标签", output)
        self.assertEqual(self.remote_refs()["refs/heads/main"], self.head())
        self.assertTrue(self.local_tag_exists("v1.1.169"))
        self.assertNotIn("refs/tags/v1.1.169", self.remote_refs())
        self.assertEqual(
            self.fake_calls(),
            [
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
                "release tool/inkpaper.dart release v1.1.169",
            ],
        )

    def test_release_failure_keeps_pushed_commit_for_recovery(self):
        self.add_user_changes()
        before_head = self.head()
        self.fail_release()

        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("状态未知", output)
        self.assertIn("不要自动重试", output)
        self.assertIn("git tag -l v1.1.169", output)
        self.assertNotEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs()["refs/heads/main"], self.head())
        self.assertNotIn("refs/tags/v1.1.169", self.remote_refs())
        self.assertEqual(self.status(), "")
        self.assertEqual(
            self.fake_calls(),
            [
                "store-check tool/inkpaper.dart store-check",
                "verify tool/inkpaper.dart verify",
                "release tool/inkpaper.dart release v1.1.169",
            ],
        )


if __name__ == "__main__":
    unittest.main()
