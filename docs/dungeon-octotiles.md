# Dungeon authoring and Octotiles

## Dungeon definitions

Set the room count, floor progression, required room slots, random filler pool,
final room variants, and two independent Octotile catalogs in the Content
Studio **Dungeon Definitions** editor. The example below requests two different
treasure slots, one final room, and five filler rooms.

```json
{
  "room_count": 8,
  "floors": 1,
  "required": [
    {"id": "treasure-a", "variants": ["prefabs/room-crypt.json", "prefabs/room-gallery.json"]},
    {"id": "treasure-b", "variants": ["rooms/elbow.json", "rooms/plaza.json"]}
  ],
  "rooms": ["rooms/octotile-random.json", "prefabs/room-hall.json"],
  "end": ["prefabs/room-end.json", "prefabs/room-crypt.json"],
  "octotiles": {
    "corridors": ["octotiles/corridor-stone.json", "octotiles/corridor-timber.json"],
    "rooms": ["octotiles/room-stone.json", "octotiles/room-timber.json"]
  }
}
```

Each required entry must be placed once, choosing a single variant. Repeat a
slot to request another room of that kind; its variants are alternatives, not
additional required rooms. Required slots need not be placed in array order.
The older ordered `sequence` and single-string `end` remain supported. The last
room is reserved for the final objective. Room count includes all slots,
including the final room. Unused doorways are sealed.

The layout searches direct attachments, then bounded corridor extensions
(up to six cells, including elbows) when a room cannot attach. It rejects
unsatisfiable layouts rather than silently dropping a required room.
The seed determines room selection, layout, and visual variant selection;
changing the catalog or generation rules may change the result.

## Octotile definitions

An Octotile occupies a 7 × 7 × 7 voxel grid cell. Horizontal corridors use four
3 × 7 × 3 quadrants and shared center lines. Volumetric corridors and rooms
use eight 3 × 3 × 3 octants plus the central planes. The center voxel on each
axis belongs to a generated seam, so no fragment overlaps another.

The **Octotiles** editor authors separate `corridor` and `room` types.
Each definition has floor, wall, ceiling and shaft-rim material references
and optional mappings from connectivity masks to lists of prefab variants.
Select an appropriate type in the dungeon catalog. A mismatched type, missing
reference, or invalid fragment is rejected before generation.

- Horizontal mask: `door-closed` means east door, north closed.
- Volumetric mask: `bottom-door-closed-open` means bottom half, east door,
  north closed, downward opening. The corresponding `top-...` mask uses
  the upward face.
- Horizontal face states: `closed`, `door` (3-wide, 3-high), `open` (an
  adjoining room cell). Vertical states: `closed`, `open`.
- `shaft-bottom` and `shaft-top` describe the vertical shaft ring.
- A fragment has anchor [0,0,0]. Its non-air voxels must exactly match the
  mask's solid geometry, but their materials may vary. Quarter turns around Y
  generate the remaining corners, and masks without authored variants use
  generated shell geometry with the selected definition's materials.

Choose different prefab lists per mask and different Octotile definitions per
type. Selection is deterministic for a fixed seed and input content. Fragment
prefabs are editable in the normal Prefabs editor. Shell geometry enforces
collision and connectivity; freely authored interior decoration is handled by
room units, not by opening-blocking shell variants.

## Rooms

The Dungeon Rooms editor supports explicitly occupied cells and exposed
face openings. Coordinates are expressed in 7-voxel units; interior faces
cannot be declared as external sockets. Per-cell base geometry is persisted
with the room. A version 2 room can optionally specify `procedural` rules:

```json
"procedural": {"min_cells": 2, "max_cells": 6, "min_levels": 1, "max_levels": 2}
```

The seeded generator grows connected room cells with staggered downward
landings. Procedural rooms use a validated base unit. Internal vertical
connections are currently downward shafts, not bidirectional staircases.
Inter-room stair flights retain their dedicated collision-safe geometry.
Legacy hand-authored rooms retain their authored geometry. Select
`dungeons/octotile-demo.json` in a world definition to exercise the new
procedural room and both Octotile catalogs without changing existing worlds.

## Verification

Run the headless Godot scripts `tests/octotile_test.gd`,
`tests/world_authoring_test.gd`, `tests/dungeon_room_editor_test.gd`,
`tests/dungeon_motion_test.gd`, `tests/world_assembly_test.gd`,
`tests/site_allocation_test.gd`, and `tests/coastal_world_test.gd`.
The physical motion test places actual voxel collision geometry and traverses
the generated chambers with the production character controller.
