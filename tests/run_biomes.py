"""Exercise biome authoring and capture the actual Godot editor."""
import os
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
visual = "--visual" in sys.argv[2:]
with tempfile.TemporaryDirectory() as temp:
    env = dict(os.environ, TEST_STUDIO_ROOT=temp)
    command = [sys.argv[1]] + ([] if visual else ["--headless"]) + ["--script", "tests/biome_test.gd"]
    if visual:
        (root / "build/evidence").mkdir(parents=True, exist_ok=True)
        command = ["xvfb-run", "-a", "-s", "-screen 0 1600x900x24"] + command
    result = subprocess.run(command, cwd=root, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, timeout=180)
    print(result.stdout)
    if result.returncode or "BIOMES_PASSED" not in result.stdout or "SCRIPT ERROR" in result.stdout:
        raise RuntimeError("Biome validation failed")
