#!/usr/bin/env python3
"""Installer fail-closed regressions; never touch the user's installed app."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class InstallSafetyTests(unittest.TestCase):
    def check_refusal(self, process_status, expected_message):
        with tempfile.TemporaryDirectory(prefix="systempulse-install-test-") as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            (root / "dist" / "SystemPulse.app").mkdir(parents=True)
            script = root / "scripts" / "install-local.sh"
            shutil.copyfile(Path(__file__).with_name("install-local.sh"), script)
            commands = root / "commands"
            commands.mkdir()
            pgrep = commands / "pgrep"
            pgrep.write_text(f"#!/bin/sh\nexit {process_status}\n")
            pgrep.chmod(0o755)
            marker = root / "unexpected-action"
            for name in ["pkill", "kill", "rm", "mkdir", "ditto", "xattr", "plutil", "codesign", "open"]:
                command = commands / name
                command.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$INSTALL_TEST_MARKER"\nexit 99\n')
                command.chmod(0o755)
            environment = dict(os.environ)
            environment["HOME"] = str(root / "home")
            environment["PATH"] = str(commands) + os.pathsep + environment["PATH"]
            environment["INSTALL_TEST_MARKER"] = str(marker)
            result = subprocess.run(["/bin/bash", str(script)], env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertIn(expected_message, result.stderr)
            self.assertFalse(marker.exists(), "Refusal must happen before signals, replacement or quarantine changes")

    def test_running_app_requires_normal_quit_before_any_mutation(self):
        self.check_refusal(0, "Quit SystemPulse normally")

    def test_process_query_error_does_not_authorize_replacement(self):
        self.check_refusal(2, "Could not verify that SystemPulse is stopped")

    def test_incomplete_source_preserves_the_installation(self):
        self.check_refusal(1, "Source bundle is incomplete")

    def test_invalid_home_refuses_before_any_mutation(self):
        with tempfile.TemporaryDirectory(prefix="systempulse-install-home-test-") as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            (root / "dist" / "SystemPulse.app").mkdir(parents=True)
            script = root / "scripts" / "install-local.sh"
            shutil.copyfile(Path(__file__).with_name("install-local.sh"), script)
            environment = dict(os.environ)
            environment["HOME"] = "relative/home"
            result = subprocess.run(["/bin/bash", str(script)], env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertIn("HOME must be a non-empty absolute path", result.stderr)

    def test_failed_staged_copy_preserves_existing_installation(self):
        with tempfile.TemporaryDirectory(prefix="systempulse-install-stage-test-") as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            source = root / "dist" / "SystemPulse.app"
            (source / "Contents" / "MacOS").mkdir(parents=True)
            (source / "Contents" / "Resources").mkdir(parents=True)
            exe = source / "Contents" / "MacOS" / "SystemPulse"
            exe.write_text("#!/bin/sh\n")
            exe.chmod(0o755)
            (source / "Contents" / "Resources" / "AppIcon.icns").write_bytes(b"icon")
            (source / "Contents" / "Info.plist").write_text("<plist/>")

            home = root / "home"
            installed = home / "Applications" / "SystemPulse.app"
            (installed / "Contents").mkdir(parents=True)
            sentinel = installed / "Contents" / "sentinel.txt"
            sentinel.write_text("existing-good-install")

            script = root / "scripts" / "install-local.sh"
            shutil.copyfile(Path(__file__).with_name("install-local.sh"), script)
            commands = root / "commands"
            commands.mkdir()
            for name, code in [("pgrep", 1), ("plutil", 0), ("codesign", 0), ("ditto", 1)]:
                cmd = commands / name
                cmd.write_text(f"#!/bin/sh\nexit {code}\n")
                cmd.chmod(0o755)

            environment = dict(os.environ)
            environment["HOME"] = str(home)
            environment["PATH"] = str(commands) + os.pathsep + environment["PATH"]
            result = subprocess.run(["/bin/bash", str(script)], env=environment, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertTrue(sentinel.exists(), "Existing installation must survive a failed staged copy")
            self.assertEqual(sentinel.read_text(), "existing-good-install")


if __name__ == "__main__":
    unittest.main()
