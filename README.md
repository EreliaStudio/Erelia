# Erelia v0.0.3 — World system

See [Account Server setup](applications/account_server/README.md) to start the account authority and provision game servers. The client starts with Login/Register; select an official server or add a registered private endpoint, then double-click or Join server. Leave server returns to selection without logging out. After authentication, the World panel shows the current World, the portal chain and local players. Global chat and commands remain server-wide.

## Tests

Import with Godot 4.5.1, then run `python3 tests/run_network.py /path/to/godot`. The test runner launches a temporary account service and two actual game servers, tests accounts, session/ticket boundaries, authenticated multiplayer and shutdown. Use `--visual` on Linux with xvfb to capture real menus and exercise registration, login and private/official joins. The CI also validates the packaged Linux game server.

No public hosting readiness, email verification, account recovery, game persistence, terrain or Content Studio is claimed.

## World configuration and persistence

The server loads `content/worlds.json` (or `ERELIA_WORLD_CONFIG`, an absolute JSON path). Array order defines adjacency, IDs are stable and unique, and the first World is initially unlocked. Up to 12 Worlds in this milestone. Configure `ERELIA_SERVER_SEED` before first start (defaults to the registered server ID); World seeds are SHA-256 of the UTF-8 compact JSON array [server seed, World ID]. They are independent of array order.

State is saved to `user://servers/<hash-of-server-id>/world-state.json` by default, or an explicit absolute `ERELIA_WORLD_STATE` path. Use a separate state file per game server, a single process per file. The file records the server identity, seed, unlocked prefix and last World per account. Writes replace the file after successful serialization and flush; failures reject the change. Invalid or incompatible state fails server startup, not silent reset. No guarantee of crash-proof disk durability or multi-process locking; back up the state file.

New accounts enter World 1. A returning account restores its last unlocked World. The development travel button requests an adjacent unlocked destination; actual portals and spatial validation are future work. No client command can unlock a World. The server's internal `complete_grand_dungeon(world_id)` method is reserved for authoritative dungeon completion. A test-only source harness exercises it without adding a production bypass. There is deliberately no playable way to unlock Worlds until the dungeon system exists.

Network: `world.travel` takes only world_id. `world.catalog` broadcasts the configured chain and unlocked flags, `world.changed` goes to the affected player and `world.presence` only to members of that World. Existing chat and /players are global.
