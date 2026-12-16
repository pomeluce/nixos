"""Assuan pinentry bridge for WSL using a Windows PowerShell password prompt."""

from __future__ import annotations

import base64
import glob
import os
import subprocess
import sys
from urllib.parse import unquote

POWERSHELL_EXE = "/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
ERR_CANCELLED = "ERR 83886179 Operation cancelled <Pinentry>"
ERR_IO = "ERR 83886177 Input/output error <Pinentry>"


def assuan_unescape(text: str) -> str:
    return unquote(text, encoding="utf-8", errors="replace")


def assuan_escape(text: str) -> str:
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def find_wsl_interop() -> str | None:
    env_sock = os.environ.get("WSL_INTEROP", "")
    if env_sock and os.path.exists(env_sock):
        return env_sock
    if os.path.exists("/run/WSL/1_interop"):
        return "/run/WSL/1_interop"
    candidates = sorted(glob.glob("/run/WSL/*_interop"))
    return candidates[-1] if candidates else None


def ps_b64(text: str) -> str:
    return base64.b64encode(text.encode("utf-8")).decode("ascii")


def prompt_windows_pin(title: str, body: str, ok_label: str, cancel_label: str) -> tuple[bool, str | None]:
    interop = find_wsl_interop()
    if not interop or not os.access(POWERSHELL_EXE, os.X_OK):
        return False, None

    env = dict(os.environ)
    env["WSL_INTEROP"] = interop

    title_b64 = ps_b64(title)
    body_b64 = ps_b64(body)
    ok_b64 = ps_b64(ok_label)
    cancel_b64 = ps_b64(cancel_label)

    script = f"""
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$dec = {{ param($s) [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s)) }}
$form = New-Object System.Windows.Forms.Form
$form.Text = & $dec '{title_b64}'
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.TopMost = $true
$form.Width = 440
$form.AutoSize = $true
$form.AutoSizeMode = 'GrowAndShrink'
$form.Padding = New-Object System.Windows.Forms.Padding(14)

$panel = New-Object System.Windows.Forms.TableLayoutPanel
$panel.Dock = 'Fill'
$panel.AutoSize = $true
$panel.ColumnCount = 1

$lbl = New-Object System.Windows.Forms.Label
$lbl.Text = & $dec '{body_b64}'
$lbl.MaximumSize = New-Object System.Drawing.Size(390, 0)
$lbl.AutoSize = $true
$lbl.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)

$tb = New-Object System.Windows.Forms.TextBox
$tb.UseSystemPasswordChar = $true
$tb.Width = 390
$tb.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)

$btns = New-Object System.Windows.Forms.FlowLayoutPanel
$btns.FlowDirection = 'RightToLeft'
$btns.AutoSize = $true
$btns.Dock = 'Fill'

$cancelBtn = New-Object System.Windows.Forms.Button
$cancelBtn.Text = & $dec '{cancel_b64}'
$cancelBtn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

$okBtn = New-Object System.Windows.Forms.Button
$okBtn.Text = & $dec '{ok_b64}'
$okBtn.DialogResult = [System.Windows.Forms.DialogResult]::OK

$btns.Controls.Add($cancelBtn)
$btns.Controls.Add($okBtn)
$panel.Controls.Add($lbl)
$panel.Controls.Add($tb)
$panel.Controls.Add($btns)
$form.Controls.Add($panel)
$form.AcceptButton = $okBtn
$form.CancelButton = $cancelBtn
$form.Add_Shown({{ $form.Activate(); $tb.Focus() }})

if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {{
  $bytes = [System.Text.Encoding]::UTF8.GetBytes($tb.Text)
  [Console]::Out.Write([Convert]::ToBase64String($bytes))
  exit 0
}}
exit 1
"""
    res = subprocess.run(
        [POWERSHELL_EXE, "-NoProfile", "-NonInteractive", "-STA", "-InputFormat", "None", "-Command", script],
        env=env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode == 0:
        raw_b64 = res.stdout.strip()
        try:
            pin = base64.b64decode(raw_b64, validate=True).decode("utf-8") if raw_b64 else ""
        except (ValueError, UnicodeDecodeError):
            return False, None
        return True, pin
    if res.returncode == 1:
        return True, None
    return False, None


def prompt_windows_confirm(title: str, body: str) -> bool:
    interop = find_wsl_interop()
    if not interop or not os.access(POWERSHELL_EXE, os.X_OK):
        return False

    env = dict(os.environ)
    env["WSL_INTEROP"] = interop

    script = f"""
Add-Type -AssemblyName System.Windows.Forms
$msg = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{ps_b64(body)}'))
$ttl = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{ps_b64(title)}'))
$res = [System.Windows.Forms.MessageBox]::Show(
  $msg,
  $ttl,
  [System.Windows.Forms.MessageBoxButtons]::YesNo,
  [System.Windows.Forms.MessageBoxIcon]::Question,
  [System.Windows.Forms.MessageBoxDefaultButton]::Button2,
  [System.Windows.Forms.MessageBoxOptions]::DefaultDesktopOnly
)
if ($res -eq [System.Windows.Forms.DialogResult]::Yes) {{ exit 0 }} else {{ exit 1 }}
"""
    res = subprocess.run(
        [POWERSHELL_EXE, "-NoProfile", "-NonInteractive", "-STA", "-InputFormat", "None", "-Command", script],
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    return res.returncode == 0


def main() -> int:
    state: dict[str, str] = {
        "title": "Bitwarden Master Password (WSL)",
        "desc": "Enter your Bitwarden master password:",
        "prompt": "",
        "error": "",
        "ok": "Unlock",
        "cancel": "Cancel",
    }

    def send(line: str) -> None:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()

    send("OK Pleased to meet you")

    for raw in sys.stdin:
        line = raw.rstrip("\r\n")
        if not line:
            continue
        parts = line.split(" ", 1)
        cmd = parts[0].upper()
        arg = parts[1] if len(parts) > 1 else ""

        if cmd == "BYE":
            send("OK closing connection")
            return 0
        if cmd == "RESET":
            state["desc"] = "Enter your Bitwarden master password:"
            state["prompt"] = ""
            state["error"] = ""
            send("OK")
        elif cmd == "SETTITLE":
            state["title"] = assuan_unescape(arg)
            send("OK")
        elif cmd == "SETDESC":
            state["desc"] = assuan_unescape(arg)
            send("OK")
        elif cmd == "SETPROMPT":
            state["prompt"] = assuan_unescape(arg).rstrip(":")
            send("OK")
        elif cmd == "SETERROR":
            state["error"] = assuan_unescape(arg)
            send("OK")
        elif cmd == "SETOK":
            state["ok"] = assuan_unescape(arg).replace("_", "")
            send("OK")
        elif cmd == "SETCANCEL":
            state["cancel"] = assuan_unescape(arg).replace("_", "")
            send("OK")
        elif cmd == "GETINFO":
            sub = arg.strip().lower()
            if sub == "pid":
                send(f"D {os.getpid()}")
            elif sub == "version":
                send("D 1.0")
            elif sub == "flavor":
                send("D wsl")
            send("OK")
        elif cmd == "GETPIN":
            lines = [p for p in (state["error"], state["desc"], state["prompt"]) if p]
            body = "\n".join(lines) or "Enter passphrase:"
            ok, pin = prompt_windows_pin(state["title"], body, state["ok"], state["cancel"])
            state["error"] = ""
            if not ok:
                send(ERR_IO)
            elif pin is None:
                send(ERR_CANCELLED)
            else:
                if pin:
                    send(f"D {assuan_escape(pin)}")
                send("OK")
        elif cmd == "CONFIRM":
            lines = [p for p in (state["error"], state["desc"]) if p]
            body = "\n".join(lines) or "Confirm?"
            state["error"] = ""
            send("OK" if prompt_windows_confirm(state["title"], body) else ERR_CANCELLED)
        else:
            send("OK")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
