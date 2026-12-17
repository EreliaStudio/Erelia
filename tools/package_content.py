"""Install role-specific content alongside the exported executables."""
import hashlib
import json
import pathlib
import shutil

ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE = ROOT / "content"
SHARED = ("shapes", "voxels")
CLIENT = SHARED + ("textures", "creatures")
SERVER = SHARED + ("servers", "worlds", "biomes", "prefabs", "cities", "dungeons", "rooms", "camps", "octotiles")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inventory(root):
    return {p.relative_to(root).as_posix(): digest(p)
            for p in sorted(root.rglob("*")) if p.is_file() and p.name != "manifest.json"}


def install(directory, role, folders):
    target = ROOT / "build" / directory / "content"
    if target.exists():
        shutil.rmtree(target)
    target.mkdir(parents=True)
    for folder in folders:
        source = SOURCE / folder
        if not source.is_dir():
            if folder in ("biomes", "prefabs", "cities", "dungeons", "rooms", "camps", "octotiles"):
                continue
            raise RuntimeError(f"Missing content directory: {source}")
        shutil.copytree(source, target / folder,
                        ignore=shutil.ignore_patterns("*.import", "*.uid", ".gdignore", "*.tmp"))
    files = inventory(target)
    common = {name: value for name, value in files.items() if name.split("/")[0] in SHARED}
    revision = hashlib.sha256(json.dumps(common, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    manifest = {"version": 1, "role": role, "shared_revision": revision, "files": files}
    (target / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")


if __name__ == "__main__":
    install("client", "client", CLIENT)
    install("server-windows", "server", SERVER)
    install("server-linux", "server", SERVER)
    for directory, role in (("client", "client"), ("server-windows", "server"), ("server-linux", "server")):
        shutil.copyfile(ROOT / "config" / (role + ".json"), ROOT / "build" / directory / "config.json")
    # Keep server-side content, binary and native libraries separate from client content.
    server_bundle = ROOT / "build" / "client" / "server"
    if server_bundle.exists():
        shutil.rmtree(server_bundle)
    shutil.copytree(ROOT / "build" / "server-windows", server_bundle)
