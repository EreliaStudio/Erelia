"""Run the in-game Studio shell and workspace tests."""
import os
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temp:
    env = dict(os.environ, XDG_DATA_HOME=temp)
    result = subprocess.run(
        [sys.argv[1], "--headless", "--script", "tests/studio_shell_test.gd"],
        cwd=root,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=90,
    )
    print(result.stdout)
    if result.returncode or "STUDIO_SHELL_PASSED" not in result.stdout or "SCRIPT ERROR" in result.stdout:
        raise RuntimeError("Studio shell validation failed")
