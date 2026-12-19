"""Test the Windows installer staging and NSIS build contract."""
import pathlib
import shutil
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import build_installer


class InstallerTest(unittest.TestCase):
    def test_project_version_is_present(self):
        version = build_installer.project_version()
        self.assertRegex(version, r"^\d+\.\d+\.\d+")

    @unittest.skipUnless(shutil.which("makensis"), "NSIS is not installed")
    def test_builds_single_installer_from_three_distributions(self):
        with tempfile.TemporaryDirectory() as temp:
            root = pathlib.Path(temp)
            for folder, binary in (
                ("client", "EreliaClient.exe"),
                ("server", "EreliaServer.exe"),
                ("account", "EreliaAccountServer.exe"),
            ):
                directory = root / folder
                directory.mkdir()
                (directory / binary).write_bytes(b"MZ" + b"\0" * 128)
                (directory / "config.json").write_text("{}", encoding="utf-8")
            output = root / "EreliaSetup-Windows-x64.exe"
            build_installer.build(
                root / "client",
                root / "server",
                root / "account",
                output,
                root / "stage",
                "0.0.0",
                "makensis",
            )
            self.assertTrue(output.is_file())
            self.assertGreater(output.stat().st_size, 64 * 1024)
            with output.open("rb") as stream:
                self.assertEqual(stream.read(2), b"MZ")


if __name__ == "__main__":
    unittest.main()
