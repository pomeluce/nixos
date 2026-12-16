import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import secrun


class SecrunTests(unittest.TestCase):
    def test_parse_rbw_uri_variants(self):
        self.assertEqual(
            secrun.parse_rbw_uri("rbw://openai"),
            secrun.RbwRef(item="openai", field="password", folder=None),
        )
        self.assertEqual(
            secrun.parse_rbw_uri("rbw://chromium-google/GOOGLE_API_KEY", "dev"),
            secrun.RbwRef(item="chromium-google", field="GOOGLE_API_KEY", folder="dev"),
        )
        self.assertEqual(
            secrun.parse_rbw_uri("rbw://my%20item/totp?folder=cloud%2Fprod", "dev"),
            secrun.RbwRef(item="my item", field="totp", folder="cloud/prod"),
        )

    def test_build_rbw_command_uses_end_of_options_marker(self):
        self.assertEqual(
            secrun.build_rbw_command(secrun.RbwRef(item="-leading-dash", field="password", folder="ops")),
            ["rbw", "get", "--folder", "ops", "--", "-leading-dash"],
        )

    def test_parse_rbw_uri_rejects_invalid(self):
        with self.assertRaises(secrun.SecrunError):
            secrun.parse_rbw_uri("rbw://")
        with self.assertRaises(secrun.SecrunError):
            secrun.parse_rbw_uri("rbw://item?unknown=1")

    def test_parse_env_file_supports_comments_exports_and_quotes(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            env_path = Path(tmpdir) / ".env"
            env_path.write_text(
                "\n".join(
                    [
                        "# comment",
                        "",
                        "PLAIN=value",
                        'export QUOTED="rbw://svc/api_key?folder=work"',
                        "SINGLE='literal # not comment'",
                    ]
                ),
                encoding="utf-8",
            )
            self.assertEqual(
                secrun.parse_env_file(env_path),
                [
                    ("PLAIN", "value"),
                    ("QUOTED", "rbw://svc/api_key?folder=work"),
                    ("SINGLE", "literal # not comment"),
                ],
            )

    def test_run_secrun_locks_before_exec_and_applies_nodump(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            nodump = Path(tmpdir) / "libnodump.so"
            nodump.write_text("", encoding="utf-8")

            calls: list[list[str]] = []
            stdins: list[object] = []

            def fake_run(cmd, **kwargs):
                calls.append(cmd)
                stdins.append(kwargs.get("stdin"))
                if cmd == ["rbw", "unlocked"]:
                    return subprocess.CompletedProcess(cmd, 1, "", "")
                if cmd == ["rbw", "get", "--field", "GOOGLE_API_KEY", "--", "chromium-google"]:
                    return subprocess.CompletedProcess(cmd, 0, "secret-val\n", "")
                if cmd == ["rbw", "get", "--", "db-pass"]:
                    return subprocess.CompletedProcess(cmd, 0, "db-secret\n", "")
                return subprocess.CompletedProcess(cmd, 0, "", "")

            exec_record: dict[str, object] = {}

            def fake_exec(file, args, env):
                exec_record["file"] = file
                exec_record["args"] = args
                exec_record["env"] = env
                exec_record["calls_at_exec"] = list(calls)

            with mock.patch("secrun.subprocess.run", side_effect=fake_run):
                rc = secrun.run_secrun(
                    [
                        "--no-dump",
                        "--sync",
                        "-e",
                        "GOOGLE_API_KEY=rbw://chromium-google/GOOGLE_API_KEY",
                        "-e",
                        "DB_PASS=rbw://db-pass",
                        "--",
                        "myapp",
                        "--flag",
                    ],
                    base_env={
                        "PATH": "/usr/bin",
                        "LD_PRELOAD": f"{nodump}:/tmp/other.so",
                        "SECRUN_NODUMP_LIB": str(nodump),
                    },
                    exec_fn=fake_exec,
                )

            self.assertEqual(rc, 0)
            self.assertEqual(exec_record["file"], "myapp")
            self.assertEqual(exec_record["args"], ["myapp", "--flag"])
            env = exec_record["env"]
            self.assertEqual(env["GOOGLE_API_KEY"], "secret-val")
            self.assertEqual(env["DB_PASS"], "db-secret")
            self.assertEqual(env["LD_PRELOAD"], f"{nodump}:/tmp/other.so")
            self.assertNotIn("SECRUN_NODUMP_LIB", env)
            self.assertTrue(all(val == subprocess.DEVNULL for val in stdins))
            self.assertEqual(
                exec_record["calls_at_exec"],
                [
                    ["rbw", "unlocked"],
                    ["rbw", "unlock"],
                    ["rbw", "sync"],
                    ["rbw", "get", "--field", "GOOGLE_API_KEY", "--", "chromium-google"],
                    ["rbw", "get", "--", "db-pass"],
                    ["rbw", "lock"],
                ],
            )

    def test_run_secrun_locks_on_resolution_failure(self):
        calls: list[list[str]] = []

        def fake_run(cmd, **kwargs):
            calls.append(cmd)
            if cmd == ["rbw", "unlocked"]:
                return subprocess.CompletedProcess(cmd, 0, "", "")
            if cmd == ["rbw", "get", "--", "missing-item"]:
                raise subprocess.CalledProcessError(1, cmd, stderr="not found")
            return subprocess.CompletedProcess(cmd, 0, "", "")

        with mock.patch("secrun.subprocess.run", side_effect=fake_run):
            with self.assertRaises(secrun.SecrunError):
                secrun.run_secrun(
                    ["-e", "SECRET=rbw://missing-item", "--", "true"],
                    base_env={"PATH": "/usr/bin"},
                )

        self.assertEqual(
            calls,
            [
                ["rbw", "unlocked"],
                ["rbw", "get", "--", "missing-item"],
                ["rbw", "lock"],
            ],
        )

    def test_run_secrun_rejects_empty_secret_and_locks(self):
        calls: list[list[str]] = []

        def fake_run(cmd, **kwargs):
            calls.append(cmd)
            if cmd == ["rbw", "unlocked"]:
                return subprocess.CompletedProcess(cmd, 0, "", "")
            if cmd == ["rbw", "get", "--field", "NON_EXISTENT", "--", "item"]:
                return subprocess.CompletedProcess(cmd, 0, "\n", "")
            return subprocess.CompletedProcess(cmd, 0, "", "")

        with mock.patch("secrun.subprocess.run", side_effect=fake_run):
            with self.assertRaises(secrun.SecrunError):
                secrun.run_secrun(
                    ["-e", "SECRET=rbw://item/NON_EXISTENT", "--", "true"],
                    base_env={"PATH": "/usr/bin"},
                )

        self.assertEqual(
            calls,
            [
                ["rbw", "unlocked"],
                ["rbw", "get", "--field", "NON_EXISTENT", "--", "item"],
                ["rbw", "lock"],
            ],
        )

    def test_run_secrun_locks_on_sync_failure(self):
        calls: list[list[str]] = []

        def fake_run(cmd, **kwargs):
            calls.append(cmd)
            if cmd == ["rbw", "unlocked"]:
                return subprocess.CompletedProcess(cmd, 1, "", "")
            if cmd == ["rbw", "sync"]:
                raise subprocess.CalledProcessError(1, cmd, stderr="network error")
            return subprocess.CompletedProcess(cmd, 0, "", "")

        with mock.patch("secrun.subprocess.run", side_effect=fake_run):
            with self.assertRaises(secrun.SecrunError):
                secrun.run_secrun(
                    ["--sync", "-e", "SECRET=rbw://item", "--", "true"],
                    base_env={"PATH": "/usr/bin"},
                )

        self.assertEqual(
            calls,
            [
                ["rbw", "unlocked"],
                ["rbw", "unlock"],
                ["rbw", "sync"],
                ["rbw", "lock"],
            ],
        )

    def test_run_secrun_keep_unlocked_skips_lock(self):
        calls: list[list[str]] = []

        def fake_run(cmd, **kwargs):
            calls.append(cmd)
            if cmd == ["rbw", "unlocked"]:
                return subprocess.CompletedProcess(cmd, 0, "", "")
            if cmd == ["rbw", "code", "--folder", "work", "--", "github"]:
                return subprocess.CompletedProcess(cmd, 0, "123456\n", "")
            return subprocess.CompletedProcess(cmd, 0, "", "")

        exec_env: dict[str, str] = {}

        def fake_exec(_file, _args, env):
            exec_env.update(env)

        with mock.patch("secrun.subprocess.run", side_effect=fake_run):
            rc = secrun.run_secrun(
                ["--keep-unlocked", "--folder", "work", "-e", "OTP=rbw://github/totp", "echo"],
                base_env={"PATH": "/usr/bin"},
                exec_fn=fake_exec,
            )

        self.assertEqual(rc, 0)
        self.assertEqual(exec_env["OTP"], "123456")
        self.assertEqual(
            calls,
            [
                ["rbw", "unlocked"],
                ["rbw", "code", "--folder", "work", "--", "github"],
            ],
        )


if __name__ == "__main__":
    unittest.main()
