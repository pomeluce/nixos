import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import types
import unittest
from pathlib import Path
from unittest import mock

import patcher

PATCHELF = shutil.which("patchelf")


def make_unpatched_elf_copy(dst: Path, mode: int = 0o755) -> str:
    """Copy a real ELF executable to dst and set its interpreter to generic FHS ld.so."""
    assert PATCHELF is not None
    orig_interp = subprocess.run(
        [PATCHELF, "--print-interpreter", PATCHELF],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()
    shutil.copyfile(PATCHELF, dst)
    subprocess.run(
        [PATCHELF, "--set-interpreter", "/lib64/ld-linux-x86-64.so.2", str(dst)],
        check=True,
        capture_output=True,
    )
    os.chmod(dst, mode)
    return orig_interp


def read_interp(path: Path) -> str:
    assert PATCHELF is not None
    return subprocess.run(
        [PATCHELF, "--print-interpreter", str(path)],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()


class PatcherUnitTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()

    def _version_dir(self, version: str = "2.43.1") -> Path:
        path = self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME / version
        path.mkdir(parents=True, exist_ok=True)
        return path

    def test_valid_version_names(self) -> None:
        for ok in ("2.43.1", "1.0.0-rc1+build", "v2", "abc_123"):
            self.assertTrue(patcher.is_valid_version_name(ok), ok)
        for bad in ("", ".", "..", ".tmp", ".2.43.1", "../escape", "a/b", "2.43 1"):
            self.assertFalse(patcher.is_valid_version_name(bad), bad)

    def test_main_rejects_missing_home_and_invalid_interpreter(self) -> None:
        missing = self.home / "does-not-exist"
        self.assertEqual(
            patcher.main(["--home", str(missing), "--interpreter", "/nix/store/x/ld.so"]),
            1,
        )
        self.assertEqual(
            patcher.main(["--home", str(self.home), "--interpreter", "relative/ld.so"]),
            2,
        )

    def test_skips_non_elf_and_hidden_version_dirs(self) -> None:
        ver_dir = self._version_dir("2.43.1")
        target = ver_dir / patcher.TARGET_NAME
        target.write_bytes(b"#!/bin/sh\necho hi\n")
        os.chmod(target, 0o755)

        hidden_dir = self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME / ".staging"
        hidden_dir.mkdir(parents=True, exist_ok=True)
        hidden_target = hidden_dir / patcher.TARGET_NAME
        hidden_target.write_bytes(b"\x7fELFnotreally")
        os.chmod(hidden_target, 0o755)

        recent = patcher.RecentIdentities()
        self.assertEqual(
            patcher.patch_version_dir(self.home, "2.43.1", "/nix/store/x/ld.so", "patchelf", recent),
            "skipped",
        )
        self.assertEqual(
            patcher.patch_version_dir(self.home, ".staging", "/nix/store/x/ld.so", "patchelf", recent),
            "skipped",
        )
        results = patcher.scan_all_versions(self.home, "/nix/store/x/ld.so", "patchelf", recent)
        self.assertEqual(results, {"2.43.1": "skipped"})

    def test_rejects_symlinks_at_every_level(self) -> None:
        outside = Path(self.tmp.name) / "outside"
        outside.mkdir()
        outside_bin = outside / patcher.TARGET_NAME
        outside_bin.write_bytes(b"\x7fELFpayload")
        os.chmod(outside_bin, 0o755)

        with mock.patch.object(patcher, "read_interpreter_fd") as mock_read:
            # 1. Symlink at language_server
            ver_dir = self._version_dir("1.0.0")
            (ver_dir / patcher.TARGET_NAME).symlink_to(outside_bin)
            self.assertEqual(
                patcher.patch_version_dir(
                    self.home, "1.0.0", "/nix/store/x/ld.so", "patchelf", patcher.RecentIdentities()
                ),
                "skipped",
            )

            # 2. Symlink at <version>
            (self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME / "2.0.0").symlink_to(
                outside
            )
            self.assertEqual(
                patcher.patch_version_dir(
                    self.home, "2.0.0", "/nix/store/x/ld.so", "patchelf", patcher.RecentIdentities()
                ),
                "skipped",
            )

            # 3. Symlink at bin
            shutil.rmtree(self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME)
            outside_bin_dir = Path(self.tmp.name) / "outside-bin"
            (outside_bin_dir / "3.0.0").mkdir(parents=True)
            shutil.copyfile(outside_bin, outside_bin_dir / "3.0.0" / patcher.TARGET_NAME)
            os.chmod(outside_bin_dir / "3.0.0" / patcher.TARGET_NAME, 0o755)
            (self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME).symlink_to(outside_bin_dir)
            self.assertEqual(
                patcher.patch_version_dir(
                    self.home, "3.0.0", "/nix/store/x/ld.so", "patchelf", patcher.RecentIdentities()
                ),
                "skipped",
            )

            # 4. Symlink at .antigravity-server
            shutil.rmtree(self.home / patcher.SERVER_DIR_NAME)
            outside_server = Path(self.tmp.name) / "outside-server"
            (outside_server / "bin" / "4.0.0").mkdir(parents=True)
            shutil.copyfile(outside_bin, outside_server / "bin" / "4.0.0" / patcher.TARGET_NAME)
            os.chmod(outside_server / "bin" / "4.0.0" / patcher.TARGET_NAME, 0o755)
            (self.home / patcher.SERVER_DIR_NAME).symlink_to(outside_server)
            self.assertEqual(
                patcher.patch_version_dir(
                    self.home, "4.0.0", "/nix/store/x/ld.so", "patchelf", patcher.RecentIdentities()
                ),
                "skipped",
            )
            mock_read.assert_not_called()

    def test_cleans_up_temp_file_on_patchelf_failure_timeout_and_orphans(self) -> None:
        ver_dir = self._version_dir("2.43.1")
        target = ver_dir / patcher.TARGET_NAME
        target.write_bytes(b"\x7fELFdummy")
        os.chmod(target, 0o755)

        orphan = ver_dir / f"{patcher.TEMP_PREFIX}999.deadbeef"
        orphan.write_bytes(b"stale")
        outside = Path(self.tmp.name) / "keep-me"
        outside.write_text("safe")
        symlink_orphan = ver_dir / f"{patcher.TEMP_PREFIX}symlink"
        symlink_orphan.symlink_to(outside)

        with (
            mock.patch.object(patcher, "read_interpreter_fd", return_value="/lib64/ld-linux-x86-64.so.2"),
            mock.patch.object(
                subprocess,
                "run",
                side_effect=subprocess.TimeoutExpired(cmd=["patchelf"], timeout=30),
            ),
        ):
            results = patcher.scan_all_versions(
                self.home,
                "/nix/store/glibc/lib/ld.so",
                "patchelf",
                patcher.RecentIdentities(),
                cleanup_temps=True,
            )

        self.assertEqual(results, {"2.43.1": "failed"})
        self.assertFalse(orphan.exists())
        self.assertTrue(symlink_orphan.is_symlink())
        self.assertTrue(outside.exists())
        remaining_temps = [
            p.name
            for p in ver_dir.iterdir()
            if p.name.startswith(patcher.TEMP_PREFIX) and not p.is_symlink()
        ]
        self.assertEqual(remaining_temps, [])
        self.assertEqual(target.read_bytes(), b"\x7fELFdummy")

    def test_preserves_concurrent_chmod_strips_special_bits_and_aborts_on_rewrite(self) -> None:
        ver_dir = self._version_dir("2.43.1")
        target = ver_dir / patcher.TARGET_NAME
        target.write_bytes(b"\x7fELF-v1")
        os.chmod(target, 0o750)
        target_interp = "/nix/store/glibc/lib/ld.so"

        # Case 1: chmod (0750 -> 0755) occurs during patchelf; latest rwx bits win and special bits are stripped.
        real_stat = os.stat

        def stat_with_suid(path, *args, **kwargs):
            st = real_stat(path, *args, **kwargs)
            if path == patcher.TARGET_NAME:
                # Simulate SUID/SGID/sticky bits without requiring CAP_FSETID in build sandboxes.
                return types.SimpleNamespace(
                    st_mode=st.st_mode | 0o7000,
                    st_dev=st.st_dev,
                    st_ino=st.st_ino,
                    st_size=st.st_size,
                    st_mtime_ns=st.st_mtime_ns,
                )
            return st

        def fake_set_with_chmod(ver_fd: int, filename: str, interp: str, _bin: str) -> bool:
            os.chmod(target, 0o755)
            return True

        with (
            mock.patch.object(os, "stat", side_effect=stat_with_suid),
            mock.patch.object(
                patcher,
                "read_interpreter_fd",
                side_effect=["/lib64/ld-linux-x86-64.so.2", target_interp],
            ),
            mock.patch.object(patcher, "set_interpreter_in_dir", side_effect=fake_set_with_chmod),
        ):
            res = patcher.patch_version_dir(
                self.home, "2.43.1", target_interp, "patchelf", patcher.RecentIdentities()
            )
        self.assertEqual(res, "patched")
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o755)

        # Case 2: target is concurrently rewritten while patching; abort replace to avoid clobber.
        def fake_set_with_rewrite(ver_fd: int, filename: str, interp: str, _bin: str) -> bool:
            target.write_bytes(b"\x7fELF-v2-newer-longer")
            os.chmod(target, 0o755)
            return True

        with (
            mock.patch.object(
                patcher,
                "read_interpreter_fd",
                side_effect=["/lib64/ld-linux-x86-64.so.2", target_interp],
            ),
            mock.patch.object(patcher, "set_interpreter_in_dir", side_effect=fake_set_with_rewrite),
        ):
            res = patcher.patch_version_dir(
                self.home, "2.43.1", target_interp, "patchelf", patcher.RecentIdentities()
            )
        self.assertEqual(res, "skipped")
        self.assertEqual(target.read_bytes(), b"\x7fELF-v2-newer-longer")
        self.assertEqual(
            [p for p in ver_dir.iterdir() if p.name.startswith(patcher.TEMP_PREFIX)],
            [],
        )


@unittest.skipUnless(PATCHELF, "patchelf not available in PATH")
class PatcherIntegrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()

    def test_real_elf_patch_idempotency_hardlink_safety_and_glibc_upgrade(self) -> None:
        assert PATCHELF is not None
        ver_dir = self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME / "2.43.1"
        ver_dir.mkdir(parents=True)
        outside_orig = Path(self.tmp.name) / "outside-hardlink-source"
        real_interp = make_unpatched_elf_copy(outside_orig, mode=0o644)
        target = ver_dir / patcher.TARGET_NAME
        os.link(outside_orig, target)

        recent = patcher.RecentIdentities()
        # Non-executable (0644) is skipped until chmod +x.
        self.assertEqual(
            patcher.patch_version_dir(self.home, "2.43.1", real_interp, PATCHELF, recent),
            "skipped",
        )
        self.assertEqual(read_interp(target), "/lib64/ld-linux-x86-64.so.2")

        os.chmod(target, 0o755)
        self.assertEqual(
            patcher.patch_version_dir(self.home, "2.43.1", real_interp, PATCHELF, recent),
            "patched",
        )
        self.assertEqual(read_interp(target), real_interp)
        # Atomic replace breaks hardlink so external file inode is never modified.
        self.assertEqual(read_interp(outside_orig), "/lib64/ld-linux-x86-64.so.2")
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o755)

        # Verify patched binary actually executes.
        run_res = subprocess.run([str(target), "--version"], capture_output=True, text=True, check=False)
        self.assertEqual(run_res.returncode, 0)

        # Idempotent both with cache and with fresh cache.
        self.assertEqual(
            patcher.patch_version_dir(self.home, "2.43.1", real_interp, PATCHELF, recent),
            "unchanged",
        )
        self.assertEqual(
            patcher.patch_version_dir(
                self.home, "2.43.1", real_interp, PATCHELF, patcher.RecentIdentities()
            ),
            "unchanged",
        )

        # Simulates glibc update after nixos-rebuild switch: re-patches to new interpreter path.
        upgraded_interp = "/nix/store/00000000000000000000000000000000-glibc-new/lib/ld-linux-x86-64.so.2"
        self.assertEqual(
            patcher.patch_version_dir(
                self.home, "2.43.1", upgraded_interp, PATCHELF, patcher.RecentIdentities()
            ),
            "patched",
        )
        self.assertEqual(read_interp(target), upgraded_interp)

    def test_inotify_watcher_end_to_end_lifecycle(self) -> None:
        assert PATCHELF is not None
        probe = Path(self.tmp.name) / "probe"
        real_interp = make_unpatched_elf_copy(probe, mode=0o755)

        watcher = patcher.AntigravityWatcher(self.home, real_interp, PATCHELF)
        self.addCleanup(watcher.close)
        watcher.reconcile(cleanup_temps=True)

        # Before .antigravity-server exists, home is watched.
        self.assertIn(("home", None), watcher.watched_roles)

        # Create .antigravity-server/bin/2.43.1 and drop non-executable binary first.
        ver1 = self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME / "2.43.1"
        ver1.mkdir(parents=True)
        watcher.process_pending()
        self.assertNotIn(("home", None), watcher.watched_roles)
        self.assertIn(("version", "2.43.1"), watcher.watched_roles)

        bin1 = ver1 / patcher.TARGET_NAME
        shutil.copyfile(probe, bin1)
        os.chmod(bin1, 0o644)
        watcher.process_pending()
        self.assertEqual(read_interp(bin1), "/lib64/ld-linux-x86-64.so.2")

        # chmod +x triggers IN_ATTRIB -> patches automatically.
        os.chmod(bin1, 0o755)
        watcher.process_pending()
        self.assertEqual(read_interp(bin1), real_interp)

        # Self-triggered IN_MOVED_TO is swallowed without spawning patchelf again.
        with mock.patch.object(patcher, "read_interpreter_fd") as mock_read:
            watcher.process_pending()
            mock_read.assert_not_called()

        # Moving .antigravity-server away detaches stale watches and re-watches home.
        backup = self.home / ".antigravity-server.bak"
        (self.home / patcher.SERVER_DIR_NAME).rename(backup)
        watcher.process_pending()
        self.assertIn(("home", None), watcher.watched_roles)
        self.assertNotIn(("server", None), watcher.watched_roles)
        self.assertNotIn(("version", "2.43.1"), watcher.watched_roles)

        # Writes into the moved backup directory must never be patched.
        bak_ver = backup / "bin" / "9.9.9"
        bak_ver.mkdir(parents=True)
        bak_bin = bak_ver / patcher.TARGET_NAME
        shutil.copyfile(probe, bak_bin)
        os.chmod(bak_bin, 0o755)
        watcher.process_pending()
        self.assertEqual(read_interp(bak_bin), "/lib64/ld-linux-x86-64.so.2")

        # Recreate .antigravity-server and deploy 2.44.0 via hidden staging dir rename.
        new_bin_dir = self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME
        staging = new_bin_dir / ".staging-2.44.0"
        staging.mkdir(parents=True)
        watcher.process_pending()
        staged_bin = staging / patcher.TARGET_NAME
        shutil.copyfile(probe, staged_bin)
        os.chmod(staged_bin, 0o755)
        watcher.process_pending()
        self.assertEqual(read_interp(staged_bin), "/lib64/ld-linux-x86-64.so.2")

        ver2 = new_bin_dir / "2.44.0"
        staging.rename(ver2)
        watcher.process_pending()
        self.assertEqual(read_interp(ver2 / patcher.TARGET_NAME), real_interp)

        # Synthetic queue overflow triggers clean reconciliation.
        watcher.handle_events([(-1, patcher.IN_Q_OVERFLOW, "")])
        self.assertIn(("version", "2.44.0"), watcher.watched_roles)

    def test_daemon_subprocess_patches_startup_and_live_updates_and_exits_on_sigterm(self) -> None:
        assert PATCHELF is not None
        probe = Path(self.tmp.name) / "probe"
        real_interp = make_unpatched_elf_copy(probe, mode=0o755)

        # Pre-existing binary exercises startup reconcile scan and proves daemon readiness.
        ver1 = self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME / "2.44.0"
        ver1.mkdir(parents=True)
        bin1 = ver1 / patcher.TARGET_NAME
        shutil.copyfile(probe, bin1)
        os.chmod(bin1, 0o755)

        proc = subprocess.Popen(
            [
                sys.executable,
                str(Path(patcher.__file__)),
                "--home",
                str(self.home),
                "--interpreter",
                real_interp,
                "--patchelf",
                PATCHELF,
            ],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            deadline = time.monotonic() + 5.0
            while time.monotonic() < deadline:
                if read_interp(bin1) == real_interp:
                    break
                time.sleep(0.05)
            self.assertEqual(read_interp(bin1), real_interp)

            # Live update after daemon is already in select() loop exercises real inotify.
            ver2 = self.home / patcher.SERVER_DIR_NAME / patcher.BIN_DIR_NAME / "2.45.0"
            ver2.mkdir(parents=True)
            bin2 = ver2 / patcher.TARGET_NAME
            tmp_stage = ver2 / ".download"
            shutil.copyfile(probe, tmp_stage)
            os.chmod(tmp_stage, 0o755)
            tmp_stage.rename(bin2)

            deadline = time.monotonic() + 5.0
            while time.monotonic() < deadline:
                if read_interp(bin2) == real_interp:
                    break
                time.sleep(0.05)
            self.assertEqual(read_interp(bin2), real_interp)

            proc.send_signal(signal.SIGTERM)
            rc = proc.wait(timeout=3.0)
            self.assertEqual(rc, 0)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=3.0)
            if proc.stdout is not None:
                proc.stdout.close()
            if proc.stderr is not None:
                proc.stderr.close()


if __name__ == "__main__":
    unittest.main()
