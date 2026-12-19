# Content Studio — Shapes workspace

Status: ERE-87 (visual polygon placement and extrusion) implemented in the in-game Content Studio. Slots/UV authoring is extended by ERE-88.

## Document model

- `applications/content_studio/shape_workspace_document.gd` owns the unchanged `shapes/<id>.json` data (`id`, `slots`, `polygons`, optional `collision_shape`) and a bounded 64-entry snapshot history.
- Presets are convex **Rectangle** or **Triangle** polygons placed inside a selected convex planar face. Faces created by earlier extrusions are selectable like the six outer faces of the unit cube.
- Extrusion runs along the selected face normal with **Add material** or **Remove material** depth. The selected face is replaced by the ring around the inset polygon, then side walls and a cap are added at the requested depth; the result remains a closed visual shell inside the `1×1×1` bounding cube.
- Each applied extrusion is one atomic undo/redo operation. Bounds, zero depth, empty/invalid geometry, polygon budget (128) and convexity are rejected inline without modifying the document.
- Validation reuses `Shape.validate`, `Shape.collision`, the mesh builder and collision geometry. Save uses shared dependency checks and `JsonFile.write` atomic replacement; a failed save keeps the draft dirty and the saved file untouched.

## UI and input

- `applications/content_studio/shapes_page.gd` implements the shared library / 3D view / inspector / status strip frame. Library search, `+ New shape`, duplicate and guarded delete reuse bundled/reference rules.
- `applications/content_studio/shape_workspace_view.gd` renders the actual shape with `MeshBuilder`, highlights the selected face and pending inset polygon, and shows a centered extrusion axis gizmo. Click selects a face; drag orbits; wheel zooms; Frame resets the orbit view; Face-on aligns the camera to the selected face.
- Opening a confirmation dialog, switching to compact drawers or deactivating the page removes input ownership from the 3D view. Draft polygons, selected face, camera and history survive tab switches and resizes.

## Verification

- `python3 tests/run_shapes_workspace.py <godot>` checks rectangle remove, triangle remove, chained add on a new cap face, bounds/zero-depth rejection, undo/redo, new-shape save/reopen, duplicate-ID refusal, failed-save atomicity, bundled delete guard, duplicate draft, compact drawer input isolation and all bundled shapes.
- `python3 tests/run_shapes_workspace_capture.py <godot>` captures real runtime screenshots and a GIF in `/tmp/opencode/ere87-evidence/` (face selection, live preview, applied result, error state, chained add, compact drawers, duplicate draft).
