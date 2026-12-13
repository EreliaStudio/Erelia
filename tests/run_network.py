"""Run real-server acceptance checks with bounded subprocess lifetimes."""
import pathlib
import subprocess
import sys
import time
import tempfile

godot = sys.argv[1]
server_command = sys.argv[2:] or [godot, "--headless", "--", "--server"]
root = pathlib.Path(__file__).resolve().parents[1]


def wait_for(process, path, marker, seconds=15):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        content = path.read_text(errors="replace")
        if marker in content:
            return
        if process.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(f"Missing {marker}: {path.read_text(errors='replace')}")


def check_script(script, marker):
    result = subprocess.run(
        [godot, "--headless", "--script", script], cwd=root,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60,
    )
    print(result.stdout)
    if result.returncode or marker not in result.stdout or "SCRIPT ERROR" in result.stdout:
        raise RuntimeError(f"Failed {script}")


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=5)


check_script("tests/protocol_test.gd", "PROTOCOL_TESTS_PASSED")
with tempfile.TemporaryDirectory() as temp:
    server_log = pathlib.Path(temp) / "server.log"
    client_log = pathlib.Path(temp) / "client.log"
    with server_log.open("w") as log:
        server = subprocess.Popen(server_command, cwd=root, stdout=log, stderr=subprocess.STDOUT)
        try:
            wait_for(server, server_log, "SERVER_READY")
            check_script("tests/multiplayer_test.gd", "MULTIPLAYER_TESTS_PASSED")
            with client_log.open("w") as client_output:
                client = subprocess.Popen(
                    [godot, "--headless", "--script", "tests/server_shutdown_test.gd"],
                    cwd=root, stdout=client_output, stderr=subprocess.STDOUT,
                )
                try:
                    wait_for(client, client_log, "SHUTDOWN_CLIENT_READY")
                    stop(server)
                    if client.wait(timeout=15) or "SHUTDOWN_TEST_PASSED" not in client_log.read_text():
                        raise RuntimeError(client_log.read_text())
                    print(client_log.read_text())
                finally:
                    stop(client)
        finally:
            stop(server)
            print(server_log.read_text())
    if "SCRIPT ERROR" in server_log.read_text():
        raise RuntimeError("Server script error")
