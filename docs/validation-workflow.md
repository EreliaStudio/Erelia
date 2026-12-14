# Validation workflow

The Godot workflow runs independent jobs in parallel on the same commit:

- Authentication and local hosting: direct tickets, runtime configuration, OIDC callback validation, hosting integration and menu captures.
- Gameplay and network regressions: city overlays, real-client town story, content authoring, deterministic terrain, construction, persistence and multiplayer.
- Visual regression captures: terrain ramps, physics evidence and full graphical regression.
- World generation and biome exports: whole-world preview, small worlds, generation settings and comparable biome PNGs.
- Build and test installed applications: existing packaging, exported client/server/studio applications, installed content and real exported Linux server tests.

The original `validate` check is an aggregate gate. It fails unless all five jobs succeed, including packaging. Each job has its own bounded timeout; no test or evidence export is skipped. Generated packages and evidence are temporary runner files unless explicitly requested. The Go account gateway workflow remains a separate required validation.

All Godot jobs share the pinned setup action, including checksum verification, SQLite installation and project import. Only the packaging job downloads export templates. Each job has an isolated workspace; artifact names remain unchanged.

This structure avoids a single long biome export delaying or preventing application packaging, while keeping all existing test commands. It may use more total runner time than a serial job, but shortens the critical path and makes regressions easier to locate.

## Artifact publication and retention

Ordinary pushes and pull requests run every existing test and compile/package validation step, including PNG generation and graphical checks. They do not upload downloadable artifacts. Temporary files disappear with the GitHub-hosted runner. This does not disable tests or reduce their assertions.

To request downloadable output, open Actions → Validate and package Erelia → Run workflow, select the desired branch and enable `publish_evidence` and/or `publish_packages`. Both default to false. For the Go account executable, use Build and test Erelia Account Server with `publish_packages`. Manually run Export biome world PNGs for full-resolution biome archives (chunk count and seed remain configurable); that workflow has no automatic push trigger. The matrix's intermediate artifacts and collected archive all expire after one day.

All requested CI artifacts expire after one day. Download useful review evidence promptly. Durable released binaries belong in GitHub Releases, not the Actions artifact store. Existing artifacts are not retroactively affected by retention settings. Do not treat skipped upload steps as skipped tests.

The automatic test commands, job dependencies and aggregate check are unchanged. Standard CI still generates its existing PNG fixtures locally to validate actual output; no change to their rendering resolution or test coverage is made here.

Physical portal placement and the reusable link table remain part of gameplay validation. The separate Portal gameplay evidence workflow continues to execute actual prefab captures, physical traversal, GIF assembly and network regressions on its existing automatic triggers. Downloadable portal PNGs and GIFs are published only when that workflow is manually dispatched; they expire after one day.

## Development branches and review

Use a dedicated `dev/**` branch for implementation. Intermediate pushes to these branches do not trigger the full validation, account gateway or portal evidence workflows. Run targeted local tests during development; if a GitHub runner is required, request a targeted/manual run where available. Open a single review pull request only once the intended development scope is implemented and self-reviewed. Target the release integration branch, not main, for an unfinished release. Pull-request and release validation remain enabled, and their required checks must pass before integration. Keep artifact publication opt-in. Existing review pull requests remain separate from work in progress.
