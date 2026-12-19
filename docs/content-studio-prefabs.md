# Content Studio — Prefabs creative workspace

Status: ERE-91 (first-person prefab construction) implemented in the in-game Content Studio. ERE-92/93/94 extend this workspace with selection transforms, anchors/markers and capture.

## Document model

- `applications/content_studio/prefab_document.gd` owns sparse cells, bounds, anchor, markers and bounded 64-entry undo/redo history.
- Loaded prefabs are bounded in local coordinates (`0..size-1`) and use the unchanged v1 schema (`version`, `id`, `size`, `anchor`, `cells`, optional `markers`).
- A new prefab starts as an unbounded signed draft at the fixed origin. Signed coordinates are never normalized; capture to a v1 prefab is handled by ERE-94.
- Erasing removes the sparse entry (terrain preserved); Air writes explicit `"air"` with orientation `0` (terrain carved). The two operations stay distinct through validation and rendering.

## First-person workspace

- `applications/content_studio/prefab_workspace_view.gd` provides an isolated free-flight camera (no gravity or collision), WASD/ZQSD movement, Space/Ctrl vertical movement, Shift boost, mouse look, adjustable reach, camera reset, a non-solid `Y=0` grid and colour-coded X/Y/Z origin axes.
- The camera ray targets solid cells first and the reference plane `Y=0` otherwise. The plane can be approached from above or below, allowing the first block above `Y=0` (`y=0`) or below it (`y=-1`); subsequent blocks place on faces.
- Crosshair, yellow target highlight and translucent mesh ghost show the current target and placement result. `R` advances the 90° yaw step, `T` toggles vertical flip across the eight existing orientations, and `Q` picks a targeted block/orientation into the active slot.
- A nine-slot hotbar uses the same `voxels/<id>.json` catalog as Blocks. Clicking a slot opens a searchable block inventory modal; number keys 1–9 select slots. Air (carve) is a separate hotbar entry rendered as a violet wireframe.
- Rendering uses shared `shared/voxel/mesh_builder.gd` geometry and textures, merged per 16×16×16 chunk into a single `MeshInstance3D` per chunk. Edits rebuild only the affected chunk; a 64×64 structure is 16 nodes, not 4096.

## Input and shell integration

- `applications/content_studio/prefabs_page.gd` implements the `StudioPage` contract: library, canvas, inspector and status strip through `StudioPageLayout`, with the shared top-bar Undo/Redo/Validate/Save actions.
- Opening the inventory, confirmation modal or compact drawer releases the mouse and disables workspace input. Page activation/deactivation and compact drawer changes preserve the draft, camera, selection and history.
- Validation reuses `Prefab.validate`; save reuses `JsonFile.write` atomic replacement and isolated `dependency_validation.check`. Failed validation or save leaves the draft dirty and the saved file untouched.
- Bundled prefabs remain protected by `asset_references.gd`. Type-specific constraints remain in their owning tabs.

## Verification

- `python3 tests/run_prefab_workspace.py <godot>` runs headless tests for signed placement above/below `Y=0`, replace/erase/air distinction, all eight orientations, pick, inventory search, undo/redo bounds, loaded-prefab bounds/anchor/markers, failed-save atomicity, all bundled prefabs, compact/focus isolation and the 64×64 chunk benchmark.
- `python3 tests/run_prefabs_workspace_capture.py <godot>` captures real runtime screenshots and a GIF under Xvfb in `/tmp/opencode/ere91-evidence/` (wide, compact, inventory, signed workspace, markers, save/reopen).
