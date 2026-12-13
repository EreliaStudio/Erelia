"""Exercise the actual Studio view and the shared server catalog contract."""
import os
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
godot = sys.argv[1]
visual = "--visual" in sys.argv[2:]
with tempfile.TemporaryDirectory() as temp:
    path = pathlib.Path(temp) / "servers" / "official.json"
    env = dict(os.environ, TEST_STUDIO_ROOT=temp)
    command = [godot] + ([] if visual else ["--headless"]) + ["--script", "tests/studio_test.gd"]
    if visual:
        (root / "build/evidence").mkdir(parents=True, exist_ok=True)
        command = ["xvfb-run", "-a", "-s", "-screen 0 1600x900x24"] + command
    result = subprocess.run(command, cwd=root, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, timeout=60)
    print(result.stdout)
    if result.returncode or "STUDIO_TESTS_PASSED" not in result.stdout or "SCRIPT ERROR" in result.stdout:
        raise RuntimeError("Studio validation failed")
    if not visual:
        # Start the production server with the real Studio output, not a second schema.
        env.update(ERELIA_SERVER_CONFIG=str(path), ERELIA_WORLD_STATE=str(path.parent / "state.sqlite3"),
                   ERELIA_SERVER_ID="studio-test", ERELIA_SERVER_SECRET="unused-local-fixture")
        result = subprocess.run([godot, "--headless", "--quit-after", "60", "--", "--server", "--port=8777"],
                                cwd=root, env=env, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, timeout=30)
        print(result.stdout)
        if result.returncode or "SERVER_READY" not in result.stdout or "SCRIPT ERROR" in result.stdout:
            raise RuntimeError("Server rejected Studio output")
        print("STUDIO_SERVER_CONTRACT_PASSED")
