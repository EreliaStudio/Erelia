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
  mask's required shell geometry; their materials and safe corner accents may vary. Quarter turns around Y
  generate the remaining corners, and masks without authored variants use
  generated shell geometry with the selected definition's materials.

Choose different prefab lists per mask and different Octotile definitions per
type. Selection is deterministic for a fixed seed and input content. Fragment
prefabs are editable in the normal Prefabs editor. Shell geometry enforces collision and connectivity; optional interior detail must preserve the central navigation cross.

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

## Composites, roles and decoration

An optional entrance reference or reference pool mandates the initial room;
it counts toward room_count and precedes the legacy sequence. The final
room continues to use end. Set junctions to true to allow a flat corridor
cell to expose additional free attachment directions. The layout reserves
the branch path normally and the shared assembler merges the corridor's
ports into a single Octotile (never two overlapping prefabs). Stair cells
are not reusable junctions. Legacy definitions default to no new junctions.
The bounded solver tries eight deterministic layout attempts before reporting
failure; the exterior allocator retains its separate height/space retries.

A version 2 room may add a composite recipe to its mandatory core:

    "composite": {
      "slots": [
        {
          "id": "west-gallery",
          "at": [0, 1, 0],
          "optional": true,
          "candidates": [
            {"room": "rooms/gallery-west.json", "rotations": [0]}
          ]
        }
      ]
    }

Slot offsets and part anchors use the existing seven-voxel room grid.
Each candidate is a non-procedural, non-nested version 2 room reference;
its unit overrides, markers, internal connections and exposed sockets
are transformed with the selected quarter-turn. Optional slots have an
explicit omitted choice. Slots sharing an optional exclusive_group
cannot both be selected. Cross-part adjacencies must have opposing authored
sockets. Overlaps, disconnected volumes, blocked central paths and unmatched
interfaces are rejected. The loader enumerates up to 256 combinations;
invalid combinations are reported in the preview and compatible compositions
are made available to the layout. The resolved part selection is retained
with the generated chambers. The core itself retains its required room role.
The authored rooms/composite-boss.json sample demonstrates zero, one or
two upper galleries, connected downward to the main floor. It uses the
existing directed shaft rule (no implied return climb). Sub-parts are
whole 7-voxel-grid volumes, not overlapping arbitrary-sized voxel stamps.

Octotile masks still require the complete invariant shell. Variant fragments
may add one-voxel-high solid corner accents in a closed-bottom cell outside
the central navigation cross; passages, seams and shaft holes remain fixed.
The two stock stone catalogs include such authored structural variants.

Dungeon definitions can include a decoration dictionary keyed by required
slot ID, room ID, room category, or default (in that precedence order):

    "decoration": {
      "default": {
        "prefabs": ["prefabs/dungeon-crate.json", "prefabs/dungeon-urn.json"],
        "count": 3,
        "probability": 0.65,
        "spacing": 1,
        "clearance": 0,
        "surfaces": ["floor"],
        "rotations": [0, 1, 2, 3],
        "automatic": true,
        "points": [],
        "excluded": []
      }
    }

Count is a maximum per occupied room cell, probability is evaluated at
each eligible candidate, and position coordinates inside the cell range
from 0 to 6. With automatic: false, only explicit points and authored
decor-* markers are tried; protect-* markers and excluded points
are reserved. Support types are floor, ceiling, west, east, north, south.
Every exposed contact voxel must have solid cube support. Spacing and clearance protect other placements and excluded points; clearance also checks structural voxels outside the attachment direction. Inclusive local boxes in regions and protected_regions (min/max coordinates) expand into candidate or excluded points. Decoration deliberately uses the four
safe interior corner columns, never the central three-wide navigation cross,
cell boundaries, stairs or any cell hosting a vertical opening or landing.
Invalid optional placements are skipped. Prefabs cannot contain explicit
air or portal triggers. This conservative policy does not yet support
large furniture spanning adjacent grid cells.

## Preview and PNG evidence

The Dungeon Definitions editor generates the same plan and exact interior
placements as the authoritative world assembler, with a seed and reported
room/junction/decoration statistics. The room editor exposes composite
recipes, procedural bounds, categories and resolved variant selection.
The Octotile editor previews assembled connectivity patterns. These
additional fields use validated JSON lists/objects alongside the existing
visual unit geometry editor. The isometric preview renders authored
voxel polygons, rotations, UVs and textures via a Godot Image rasterizer;
it supports a cutaway and maximum-floor filter and PNG export even in
headless mode. The cutaway hides upper wall and roof layers for readability
and does not modify the generated collision geometry. Preview seed and
content determine exact placements. A content change may change regenerated
worlds; no new content-version migration is introduced here.

Test tests/composite_dungeon_test.gd across seeds, including constraints,
determinism, required entry and final roles, different composite shapes and
real flat-corridor junctions. Test tests/dungeon_preview_test.gd for the
actual Studio authoring round-trip and PNG export. The existing physical
motion harness also visits every unit of the composite demo with the
production controller.

## Production dungeon generation and exterior sealing

The six bundled dungeon definitions (Ruins, Vault, Gallery, Cloister,
Sanctum and Citadel) now use mandatory entrances, procedural room volumes,
composite final rooms, corridor junctions and seeded decorations. Their
authored room counts and progression floor counts remain unchanged;
individual procedural/composite rooms may span additional levels.

Every room, including legacy prefab rooms, uses the Octotile shell.
Unused exterior sockets are sealed across the full wall height. Only
matched horizontal connections and actual shaft landings are cut open.
The return portal has a closed vestibule with one connected approach,
and stair flights have a graded ceiling and walls with sufficient
headroom for the production movement controller. An isolated room preview
shows sealed sockets by default. "Show potential sockets" is an explicit
authoring-only visualization.

World Generation → Inspect generated dungeons composes the selected
world and then reads the actual generated server chunk bytes. The
Dungeons tab can select any allocated minor or grand dungeon and export
its exact voxel geometry, including the gate, rotations, materials,
stairs and decoration, with optional cutaway and maximum-floor filter.
There is no second dungeon seed or alternative layout for this view.
The generated-dungeon export test checks reachable exterior edges, room
accessibility, composite end rooms, decorations and real PNG exports.
