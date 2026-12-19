"""Capture graphical ERE-91 evidence from the actual Godot runtime."""
import os
import pathlib
import shutil
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parents[1]
godot = sys.argv[1] if len(sys.argv) > 1 else "godot"
output = pathlib.Path("/tmp/opencode/ere91-evidence")
output.mkdir(parents=True, exist_ok=True)
env = dict(os.environ, XDG_DATA_HOME=str(output / "xdg"))
command = ["xvfb-run", "-a", "-s", "-screen 0 1600x1000x24", godot,
           "--audio-driver", "Dummy", "--path", str(root),
           "--script", "tests/prefabs_workspace_capture.gd"]
result = subprocess.run(command, env=env, stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT, text=True, timeout=240)
print(result.stdout)
if result.returncode or "PREFABS_WORKSPACE_CAPTURE_PASSED" not in result.stdout:
    raise RuntimeError("ERE-91 graphical capture failed")
ffmpeg = shutil.which("ffmpeg")
if ffmpeg:
    frames = output / "frames" / "seq-%03d.png"
    gif = output / "ere91-construction.gif"
    subprocess.run([
        ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-threads", "1",
        "-filter_complex_threads", "1", "-framerate", "3", "-i", str(frames),
        "-filter_complex", "fps=6,scale=960:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse",
        "-loop", "0", str(gif),
    ], check=True)
    print("GIF", gif)
