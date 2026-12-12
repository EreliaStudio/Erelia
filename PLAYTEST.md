# Floating island playtest

Extract the Windows artifact and run Erelia.exe. The group starts facing the crossing.

* Walk with ZQSD or WASD. Hold RMB to orbit, scroll to zoom, Tab for overview, E for equipment. Follow the road under the bridge, turn back, climb the steps on the east side and turn west onto the deck. A tunnel crosses the rock at x=18, z=-11 through 11.
* F detaches the camera and switches to an 8 m overview mesh. Allow a pause on first use while it is built. Hold RMB to steer, Space to rise, Ctrl to descend, Shift to boost. T starts a 16-second orbit. Moving horizontally or looking around takes over. F returns to the party without moving it.
* F2 hides the HUD. F7 displays walking diagnostics including centre and cardinal heights. G places the group at the east rim facing out. Walk forward to test a fall. B sets a temporary return point for the session. R returns to the starting area. Escape quits.

The world.json configuration selects the seed, world ID, footprint and walking radius in 16 m sectors. Ground data uses vertical spans, with two worker jobs and at most one mesh installation per frame. The overview samples the same height field, omitting small structures, the party and underground spaces. Flight is a camera tool with no collision or landing. Town is represented by the starting area. Combat falls belong to the combat milestone.

## Reproduction with Godot 4.7.2

Run 'godot --headless --script checks.gd' for terrain and streaming checks and 'godot -- --capture' for the crossing route. Use 'godot -- --capture --walk' for the short walking benchmark. Use 'godot --resolution 1152x648 --script record_tour.gd' to write 384 frames to ../tour. Encode the sequence at 24 fps.

## World biomes

One world selects one biome. Edit the biome key in world.json or launch a bundled profile with `Erelia.exe -- --biome=desert`. For custom data, copy desert.json, edit it and run `Erelia.exe -- --profile="C:\Worlds\custom.json"`. An invalid profile falls back to the bundled forest with a warning. The HUD shows the actual biome and dominant zone.

Generation stages are fixed in this version. All workers sample immutable settings at absolute coordinates.

1. The world seed sets the outline and underside independently of the biome.
2. A Perlin field at the biome frequency selects neighbouring zone anchors. List zones in ascending order of **at**. Anchors are noise values, not percentages. Values outside the range select the nearest endpoint.
3. Each zone samples its own Perlin field using its stable ID. Height is the base elevation plus noise times relief. Smooth interpolation blends neighbouring heights. The dominant zone supplies a surface palette and weighted prefab pool.
4. River width sets the outer channel half-width in metres. Flooded zones turn elevations at or below zero into water. The central crossing and tunnel remain reserved for traversal tests.
5. The ground renderer samples plant density per cell. Each successful density roll selects one weighted prefab. Flight uses representative larger clusters. The cliff colour controls the exposed rock layer.

Plains includes golden grassland, meadow and grove. Forest includes clearing, deep forest and marsh. Desert includes mesa, dunes and oasis. Swamp includes backwater, reed beds and willow groves. No specific zone area or connectivity is guaranteed.

Run `godot --resolution 1152x648 --script worlds.gd` to capture four successive worlds. World IDs 1 through 4 use plains, forest, desert and swamp respectively. Each scene is freed before the next one loads. The script saves 144 JPEG frames per world to ../worlds for 24 fps playback. To try the first biome interactively, run `Erelia.exe -- --biome=plains`.

## Next World

Click Next World in the upper right to generate a fresh island. The default sequence cycles through plains, forest, desert and swamp. Each click advances the world ID and picks a seed unused in this session. The HUD shows both numbers. The party and checkpoint reset to the crossing. Flight stays enabled if active and starts from the new overview. Repeated clicks during loading are ignored. Explicit --biome and --profile overrides pin the biome while seeds change. Restarting restores world.json.

## Weighted prefab placement

Use `Erelia.exe -- --biome=swamp` to test the wetland world directly. Each zone defines a per-cell density and a prefab pool. For example, `"density": 0.12, "prefabs": {"willow": 7, "snag": 2, "reed": 3}` gives a flat eligible land cell a 7% chance of willow, 2% of snag and 3% of reed. Use an empty object for no decoration. The biome can configure water independently via water_density, water_prefabs and water_color. Density and selection use separate coordinate hashes so streaming order cannot change a choice.

