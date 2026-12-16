"""Opt-in real-server load scenario; no synthetic direct controller calls."""
import argparse
import json
import os
import pathlib
import platform
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.request

from latency_proxy import LatencyProxy

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("godot")
parser.add_argument("--players", type=int, default=10, choices=(1, 4, 10, 20))
parser.add_argument("--seconds", type=int, default=10)
parser.add_argument("--generated", action="store_true", help="Use the installed procedural world policy")
parser.add_argument("--dispersed", action="store_true", help="Preseed widely separated flat-world positions")
parser.add_argument("--server", help="Optional packaged Linux server executable")
parser.add_argument("--prediction-rtt-ms", type=int, help="Run the real exploration view through an ordered TCP delay proxy")
parser.add_argument("--jitter-ms", type=int, default=0, help="Maximum seeded per-direction delay variation")
parser.add_argument("--congestion-ms", type=int, default=0, help="Periodic bounded queueing delay")
parser.add_argument("--graphical", action="store_true", help="Render the prediction test using an available display")
args = parser.parse_args()
if args.prediction_rtt_ms is not None and not 0 <= args.prediction_rtt_ms <= 1000:
    parser.error("Prediction RTT must be between 0 and 1000 ms.")
if not 0 <= args.congestion_ms <= 250 or not 0 <= args.jitter_ms <= 100 or (args.graphical and args.prediction_rtt_ms is None):
    parser.error("Use bounded jitter and graphical mode only for the prediction scenario.")
if args.seconds < 4 or (args.generated and args.dispersed):
    parser.error("Use at least four seconds and only disperse flat fixtures.")

