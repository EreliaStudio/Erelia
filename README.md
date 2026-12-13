# Erelia v0.0.3 — World system

See [Account Server setup](applications/account_server/README.md) to start the account authority and provision game servers. The client starts with Login/Register; select an official server or add a registered private endpoint, then double-click or Join server. Leave server returns to selection without logging out. After authentication, the World panel shows the current World, the portal chain and local players. Global chat and commands remain server-wide.

## Tests

Run `python3 tools/install_sqlite.py` before importing with Godot 4.5.1, then run `python3 tests/run_network.py /path/to/godot`. The test runner launches a temporary account service and two actual game servers, tests accounts, session/ticket boundaries, authenticated multiplayer and shutdown. Use `--visual` on Linux with xvfb to capture real menus and exercise registration, login and private/official joins. The CI also validates the packaged Linux game server.

No public hosting readiness, email verification, account recovery, production readiness, terrain or Content Studio is claimed.

## World configuration and persistence

The server loads `content/worlds.json` (or `ERELIA_WORLD_CONFIG`, an absolute JSON path). Array order defines adjacency, IDs are stable and unique, and the first World is initially unlocked. Up to 12 Worlds in this milestone. Configure `ERELIA_SERVER_SEED` before first start (defaults to the registered server ID); World seeds are SHA-256 of the UTF-8 compact JSON array [server seed, World ID]. They are independent of array order.

State is stored in `user://servers/<hash-of-server-id>/world-state.sqlite3`, or an explicit absolute `ERELIA_WORLD_STATE` path. Each game server owns its local database. SQLite WAL, FULL synchronous mode, bound parameters, schema version, indexed account IDs and foreign keys protect the stored state. Runtime queries execute on worker threads with separate connections and a bounded busy timeout; the main thread applies changes only after successful storage. One request per session and one pending transition per account prevent conflicting operations. Do not run multiple simulations against the same database. Use SQLite's online backup API or stop the server before copying its database and associated journal files. The previous default JSON save is imported transactionally on first startup and retained as a backup. For a custom legacy path, set the SQLite path to the same basename with a .sqlite3 extension. Invalid state fails startup, not silent reset.

Godot SQLite v4.6 is pinned to the Godot 4.5 compatible upstream release. The installer downloads the native binaries and checks the pinned SHA-256 digest. Run it before opening the project; the exported ZIPs include the native library. Linux requires glibc 2.35 or later. No extra database service is required. A cold headless editor import may crash at shutdown due to Godot issue #111048; use the CI command `godot --headless --editor --max-fps 30 --quit-after 600` to let extension documentation generation finish. The tests exercise contention with 10,000 offline accounts and an external SQLite write lock; this is not a full concurrent-player load benchmark.

New accounts enter World 1. A returning account restores its last unlocked World. The development travel button requests an adjacent unlocked destination; actual portals and spatial validation are future work. No client command can unlock a World. The server's internal `complete_grand_dungeon(world_id)` method is reserved for authoritative dungeon completion. A test-only source harness exercises it without adding a production bypass. There is deliberately no playable way to unlock Worlds until the dungeon system exists.

Network: `world.travel` takes only world_id. `world.catalog` broadcasts the configured chain and unlocked flags, `world.changed` goes to the affected player and `world.presence` only to members of that World. Existing chat and /players are global.
