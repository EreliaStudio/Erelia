# Generate a whole-world example

Open **World Generation** in Erelia Content Studio, choose a world template and server seed, and configure the horizontal dimensions in chunks (16 voxels per chunk). The default 1024 × 1024 chunks corresponds to 16,384 × 16,384 horizontal voxels. Select the level of each city building; 0 means absent. With Hall level 0 the installation cart remains, and other buildings must also be absent.

Click **Generate example**. The World and City tabs provide fixed orthographic isometric renders with independent PNG exports (16,384 × 9,216 and 2048 × 1536). The world overview samples the actual shared terrain generator, with a fine city region and real voxel prefab meshes. Natural micro-scale terrain passages and decorative biome prefabs are omitted; the map is a visualization, not a full chunk bake. The city is placed at true scale.

Portal state, monster camp count, dungeon count and points of interest are editable scenario parameters but have no generation effect until their respective generators exist. Generating an example does not edit the selected world template, open a server database, or save a live world state.

## Explore and archive

Click **Visualize** to open the interactive second panel. The camera has no collision restrictions. Click the view, move with ZQSD or WASD, rise with Space, descend with Ctrl, look using right mouse drag, adjust flight speed with the wheel, and hold Shift for a boost. Return to city restores the initial camera. The local view streams exact terrain chunks, including biome prefabs, slopes, stairs and city overlays, using the normal game renderer without collision meshes. Only nearby chunks are kept in memory; this is not a full-world mesh.

Click **Export isometric PNG** from Configuration or Visualize to generate the independent fixed-camera archive and choose a destination. The World and City archive views also have PNG export buttons. Camera movement never changes the archived projection or generated state. The global archive remains a sampled terrain overview, not an exact full-resolution voxel bake.

The default archive is a single 16,384 × 9,216 RGB PNG, composed from 64 orthographic tiles of 2048 × 1152. The on-screen texture is limited to 2048 × 1152. Archive geometry samples at most 2048 columns per world axis (stride 8 at 1024 chunks), built in bounded blocks with neighbor halos. City overlay columns are sampled at voxel resolution. The raw RGB assembly occupies 432 MiB; compressed file size depends on the scene. The example uses a height of 256 voxels, island altitude 100, depth 64, configurable relief (default 120), and contour roughness 0.30. It does not change saved world templates. Large floating worlds use scale-aware regional noise, mountain ridges, and a radial coastline; their mountains grow from a continuous island mass instead of raising thin slices. Small existing world layouts keep their original terrain algorithm.
