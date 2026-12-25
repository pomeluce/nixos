"""Watch ~/.antigravity-server/bin/<version>/language_server and patch PT_INTERP."""

from __future__ import annotations

import argparse
import contextlib
import ctypes
import errno
import logging
import os
import re
import secrets
import select
import shutil
import signal
import stat
import struct
import subprocess
from collections.abc import Iterator
from pathlib import Path

SERVER_DIR_NAME = ".antigravity-server"
BIN_DIR_NAME = "bin"
TARGET_NAME = "language_server"
TEMP_PREFIX = ".language_server.patch."
ELF_MAGIC = b"\x7fELF"
VERSION_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+-]*$")

# Linux inotify ABI constants.
IN_ATTRIB = 0x00000004
IN_CLOSE_WRITE = 0x00000008
IN_MOVED_FROM = 0x00000040
IN_MOVED_TO = 0x00000080
IN_CREATE = 0x00000100
IN_DELETE = 0x00000200
IN_DELETE_SELF = 0x00000400
IN_MOVE_SELF = 0x00000800
IN_Q_OVERFLOW = 0x00004000
IN_IGNORED = 0x00008000
IN_ONLYDIR = 0x01000000
IN_CLOEXEC = 0o2000000
IN_NONBLOCK = 0o4000

EVENT_HEADER = struct.Struct("iIII")
COPY_CHUNK_BYTES = 1024 * 1024
MAX_RECENT_IDENTITIES = 64
PATCHELF_TIMEOUT_SECONDS = 30.0

HOME_MASK = IN_CREATE | IN_MOVED_TO | IN_ONLYDIR
SERVER_MASK = (
    IN_CREATE
    | IN_MOVED_TO
    | IN_DELETE
    | IN_MOVED_FROM
    | IN_DELETE_SELF
    | IN_MOVE_SELF
    | IN_ONLYDIR
)
BIN_MASK = SERVER_MASK
VERSION_MASK = (
    IN_CLOSE_WRITE
    | IN_MOVED_TO
    | IN_ATTRIB
    | IN_DELETE_SELF
    | IN_MOVE_SELF
    | IN_ONLYDIR
)

LOG = logging.getLogger("antigravity-server-patcher")

FileIdentity = tuple[int, int, int, int]
DirIdentity = tuple[int, int]
WatchRole = tuple[str, str | None]


def is_valid_version_name(name: str) -> bool:
    return bool(VERSION_RE.match(name))


def file_identity(st: os.stat_result) -> FileIdentity:
    return (st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns)


def dir_identity(st: os.stat_result) -> DirIdentity:
    return (st.st_dev, st.st_ino)


class RecentIdentities:
    """Bounded LRU-style set of recently verified/patched file identities."""

    def __init__(self, max_size: int = MAX_RECENT_IDENTITIES) -> None:
        self._max_size = max_size
        self._entries: dict[FileIdentity, None] = {}

    def __contains__(self, item: FileIdentity) -> bool:
        return item in self._entries

    def add(self, item: FileIdentity) -> None:
        if item in self._entries:
            del self._entries[item]
        self._entries[item] = None
        while len(self._entries) > self._max_size:
            self._entries.pop(next(iter(self._entries)))


@contextlib.contextmanager
def open_dir_chain(home: Path, parts: tuple[str, ...]) -> Iterator[int | None]:
    """Open home/parts... step by step without following symlinks beneath home."""
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC
    try:
        cur_fd = os.open(home, flags)
    except OSError:
        yield None
        return

    try:
        for part in parts:
            try:
                next_fd = os.open(part, flags | os.O_NOFOLLOW, dir_fd=cur_fd)
            except OSError as exc:
                if exc.errno == errno.ELOOP:
                    LOG.warning("Refusing to traverse symlink %s under %s", part, home)
                os.close(cur_fd)
                cur_fd = -1
                yield None
                return
            os.close(cur_fd)
            cur_fd = next_fd
        yield cur_fd
    finally:
        if cur_fd >= 0:
            os.close(cur_fd)


