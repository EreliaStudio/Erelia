"""Install role-specific content alongside the exported executables."""
import argparse
import hashlib
import json
import pathlib
import shutil

ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE = ROOT / "content"
SHARED = ("shapes", "voxels")
CLIENT = SHARED + ("textures", "creatures")
SERVER = SHARED + ("servers", "worlds", "biomes", "prefabs", "cities", "dungeons", "rooms", "camps", "octotiles", "behaviors", "entities")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inventory(root):
    return {p.relative_to(root).as_posix(): digest(p)
            for p in sorted(root.rglob("*")) if p.is_file() and p.name != "manifest.json"}


def install(directory, role, folders, creature_workspace=None, workspace=None):
    target = ROOT / "build" / directory / "content"
    if target.exists():
        shutil.rmtree(target)
    target.mkdir(parents=True)
    for folder in folders:
        source = (workspace / folder if workspace else creature_workspace / folder if folder in ("creatures", "behaviors", "entities") and creature_workspace and (creature_workspace / folder).is_dir() else SOURCE / folder)
        if not source.is_dir():
            if not workspace and folder in ("biomes", "prefabs", "cities", "dungeons", "rooms", "camps", "octotiles"):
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
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--workspace", type=pathlib.Path, help="Use all authored assets from one complete Content Studio workspace")
    source.add_argument("--creature-workspace", type=pathlib.Path,
                        help="Use the Creatures folder of a Content Studio workspace for the client package")
    args = parser.parse_args()
    if args.creature_workspace and not all((args.creature_workspace / "creatures" / (name + ".json")).is_file()
                                           for name in ("hero", "npc", "monster")):
        parser.error("Creature workspace must include hero, npc and monster definitions.")
    if args.workspace:
        missing = [folder for folder in dict.fromkeys(CLIENT + SERVER) if not (args.workspace / folder).is_dir()]
        if missing:
            parser.error(f"Incomplete workspace: {', '.join(missing)}")
    root = args.workspace or args.creature_workspace or SOURCE
    catalog_path = root / "entities" / "fixtures.json"
    if catalog_path.is_file():
        catalog = json.loads(catalog_path.read_text(encoding="utf-8"))
        for kind in ("hero", "npc", "monster"):
            model = catalog[kind]["model_id"]
            if not isinstance(model, str) or not (root / "creatures" / (model + ".json")).is_file():
                parser.error(f"Missing creature definition for {kind}: {model}")
        reference = catalog["monster_behavior"]
        if reference != "behaviors/monster.json" and not (root / reference).is_file():
            parser.error(f"Missing monster behavior: {reference}")
    install("client", "client", CLIENT, args.creature_workspace, args.workspace)
    install("client-linux", "client", CLIENT, args.creature_workspace, args.workspace)
    install("server-windows", "server", SERVER, args.creature_workspace, args.workspace)
    install("server-linux", "server", SERVER, args.creature_workspace, args.workspace)
    for directory, role in (("client", "client"), ("client-linux", "client"), ("server-windows", "server"), ("server-linux", "server")):
        shutil.copyfile(ROOT / "config" / (role + ".json"), ROOT / "build" / directory / "config.json")
    # Keep server-side content, binary and native libraries separate from client content.
    for client, server in (("client", "server-windows"), ("client-linux", "server-linux")):
        server_bundle = ROOT / "build" / client / "server"
        if server_bundle.exists():
            shutil.rmtree(server_bundle)
        shutil.copytree(ROOT / "build" / server, server_bundle)
