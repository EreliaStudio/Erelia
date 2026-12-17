"""Start the actual unpacked native applications, not the Godot editor."""
import argparse
from contextlib import closing
import os
import pathlib
import socket
import sqlite3
import subprocess
import tempfile


def smoke(executable, args, log, env, marker=None):
    if not executable.is_file():
        raise FileNotFoundError(executable)
    result = subprocess.run(
        [str(executable), "--headless", "--log-file", log.as_posix(), *args],
        cwd=executable.parent, env=env, stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True, errors="replace", timeout=90,
    )
    output = result.stdout + "\n" + (log.read_text(encoding="utf-8", errors="replace") if log.is_file() else "")
    print(output, flush=True)
    if result.returncode or not log.is_file() or (marker and marker not in output):
        raise RuntimeError(f"Native application did not complete: {executable.name}")
    if any(error in output for error in ("SCRIPT ERROR", "Parse Error", "ERROR:")):
        raise RuntimeError(f"Native application reported an error: {executable.name}")


def main(root):
    root = root.resolve()
    extension = ".exe" if os.name == "nt" else ""
    env = dict(os.environ)
    with tempfile.TemporaryDirectory(prefix="erelia-native-") as temp:
        temp = pathlib.Path(temp)
        workspace = temp / "studio workspace"
        workspace.mkdir()
        studio = root / "EreliaContentCreator" / ("EreliaContentCreator" + extension)
        client = root / "EreliaClient" / ("EreliaClient" + extension)
        server = root / "EreliaServer" / ("EreliaServer" + extension)
        smoke(studio, ["--", "--studio-smoke-workspace=" + workspace.as_posix()],
              temp / "studio.log", env, "STUDIO_EXPORTED_SMOKE_PASSED")
        if not (workspace / "entities/fixtures.json").is_file():
            raise RuntimeError("Studio did not create its external workspace")
        smoke(client, ["--quit-after", "60"], temp / "client.log", env)
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            port = listener.getsockname()[1]
        db = temp / "world-state.sqlite3"
        env.update(ERELIA_WORLD_STATE=db.as_posix(), ERELIA_SERVER_SEED="native-package-test")
        smoke(server, ["--quit-after", "120", "--", "--port=" + str(port)],
              temp / "server.log", env, f"SERVER_READY 127.0.0.1:{port}")
        if not db.is_file():
            raise RuntimeError("Native server did not create its database")
        # SQLite's connection context manager manages transactions, not the file handle.
        # Close it before TemporaryDirectory cleanup, especially on Windows.
        with closing(sqlite3.connect(db)) as state:
            if state.execute("PRAGMA integrity_check").fetchone() != ("ok",):
                raise RuntimeError("Native server database integrity check failed")
    print("NATIVE_DISTRIBUTIONS_PASSED")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=pathlib.Path)
    main(parser.parse_args().root)