root = pathlib.Path(__file__).resolve().parents[1]
password = "Performance fixture password 2026"
account = root / "applications/account_server/account_server.py"
with tempfile.TemporaryDirectory() as work:
    work = pathlib.Path(work)
    env = dict(os.environ, ERELIA_ACCOUNT_URL="http://127.0.0.1:8080",
               ERELIA_SERVER_SEED="performance-fixture", ERELIA_PERF_METRICS="1",
               ERELIA_WORLD_STATE=str(work / "world.sqlite3"),
               TEST_PERF_PLAYERS=str(args.players), TEST_PERF_SECONDS=str(args.seconds),
               TEST_PERF_FLAT="0" if args.generated else "1")
    env.pop("ERELIA_WORLD_CONFIG", None)
    if args.generated:
        env["ERELIA_SERVER_CONFIG"] = "res://content/servers/official.json"
    else:
        config = work / "worlds.json"
        config.write_text(json.dumps([{"id": "world-1", "name": "Performance fixture"}]))
        env["ERELIA_SERVER_CONFIG"] = str(config)
    account_cmd = [sys.executable, str(account), "--db", str(work / "accounts.sqlite3")]
    processes = []
    logs = {}
    proxy = None

    def start(command, name):
        path = work / (name + ".log")
        logs[name] = path
        with path.open("w") as log:
            process = subprocess.Popen(command, cwd=root, env=env, stdout=log, stderr=subprocess.STDOUT)
        processes.append(process)
        return process

    def wait(process, name, marker, seconds):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if marker in logs[name].read_text(errors="replace"):
                return
            if process.poll() is not None:
                break
            time.sleep(0.05)
        raise RuntimeError(f"No {marker} in {name}: {logs[name].read_text(errors='replace')}")

    def post(path, data):
        request = urllib.request.Request("http://127.0.0.1:8080" + path, json.dumps(data).encode(),
                                         {"Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=10) as response:
            return json.load(response)

    def rss_kib(pid):
        try:
            return int(next(line for line in pathlib.Path(f"/proc/{pid}/status").read_text().splitlines()
                            if line.startswith("VmRSS:")).split()[1])
        except (OSError, StopIteration, ValueError):
            return None

    def cpu_seconds(pid):
        try:
            fields = pathlib.Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
            return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")
        except (OSError, ValueError, IndexError):
            return None

    try:
        server = json.loads(subprocess.check_output(account_cmd + ["add-server", "--name", "Performance",
            "--endpoint", "ws://127.0.0.1:8765", "--visibility", "private"], text=True))
        env.update(TEST_SERVER_A=server["server_id"], ERELIA_SERVER_ID=server["server_id"],
                   ERELIA_SERVER_SECRET=server["server_secret"])
        auth = start(account_cmd + ["serve"], "account")
        wait(auth, "account", "ACCOUNT_READY", 20)
        account_ids = []
        for i in range(args.players):
            registered = post("/register", {"email": f"perf{i}@example.test", "password": password})
            env[f"TEST_SESSION_{i}"] = registered["session"]
            account_ids.append(registered["account_id"])
        command = [args.server] if args.server else [args.godot, "--headless"]
        game = start(command + ["--", "--server", "--port=8765"], "server")
        wait(game, "server", "SERVER_READY", 30)
        initial_rss = rss_kib(game.pid)
        if args.dispersed:
            with sqlite3.connect(env["ERELIA_WORLD_STATE"]) as db:
                for i, identity in enumerate(account_ids):
                    db.execute("INSERT INTO players VALUES (?, 'world-1')", (identity,))
                    db.execute("INSERT INTO player_positions VALUES (?, 'world-1', ?, 8, ?)",
                               (identity, 32 + 48 * (i % 5), 32 + 60 * (i // 5)))
        script = "tests/performance_load_test.gd"
        if args.prediction_rtt_ms is not None:
            proxy = LatencyProxy(args.prediction_rtt_ms, args.jitter_ms, args.congestion_ms)
            env["TEST_LATENCY_PORT"] = str(proxy.start())
            script = "tests/prediction_network_test.gd"
            print("LATENCY_PROXY", json.dumps({"nominal_rtt_ms": args.prediction_rtt_ms,
                                               "per_direction_jitter_ms": args.jitter_ms, "congestion_ms": args.congestion_ms, "graphical": args.graphical}))
        display = [] if args.graphical else ["--headless"]
        client = start([args.godot, *display, "--max-fps", "120", "--script", script], "client")
        wait(client, "client", "LOAD_PHASE_START", 170)
        peak_rss = rss_kib(game.pid)
        client_peak_rss = rss_kib(client.pid)
        active_start = time.monotonic()
        cpu_start = cpu_seconds(game.pid)
        deadline = time.monotonic() + args.seconds + 20
        while client.poll() is None and time.monotonic() < deadline:
            rss = rss_kib(game.pid)
            if rss is not None:
                peak_rss = max(peak_rss or 0, rss)
            client_rss = rss_kib(client.pid)
            if client_rss is not None:
                client_peak_rss = max(client_peak_rss or 0, client_rss)
            time.sleep(0.1)
        cpu_end = cpu_seconds(game.pid)
        active_elapsed = time.monotonic() - active_start
        if client.poll() != 0 or "PERFORMANCE_LOAD_PASSED" not in logs["client"].read_text():
            raise RuntimeError("Client load test did not pass")
        time.sleep(3.2)
        print(logs["client"].read_text())
        metrics = []
        for line in logs["server"].read_text().splitlines():
            if line.startswith("PERF_METRICS "):
                entry = json.loads(line.removeprefix("PERF_METRICS "))
                metrics.append(entry)
                print(line)
        if any("SCRIPT ERROR" in logs[name].read_text() for name in ("server", "client")):
            raise RuntimeError("Script error in load scenario")
        nominal = [m for m in metrics if m["min_ready"] == args.players and m["max_ready"] == args.players]
        if not nominal:
            raise RuntimeError("No metrics window with the full active roster")
        clean = metrics[-1] if metrics else {}
        if any(clean.get(key, -1) != 0 for key in ("observers", "chunks", "generation_pending", "collision_dirty")):
            raise RuntimeError("Server did not release all observed chunks")
        print("LOAD_SUMMARY", json.dumps({
            "machine": platform.machine(), "logical_cpus": os.cpu_count(),
            "fixture": "generated" if args.generated else ("dispersed" if args.dispersed else "clustered"),
            "players": args.players, "active_windows": len(nominal),
            "min_hz": min(m["actual_hz"] for m in nominal),
            "worst_p99_ms": max(m["work_p99_ms"] for m in nominal),
            "worst_max_ms": max(m["work_max_ms"] for m in nominal),
            "initial_rss_kib": initial_rss, "active_peak_rss_kib": peak_rss,
            "client_peak_rss_kib": client_peak_rss,
            "server_cpu_percent_one_core": (100 * (cpu_end - cpu_start) / active_elapsed
                                           if cpu_start is not None and cpu_end is not None else None),
            "worst_tick_gap_ms": max(m.get("tick_gap_max_ms", 0) for m in nominal),
            "after_rss_kib": rss_kib(game.pid),
            "target_met": all(m["actual_hz"] >= 59 and m["work_p99_ms"] < 10 for m in nominal)
        }))
        # Hard functional regressions fail CI; timing targets are reported
        # rather than made flaky on shared runners. Reject extreme slowdown.
        if min(m["actual_hz"] for m in nominal) < 45:
            raise RuntimeError("Severe server simulation slowdown")
    except Exception:
        for name, path in logs.items():
            print(f"--- {name} ---\n{path.read_text(errors='replace')}", file=sys.stderr)
        raise
    finally:
        if proxy is not None:
            proxy.shutdown()
            proxy.server_close()
        for process in reversed(processes):
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
