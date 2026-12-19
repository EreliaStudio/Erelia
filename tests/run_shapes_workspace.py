"""Run the in-game Shapes creative workspace tests."""
import os
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temp:
    env = dict(os.environ, TEST_SHAPE_WORKSPACE=temp, XDG_DATA_HOME=temp)
    result = subprocess.run(
        [sys.argv[1], "--headless", "--script", "tests/shapes_workspace_test.gd"],
        cwd=root,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=120,
    )
    print(result.stdout)
    if result.returncode or "SHAPES_WORKSPACE_PASSED" not in result.stdout or "SCRIPT ERROR" in result.stdout or "ERROR: ERE-87" in result.stdout:
        raise RuntimeError("Shapes workspace validation failed")
