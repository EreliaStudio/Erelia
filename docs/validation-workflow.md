# Validation workflow

The Godot workflow runs independent jobs in parallel on the same commit:

- Authentication and local hosting: direct tickets, runtime configuration, OIDC callback validation, hosting integration and menu captures.
- Gameplay and network regressions: city overlays, real-client town story, content authoring, deterministic terrain, construction, persistence and multiplayer.
- Visual regression captures: terrain ramps, physics evidence and full graphical regression.
- World generation and biome exports: whole-world preview, small worlds, generation settings and comparable biome PNGs.
- Build and test installed applications: existing packaging, exported client/server/studio applications, installed content and real exported Linux server tests.

The original `validate` check is an aggregate gate. It fails unless all five jobs succeed, including packaging. Each job has its own bounded timeout; no test or evidence export is skipped. Packaged artifacts are CI evidence until the aggregate check succeeds. The Go account gateway workflow remains a separate required validation.

All Godot jobs share the pinned setup action, including checksum verification, SQLite installation and project import. Only the packaging job downloads export templates. Each job has an isolated workspace; artifact names remain unchanged.

This structure avoids a single long biome export delaying or preventing application packaging, while keeping all existing test commands. It may use more total runner time than a serial job, but shortens the critical path and makes regressions easier to locate.

Physical portal placement and the reusable link table are part of gameplay validation. The separate Portal gameplay evidence workflow captures actual prefab meshes and a GIF of physical traversal; it also reruns the network, progression and storage regressions. It runs on the v0.0.13 integration branch and relevant pull requests.
