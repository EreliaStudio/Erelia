"""Verify installed files and actual embedded Godot 4.5 pack directories."""
import hashlib
import json
import pathlib
import struct
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"


def pack_paths(path):
    # Godot 4.5.1's unencrypted V3 embedded PCK: size and GDPC magic
    # at EOF, directory offset at header + 32, padded UTF-8 path entries.
    with path.open("rb") as f:
        def read(fmt):
            return struct.unpack("<" + fmt, f.read(struct.calcsize("<" + fmt)))

        f.seek(-12, 2)
        size, magic = read("Q4s")
        assert magic == b"GDPC", path
        start = f.tell() - 12 - size
        f.seek(start)
        magic, version, major, minor, _, flags, _ = read("4sIIIIIQ")
        assert magic == b"GDPC" and version == 3 and (major, minor) == (4, 5), path
        assert not flags & 1, "Unexpected encrypted directory"
        offset, = read("Q")
        f.seek(start + offset)
        count, = read("I")
        assert 0 < count < 100000
        names = []
        for _ in range(count):
            length, = read("I")
            assert 0 < length < 65536
            names.append(f.read(length).rstrip(b"\0").decode().removeprefix("res://"))
            f.seek(36, 1)
        return names


manifests = []
for directory, exe, role in (
    ("client", "EreliaClient.exe", "client"),
    ("client-linux", "EreliaClient", "client"),
    ("server-windows", "EreliaServer.exe", "server"),
    ("server-linux", "EreliaServer", "server"),
):
    target = BUILD / directory
    config = json.loads((target / "config.json").read_text())
    assert config == json.loads((ROOT / "config" / (role + ".json")).read_text())
    paths = pack_paths(target / exe)
    assert not any(name.startswith("content/") or "/sample.png-" in name for name in paths), paths
    content = target / "content"
    manifest = json.loads((content / "manifest.json").read_text())
    actual = {p.relative_to(content).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
              for p in content.rglob("*") if p.is_file() and p.name != "manifest.json"}
    assert manifest["files"] == actual and manifest["role"] == role
    folders = {name.split("/")[0] for name in actual}
    if role == "client":
        assert folders == {"shapes", "voxels", "textures", "creatures"}
        assert "textures/images/sample.png" in actual
        assert "creatures/hero.gltf.txt" in actual
        assert "creatures/hero.json" in actual
    else:
        assert {"shapes", "voxels", "servers", "worlds", "prefabs", "biomes", "dungeons", "rooms", "camps", "octotiles", "behaviors", "entities"} <= folders
        assert "textures" not in folders and "creatures" not in folders
    manifests.append(manifest)
    result = subprocess.run([sys.argv[1], "--headless", "--script", "tests/installed_content_test.gd",
                             "--", str(content), role], cwd=ROOT, capture_output=True, text=True, timeout=30)
    print(result.stdout, result.stderr)
    assert result.returncode == 0 and "INSTALLED_CONTENT_PASSED" in result.stdout and "SCRIPT ERROR" not in result.stderr

assert len({m["shared_revision"] for m in manifests}) == 1
assert manifests[0] == manifests[1]
assert manifests[2] == manifests[3]
for client, server, name in (("client", "server-windows", "EreliaServer.exe"), ("client-linux", "server-linux", "EreliaServer")):
    server_bundle = BUILD / client / "server"
    assert (server_bundle / name).is_file()
    inventory = {p.relative_to(server_bundle) for p in server_bundle.rglob("*") if p.is_file()}
    expected = {p.relative_to(BUILD / server) for p in (BUILD / server).rglob("*") if p.is_file()}
    assert inventory == expected
    for source in expected:
        assert (server_bundle / source).read_bytes() == (BUILD / server / source).read_bytes()
print("CONTENT_PACKAGES_PASSED")
