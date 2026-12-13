#!/usr/bin/env python3
"""release_current 的隔离端到端测试。

所有测试都在临时目录里建真实的本地 git 仓库与 bare origin（通过
url.<file>.insteadOf 把官方 GitHub 地址重写到临时仓库），远端写入不会
离开本机；dart 用本地假脚本替代，只记录调用并在需要时模拟失败。
"""

from __future__ import annotations

import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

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

FAKE_DART = '''#!/usr/bin/env python3
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
CONTROL = BASE / "control"


def log(kind, args):
    with (BASE / "calls.log").open("a", encoding="utf-8") as handle:
        handle.write(kind + " " + " ".join(args) + "\\n")


args = sys.argv[1:]
if args[:2] == ["tool/inkpaper.dart", "verify"]:
    log("verify", args)
    sys.exit(1 if (CONTROL / "verify.fail").exists() else 0)
if len(args) >= 3 and args[:2] == ["tool/inkpaper.dart", "release"]:
    tag = args[2]
    log("release", args)
    if (CONTROL / "release.fail").exists():
        sys.exit(1)
    subprocess.run(["git", "tag", "-a", tag, "-m", "InkPaper " + tag], check=True)
    if not (CONTROL / "release.skip_push").exists():
        subprocess.run(["git", "push", "origin", tag], check=True)
    sys.exit(0)
print("unexpected fake dart args: " + " ".join(args), file=sys.stderr)
sys.exit(2)
'''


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
        self.write("tool/inkpaper.dart", "// fake tool for release tests\n")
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

    def fail_release(self):
        (self.control / "release.fail").write_text("1", encoding="utf-8")

    def skip_release_push(self):
        (self.control / "release.skip_push").write_text("1", encoding="utf-8")

    def runner(self, args, cwd, timeout):
        # 测试仓库用 url.<file>.insteadOf 把官方地址指到本地 bare origin。
        # git remote get-url 会返回展开后的 file:// 地址，这里改读原始配置，
        # 让被测的 origin 校验仍然看到官方地址；错误地址会原样返回。
        args = list(args)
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

    def run_release(self, *argv, work=None):
        stream = io.StringIO()
        code = release_current.main(
            list(argv),
            root=work or self.work,
            runner=self.runner,
            stream=stream,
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
        self.assertEqual(self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272")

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

        changed = [
            line
            for line in self.git(
                "show", "--pretty=format:", "--name-only", "HEAD"
            ).stdout.splitlines()
            if line.strip()
        ]
        self.assertEqual(sorted(changed), ["CHANGELOG.md", "pubspec.yaml"])
        self.assertEqual(self.status(), "")
        self.assertEqual(self.remote_refs()["refs/heads/main"], self.head())
        self.assertEqual(self.remote_tag_commit("v1.1.169"), self.head())
        self.assertEqual(
            self.fake_calls(),
            [
                "verify tool/inkpaper.dart verify",
                "release tool/inkpaper.dart release v1.1.169",
            ],
        )

        before = self.head()
        code, output = self.run_release()
        self.assertEqual(code, 0, output)
        self.assertIn("已发布且没有新提交", output)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272")
        self.assertEqual(self.fake_calls()[-1], "release tool/inkpaper.dart release v1.1.169")
        self.assertEqual(len(self.fake_calls()), 2)

    def test_dry_run_is_read_only_and_shows_notes(self):
        self.add_user_changes()
        before_head = self.head()
        before_pubspec = self.read("pubspec.yaml")
        before_changelog = self.read("CHANGELOG.md")
        before_remote = self.remote_refs()

        code, output = self.run_release("--dry-run")
        self.assertEqual(code, 0, output)
        self.assertIn("试运行", output)
        self.assertIn("1.1.168+10271 -> 1.1.169+10272", output)
        self.assertIn("启动画面", output)
        self.assertIn("周期回顾", output)
        self.assertIn("release v1.1.169", output)
        self.assertIn("未修改文件", output)

        self.assertEqual(self.read("pubspec.yaml"), before_pubspec)
        self.assertEqual(self.read("CHANGELOG.md"), before_changelog)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertFalse(self.local_tag_exists("v1.1.169"))
        self.assertEqual(self.fake_calls(), [])
        self.assertEqual(self.status(), "")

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
        self.assertEqual(self.read("pubspec.yaml").splitlines()[1], "version: 1.1.169+10272")
        self.assertEqual(self.read("CHANGELOG.md"), custom)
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

    def test_verify_failure_restores_generated_files(self):
        self.add_user_changes()
        before_head = self.head()
        before_pubspec = self.read("pubspec.yaml")
        before_changelog = self.read("CHANGELOG.md")
        before_remote = self.remote_refs()
        self.fail_verify()

        code, output = self.run_release()
        self.assertEqual(code, 1)
        self.assertIn("verify 未通过", output)
        self.assertIn("已恢复", output)
        self.assertEqual(self.read("pubspec.yaml"), before_pubspec)
        self.assertEqual(self.read("CHANGELOG.md"), before_changelog)
        self.assertEqual(self.head(), before_head)
        self.assertEqual(self.remote_refs(), before_remote)
        self.assertFalse(self.local_tag_exists("v1.1.169"))
        self.assertEqual(self.status(), "")
        self.assertEqual(self.fake_calls(), ["verify tool/inkpaper.dart verify"])

    def test_push_failure_keeps_commit_for_recovery(self):
        self.add_user_changes()
        before_head = self.head()
        before_remote_main = self.remote_refs()["refs/heads/main"]
        hook = self.origin / "hooks" / "pre-receive"
        hook.write_text(
            "#!/bin/sh\necho 'rejected by test' >&2\nexit 1\n",
            encoding="utf-8",
        )
        hook.chmod(0o755)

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
        self.assertEqual(self.fake_calls(), ["verify tool/inkpaper.dart verify"])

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
                "verify tool/inkpaper.dart verify",
                "release tool/inkpaper.dart release v1.1.169",
            ],
        )


if __name__ == "__main__":
    unittest.main()
