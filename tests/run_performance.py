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
parser.add_argument("--dispersed", action="store_true", help="Preseed widely separated positions in the selected fixture")
parser.add_argument("--built-city", action="store_true", help="Construct the 150 x 150 reference city at level 2 before load")
parser.add_argument("--server", help="Optional packaged Linux server executable")
parser.add_argument("--prediction-rtt-ms", type=int, help="Run the real exploration view through an ordered TCP delay proxy")
parser.add_argument("--jitter-ms", type=int, default=0, help="Maximum seeded per-direction delay variation")
parser.add_argument("--congestion-ms", type=int, default=0, help="Periodic bounded queueing delay")
parser.add_argument("--graphical", action="store_true", help="Render the primary real client using an available display")
parser.add_argument("--legacy-comparison", action="store_true", help="Historical direction-only workload, not acceptance evidence")
parser.add_argument("--squads", action="store_true", help="Enable three independently simulated Heroes per player")
parser.add_argument("--strict", action="store_true", help="Fail when the 10-player timing targets are missed")
parser.add_argument("--lifecycle", action="store_true", help="Exercise chunk traversal, jumps and rotating reconnects during the load (minimum 30 seconds)")
args = parser.parse_args()
if args.prediction_rtt_ms is not None and not 0 <= args.prediction_rtt_ms <= 1000:
    parser.error("Prediction RTT must be between 0 and 1000 ms.")
if not 0 <= args.congestion_ms <= 250 or not 0 <= args.jitter_ms <= 100 or (args.legacy_comparison and (args.graphical or args.prediction_rtt_ms is not None)):
    parser.error("Use bounded jitter and graphical mode only for the prediction scenario.")
if args.squads and args.legacy_comparison:
    parser.error("Squads require the predicted movement workload.")
if args.seconds < 4 or (args.built_city and not args.generated) or (args.lifecycle and (args.seconds < 30 or args.legacy_comparison)):
    parser.error("Use at least four seconds; built-city requires generated terrain.")

