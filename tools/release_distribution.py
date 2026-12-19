"""Verify the exact asset set and installed file digests before release."""
import hashlib
import pathlib
import sys
import tarfile
import zipfile

APPLICATIONS = ("EreliaClient", "EreliaServer", "EreliaAccountServer")
ASSETS = {f"{app}-{suffix}" for app in APPLICATIONS
          for suffix in ("Windows-x64.zip", "Linux-x64.tar.gz")}
GAME_INSTALLER = "EreliaSetup-Windows-x64.exe"
ACCOUNT_INSTALLER = "EreliaAccountServerSetup-Windows-x64.exe"
INSTALLERS = {GAME_INSTALLER, ACCOUNT_INSTALLER}
ASSETS |= INSTALLERS
MANIFEST = "PACKAGE-MANIFEST.sha256"


def verify_installer(path):
    if not path.is_file() or path.is_symlink() or path.stat().st_size < 64 * 1024:
        raise ValueError(f"Invalid installer asset: {path.name}")
    with path.open("rb") as stream:
        header = stream.read(64)
        if len(header) < 64 or header[:2] != b"MZ":
            raise ValueError(f"Installer is not a PE executable: {path.name}")
        stream.seek(int.from_bytes(header[60:64], "little"))
        if stream.read(4) != b"PE\0\0":
            raise ValueError(f"Installer PE header missing: {path.name}")


def verify_inventory(names, open_member, binary):
    if len(names) != len(set(names)) or MANIFEST not in names or binary not in names:
        raise ValueError(f"Missing or duplicate archive entries: {binary}")
    with open_member(MANIFEST) as stream:
        lines = stream.read().decode("utf-8").splitlines()
    expected = {}
    for line in lines:
        checksum, name = line.split("  ", 1)
        if name in expected or name == MANIFEST:
            raise ValueError(f"Duplicate manifest entry: {name}")
        expected[name] = checksum
    if set(expected) != set(names) - {MANIFEST}:
        raise ValueError(f"Archive inventory does not match manifest: {binary}")
    for name, checksum in expected.items():
        with open_member(name) as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != checksum:
                raise ValueError(f"Invalid digest: {binary}/{name}")


def verify_archive(path):
    binary = path.name.split("-", 1)[0]
    if path.suffix == ".zip":
        with zipfile.ZipFile(path) as archive:
            verify_inventory(archive.namelist(), archive.open, binary + ".exe")
    else:
        with tarfile.open(path, "r:gz") as archive:
            members = archive.getmembers()
            if any(not member.isfile() for member in members):
                raise ValueError(f"Non-file entry in {path.name}")
            if not archive.getmember(binary).mode & 0o111:
                raise ValueError(f"Missing executable mode: {binary}")
            verify_inventory([member.name for member in members], archive.extractfile, binary)


def prepare(root):
    entries = {p.name for p in root.iterdir()}
    if entries != ASSETS:
        raise ValueError(f"Incorrect release set: missing={ASSETS - entries}, extra={entries - ASSETS}")
    lines = []
    for name in sorted(ASSETS):
        path = root / name
        if not path.is_file() or path.is_symlink() or not path.stat().st_size:
            raise ValueError(f"Invalid release asset: {name}")
        if name in INSTALLERS:
            verify_installer(path)
        else:
            verify_archive(path)
        with path.open("rb") as stream:
            checksum = hashlib.file_digest(stream, "sha256").hexdigest()
        lines.append(f"{checksum}  {name}\n")
    (root / "SHA256SUMS.txt").write_text("".join(lines), encoding="utf-8")
    print(f"RELEASE_ASSETS_VERIFIED {len(ASSETS)}")


if __name__ == "__main__":
    prepare(pathlib.Path(sys.argv[1]))