The shared prefabs.json catalog defines each object as local cuboids [x, y, z, width, height, depth, hex color] relative to its ground anchor. The solid flag blocks the anchor cell for walking. Editing a profile can reference any bundled entry. Adding catalog models requires repackaging the game. The starting route is reserved and flight displays a coarser sample.

## Prefab Studio

Open Prefab Studio with F4 or the HUD button. The current draft survives returning to the game, but closing the application drops unsaved changes. Choose shrine and Open to see a foundation below the anchor and four outward stair entrances.

* New starts empty. Search the inventory by name or shape. Click a thumbnail to equip it, drag it to one of nine slots or right-click it to mark a favorite. The bar and favorites persist locally. Recent lists this session's equipped voxels.
* Click Build or press E outside text fields. E or Escape returns to inventory. Fly with ZQSD, Space and Shift. Hold Ctrl for speed. Look with the mouse. Use 1–9 or the wheel to select. Right click places, left click removes, holding repeats. Middle click samples a voxel and its turn. Legacy basic blocks map to the nearest catalog shape without tint.
* R rotates by 90 degrees. Shift+R rotates an existing voxel. G toggles the grid. A sets the anchor at the hit point snapped to half units. Precise coordinates remain editable in inventory. The anchor is independent of the unit lattice. Each catalog shape occupies a full cell, including slabs. Picking uses cell bounds. Existing fractional blocks retain their dimensions.
* Mark opposite corners with B twice. F fills empty cells. Ctrl+C copies unit catalog voxels. Ctrl+V pastes from the minimum corner at the ghost cell and skips occupied cells. Ctrl+Z and Ctrl+Y undo and redo. Ctrl+S opens the inventory and saves.
* Enter a lowercase identifier and save. Open folder shows the local JSON files. Saving a built-in ID overrides it locally after Next World. Delete the override and reload to restore the original asset. For a new ID, add it to a zone's weighted prefabs in a custom profile and launch with --profile as above. A new asset does not automatically spawn.
* Block rows optionally append shape (0 cube, 1 stairs, 2 slope, 3 slab) and quarter turns (0–3). Slabs store their actual height. The runtime subtracts the anchor before rotating the local offset. Local orientation is composed with the instance turn. The solid flag is an optional additional anchor blocker. Disable it for passages. Catalog voxel collision triangles, basic stairs and slabs are sampled by the walking controller. Legacy decorative cubes and basic ramps still rely on the anchor flag.

## Polygon authoring

Press F4. The four tabs share a local library. Save before switching assets. Changing an existing ID overwrites its definition for all referencing objects. Use a new ID to save a variant. F4 returns to the game.

1. Shapes. Select one of the six cube faces. Click points, click the first again to close, then drag the gold normal arrow and release. Right click removes the last point or reopens the outline. Snap points toggles both the point grid and depth snapping. Add from cube appends a separate capped prism. Self-intersections are rejected. For subtraction see below. For vertex editing, enable Advanced mesh tools. Choose column_base, column, window, barrel or slope and Load. The shape occupies a unit cube. Drag vertices in the view plane or edit X, Y, Z in metres from 0 to 1. Add vertex duplicates the current coordinates for further editing. Shift-click three or four vertices in perimeter order and click Make face. Flip reverses the winding. Use triangles for nonplanar regions. Quads split along the first-to-third diagonal. Delete vertex also removes its faces. The cylinder tool replaces the current layer with a polygonal frustum. Undo and redo apply to mesh edits. Visual → collision copies the visible mesh to the independent collision layer. Save shape. Changing topology may reset incompatible UV mappings.
2. Spritesheet. Select one of 64 tiles on the shared 128 × 128 PNG. Paint the enlarged 16 × 16 sprite, right click to sample and Save atlas. Tile zero is the tint base for legacy blocks.
3. Shape UV. Select a face in 3D or by number. Choose an existing slot or enter a new ID and click Assign. Drag the handles or enter local U and V from 0 to 1 per corner. Adjacent polygons may use different UVs on a shared vertex. The preview material is temporary. Saving updates every voxel using this shape. New slots default to stone.
4. Materials. Choose New material, name it, select a tile or imported region and save. Editing an existing material changes every binding to that ID.
5. Voxels. Load barrel and compare brass_barrel. Both use the same shape. Load barrel again, change only hoops to brass, enter a different voxel ID and save. Check the original still uses iron.
6. Prefabs. Equip the saved voxel in the inventory. Press E and place with right click. Use R for a quarter turn, Shift+R for placed voxels. Set the anchor and save. Open portico for a working example. With custom collisions, uncheck Block the anchor cell to avoid an extra obstacle.

