"""Install the pinned Godot 4.5 SQLite extension from its upstream release."""
import hashlib
import io
import json
import pathlib
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
VERSION = "v4.6"
REPO = "2shady4u/godot-sqlite"


def download(url):
    request = urllib.request.Request(url, headers={"User-Agent": "Erelia-dependency-install"})
    with urllib.request.urlopen(request, timeout=90) as response:
        return response.read()


release = json.loads(download(f"https://api.github.com/repos/{REPO}/releases/tags/{VERSION}"))
asset = next(a for a in release["assets"] if a["name"] == "demo.zip")
archive = download(asset["browser_download_url"])
actual = "sha256:" + hashlib.sha256(archive).hexdigest()
if asset.get("digest") and actual != asset["digest"]:
    raise RuntimeError("SQLite archive digest mismatch")
print(f"Godot SQLite {VERSION} {actual}")
destination = ROOT / "addons/godot-sqlite"
with zipfile.ZipFile(io.BytesIO(archive)) as bundle:
    for name in bundle.namelist():
        prefix = "demo/addons/godot-sqlite/"
        if not name.startswith(prefix) or name.endswith("/"):
            continue
        relative = pathlib.PurePosixPath(name[len(prefix):])
        if ".." in relative.parts or relative.is_absolute():
            raise RuntimeError("Unsafe archive entry")
        if relative.parts[0] == "bin" and not (
            relative.name.endswith(".dll") and "windows" in relative.name
            or relative.name.endswith(".so") and "linux" in relative.name and "x86_64" in relative.name
        ):
            continue
        target = destination.joinpath(*relative.parts)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(bundle.read(name))
for platform, suffix in (("windows", "dll"), ("linux", "so")):
    for mode in ("debug", "release"):
        assert (destination / "bin" / f"libgdsqlite.{platform}.template_{mode}.x86_64.{suffix}").is_file()
assert (destination / "gdsqlite.gdextension").is_file()