def cleanup_stale_temps(ver_fd: int) -> int:
    """Remove leftover temporary files from an interrupted patch attempt."""
    removed = 0
    try:
        os.lseek(ver_fd, 0, os.SEEK_SET)
        entries = os.listdir(ver_fd)
    except OSError:
        return 0

    for entry in entries:
        if not entry.startswith(TEMP_PREFIX):
            continue
        try:
            st = os.stat(entry, dir_fd=ver_fd, follow_symlinks=False)
        except OSError:
            continue
        if not stat.S_ISREG(st.st_mode):
            continue
        try:
            os.unlink(entry, dir_fd=ver_fd)
            removed += 1
            LOG.info("Removed stale temp file %s", entry)
        except OSError:
            pass
    return removed


def read_interpreter_fd(fd: int, patchelf_bin: str) -> str | None:
    """Return the ELF PT_INTERP of an open file descriptor, or None if unavailable."""
    try:
        res = subprocess.run(
            [patchelf_bin, "--print-interpreter", f"/proc/self/fd/{fd}"],
            pass_fds=(fd,),
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=PATCHELF_TIMEOUT_SECONDS,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        LOG.warning("patchelf --print-interpreter failed: %s", exc)
        return None
    if res.returncode != 0:
        return None
    interp = res.stdout.strip()
    return interp or None


def set_interpreter_in_dir(
    ver_fd: int, filename: str, target_interp: str, patchelf_bin: str
) -> bool:
    """Run patchelf --set-interpreter on a file anchored inside ver_fd."""
    try:
        res = subprocess.run(
            [
                patchelf_bin,
                "--set-interpreter",
                target_interp,
                f"/proc/self/fd/{ver_fd}/{filename}",
            ],
            pass_fds=(ver_fd,),
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=PATCHELF_TIMEOUT_SECONDS,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        LOG.warning("patchelf --set-interpreter failed for %s: %s", filename, exc)
        return False
    if res.returncode != 0:
        LOG.warning(
            "patchelf failed for %s: %s",
            filename,
            (res.stderr or res.stdout).strip(),
        )
        return False
    return True


def _copy_fd(src_fd: int, dst_fd: int) -> None:
    os.lseek(src_fd, 0, os.SEEK_SET)
    with (
        os.fdopen(os.dup(src_fd), "rb") as src,
        os.fdopen(os.dup(dst_fd), "wb") as dst,
    ):
        shutil.copyfileobj(src, dst, length=COPY_CHUNK_BYTES)
        dst.flush()


def patch_version_dir(
    home: Path,
    version: str,
    target_interp: str,
    patchelf_bin: str,
    recent: RecentIdentities,
) -> str:
    """Patch ~/.antigravity-server/bin/<version>/language_server if eligible.

    Returns one of: "patched", "unchanged", "skipped", "failed".
    """
    if not is_valid_version_name(version):
        return "skipped"

    with open_dir_chain(home, (SERVER_DIR_NAME, BIN_DIR_NAME, version)) as ver_fd:
        if ver_fd is None:
            return "skipped"

        try:
            st = os.stat(TARGET_NAME, dir_fd=ver_fd, follow_symlinks=False)
        except OSError:
            return "skipped"

        if not stat.S_ISREG(st.st_mode):
            if stat.S_ISLNK(st.st_mode):
                LOG.warning("Refusing to patch symlink %s in version %s", TARGET_NAME, version)
            return "skipped"

        # Wait until the binary has an execute bit so we never race with a downloader's chmod +x.
        if (st.st_mode & 0o111) == 0:
            return "skipped"

        initial_id = file_identity(st)
        if initial_id in recent:
            return "unchanged"

        try:
            src_fd = os.open(
                TARGET_NAME,
                os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC,
                dir_fd=ver_fd,
            )
        except OSError:
            return "skipped"

        tmp_name: str | None = None
        replaced = False
        verify_fd = -1
        try:
            src_st = os.fstat(src_fd)
            if not stat.S_ISREG(src_st.st_mode) or file_identity(src_st) != initial_id:
                return "skipped"
            if src_st.st_size < len(ELF_MAGIC):
                return "skipped"
            if os.pread(src_fd, len(ELF_MAGIC), 0) != ELF_MAGIC:
                return "skipped"

            current_interp = read_interpreter_fd(src_fd, patchelf_bin)
            if current_interp is None:
                return "skipped"
            if current_interp == target_interp:
                recent.add(initial_id)
                return "unchanged"

            tmp_name = f"{TEMP_PREFIX}{os.getpid()}.{secrets.token_hex(6)}"
            tmp_fd = os.open(
                tmp_name,
                os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC,
                0o600,
                dir_fd=ver_fd,
            )
            try:
                tmp_st = os.fstat(tmp_fd)
                tmp_dev_ino = (tmp_st.st_dev, tmp_st.st_ino)
                _copy_fd(src_fd, tmp_fd)
            finally:
                os.close(tmp_fd)

            if not set_interpreter_in_dir(ver_fd, tmp_name, target_interp, patchelf_bin):
                return "failed"

            verify_fd = os.open(
                tmp_name,
                os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC,
                dir_fd=ver_fd,
            )
            verify_st = os.fstat(verify_fd)
            if (verify_st.st_dev, verify_st.st_ino) != tmp_dev_ino:
                LOG.warning("Temp file inode changed unexpectedly in version %s", version)
                return "failed"

            new_interp = read_interpreter_fd(verify_fd, patchelf_bin)
            if new_interp != target_interp:
                LOG.error(
                    "Post-patch interpreter mismatch for %s: expected %s, got %s",
                    version,
                    target_interp,
                    new_interp,
                )
                return "failed"

            # Re-verify target before replacing so a concurrent write/re-download is never clobbered.
            try:
                latest_st = os.stat(TARGET_NAME, dir_fd=ver_fd, follow_symlinks=False)
            except OSError:
                return "skipped"
            if (
                not stat.S_ISREG(latest_st.st_mode)
                or file_identity(latest_st) != initial_id
                or (latest_st.st_mode & 0o111) == 0
            ):
                LOG.info("Target %s changed during patch; skipping replace", version)
                return "skipped"

            # Strip SUID/SGID/sticky bits; preserve standard rwx permission bits only.
            os.fchmod(verify_fd, latest_st.st_mode & 0o777)
            os.replace(tmp_name, TARGET_NAME, src_dir_fd=ver_fd, dst_dir_fd=ver_fd)
            replaced = True
            recent.add(file_identity(os.fstat(verify_fd)))
            LOG.info(
                "Patched %s/%s/%s/%s (%s -> %s)",
                SERVER_DIR_NAME,
                BIN_DIR_NAME,
                version,
                TARGET_NAME,
                current_interp,
                target_interp,
            )
            return "patched"
        except OSError as exc:
            LOG.warning("Failed patching version %s: %s", version, exc)
            return "failed"
        finally:
            os.close(src_fd)
            if verify_fd >= 0:
                os.close(verify_fd)
            if tmp_name is not None and not replaced:
                with contextlib.suppress(OSError):
                    os.unlink(tmp_name, dir_fd=ver_fd)


def scan_all_versions(
    home: Path,
    target_interp: str,
    patchelf_bin: str,
    recent: RecentIdentities,
    *,
    cleanup_temps: bool = False,
) -> dict[str, str]:
    """Scan all valid version subdirectories under ~/.antigravity-server/bin."""
    results: dict[str, str] = {}
    with open_dir_chain(home, (SERVER_DIR_NAME, BIN_DIR_NAME)) as bin_fd:
        if bin_fd is None:
            return results
        try:
            os.lseek(bin_fd, 0, os.SEEK_SET)
            entries = sorted(os.listdir(bin_fd))
        except OSError:
            return results

        versions: list[str] = []
        for entry in entries:
            if not is_valid_version_name(entry):
                continue
            try:
                st = os.stat(entry, dir_fd=bin_fd, follow_symlinks=False)
            except OSError:
                continue
            if stat.S_ISDIR(st.st_mode):
                versions.append(entry)

    for version in versions:
        if cleanup_temps:
            with open_dir_chain(home, (SERVER_DIR_NAME, BIN_DIR_NAME, version)) as ver_fd:
                if ver_fd is not None:
                    cleanup_stale_temps(ver_fd)
        results[version] = patch_version_dir(home, version, target_interp, patchelf_bin, recent)
    return results


class Inotify:
    """Minimal Linux inotify wrapper using the running process's glibc."""

    def __init__(self) -> None:
        libc = ctypes.CDLL(None, use_errno=True)
        self._init1 = libc.inotify_init1
        self._init1.argtypes = [ctypes.c_int]
        self._init1.restype = ctypes.c_int

        self._add_watch = libc.inotify_add_watch
        self._add_watch.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_uint32]
        self._add_watch.restype = ctypes.c_int

        self._rm_watch = libc.inotify_rm_watch
        self._rm_watch.argtypes = [ctypes.c_int, ctypes.c_int]
        self._rm_watch.restype = ctypes.c_int

        fd = self._init1(IN_CLOEXEC | IN_NONBLOCK)
        if fd < 0:
            err = ctypes.get_errno()
            raise OSError(err, os.strerror(err))
        self.fd = fd

    def add_watch_fd(self, dir_fd: int, mask: int) -> int:
        """Attach an inotify watch directly to an already-opened directory fd."""
        proc_path = f"/proc/self/fd/{dir_fd}".encode("ascii")
        wd = self._add_watch(self.fd, proc_path, mask)
        if wd < 0:
            err = ctypes.get_errno()
            raise OSError(err, os.strerror(err), proc_path.decode("ascii"))
        return wd

    def rm_watch(self, wd: int) -> None:
        res = self._rm_watch(self.fd, wd)
        if res < 0:
            err = ctypes.get_errno()
            if err != errno.EINVAL:
                raise OSError(err, os.strerror(err))

    def read_events(self) -> list[tuple[int, int, str]]:
        events: list[tuple[int, int, str]] = []
        while True:
            try:
                buf = os.read(self.fd, 65536)
            except BlockingIOError:
                break
            if not buf:
                break
            offset = 0
            length = len(buf)
            while offset + EVENT_HEADER.size <= length:
                wd, mask, _cookie, name_len = EVENT_HEADER.unpack_from(buf, offset)
                offset += EVENT_HEADER.size
                raw_name = buf[offset : offset + name_len].rstrip(b"\x00")
                offset += name_len
                events.append((wd, mask, os.fsdecode(raw_name)))
        return events

    def close(self) -> None:
        if self.fd >= 0:
            os.close(self.fd)
            self.fd = -1


class AntigravityWatcher:
    """Reconcile inotify watches across ~/.antigravity-server and patch targets."""

    def __init__(self, home: Path, target_interp: str, patchelf_bin: str) -> None:
        self.home = home.resolve()
        self.target_interp = target_interp
        self.patchelf_bin = patchelf_bin
        self.recent = RecentIdentities()
        self.inotify = Inotify()
        self._wd_to_role: dict[int, WatchRole] = {}
        self._role_to_wd: dict[WatchRole, int] = {}
        self._role_inode: dict[WatchRole, DirIdentity] = {}

    @property
    def watched_roles(self) -> frozenset[WatchRole]:
        return frozenset(self._role_to_wd)

    def close(self) -> None:
        self.inotify.close()

    def _drop_role(self, role: WatchRole, *, kernel_rm: bool = True) -> None:
        wd = self._role_to_wd.pop(role, None)
        self._role_inode.pop(role, None)
        if wd is not None:
            self._wd_to_role.pop(wd, None)
            if kernel_rm:
                with contextlib.suppress(OSError):
                    self.inotify.rm_watch(wd)

    def _drop_all_versions(self) -> None:
        for role in list(self._role_to_wd):
            if role[0] == "version":
                self._drop_role(role)

    def _ensure_watch_fd(
        self, role: WatchRole, dir_fd: int, mask: int, current_inode: DirIdentity
    ) -> bool:
        """Ensure role watches the pinned dir_fd; return True if newly attached."""
        existing_wd = self._role_to_wd.get(role)
        if existing_wd is not None and self._role_inode.get(role) == current_inode:
            return False
        if existing_wd is not None:
            self._drop_role(role)
        try:
            wd = self.inotify.add_watch_fd(dir_fd, mask)
        except OSError as exc:
            LOG.debug("Unable to watch role %s: %s", role, exc)
            return False
        # Guard against kernel returning an already-tracked WD if the same inode was re-watched.
        old_role = self._wd_to_role.get(wd)
        if old_role is not None and old_role != role:
            self._role_to_wd.pop(old_role, None)
            self._role_inode.pop(old_role, None)
        self._wd_to_role[wd] = role
        self._role_to_wd[role] = wd
        self._role_inode[role] = current_inode
        return True

    def _ensure_version_dir(self, version: str, *, cleanup_temps: bool = False) -> None:
        if not is_valid_version_name(version):
            return
        with open_dir_chain(self.home, (SERVER_DIR_NAME, BIN_DIR_NAME, version)) as ver_fd:
            if ver_fd is None:
                self._drop_role(("version", version))
                return
            ver_inode = dir_identity(os.fstat(ver_fd))
            # Attach watch before scanning so writes immediately following mkdir cannot be missed.
            self._ensure_watch_fd(("version", version), ver_fd, VERSION_MASK, ver_inode)
            if cleanup_temps:
                cleanup_stale_temps(ver_fd)

        patch_version_dir(
            self.home, version, self.target_interp, self.patchelf_bin, self.recent
        )

    def _reconcile_server_dir(self, server_fd: int, *, cleanup_temps: bool = False) -> None:
        server_inode = dir_identity(os.fstat(server_fd))
        # Attach server watch before inspecting bin/, and drop $HOME watch to avoid idle noise.
        self._ensure_watch_fd(("server", None), server_fd, SERVER_MASK, server_inode)
        self._drop_role(("home", None))

        with open_dir_chain(self.home, (SERVER_DIR_NAME, BIN_DIR_NAME)) as bin_fd:
            if bin_fd is None:
                self._drop_role(("bin", None))
                self._drop_all_versions()
                return
            bin_inode = dir_identity(os.fstat(bin_fd))
            # Attach bin watch BEFORE listing entries so new version dirs cannot slip past.
            self._ensure_watch_fd(("bin", None), bin_fd, BIN_MASK, bin_inode)
            try:
                os.lseek(bin_fd, 0, os.SEEK_SET)
                entries = sorted(os.listdir(bin_fd))
            except OSError:
                entries = []

            live_versions: set[str] = set()
            for entry in entries:
                if not is_valid_version_name(entry):
                    continue
                try:
                    st = os.stat(entry, dir_fd=bin_fd, follow_symlinks=False)
                except OSError:
                    continue
                if stat.S_ISDIR(st.st_mode):
                    live_versions.add(entry)

        for role in list(self._role_to_wd):
            if role[0] == "version" and role[1] not in live_versions:
                self._drop_role(role)

        for version in sorted(live_versions):
            self._ensure_version_dir(version, cleanup_temps=cleanup_temps)

    def reconcile(self, *, cleanup_temps: bool = False) -> None:
        with open_dir_chain(self.home, (SERVER_DIR_NAME,)) as server_fd:
            if server_fd is not None:
                self._reconcile_server_dir(server_fd, cleanup_temps=cleanup_temps)
                return

        self._drop_role(("server", None))
        self._drop_role(("bin", None))
        self._drop_all_versions()
        with open_dir_chain(self.home, ()) as home_fd:
            if home_fd is None:
                return
            self._ensure_watch_fd(
                ("home", None), home_fd, HOME_MASK, dir_identity(os.fstat(home_fd))
            )

        # Re-check after attaching home watch so a directory created during attachment is not missed.
        with open_dir_chain(self.home, (SERVER_DIR_NAME,)) as server_fd:
            if server_fd is not None:
                self._reconcile_server_dir(server_fd, cleanup_temps=cleanup_temps)

    def handle_events(self, events: list[tuple[int, int, str]]) -> None:
        needs_reconcile = False
        new_versions: set[str] = set()
        patch_versions: set[str] = set()

        for wd, mask, name in events:
            if mask & IN_Q_OVERFLOW:
                LOG.warning("inotify event queue overflow; reconciling all watches")
                needs_reconcile = True
                continue

            role = self._wd_to_role.get(wd)
            if mask & IN_IGNORED:
                if role is not None:
                    self._drop_role(role, kernel_rm=False)
                    needs_reconcile = True
                continue

            if role is None:
                continue

            if mask & (IN_DELETE_SELF | IN_MOVE_SELF):
                self._drop_role(role)
                needs_reconcile = True
                continue

            kind, key = role
            if kind == "home":
                if name == SERVER_DIR_NAME and (mask & (IN_CREATE | IN_MOVED_TO)):
                    needs_reconcile = True
            elif kind == "server":
                if name == BIN_DIR_NAME:
                    needs_reconcile = True
            elif kind == "bin":
                if name and is_valid_version_name(name):
                    if mask & (IN_CREATE | IN_MOVED_TO):
                        new_versions.add(name)
                    elif mask & (IN_DELETE | IN_MOVED_FROM):
                        self._drop_role(("version", name))
            elif (
                kind == "version"
                and key is not None
                and name == TARGET_NAME
                and (mask & (IN_CLOSE_WRITE | IN_MOVED_TO | IN_ATTRIB))
            ):
                patch_versions.add(key)

        if needs_reconcile:
            self.reconcile()
            return

        for version in sorted(new_versions):
            self._ensure_version_dir(version)
            patch_versions.discard(version)

        for version in sorted(patch_versions):
            patch_version_dir(
                self.home, version, self.target_interp, self.patchelf_bin, self.recent
            )

    def process_pending(self) -> int:
        events = self.inotify.read_events()
        if events:
            self.handle_events(events)
        return len(events)

    def run_forever(self) -> int:
        wake_r, wake_w = os.pipe2(os.O_NONBLOCK | os.O_CLOEXEC)
        stop_requested = False

        def on_signal(_signum: int, _frame: object) -> None:
            nonlocal stop_requested
            stop_requested = True

        prev_term = signal.signal(signal.SIGTERM, on_signal)
        prev_int = signal.signal(signal.SIGINT, on_signal)
        prev_wakeup = signal.set_wakeup_fd(wake_w, warn_on_full_buffer=False)
        try:
            self.reconcile(cleanup_temps=True)
            while not stop_requested:
                try:
                    ready, _, _ = select.select([self.inotify.fd, wake_r], [], [])
                except InterruptedError:
                    continue
                if wake_r in ready:
                    with contextlib.suppress(BlockingIOError):
                        os.read(wake_r, 4096)
                if self.inotify.fd in ready and not stop_requested:
                    self.process_pending()
            return 0
        finally:
            signal.set_wakeup_fd(prev_wakeup)
            signal.signal(signal.SIGTERM, prev_term)
            signal.signal(signal.SIGINT, prev_int)
            os.close(wake_r)
            os.close(wake_w)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Auto-patch ~/.antigravity-server/bin/<version>/language_server"
    )
    parser.add_argument("--home", required=True, help="Target user home directory")
    parser.add_argument("--interpreter", required=True, help="Target Nix dynamic linker path")
    parser.add_argument("--patchelf", default="patchelf", help="Path to patchelf executable")
    parser.add_argument(
        "--once",
        action="store_true",
        help="Scan and patch existing binaries once, then exit",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    logging.basicConfig(
        level=logging.INFO,
        format="%(levelname)s %(name)s: %(message)s",
    )
    args = parse_args(argv)
    target_interp = args.interpreter.strip()
    if not target_interp or "\n" in target_interp or not target_interp.startswith("/"):
        LOG.error("Invalid --interpreter value: %r", args.interpreter)
        return 2

    home = Path(args.home).resolve()
    if not home.is_dir():
        LOG.error("Target home directory does not exist: %s", home)
        return 1

    if args.once:
        scan_all_versions(
            home,
            target_interp,
            args.patchelf,
            RecentIdentities(),
            cleanup_temps=True,
        )
        return 0

    watcher = AntigravityWatcher(home, target_interp, args.patchelf)
    try:
        return watcher.run_forever()
    finally:
        watcher.close()


if __name__ == "__main__":
    raise SystemExit(main())
