"""Run the real local launcher twice against the packaged Linux server."""
import json
import pathlib
import signal
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
GAME = pathlib.Path(sys.argv[1]).resolve()


def post(path, body, bearer=""):
    request = urllib.request.Request("http://127.0.0.1:8080" + path,
                                     json.dumps(body).encode(),
                                     {"Content-Type": "application/json", "Authorization": "Bearer " + bearer})
    with urllib.request.urlopen(request, timeout=10) as response:
        return json.load(response)


with tempfile.TemporaryDirectory() as temp:
    data = pathlib.Path(temp)
    previous = None
    for attempt in range(2):
        log = data / "launcher.log"
        with log.open("w") as output:
            process = subprocess.Popen([sys.executable, str(ROOT / "applications/account_server/start_local.py"),
                                        "--game", str(GAME), "--data-dir", str(data)],
                                       stdout=output, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 45
            while "LOCAL_SERVERS_READY" not in log.read_text(errors="replace"):
                if process.poll() is not None or time.monotonic() > deadline:
                    raise RuntimeError(log.read_text(errors="replace"))
                time.sleep(0.1)
            saved = json.loads((data / "server-credentials.json").read_text())
            assert previous is None or saved == previous
            previous = saved
            account = post("/register" if attempt == 0 else "/login",
                           {"email": "local@example.test", "password": "Test1234"})
            servers = post("/servers", {}, account["session"])["servers"]
            assert len(servers) == 1 and servers[0]["id"] == saved["server_id"]
            ticket = post("/ticket", {"server_id": saved["server_id"]}, account["session"])["ticket"]
            identity = post("/redeem", {"server_id": saved["server_id"], "ticket": ticket}, saved["server_secret"])
            assert identity["name"] == account["name"]
            assert (data / "world-state.sqlite3").is_file()
        finally:
            if process.poll() is None:
                process.send_signal(signal.SIGINT)
                process.wait(timeout=20)
            print(log.read_text(errors="replace"))
        assert process.returncode == 0
print("LOCAL_LAUNCHER_PASSED")
