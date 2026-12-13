"""One-command local account authority and game server. Loopback only."""
import argparse
import hmac
import json
import os
from pathlib import Path
import subprocess
import threading
import time

from account_server import AccountServer, Store, digest

ROOT = Path(__file__).resolve().parent
ENDPOINT = "ws://127.0.0.1:8765"


def credentials(store, path):
    with store.db() as conn:
        row = conn.execute("SELECT id, secret FROM servers WHERE endpoint=?", (ENDPOINT,)).fetchone()
    if path.exists():
        saved = json.loads(path.read_text(encoding="utf-8"))
        if (not row or saved.get("server_id") != row["id"]
                or not isinstance(saved.get("server_secret"), str)
                or not hmac.compare_digest(digest(saved["server_secret"]), row["secret"])):
            raise RuntimeError("Saved credentials do not match the account database. Restore the matching data directory.")
        return saved
    if row:
        raise RuntimeError("Local endpoint already registered without saved credentials. Restore credentials; no automatic reset.")
    saved = store.provision("Local Erelia", ENDPOINT, "official")
    # Exclusive creation; never replace an existing secret.
    with os.fdopen(os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w", encoding="utf-8") as file:
        json.dump(saved, file)
        file.write("\n")
        file.flush()
        os.fsync(file.fileno())
    return saved


def wait_ready(process, log):
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        if process.poll() is not None:
            raise RuntimeError(f"Game server exited ({process.returncode}). See {log}.")
        if log.exists() and "SERVER_READY 127.0.0.1:8765" in log.read_text(encoding="utf-8", errors="replace"):
            return
        time.sleep(0.1)
    raise RuntimeError(f"Game server did not become ready. See {log}.")


def run(game, data):
    if not game.is_file():
        raise RuntimeError(f"Game executable not found: {game}")
    data.mkdir(parents=True, exist_ok=True)
    store = Store(str(data / "accounts.sqlite3"))
    # Binding first prevents two launchers from provisioning the same local endpoint.
    with AccountServer(("127.0.0.1", 8080), store) as authority:
        saved = credentials(store, data / "server-credentials.json")
        env = os.environ.copy()
        for key in ("ERELIA_SERVER_CONFIG", "ERELIA_WORLD_CONFIG", "ERELIA_SERVER_SEED"):
            env.pop(key, None)
        env.update(ERELIA_SERVER_ID=saved["server_id"], ERELIA_SERVER_SECRET=saved["server_secret"],
                   ERELIA_ACCOUNT_URL="http://127.0.0.1:8080",
                   ERELIA_WORLD_STATE=str(data / "world-state.sqlite3"))
        thread = threading.Thread(target=authority.serve_forever, daemon=True)
        thread.start()
        process = None
        log = data / "game-server.log"
        try:
            log.unlink(missing_ok=True)
            print("ACCOUNT_READY 8080", flush=True)
            process = subprocess.Popen([str(game), "--headless", "--log-file", str(log),
                                        "--", "--port=8765", "--bind=127.0.0.1"],
                                       cwd=game.parent, env=env)
            wait_ready(process, log)
            print("LOCAL_SERVERS_READY — Open Erelia.exe and join Local Erelia. Ctrl+C to stop.", flush=True)
            while process.poll() is None:
                time.sleep(0.25)
            raise RuntimeError(f"Game server exited ({process.returncode}). See {log}.")
        finally:
            if process is not None and process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
            authority.shutdown()
            thread.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, default=ROOT / "game-server" / "EreliaServer.exe")
    parser.add_argument("--data-dir", type=Path, default=ROOT / "data")
    args = parser.parse_args()
    try:
        run(args.game.resolve(), args.data_dir.resolve())
    except KeyboardInterrupt:
        print("Local servers stopped.")
    except (OSError, ValueError, RuntimeError) as error:
        print(f"Startup failed: {error}", flush=True)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