root = pathlib.Path(__file__).resolve().parents[1]
password = "Performance fixture password 2026"
account = root / "applications/account_server/account_server.py"
with tempfile.TemporaryDirectory() as work:
    work = pathlib.Path(work)
    env = dict(os.environ, ERELIA_ACCOUNT_URL="http://127.0.0.1:8080",
               ERELIA_SERVER_SEED="performance-fixture", ERELIA_PERF_METRICS="1",
               ERELIA_WORLD_STATE=str(work / "world.sqlite3"),
               TEST_PERF_PLAYERS=str(args.players), TEST_PERF_SECONDS=str(args.seconds),
               ERELIA_ENABLE_SQUADS="1" if args.squads else "0", TEST_PERF_SQUADS="1" if args.squads else "0",
               TEST_PERF_FLAT="0" if args.generated else "1",
               TEST_PERF_DISPERSED="1" if args.dispersed else "0",
               TEST_PERF_BUILT_CITY="1" if args.built_city else "0",
               TEST_PERF_LIFECYCLE="1" if args.lifecycle else "0")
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
        print("LOAD_CONFIGURATION", json.dumps({"godot": subprocess.check_output([args.godot, "--version"], text=True).strip(),
              "os": platform.platform(), "cpu": platform.processor() or (next((line.split(":", 1)[1].strip() for line in pathlib.Path("/proc/cpuinfo").read_text().splitlines() if line.startswith("model name")), "unknown") if pathlib.Path("/proc/cpuinfo").exists() else "unknown"),
              "logical_cpus": os.cpu_count(), "players": args.players, "duration": args.seconds, "squads": args.squads,
              "generated": args.generated, "built_city": args.built_city, "dispersed": args.dispersed, "legacy_comparison": args.legacy_comparison, "graphical": args.graphical, "lifecycle": args.lifecycle,
              "seed": env["ERELIA_SERVER_SEED"], "nominal_rtt_ms": args.prediction_rtt_ms or 0, "jitter_ms": args.jitter_ms, "congestion_ms": args.congestion_ms}))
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
        if args.generated and (args.dispersed or args.built_city):
            env["TEST_PERF_ACCOUNT_IDS"] = json.dumps(account_ids)
            fixture = start([args.godot, "--headless", "--script", "tests/performance_world_fixture.gd"], "fixture")
            if fixture.wait(timeout=600) != 0 or "REFERENCE_FIXTURE_PASSED" not in logs["fixture"].read_text():
                raise RuntimeError("Reference fixture setup failed")
            print(logs["fixture"].read_text())
        command = [args.server] if args.server else [args.godot, "--headless"]
        game = start(command + ["--", "--server", "--port=8765"], "server")
        wait(game, "server", "SERVER_READY", 30)
        initial_rss = rss_kib(game.pid)
        if args.generated:
            with sqlite3.connect(env["ERELIA_WORLD_STATE"]) as db:
                plan = json.loads(db.execute("SELECT data FROM floor_plan WHERE singleton=1").fetchone()[0])
            first = plan["worlds"][0]
            if first["definition"]["size"] != [2400, 256, 2400] or not first["features"]["city"]:
                raise RuntimeError("Generated fixture is not the selected 150 x 150 city world")
            print("REFERENCE_WORLD", json.dumps({"name": first["name"], "size_voxels": first["definition"]["size"], "features": first["features"], "built_city": args.built_city}))
        if args.dispersed and not args.generated:
            with sqlite3.connect(env["ERELIA_WORLD_STATE"]) as db:
                for i, identity in enumerate(account_ids):
                    db.execute("INSERT INTO players VALUES (?, 'world-1')", (identity,))
                    db.execute("INSERT INTO player_positions VALUES (?, 'world-1', ?, 8, ?)",
                               (identity, 32 + 48 * (i % 5), 32 + 60 * (i // 5)))
        script = "tests/performance_load_test.gd" if args.legacy_comparison else "tests/prediction_network_test.gd"
        if args.prediction_rtt_ms is not None or args.jitter_ms or args.congestion_ms:
            proxy = LatencyProxy(args.prediction_rtt_ms or 0, args.jitter_ms, args.congestion_ms)
            env["TEST_LATENCY_PORT"] = str(proxy.start())
            script = "tests/prediction_network_test.gd"
            print("LATENCY_PROXY", json.dumps({"nominal_rtt_ms": args.prediction_rtt_ms,
                                               "per_direction_jitter_ms": args.jitter_ms, "congestion_ms": args.congestion_ms, "graphical": args.graphical}))
        display = [] if args.graphical else ["--headless"]
        client = start([args.godot, *display, "--max-fps", "120", "--script", script], "client")
        # Sample preparation and initial streaming as well as active play.
        peak_rss = initial_rss
        client_peak_rss = None
        preparation_deadline = time.monotonic() + 170
        while "LOAD_PHASE_START" not in logs["client"].read_text(errors="replace"):
            if client.poll() is not None or time.monotonic() >= preparation_deadline:
                raise RuntimeError("Clients did not reach active phase")
            peak_rss = max(peak_rss or 0, rss_kib(game.pid) or 0)
            client_peak_rss = max(client_peak_rss or 0, rss_kib(client.pid) or 0)
            time.sleep(0.1)
        prep_peak_rss = peak_rss
        peak_rss = rss_kib(game.pid)
        active_start = time.monotonic()
        active_wall_ms = time.time() * 1000
        cpu_start = cpu_seconds(game.pid)
        deadline = time.monotonic() + args.seconds + 20
        memory_series = []
        next_memory_sample = active_start
        while client.poll() is None and time.monotonic() < deadline:
            rss = rss_kib(game.pid)
            if rss is not None:
                peak_rss = max(peak_rss or 0, rss)
            client_rss = rss_kib(client.pid)
            if client_rss is not None:
                client_peak_rss = max(client_peak_rss or 0, client_rss)
            if time.monotonic() >= next_memory_sample:
                memory_series.append({"elapsed_s": round(time.monotonic() - active_start, 2), "server_rss_kib": rss, "client_rss_kib": client_rss})
                next_memory_sample += 30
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
        nominal = [m for m in metrics if m["min_ready"] == args.players and m["max_ready"] == args.players
                   and ("window_end_unix_ms" not in m or (m["window_end_unix_ms"] >= active_wall_ms + 1000
                        and m["window_end_unix_ms"] - m["window_ms"] <= active_wall_ms + args.seconds * 1000 - 1000))]
        if not nominal:
            raise RuntimeError("No metrics window with the full active roster")
        if args.squads and any(m.get("squads") != args.players or m.get("owned_heroes") != args.players * 3 for m in nominal):
            raise RuntimeError("Full three-Hero roster was not simulated")
        clean = metrics[-1] if metrics else {}
        if any(clean.get(key, -1) != 0 for key in ("observers", "chunks", "generation_pending", "collision_dirty")):
            raise RuntimeError("Server did not release all observed chunks")
        print("MEMORY_SERIES", json.dumps(memory_series))
        print("LOAD_SUMMARY", json.dumps({
            "machine": platform.machine(), "logical_cpus": os.cpu_count(),
            "fixture": ("generated-built" if args.built_city else "generated") if args.generated else "flat",
            "dispersed": args.dispersed,
            "players": args.players, "squads": args.squads, "owned_heroes": args.players * (3 if args.squads else 1), "active_windows": len(nominal),
            "active_payload_rx_bytes_per_second": 1000 * sum(m["rx_bytes"] for m in nominal) / sum(m["window_ms"] for m in nominal),
            "active_payload_tx_bytes_per_second": 1000 * sum(m["tx_bytes"] for m in nominal) / sum(m["window_ms"] for m in nominal),
            "min_hz": min(m["actual_hz"] for m in nominal),
            "worst_p99_ms": max(m["work_p99_ms"] for m in nominal),
            "worst_max_ms": max(m["work_max_ms"] for m in nominal),
            "initial_rss_kib": initial_rss, "preparation_peak_rss_kib": prep_peak_rss, "active_peak_rss_kib": peak_rss,
            "all_phase_worst_tick_gap_ms": max(m.get("tick_gap_max_ms", 0) for m in metrics),
            "all_phase_worst_work_ms": max(m["work_max_ms"] for m in metrics),
            "active_overruns": sum(m["overruns"] for m in nominal),
            "active_wall_tick_deficit": sum(m.get("wall_tick_deficit", 0) for m in nominal),
            "memory_end_minus_warmup_kib": (memory_series[-1]["server_rss_kib"] - memory_series[2]["server_rss_kib"]
                if len(memory_series) > 2 and memory_series[-1]["server_rss_kib"] is not None and memory_series[2]["server_rss_kib"] is not None else None),
            "worst_p95_ms": max(m["work_p95_ms"] for m in nominal),
            "worst_p50_ms": max(m["work_p50_ms"] for m in nominal),
            "client_peak_rss_kib": client_peak_rss,
            "server_cpu_percent_one_core": (100 * (cpu_end - cpu_start) / active_elapsed
                                           if cpu_start is not None and cpu_end is not None else None),
            "worst_tick_gap_ms": max(m.get("tick_gap_max_ms", 0) for m in nominal),
            "after_rss_kib": rss_kib(game.pid),
            "target_met": all(m["actual_hz"] >= 59 and m["work_p99_ms"] < 10 for m in nominal)
        }))
        if args.strict and args.players == 10 and not all(m["actual_hz"] >= 59 and m["work_p99_ms"] < 10 and m["overruns"] <= 1 for m in nominal):
            raise RuntimeError("Reference timing target missed")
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
