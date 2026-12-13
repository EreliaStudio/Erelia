# Erelia v0.0.2 — Account and server selection

See [Account Server setup](applications/account_server/README.md) to start the account authority and provision game servers. The client starts with Login/Register; select an official server or add a registered private endpoint, then double-click or Join server. Leave server returns to selection without logging out. Chat and commands are unchanged after authentication.

## Tests

Import with Godot 4.5.1, then run `python3 tests/run_network.py /path/to/godot`. The test runner launches a temporary account service and two actual game servers, tests accounts, session/ticket boundaries, authenticated multiplayer and shutdown. Use `--visual` on Linux with xvfb to capture real menus and exercise registration, login and private/official joins. The CI also validates the packaged Linux game server.

No public hosting readiness, email verification, account recovery, game persistence, world or Content Studio is claimed.
