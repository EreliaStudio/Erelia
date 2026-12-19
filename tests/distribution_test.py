"""Exercise archive and release assembly contracts without requiring Godot."""
import hashlib
import io
import pathlib
import struct
import sys
import tarfile
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools"))
from verify_distribution import verify
from release_distribution import ASSETS, INSTALLERS, prepare


class DistributionTest(unittest.TestCase):
    def make_account(self, root, platform):
        root.mkdir()
        if platform == "windows":
            header = bytearray(70)
            header[:2] = b"MZ"
            struct.pack_into("<I", header, 60, 64)
            header[64:] = b"PE\0\0\x64\x86"
            binary = root / "EreliaAccountServer.exe"
        else:
            header = bytearray(64)
            header[:6] = b"\x7fELF\x02\x01"
            header[18:20] = b"\x3e\x00"
            binary = root / "EreliaAccountServer"
        binary.write_bytes(header)
        binary.chmod(0o755)
        for name in ("config.json", "README.md", "deployment/compose.yaml", "deployment/erelia-realm.json"):
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("fixture")

    def test_platform_archives(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            for platform, extension in (("windows", ".zip"), ("linux", ".tar.gz")):
                app = root / platform
                archive = root / ("account" + extension)
                self.make_account(app, platform)
                verify(app, "EreliaAccountServer", platform, archive)
                if platform == "windows":
                    with zipfile.ZipFile(archive) as package:
                        self.assertIn("EreliaAccountServer.exe", package.namelist())
                        self.assertIn("PACKAGE-MANIFEST.sha256", package.namelist())
                else:
                    with tarfile.open(archive) as package:
                        self.assertTrue(package.getmember("EreliaAccountServer").mode & 0o111)
                        self.assertIn("PACKAGE-MANIFEST.sha256", package.getnames())

    def make_release_archive(self, path, corrupt=False):
        if path.name in INSTALLERS:
            header = bytearray(128)
            header[:2] = b"MZ"
            struct.pack_into("<I", header, 60, 64)
            header[64:68] = b"PE\0\0"
            payload = bytes(header) + b"\0" * (64 * 1024)
            path.write_bytes(b"bad" if corrupt else payload)
            return
        binary = path.name.split("-", 1)[0]
        if path.suffix == ".zip":
            binary += ".exe"
        data = binary.encode()
        checksum = hashlib.sha256(data).hexdigest()
        manifest = f"{checksum}  {binary}\n".encode()
        files = {binary: b"bad" if corrupt else data, "PACKAGE-MANIFEST.sha256": manifest}
        if path.suffix == ".zip":
            with zipfile.ZipFile(path, "w") as archive:
                for name, content in files.items():
                    archive.writestr(name, content)
        else:
            with tarfile.open(path, "w:gz") as archive:
                for name, content in files.items():
                    member = tarfile.TarInfo(name)
                    member.size = len(content)
                    member.mode = 0o755 if name == binary else 0o644
                    archive.addfile(member, io.BytesIO(content))

    def test_missing_and_complete_release_assets(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            for name in ASSETS:
                self.make_release_archive(root / name)
            missing = root / sorted(ASSETS)[0]
            missing.unlink()
            with self.assertRaises(ValueError):
                prepare(root)
            self.make_release_archive(missing)
            extra = root / "unexpected.txt"
            extra.touch()
            with self.assertRaises(ValueError):
                prepare(root)
            extra.unlink()
            self.make_release_archive(missing, corrupt=True)
            with self.assertRaises(ValueError):
                prepare(root)
            self.make_release_archive(missing)
            prepare(root)
            lines = (root / "SHA256SUMS.txt").read_text().splitlines()
            self.assertEqual(len(lines), len(ASSETS))
            for line in lines:
                checksum, name = line.split("  ", 1)
                self.assertEqual(checksum, hashlib.sha256((root / name).read_bytes()).hexdigest())


if __name__ == "__main__":
    unittest.main()
