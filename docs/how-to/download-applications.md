# Download Erelia applications

Builds are x86-64. Open the Actions tab of the Erelia repository or the
Checks tab of the pull request. Select the workflow run for the same commit,
then download the artifacts at the bottom of its Summary page. Sign in to
GitHub. The game workflow publishes the first six artifacts; the separate
account workflow publishes the last two. The consolidation PR publishes
automatically; manual workflow runs can select `publish_packages`.
Packages expire after seven days, so download them before that date.

| Application | Windows artifact / executable | Linux artifact / executable |
| --- | --- | --- |
| Client | EreliaClient-Windows-x64 / EreliaClient.exe | EreliaClient-Linux-x64 / EreliaClient |
| Game server | EreliaServer-Windows-x64 / EreliaServer.exe | EreliaServer-Linux-x64 / EreliaServer |
| Content Creator | EreliaContentCreator-Windows-x64 / EreliaContentCreator.exe | EreliaContentCreator-Linux-x64 / EreliaContentCreator |
| Account Server | EreliaAccountServer-Windows-x64 / EreliaAccountServer.exe | EreliaAccountServer-Linux-x64 / EreliaAccountServer |

Extract each Windows ZIP in its own directory. Linux artifacts contain a
tar.gz inside the GitHub artifact ZIP: extract the ZIP, then use
`tar -xzf EreliaClient-Linux-x64.tar.gz` (substitute the corresponding name).
The tarball preserves executable permissions. The Linux client needs a
graphical environment; Linux game server is headless.

Keep the entire distribution together: the client includes the matching
platform's dedicated server under `server/` for solo play; both have
role-specific content, configuration and native SQLite libraries. The Content
Creator includes its sample workspace and native library. It does not need
a running game server to author content.

Every distribution contains `PACKAGE-MANIFEST.sha256`. On Linux, run
`sha256sum -c PACKAGE-MANIFEST.sha256` from the extracted directory.
The CI checks binary formats, content manifests, embedded Godot packs and
Linux tarball contents. Published packages are review builds, not signed
production releases.

The native Account Server is the Go OIDC gateway. It includes a sample
configuration and the Keycloak/PostgreSQL deployment files; configure the
identity provider and confidential client secret before starting it. See
[OIDC setup](../../applications/account_server/OIDC.md). The optional
`EreliaAccountServer-Dev-Python` artifact is a separate legacy test fixture,
not the native account executable or a drop-in replacement for OIDC.

Do not mix commits or move executables away from their required folders.
