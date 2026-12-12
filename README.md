# Erelia | P0 River Crossing

[Windows x64 builds](https://github.com/EreliaStudio/Erelia/actions/workflows/windows.yml) · [Review criteria](https://github.com/EreliaStudio/KnowledgeBase/blob/planning/erelia-godot-frontier/Projects/Erelia/Features/P0.md)

Download Erelia-Windows-x64 from a successful run while signed into GitHub. Extract the ZIP and open Erelia.exe. This unsigned playtest embeds its resources and needs no editor.

## Playtest

- Hold Z or W at spawn to follow the river under the bridge.
- Reset with R. Move right with D to line up with the broad steps, climb with Z or W, then turn left onto the bridge with Q or A. The HUD shows a 3 m rise. The next two routes to the right use slopes and half blocks.
- Hold the right mouse button to orbit. Scroll to zoom. Tab toggles an elevated view, E toggles the leader's equipment, F2 hides the overlay and Escape exits.

## Reproduction

Open project.godot in Godot 4.7.2 and press F5. Run from the project directory with a writable filesystem.

- `godot --headless --script checks.gd` checks deterministic chunk contents, surface transitions, restrictions and rigid animation.
- `godot -- --capture` walks both routes and saves four screenshots.
- `godot -- --capture --walk` times a fixed scripted route. Add `--record` to save numbered PNGs. Measure without recording for comparison. Tracked memory excludes graphics driver allocations.

The scene contains sixteen resident 16³ chunks. The test boundary is 14 m from the origin on each axis. Characters follow a sampled trail. Traversal samples cell surfaces with simple prop checks. Trees may obscure the camera, followers can overlap on reversal, and rock details are decorative. Terrain, props and rigid parts share a textured mesh builder. The barrel uses an external JSON profile. This is a local visual test without streaming, network play, combat or production navigation.
