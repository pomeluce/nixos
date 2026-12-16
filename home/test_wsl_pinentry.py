import importlib.util
import io
import unittest
from pathlib import Path
from unittest import mock

SPEC = importlib.util.spec_from_file_location(
    "wsl_pinentry", Path(__file__).with_name("wsl-pinentry.py")
)
wsl_pinentry = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(wsl_pinentry)


class WslPinentryTests(unittest.TestCase):
    def test_assuan_unescape_handles_utf8_and_percent_signs(self):
        self.assertEqual(
            wsl_pinentry.assuan_unescape("请输入主密码%0A100%25安全"),
            "请输入主密码\n100%安全",
        )

    def test_assuan_escape_escapes_control_chars_and_percent(self):
        self.assertEqual(
            wsl_pinentry.assuan_escape("p@ss%word\r\nnext"),
            "p@ss%25word%0D%0Anext",
        )

    def test_protocol_getpin_and_cancel(self):
        commands = "SETTITLE Bitwarden\nSETDESC 解锁\nGETPIN\nBYE\n"
        out = io.StringIO()
        with (
            mock.patch("sys.stdin", io.StringIO(commands)),
            mock.patch("sys.stdout", out),
            mock.patch.object(wsl_pinentry, "prompt_windows_pin", return_value=(True, "my%pin\n2")),
        ):
            rc = wsl_pinentry.main()
        self.assertEqual(rc, 0)
        self.assertEqual(
            out.getvalue().splitlines(),
            [
                "OK Pleased to meet you",
                "OK",
                "OK",
                "D my%25pin%0A2",
                "OK",
                "OK closing connection",
            ],
        )

    def test_protocol_empty_pin_and_io_error(self):
        out = io.StringIO()
        with (
            mock.patch("sys.stdin", io.StringIO("GETPIN\nGETPIN\nBYE\n")),
            mock.patch("sys.stdout", out),
            mock.patch.object(
                wsl_pinentry,
                "prompt_windows_pin",
                side_effect=[(True, ""), (False, None)],
            ),
        ):
            rc = wsl_pinentry.main()
        self.assertEqual(rc, 0)
        self.assertEqual(
            out.getvalue().splitlines(),
            [
                "OK Pleased to meet you",
                "OK",
                wsl_pinentry.ERR_IO,
                "OK closing connection",
            ],
        )

    def test_prompt_windows_pin_rejects_corrupt_base64(self):
        with (
            mock.patch.object(wsl_pinentry, "find_wsl_interop", return_value="/run/WSL/1_interop"),
            mock.patch("os.access", return_value=True),
            mock.patch(
                "subprocess.run",
                return_value=mock.Mock(returncode=0, stdout="not-valid-base64!!!"),
            ),
        ):
            self.assertEqual(
                wsl_pinentry.prompt_windows_pin("t", "b", "ok", "cancel"),
                (False, None),
            )


if __name__ == "__main__":
    unittest.main()