The local library is in user://voxel_slots.json and user://sprites.png, one directory above the prefab folder. Copy the prefab folder, both files and user://voxel_sheet.png (if imported) together when moving machines. Regenerate with Next World to rebuild existing sectors. The walking controller samples the collision triangles vertically at the character centre, using the existing headroom and step limit. Use closed meshes with consistent outward normals. The editor does not repair non-manifold geometry or self-intersections.

### Barrel exercise

Load cube, type a new ID, select 12 sides and click Round cube. Cut at Y values 0.5, 0.18 and 0.82. Set Y to 0 and scale to 78%, then repeat at 1. Scale the rings at 0.18 and 0.82 to 92%. Copy visual geometry to collision and save the shape. In Shape UV assign the body slot, mapping side V to 1 minus the vertex height, and assign the top and bottom slots with X and Z as UV. Save the layout. In Voxels bind oak and end_grain and save. Both mesh layers must remain within the unit cube. The dashed frame represents the boundary.

### Cutting and pushing

Load cube in Shapes. Select Cut from cube, choose Front and sketch a polygon. Close it and drag the red handle inward. The preview subtracts a prism from the active mesh. A short drag creates a recess and a full drag creates an opening. Cut on model face first selects a planar model polygon and constrains the new outline to that polygon. Push model face uses the selected polygon itself. The inward depth is displayed as negative. Release to commit. Undo restores the previous mesh.

Cuts require a closed, consistently wound mesh. A failed operation or a cut that would remove the entire model is cancelled. Boolean results are triangulated. A subsequent face selection targets one polygon, not an entire coplanar region. Check UVs after topology changes. Visual and collision layers remain independent. Copy the visual layer to collision if both should have the same opening.

Snap points supports 4, 8, 16, 32, 64 and 128 divisions per metre. Dense grids show major points plus fine points around the pointer. The full selected precision applies even if some points are hidden.

### Mapping an external PNG

In F4 → Materials, create a material and import a shared PNG up to 2048 × 2048. Replacing user://voxel_sheet.png affects all materials using it. Select tile uses the specified pixel dimensions. Select rectangle allows free selection. Save the material, then bind it in Voxels. UVs remain local to the selected region. Regenerate existing sectors with Next World.

### Legacy projects

When voxel_slots.json is absent, the workshop reads polygon_library.json without modifying it. Legacy faces get individual slots. Conflicting UV layouts get separate shapes. Legacy barrel IDs stay intact and the new example uses slotted_barrel when necessary. Existing sprites.png takes priority over sample colors.

### Biome landmarks

Open F4 → Prefabs and load any of these bundled IDs. Next World cycles through the four profiles with a new seed.

| Profile | Models |
| --- | --- |
| Plains | field_mill, hay_cart, apple_tree |
| Forest | fly_agaric, forester_stack, watch_post |
| Desert | sun_gate, fan_palm, sun_spire |
| Swamp | reed_shelter, fishing_deck, moss_cypress |

Each zone has an optional weighted landmarks pool and landmark_chance per 16 m sector. The swamp also has water_landmarks and water_landmark_chance. Candidates use the sector center, shared by exploration and the aerial mesh. The generator skips the central demo area, checks the rotated ground contacts for level support and matching water state, and clears nearby decoration anchors within five cells. Keep custom replacements inside that footprint. Large models use the same scale in both views. The random_yaw flag derives a stable quarter-turn from the seed and coordinates. Existing local files with the same IDs override bundled models.
