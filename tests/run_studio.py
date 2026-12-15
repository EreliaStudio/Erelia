"""Exercise the actual Studio view and the shared server catalog contract."""
import os
import pathlib
import subprocess
import sqlite3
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
    try:
        result = subprocess.run(command, cwd=root, env=env, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, timeout=60)
    except subprocess.TimeoutExpired as error:
        print((error.stdout or b"").decode(errors="replace") if isinstance(error.stdout, bytes) else error.stdout, flush=True)
        raise
    print(result.stdout, flush=True)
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
        # A real v1 database from the previous release, with saved progression.
        legacy = pathlib.Path(temp) / "legacy.sqlite3"
        with sqlite3.connect(legacy) as db:
            db.executescript("""
                CREATE TABLE metadata (singleton INTEGER PRIMARY KEY CHECK(singleton=1), version INTEGER NOT NULL, server_id TEXT NOT NULL, seed TEXT NOT NULL);
                CREATE TABLE unlocked_worlds (world_id TEXT PRIMARY KEY NOT NULL, ordinal INTEGER NOT NULL UNIQUE CHECK(ordinal>=0));
                CREATE TABLE players (account_id TEXT PRIMARY KEY NOT NULL, world_id TEXT NOT NULL REFERENCES unlocked_worlds(world_id));
                INSERT INTO metadata VALUES (1, 1, 'studio-test', 'studio-test');
                INSERT INTO unlocked_worlds VALUES ('world-1', 0), ('world-2', 1);
                INSERT INTO players VALUES ('legacy-player', 'world-2');
            """)
        env.update(ERELIA_WORLD_STATE=str(legacy), ERELIA_SERVER_SEED="studio-test")
        migrated = subprocess.run([godot, "--headless", "--quit-after", "60", "--", "--server", "--port=8777"],
                                  cwd=root, env=env, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True, timeout=30)
        print(migrated.stdout)
        if migrated.returncode or "SERVER_READY" not in migrated.stdout or "SCRIPT ERROR" in migrated.stdout:
            raise RuntimeError("Legacy database migration failed")
        with sqlite3.connect(legacy) as db:
            assert db.execute("SELECT version FROM metadata").fetchone() == (2,)
            assert db.execute("SELECT world_id FROM players WHERE account_id='legacy-player'").fetchone() == ("world-2",)
            assert db.execute("SELECT COUNT(*) FROM floor_configs").fetchone() == (2,)
        print("STUDIO_V1_MIGRATION_PASSED")

        # Verify gameplay and Studio share the same world assembly contract.
        for name in ("world_assembly_test", "coastal_world_test"):
            assembly = subprocess.run(
                [godot, "--headless", "--script", f"tests/{name}.gd"],
                cwd=root, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                text=True, timeout=150,
            )
            print(assembly.stdout, flush=True)
            if assembly.returncode or name.upper() + "_PASSED" not in assembly.stdout or "SCRIPT ERROR" in assembly.stdout:
                raise RuntimeError(f"{name} failed")
