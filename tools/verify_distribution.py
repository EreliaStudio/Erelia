"""Verify one installed distribution and verify Windows ZIP or Linux tar.gz output."""
import argparse
import hashlib
import pathlib
import struct
import tarfile
import zipfile


def digest(stream):
    return hashlib.file_digest(stream, "sha256").hexdigest()


def binary(path, platform):
    with path.open("rb") as stream:
        header = stream.read(64)
        if platform == "windows":
            if header[:2] != b"MZ" or len(header) < 64:
                raise ValueError(f"Not a Windows executable: {path}")
            stream.seek(struct.unpack_from("<I", header, 60)[0])
            if stream.read(6) != b"PE\0\0\x64\x86":
                raise ValueError(f"Not an AMD64 PE executable: {path}")
        else:
            if header[:6] != b"\x7fELF\x02\x01" or header[18:20] != b"\x3e\x00":
                raise ValueError(f"Not an AMD64 ELF executable: {path}")
            if not path.stat().st_mode & 0o111:
                raise ValueError(f"Not executable: {path}")


def verify(root, app, platform, archive=None):
    suffix = ".exe" if platform == "windows" else ""
    binary(root / (app + suffix), platform)
    if app in ("EreliaClient", "EreliaServer"):
        assert (root / "config.json").is_file()
        assert (root / "content/manifest.json").is_file()
    if app == "EreliaClient":
        binary(root / "server" / ("EreliaServer" + suffix), platform)
        assert (root / "server/config.json").is_file()
        assert (root / "server/content/manifest.json").is_file()
    if app == "EreliaAccountServer":
        for name in ("config.json", "README.md", "deployment/compose.yaml", "deployment/erelia-realm.json"):
            assert (root / name).is_file(), name
    else:
        extension = ".dll" if platform == "windows" else ".so"
        assert any(p.is_file() for p in root.rglob("libgdsqlite*" + extension)), root
    manifest = root / "PACKAGE-MANIFEST.sha256"
    files = sorted(p for p in root.rglob("*") if p.is_file() and p != manifest)
    hashes = {}
    for path in files:
        assert not path.is_symlink(), path
        with path.open("rb") as stream:
            hashes[path.relative_to(root).as_posix()] = digest(stream)
    manifest.write_text("".join(f"{value}  {name}\n" for name, value in hashes.items()), encoding="utf-8")
    with manifest.open("rb") as stream:
        hashes[manifest.name] = digest(stream)
    if archive:
        archive.parent.mkdir(parents=True, exist_ok=True)
        if platform == "windows":
            if archive.suffix != ".zip":
                raise ValueError("Windows distributions require a ZIP archive")
            with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as zipped:
                for name in hashes:
                    zipped.write(root / name, arcname=name)
            with zipfile.ZipFile(archive) as zipped:
                assert sorted(zipped.namelist()) == sorted(hashes)
                for name in hashes:
                    with zipped.open(name) as stream:
                        assert digest(stream) == hashes[name], name
        else:
            if not archive.name.endswith(".tar.gz"):
                raise ValueError("Linux distributions require a tar.gz archive")
            with tarfile.open(archive, "w:gz") as tar:
                for name in hashes:
                    tar.add(root / name, arcname=name, recursive=False)
            with tarfile.open(archive, "r:gz") as tar:
                members = tar.getmembers()
                assert sorted(member.name for member in members) == sorted(hashes)
                for member in members:
                    assert member.isfile()
                    with tar.extractfile(member) as stream:
                        assert digest(stream) == hashes[member.name], member.name
                    assert member.mode & 0o777 == (root / member.name).stat().st_mode & 0o777
    print(f"DISTRIBUTION_VERIFIED {app} {platform} {len(hashes)} files")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=pathlib.Path)
    parser.add_argument("app", choices=["EreliaClient", "EreliaServer", "EreliaContentCreator", "EreliaAccountServer"])
    parser.add_argument("platform", choices=["windows", "linux"])
    parser.add_argument("--archive", type=pathlib.Path)
    args = parser.parse_args()
    verify(args.root, args.app, args.platform, args.archive)
