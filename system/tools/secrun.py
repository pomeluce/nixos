"""Execute a command with secrets resolved on demand from Bitwarden (rbw)."""

from __future__ import annotations

import os
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import parse_qs, unquote

ENV_NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
RBW_PREFIX = "rbw://"

USAGE = """\
Usage:
  secrun [OPTIONS] [--] <command> [args...]

Options:
  -f, --env-file <path>   Load KEY=VALUE pairs from an env file (repeatable)
  -e, --env <KEY=VALUE>   Set an environment variable or rbw:// reference (repeatable)
      --folder <name>     Default Bitwarden folder for rbw:// lookups
      --no-dump           Preload libnodump.so (PR_SET_DUMPABLE=0) for regular CLI processes
                          (incompatible with CLONE_NEWUSER sandboxes like Chromium)
      --keep-unlocked     Keep rbw unlocked after resolving secrets (default locks)
      --sync              Run `rbw sync` before resolving secrets
  -h, --help              Show this help message

URI syntax:
  rbw://<item>[/<field>][?folder=<folder>]

Examples:
  secrun -e OPENAI_API_KEY=rbw://openai -- opencode
  secrun --no-dump -f .env.secrun -- ./start.sh
"""


class SecrunError(Exception):
    """Raised on invalid CLI usage, syntax errors, or secret resolution failures."""


@dataclass
class Options:
    env_files: list[str]
    env_entries: list[str]
    default_folder: str | None
    no_dump: bool
    keep_unlocked: bool
    sync: bool
    command: list[str]


@dataclass(frozen=True)
class RbwRef:
    item: str
    field: str
    folder: str | None


def validate_env_name(name: str) -> str:
    if not ENV_NAME_RE.match(name):
        raise SecrunError(f"Invalid environment variable name: {name!r}")
    return name


def unquote_env_value(raw: str) -> str:
    stripped = raw.strip()
    if len(stripped) >= 2 and stripped[0] == stripped[-1] and stripped[0] in ('"', "'"):
        return stripped[1:-1]
    return stripped


def parse_assignment(expr: str) -> tuple[str, str]:
    if "=" not in expr:
        raise SecrunError(f"Expected KEY=VALUE, got: {expr!r}")
    key, value = expr.split("=", 1)
    key = validate_env_name(key.strip())
    return key, unquote_env_value(value)


def parse_env_file(path: Path) -> list[tuple[str, str]]:
    if not path.is_file():
        raise SecrunError(f"Env file not found: {path}")
    pairs: list[tuple[str, str]] = []
    for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("export "):
            stripped = stripped[7:].lstrip()
        try:
            pairs.append(parse_assignment(stripped))
        except SecrunError as exc:
            raise SecrunError(f"{path}:{lineno}: {exc}") from exc
    return pairs


def parse_rbw_uri(uri: str, default_folder: str | None = None) -> RbwRef:
    if not uri.startswith(RBW_PREFIX):
        raise SecrunError(f"Not an rbw:// URI: {uri!r}")
    body = uri[len(RBW_PREFIX) :]
    folder = default_folder
    if "?" in body:
        path_part, query_part = body.split("?", 1)
        params = parse_qs(query_part, keep_blank_values=True)
        for key in params:
            if key != "folder":
                raise SecrunError(f"Unsupported query parameter {key!r} in {uri!r}")
        if "folder" in params:
            folder_val = unquote(params["folder"][-1])
            folder = folder_val if folder_val else None
    else:
        path_part = body

    if not path_part:
        raise SecrunError(f"Missing item name in {uri!r}")

    parts = path_part.split("/", 1)
    item = unquote(parts[0])
    if not item:
        raise SecrunError(f"Missing item name in {uri!r}")
    field = unquote(parts[1]) if len(parts) > 1 and parts[1] != "" else "password"
    return RbwRef(item=item, field=field, folder=folder)


def parse_args(argv: list[str]) -> Options | None:
    env_files: list[str] = []
    env_entries: list[str] = []
    default_folder: str | None = None
    no_dump = False
    keep_unlocked = False
    sync = False
    command: list[str] = []

    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--":
            command = argv[i + 1 :]
            break
        if arg in ("-h", "--help"):
            print(USAGE, end="")
            return None
        if arg in ("-f", "--env-file"):
            if i + 1 >= len(argv):
                raise SecrunError(f"{arg} requires a file path")
            env_files.append(argv[i + 1])
            i += 2
            continue
        if arg.startswith("--env-file="):
            env_files.append(arg.split("=", 1)[1])
            i += 1
            continue
        if arg in ("-e", "--env"):
            if i + 1 >= len(argv):
                raise SecrunError(f"{arg} requires a KEY=VALUE argument")
            env_entries.append(argv[i + 1])
            i += 2
            continue
        if arg.startswith("--env="):
            env_entries.append(arg.split("=", 1)[1])
            i += 1
            continue
        if arg == "--folder":
            if i + 1 >= len(argv):
                raise SecrunError("--folder requires a folder name")
            default_folder = argv[i + 1] or None
            i += 2
            continue
        if arg.startswith("--folder="):
            default_folder = arg.split("=", 1)[1] or None
            i += 1
            continue
        if arg == "--no-dump":
            no_dump = True
            i += 1
            continue
        if arg == "--keep-unlocked":
            keep_unlocked = True
            i += 1
            continue
        if arg == "--sync":
            sync = True
            i += 1
            continue
        if arg.startswith("-"):
            raise SecrunError(f"Unknown option: {arg}")
        command = argv[i:]
        break

    if not command:
        raise SecrunError("Missing target command; run `secrun --help` for usage.")

    return Options(
        env_files=env_files,
        env_entries=env_entries,
        default_folder=default_folder,
        no_dump=no_dump,
        keep_unlocked=keep_unlocked,
        sync=sync,
        command=command,
    )


