#!/usr/bin/env python3
"""release_current 的隔离测试：git 与 dart 全部走 FakeRunner。"""

from __future__ import annotations

import io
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

GOOD_ORIGIN = "https://github.com/StarLiu07/InkPaper.git"
GOOD_SSH = "git@github.com:StarLiu07/InkPaper.git"
HEAD = "1" * 40
VERSION = "1.1.168"
TAG = f"v{VERSION}"
ACTIONS_URL = "https://github.com/StarLiu07/InkPaper/actions"


def completed(args, code=0, out="", err=""):
    return subprocess.CompletedProcess(args, code, out, err)


class FakeRunner:
    def __init__(
        self,
        *,
        fetch_urls=(GOOD_ORIGIN,),
        push_urls=(GOOD_ORIGIN,),
        branch="main",
        status="",
        local_tag=False,
        remote_tag=False,
        remote_main=HEAD,
        remote_rc=0,
        remote_err="",
        release_rc=0,
        release_exc=None,
    ):
        self.fetch_urls = list(fetch_urls)
        self.push_urls = list(push_urls)
        self.branch = branch
        self.status = status
        self.local_tag = local_tag
        self.remote_tag = remote_tag
        self.remote_main = remote_main
        self.remote_rc = remote_rc
        self.remote_err = remote_err
        self.release_rc = release_rc
        self.release_exc = release_exc
        self.calls = []

    def __call__(self, args, cwd, timeout=None):
        self.calls.append((list(args), timeout))
        if args == ["git", "remote", "get-url", "--all", "origin"]:
            return completed(args, out="\n".join(self.fetch_urls) + "\n")
        if args == ["git", "remote", "get-url", "--push", "--all", "origin"]:
            return completed(args, out="\n".join(self.push_urls) + "\n")
        if args == ["git", "branch", "--show-current"]:
            return completed(args, out=self.branch + "\n")
        if args == ["git", "status", "--porcelain=v1"]:
            return completed(args, out=self.status)
        if args == ["git", "rev-parse", "HEAD"]:
            return completed(args, out=HEAD + "\n")
        if args[:5] == ["git", "rev-parse", "-q", "--verify", f"refs/tags/{TAG}"]:
            if self.local_tag:
                return completed(args, out=HEAD + "\n")
            return completed(args, code=1, err="fatal: Needed a single revision")
        if args == ["git", "ls-remote", "origin", "refs/heads/main", f"refs/tags/{TAG}"]:
            if self.remote_rc:
                return completed(args, code=self.remote_rc, err=self.remote_err)
            lines = []
            if self.remote_main:
                lines.append(f"{self.remote_main}\trefs/heads/main")
            if self.remote_tag:
                lines.append(f"{HEAD}\trefs/tags/{TAG}")
            return completed(args, out="\n".join(lines))
        if args[0] in ("dart", "dart.bat") and "tool/inkpaper.dart" in args:
            if self.release_exc is not None:
                raise self.release_exc
            return completed(args, code=self.release_rc, out="Release tag pushed: v\n")
        raise AssertionError(f"unexpected command: {args}")

    def release_calls(self):
        return [
            call
            for call, _timeout in self.calls
            if call[0] in ("dart", "dart.bat") and "tool/inkpaper.dart" in call
        ]

    def release_timeouts(self):
        return [
            timeout
            for call, timeout in self.calls
            if call[0] in ("dart", "dart.bat") and "tool/inkpaper.dart" in call
        ]


class ReleaseCurrentTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        (self.root / "pubspec.yaml").write_text(
            "name: inkpaper\nversion: 1.1.168+10271\n", encoding="utf-8"
        )
        (self.root / "CHANGELOG.md").write_text(
            "# 更新日志\n\n"
            f"## [{VERSION}] - 2026-12-13\n\n"
            "### 优化\n\n- **标签样式**：改为素纸胶囊。\n",
            encoding="utf-8",
        )

    def tearDown(self):
        self.temp.cleanup()

    def run_main(self, runner, argv=()):
        stream = io.StringIO()
        with mock.patch.object(release_current, "find_dart", return_value="dart"):
            code = release_current.main(
                list(argv), runner=runner, root=self.root, stream=stream
            )
        return code, stream.getvalue()

    def test_success_triggers_existing_release_command(self):
        runner = FakeRunner()
        code, output = self.run_main(runner)
        self.assertEqual(code, 0, output)
        self.assertEqual(
            runner.release_calls(),
            [["dart", "tool/inkpaper.dart", "release", TAG]],
        )
        self.assertIn(ACTIONS_URL, output)
        self.assertIn("不等于发布成功", output)

    def test_release_command_has_no_timeout(self):
        runner = FakeRunner()
        code, output = self.run_main(runner)
        self.assertEqual(code, 0, output)
        self.assertEqual(runner.release_timeouts(), [None])

    def test_local_only_tag_is_error_and_does_not_release(self):
        runner = FakeRunner(local_tag=True)
        code, output = self.run_main(runner)
        self.assertEqual(code, 1, output)
        self.assertIn("本地存在标签", output)
        self.assertIn(f"git tag -d {TAG}", output)
        self.assertEqual(runner.release_calls(), [])

    def test_remote_tag_is_friendly_and_wins_over_main_mismatch(self):
        runner = FakeRunner(remote_tag=True, remote_main="2" * 40)
        code, output = self.run_main(runner)
        self.assertEqual(code, 0, output)
        self.assertIn("已存在", output)
        self.assertIn("不重复发布", output)
        self.assertEqual(runner.release_calls(), [])

    def test_network_error_is_reported_without_release(self):
        runner = FakeRunner(
            remote_rc=128, remote_err="Could not resolve host: github.com"
        )
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("网络", output)
        self.assertEqual(runner.release_calls(), [])

    def test_wrong_push_url_is_rejected(self):
        runner = FakeRunner(push_urls=("https://github.com/evil/InkPaper.git",))
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("origin", output)
        self.assertIn("StarLiu07/InkPaper", output)
        self.assertEqual(runner.release_calls(), [])

    def test_multiple_push_urls_are_rejected(self):
        runner = FakeRunner(push_urls=(GOOD_ORIGIN, "https://gitee.com/evil/InkPaper.git"))
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("唯一", output)
        self.assertEqual(runner.release_calls(), [])

    def test_wrong_fetch_url_is_rejected(self):
        runner = FakeRunner(fetch_urls=("https://github.com/evil/InkPaper.git",))
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("拉取", output)
        self.assertIn("StarLiu07/InkPaper", output)
        self.assertEqual(runner.release_calls(), [])

    def test_ssh_origin_is_accepted(self):
        runner = FakeRunner(fetch_urls=(GOOD_SSH,), push_urls=(GOOD_SSH,))
        code, output = self.run_main(runner)
        self.assertEqual(code, 0, output)
        self.assertEqual(len(runner.release_calls()), 1)

    def test_dirty_tree_including_untracked_is_rejected(self):
        runner = FakeRunner(status="?? 一键上线.cmd\n")
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("未跟踪", output)
        self.assertEqual(runner.release_calls(), [])

    def test_remote_main_mismatch_is_rejected(self):
        runner = FakeRunner(remote_main="2" * 40)
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("远端 main", output)
        self.assertEqual(runner.release_calls(), [])

    def test_missing_changelog_section_is_rejected(self):
        (self.root / "CHANGELOG.md").write_text(
            "# 更新日志\n\n## [1.1.167] - 2026-12-12\n", encoding="utf-8"
        )
        runner = FakeRunner()
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("CHANGELOG", output)
        self.assertEqual(runner.release_calls(), [])

    def test_dry_run_only_checks_and_never_releases(self):
        runner = FakeRunner()
        code, output = self.run_main(runner, ["--dry-run"])
        self.assertEqual(code, 0, output)
        self.assertIn("试运行", output)
        self.assertEqual(runner.release_calls(), [])

    def test_release_failure_reports_unknown_state(self):
        runner = FakeRunner(release_rc=1)
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("状态未知", output)
        self.assertIn(f"git tag -l {TAG}", output)
        self.assertIn(ACTIONS_URL, output)
        self.assertIn("不要自动重试", output)
        self.assertEqual(len(runner.release_calls()), 1)

    def test_release_exception_reports_unknown_state_without_retry(self):
        runner = FakeRunner(release_exc=OSError("dart exploded"))
        code, output = self.run_main(runner)
        self.assertEqual(code, 1)
        self.assertIn("状态未知", output)
        self.assertIn("dart exploded", output)
        self.assertIn(f"git tag -l {TAG}", output)
        self.assertIn(ACTIONS_URL, output)
        self.assertEqual(len(runner.release_calls()), 1)

    def test_cmd_skips_pause_for_dry_run(self):
        cmd = (SCRIPTS_DIR.parent / "一键上线.cmd").read_text(encoding="utf-8")
        self.assertIn('if not defined DRYRUN pause', cmd)


if __name__ == "__main__":
    unittest.main()
