"""Build the separate Windows installers for the game and the account server."""
import argparse
import pathlib
import re
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
GAME_OUTPUT = "build/dist/EreliaSetup-Windows-x64.exe"
ACCOUNT_OUTPUT = "build/dist/EreliaAccountServerSetup-Windows-x64.exe"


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


def stage_tree(sources: list[tuple[str, pathlib.Path]], target: pathlib.Path) -> pathlib.Path:
    if target.exists():
        shutil.rmtree(target)
    target.mkdir(parents=True)
    for name, source in sources:
        shutil.copytree(source, target / name)
    return target


def _run_nsis(script: pathlib.Path, staged: pathlib.Path, output: pathlib.Path,
              version: str, makensis: str) -> pathlib.Path:
    if not shutil.which(makensis) and not pathlib.Path(makensis).is_file():
        raise RuntimeError(f"makensis not found: {makensis}")
    output.parent.mkdir(parents=True, exist_ok=True)
    command = [
        makensis,
        f"-DVERSION={version}",
        f"-DSOURCE_DIR={staged.resolve().as_posix()}",
        f"-DOUT_FILE={output.resolve().as_posix()}",
        str(script),
    ]
    result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout)
    if result.returncode != 0:
        raise RuntimeError(f"makensis failed for {script.name}")
    if not output.is_file() or output.stat().st_size < 64 * 1024:
        raise RuntimeError(f"Installer was not produced correctly: {output}")
    with output.open("rb") as stream:
        if stream.read(2) != b"MZ":
            raise RuntimeError("Installer is not a Windows executable")
    return output


def build_game(client: pathlib.Path, server: pathlib.Path, output: pathlib.Path,
               stage_dir: pathlib.Path, version: str, makensis: str = "makensis") -> pathlib.Path:
    require_directory(client, "EreliaClient.exe")
    require_directory(server, "EreliaServer.exe")
    staged = stage_tree([("client", client.resolve()), ("server", server.resolve())], stage_dir.resolve())
    return _run_nsis(ROOT / "installer" / "Erelia.nsi", staged, output, version, makensis)


def build_account(account: pathlib.Path, output: pathlib.Path,
                  stage_dir: pathlib.Path, version: str, makensis: str = "makensis") -> pathlib.Path:
    require_directory(account, "EreliaAccountServer.exe")
    staged = stage_tree([("account", account.resolve())], stage_dir.resolve())
    return _run_nsis(ROOT / "installer" / "EreliaAccountServer.nsi", staged, output, version, makensis)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kind", choices=("game", "account"), default="game")
    parser.add_argument("--client", type=pathlib.Path, default=ROOT / "build/client")
    parser.add_argument("--server", type=pathlib.Path, default=ROOT / "build/server-windows")
    parser.add_argument("--account", type=pathlib.Path, default=ROOT / "build/account-server-direct")
    parser.add_argument("--output", type=pathlib.Path, default=None)
    parser.add_argument("--stage", type=pathlib.Path, default=None)
    parser.add_argument("--version", default=project_version())
    parser.add_argument("--makensis", default="makensis")
    args = parser.parse_args(argv)
    if args.kind == "game":
        output = args.output or ROOT / GAME_OUTPUT
        stage = args.stage or ROOT / "build/installer-game"
        result = build_game(args.client, args.server, output, stage, args.version, args.makensis)
    else:
        output = args.output or ROOT / ACCOUNT_OUTPUT
        stage = args.stage or ROOT / "build/installer-account"
        result = build_account(args.account, output, stage, args.version, args.makensis)
    print(f"INSTALLER_BUILT {result} {result.stat().st_size}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"build_installer: {error}", file=sys.stderr)
        raise SystemExit(1)
