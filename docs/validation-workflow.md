# Validation workflow

The Godot workflow runs independent jobs in parallel on the same commit:

- Authentication and local hosting: direct tickets, runtime configuration, OIDC callback validation, hosting integration and functional menu scenarios in headless mode.
- Gameplay and network regressions: city overlays, real-client town and portal traversal stories, content authoring, deterministic terrain, construction, persistence and multiplayer.
- Geometry and physics regressions: voxel occlusion, triangle counts and native collision course. Natural terrace traversal remains part of the headless floating world test.
- World generation and optional biome exports: whole-world preview and bounded archive geometry, small-world and biome composition metadata, independent seeds and generation settings. No images are rendered by default.
- Progression layout: world assembly, coastal generation and real dungeon motion. The dungeon motion suite drives the server character controller across generated rooms, four stair orientations and independent four-level shafts, using the native colliders; the coastal suite also walks through both local teleporters of every dungeon.
- Build and test installed applications: existing packaging, exported client/server/studio applications, installed content and real exported Linux server tests.

The original `validate` check is an aggregate gate. It fails unless every required Godot job succeeds, including packaging. The Go account gateway workflow remains a separate required validation. Each job has its own bounded timeout. All Godot jobs share the pinned setup action, including checksum verification, SQLite installation and project import. Only the packaging job downloads export templates.

## Evidence generation and artifact retention

Ordinary pushes and pull requests run the headless functional, geometry, collision and packaging tests, without generating downloadable screenshots, PNG exports, GIFs or captured video frames. Automatic jobs with evidence output directories also assert that no evidence images were produced. Actual application texture assets and Godot resource imports are not evidence and remain part of the normal build.

Rendering-specific assertions, including pixel contents, image dimensions, GUI layout and rendered collider lighting, run only when graphical evidence is explicitly requested. Their scripts are retained. The headless small-world and biome composition modes exercise terrain, seed variation, dimensions, city options and biome selection without calling the archive renderer. Whole-world generation retains its headless geometry and streaming assertions. The separate portal gameplay evidence workflow is manual only; the physical portal travel scenario runs headless during gameplay validation.

To request graphical evidence, open Actions → Validate and package Erelia → Run workflow, select the desired branch and enable `publish_evidence`. This executes the capture and PNG export steps and publishes their output. Enable `publish_packages` only if compiled applications are needed. Both inputs default to false. For the Go account executable use Build and test Erelia Account Server with `publish_packages`. To request portal screenshots and traversal GIFs use Portal gameplay evidence. To request full-size biome archives use Export biome world PNGs; chunk count and seed remain configurable. Both dedicated evidence workflows have only manual triggers.

All requested artifacts expire after one day. Download useful review evidence promptly. Durable released binaries belong in GitHub Releases, not the Actions artifact store. Existing artifacts are not retroactively affected by retention settings.

## Development branches and review

Use a dedicated `dev/**` branch for implementation. Intermediate pushes to these branches do not trigger the full validation or account gateway workflows. Run targeted local tests during development; if a GitHub runner is required, request a targeted/manual run where available. Open a single review pull request only once the intended development scope is implemented and self-reviewed. Target the release integration branch, not main, for an unfinished release. Pull-request and release validation remain enabled, and their required checks must pass before integration. Keep artifact publication opt-in. Existing review pull requests remain separate from work in progress.