def build_rbw_command(ref: RbwRef) -> list[str]:
    if ref.field.lower() in ("totp", "code"):
        cmd = ["rbw", "code"]
    elif ref.field == "password":
        cmd = ["rbw", "get"]
    else:
        cmd = ["rbw", "get", "--field", ref.field]
    if ref.folder:
        cmd.extend(["--folder", ref.folder])
    cmd.extend(["--", ref.item])
    return cmd


def run_rbw_action(args: list[str], capture: bool = False) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            args,
            check=True,
            stdin=subprocess.DEVNULL,
            text=True,
            capture_output=capture,
        )
    except FileNotFoundError as exc:
        raise SecrunError("`rbw` executable was not found in PATH") from exc
    except subprocess.CalledProcessError as exc:
        detail = (exc.stderr or "").strip()
        suffix = f": {detail}" if detail else f" (exit status {exc.returncode})"
        raise SecrunError(f"`{' '.join(args)}` failed{suffix}") from exc


def ensure_rbw_unlocked() -> None:
    try:
        probe = subprocess.run(
            ["rbw", "unlocked"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
        )
    except FileNotFoundError as exc:
        raise SecrunError("`rbw` executable was not found in PATH") from exc

    if probe.returncode != 0:
        run_rbw_action(["rbw", "unlock"])


def resolve_rbw_ref(ref: RbwRef) -> str:
    res = run_rbw_action(build_rbw_command(ref), capture=True)
    value = res.stdout.rstrip("\r\n")
    if not value:
        raise SecrunError(f"Empty secret returned for rbw://{ref.item}/{ref.field}")
    return value


def apply_no_dump(child_env: dict[str, str], base_env: dict[str, str]) -> None:
    lib_path = base_env.get("SECRUN_NODUMP_LIB", "")
    if not lib_path or not Path(lib_path).is_file():
        raise SecrunError("SECRUN_NODUMP_LIB is missing or unreadable")
    existing = child_env.get("LD_PRELOAD", "")
    entries = [entry for entry in existing.split(":") if entry]
    if lib_path not in entries:
        entries.insert(0, lib_path)
    child_env["LD_PRELOAD"] = ":".join(entries)


def run_secrun(
    argv: list[str],
    base_env: dict[str, str] | None = None,
    exec_fn=os.execvpe,
) -> int:
    opts = parse_args(argv)
    if opts is None:
        return 0

    env_source = dict(os.environ if base_env is None else base_env)
    pending: dict[str, str] = {}

    for env_file in opts.env_files:
        for key, value in parse_env_file(Path(env_file)):
            pending[key] = value
    for entry in opts.env_entries:
        key, value = parse_assignment(entry)
        pending[key] = value

    needs_rbw = opts.sync or any(val.startswith(RBW_PREFIX) for val in pending.values())
    resolved: dict[str, str] = {}

    if needs_rbw:
        ensure_rbw_unlocked()
        try:
            if opts.sync:
                run_rbw_action(["rbw", "sync"])
            for key, value in pending.items():
                if value.startswith(RBW_PREFIX):
                    ref = parse_rbw_uri(value, opts.default_folder)
                    resolved[key] = resolve_rbw_ref(ref)
                else:
                    resolved[key] = value
        finally:
            if not opts.keep_unlocked:
                subprocess.run(
                    ["rbw", "lock"],
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    check=False,
                )
    else:
        resolved = pending

    child_env = dict(env_source)
    child_env.pop("SECRUN_NODUMP_LIB", None)
    child_env.update(resolved)

    if opts.no_dump:
        apply_no_dump(child_env, env_source)

    try:
        exec_fn(opts.command[0], opts.command, child_env)
    except FileNotFoundError:
        print(f"secrun: command not found: {opts.command[0]}", file=sys.stderr)
        return 127
    except OSError as exc:
        print(f"secrun: failed to execute {opts.command[0]}: {exc}", file=sys.stderr)
        return 126
    return 0


def main() -> int:
    try:
        return run_secrun(sys.argv[1:])
    except SecrunError as exc:
        print(f"secrun: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
