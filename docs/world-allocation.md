# World allocation

The configured World size describes the **Overworld** rectangle. All natural
terrain, islands (including the void between islands), settlements, surface
sites and progression portals belong to this region. A dungeon entrance is
a surface site; its interior is not.

Each interior is allocated in empty space east of the entire rectangle, in
the same World and coordinate system. The allocation advances by the actual
horizontal extent of the occupied seven-voxel units (rooms, corridors, stairs
and shafts) and reserves a permanent **15-chunk** border (240 voxels with the current
16-voxel chunks) around the Overworld and around each interior's complete
chunk envelope. No other interior may occupy that border. Two reservations
may share the same empty border: the minimum distance between occupied
chunk envelopes is 15 whole chunks, not 30. This clearance exceeds the
current gameplay camera's 150-voxel far plane plus its maximum 18-voxel
offset. Review the clearance if gameplay visibility changes. Future
teleport-linked building interiors should follow the same reservation rule.

The runtime streaming extent grows to include the interiors. The authored
dimensions, island generation, city boundaries, roads, and Overworld archive
remain unchanged. Chunks outside the authored horizontal rectangle contain
only air and explicitly generated dungeon geometry. Reciprocal portal links
perform the same server-authoritative transfers as before.

Surface placement first tries the existing seeded layout, then samples
candidate regions deterministically with a bounded search. Each requested
site must have a supported contiguous footprint and a clear supported
approach; missing required sites cause generation to fail with a diagnostic.
A bounded search can miss feasible layouts in very large worlds. There is
no blanket minimum horizontal World size.

Interior allocation respects the available vertical extent of the World
and reserves all occupied units. Alternative deterministic layout attempts
preserve the authored room count, room pool and connection rules.

Existing saves with player coordinates inside a previous dungeon layout
may require relocation after this change; the interior coordinates are
not compatible with the earlier generator.
