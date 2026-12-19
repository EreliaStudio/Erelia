# Content Studio — Shapes slots and per-face UV authoring

Status: ERE-88 implemented on top of ERE-87. The shape JSON schema is unchanged.

## Slots and UV panel

- The **Slots & UV** section is a separate collapsible inspector panel; geometry tools remain unchanged.
- Click selects one face; Ctrl/Shift-click adds or removes faces. The selected face set is shown in the inspector and multiple faces highlight in the 3D view.
- Assigning one named slot to several faces is a single undoable document operation. Shape IDs and slots used by existing blocks remain guarded: the affected blocks are listed, and a slot addition/rename that would leave a voxel binding missing or extra is refused before writing.
- `ShapeUvEditor` provides a compact 0–1 checkerboard with numbered handles. Dragging a handle updates that vertex UV independently within 0–1; the matching number is drawn over the 3D face vertex. A drag is committed as one undoable edit.
- Secondary controls keep an eight-state orientation preview and a collision-geometry preview available. They never mutate the saved shape.

## Validation and verification

- `Shape.validate`, `Shape.collision`, shared dependency checks and atomic `JsonFile.write` remain the only save path. Out-of-range UVs, missing slot bindings and invalid edits leave the draft dirty and the live file untouched.
- `python3 tests/run_shapes_uv.py <godot>` covers multi-face selection, shared slot assignment, affected-block refusal, UV drag through the UV editor input path, UV bounds, undo/redo, new slot creation on unreferenced shapes, save/reopen, invalid UV/missing slot diagnostics, orientation/collision previews and document integrity.
- `python3 tests/run_shapes_uv_capture.py <godot>` captures real runtime evidence in `/tmp/opencode/ere88-evidence/`.
