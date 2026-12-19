"""Build the single-file Windows installer from verified role distributions."""
import argparse
import pathlib
import re
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]


def project_version() -> str:
    text = (ROOT / "project.godot").read_text(encoding="utf-8")
    match = re.search(r'^config/version="([^"]+)"', text, flags=re.MULTILINE)
    if not match:
        raise RuntimeError("project.godot does not define config/version")
    return match.group(1)


def require_directory(path: pathlib.Path, binary: str) -> None:
    if not path.is_dir():
        raise RuntimeError(f"Missing distribution directory: {path}")
    if not (path / binary).is_file():
        raise RuntimeError(f"Missing {binary} in {path}")


def stage(client: pathlib.Path, server: pathlib.Path, account: pathlib.Path, target: pathlib.Path) -> pathlib.Path:
    if target.exists():
        shutil.rmtree(target)
    target.mkdir(parents=True)
    for name, source in (("client", client), ("server", server), ("account", account)):
        destination = target / name
        shutil.copytree(source, destination)
    return target


def build(client: pathlib.Path, server: pathlib.Path, account: pathlib.Path,
          output: pathlib.Path, stage_dir: pathlib.Path, version: str, makensis: str) -> pathlib.Path:
    require_directory(client, "EreliaClient.exe")
    require_directory(server, "EreliaServer.exe")
    require_directory(account, "EreliaAccountServer.exe")
    if not shutil.which(makensis) and not pathlib.Path(makensis).is_file():
        raise RuntimeError(f"makensis not found: {makensis}")
    output.parent.mkdir(parents=True, exist_ok=True)
    staged = stage(client.resolve(), server.resolve(), account.resolve(), stage_dir.resolve())
    script = ROOT / "installer" / "Erelia.nsi"
    command = [
        makensis,
        f"-DVERSION={version}",
        f"-DSOURCE_DIR={staged.as_posix()}",
        f"-DOUT_FILE={output.resolve().as_posix()}",
        str(script),
    ]
    result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout)
    if result.returncode != 0:
        raise RuntimeError("makensis failed")
    if not output.is_file() or output.stat().st_size < 64 * 1024:
        raise RuntimeError(f"Installer was not produced correctly: {output}")
    with output.open("rb") as stream:
        if stream.read(2) != b"MZ":
            raise RuntimeError("Installer is not a Windows executable")
    return output


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=pathlib.Path, default=ROOT / "build/client")
    parser.add_argument("--server", type=pathlib.Path, default=ROOT / "build/server-windows")
    parser.add_argument("--account", type=pathlib.Path, default=ROOT / "build/account-server-direct")
    parser.add_argument("--output", type=pathlib.Path, default=ROOT / "build/dist/EreliaSetup-Windows-x64.exe")
    parser.add_argument("--stage", type=pathlib.Path, default=ROOT / "build/installer-stage")
    parser.add_argument("--version", default=project_version())
    parser.add_argument("--makensis", default="makensis")
    args = parser.parse_args(argv)
    output = build(args.client, args.server, args.account, args.output, args.stage, args.version, args.makensis)
    print(f"INSTALLER_BUILT {output} {output.stat().st_size}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"build_installer: {error}", file=sys.stderr)
        raise SystemExit(1)
