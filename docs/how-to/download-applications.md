# Download Erelia applications

Open **[GitHub Releases](https://github.com/EreliaStudio/Erelia/releases)**,
choose a version, and download the matching asset. All three applications are
built for Windows and Linux x86-64 from the same tagged commit.

| Application | Windows ZIP / executable | Linux tarball / executable |
| --- | --- | --- |
| Client | EreliaClient-Windows-x64.zip / EreliaClient.exe | EreliaClient-Linux-x64.tar.gz / EreliaClient |
| Game server | EreliaServer-Windows-x64.zip / EreliaServer.exe | EreliaServer-Linux-x64.tar.gz / EreliaServer |
| Account Server | EreliaAccountServer-Windows-x64.zip / EreliaAccountServer.exe | EreliaAccountServer-Linux-x64.tar.gz / EreliaAccountServer |

Release assets have no Actions retention deadline; maintainers can remove old
releases manually. Extract each standalone archive into its own directory.
On Linux, use `tar -xzf EreliaClient-Linux-x64.tar.gz` (substitute the
corresponding name); executable permissions are preserved. The Linux client
needs a graphical environment; the game server is headless.

### Windows installers

Windows releases publish two separate one-click installers:

- `EreliaSetup-Windows-x64.exe` installs the game: the Erelia client with its
  bundled local server and the dedicated Erelia server. It creates the
  `Erelia` and `Erelia Server` Start Menu shortcuts (plus a Desktop shortcut for
  the client) and an uninstaller. The default per-user location is
  `%LOCALAPPDATA%\Programs\Erelia`; no administrator elevation is required.
- `EreliaAccountServerSetup-Windows-x64.exe` installs the account server
  separately, under `%LOCALAPPDATA%\Programs\Erelia Account Server`, with its
  own `Erelia Account Server` Start Menu shortcut and uninstaller. The account
  server is not installed by the game installer.

The direct account server stores its data in `%APPDATA%\Erelia\accounts.json`
and listens on `127.0.0.1:8080` by default. Install and start it on the
machine that hosts accounts before using online/signed-in play, or use
`Play offline` without it. The standalone archives remain available for server
deployments and manual Linux installs.

Keep the entire distribution together: the client includes the matching
platform's dedicated server under `server/` for solo play; both have
role-specific content, configuration and native SQLite libraries. Content
Studio is opened from the normal client game menu and does not require a
running game server.

Every distribution contains `PACKAGE-MANIFEST.sha256`. On Linux, run
`sha256sum -c PACKAGE-MANIFEST.sha256` from the extracted directory.
The release also contains `SHA256SUMS.txt` covering all six archives.
Verify a downloaded Windows archive with PowerShell
`Get-FileHash EreliaClient-Windows-x64.zip -Algorithm SHA256` and compare
against the release checksum. The CI checks binary formats, content manifests,
embedded Godot packs and archive contents. Packages are not code-signed.

## Connecting to a friend's server

The shipped configurations are loopback development examples, not public
hosting endpoints. Before distributing the client archive to remote players,
configure its extracted `config.json` with the deployed HTTPS account
endpoint and WSS official endpoint. Recipients register or sign in directly
in-game with a username and password, then use Online / Connect Private to
enter the host's WSS game address. The game server still uses its existing
loopback listener behind a secure proxy; follow the existing deployment and
TLS requirements. Even solo play requires a reachable account authority.

The direct in-game login flow uses the Python account service (`account_server.py`),
published as the `EreliaAccountServer-Dev-Python` Actions artifact. The native
Go `EreliaAccountServer` executable remains the legacy OIDC gateway and is not
compatible with the direct username/password endpoints; see
[OIDC setup](../../applications/account_server/OIDC.md) for that reference path.

Do not mix commits or move executables away from their required folders.
When upgrading, extract into a new directory and preserve personal config
and data separately; never overwrite a server database or its deployment
secrets.

## Maintainers: publish an enduring version

After reviewing the intended commit, create and push a version tag. No
release is published automatically for an ordinary PR or branch push.
For example (choose an unused tag and the exact reviewed commit):

```sh
git tag -a v0.0.15-rc.1 <reviewed-commit-sha> -m "Erelia v0.0.15 release candidate 1"
git push origin refs/tags/v0.0.15-rc.1
```

The tagged commit must contain the release workflow. Stable tags use
`vMAJOR.MINOR.PATCH`; suffixes such as `-rc.1` create prereleases.
The Publish Erelia release workflow runs the game and account validation
workflows, builds all six archives, checks the exact asset set, and
publishes the Release only after both workflows succeed. Existing Releases
are not overwritten. Check the [Actions page](https://github.com/EreliaStudio/Erelia/actions)
for failures; an unsuccessful tag run is not a published build.
Do not retag an already distributed version; publish a new tag instead.

## Untagged PR builds

Open the [Actions page](https://github.com/EreliaStudio/Erelia/actions)
or the PR Checks tab, select the runs for the same commit, and download
the named artifacts from the Summary pages (GitHub sign-in is required).
The game workflow publishes the client and server archives and the account
workflow publishes the account-server archives when `publish_packages` is
selected. These artifacts expire after seven days. Each outer GitHub
artifact ZIP contains the corresponding release-style ZIP or tar.gz;
extract the outer ZIP first.
