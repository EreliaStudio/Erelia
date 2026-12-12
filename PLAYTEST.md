# Floating island playtest

Extract the Windows artifact and run Erelia.exe. The group starts facing the crossing.

* Walk with ZQSD or WASD. Hold RMB to orbit, scroll to zoom, Tab for overview, E for equipment. Follow the road under the bridge, turn back, climb the steps on the east side and turn west onto the deck. A tunnel crosses the rock at x=18, z=-11 through 11.
* F detaches the camera and switches to an 8 m overview mesh. Allow a pause on first use while it is built. Hold RMB to steer, Space to rise, Ctrl to descend, Shift to boost. T starts a 16-second orbit. Moving horizontally or looking around takes over. F returns to the party without moving it.
* F2 hides the HUD. F7 displays walking diagnostics including centre and cardinal heights. G places the group at the east rim facing out. Walk forward to test a fall. B sets a temporary return point for the session. R returns to the starting area. Escape quits.

The world.json configuration selects the seed, world ID, footprint and walking radius in 16 m sectors. Ground data uses vertical spans, with two worker jobs and at most one mesh installation per frame. The overview samples the same height field, omitting small structures, the party and underground spaces. Flight is a camera tool with no collision or landing. Town is represented by the starting area. Combat falls belong to the combat milestone.

## Reproduction with Godot 4.7.2

Run 'godot --headless --script checks.gd' for terrain and streaming checks and 'godot -- --capture' for the crossing route. Use 'godot -- --capture --walk' for the short walking benchmark. Use 'godot --resolution 1152x648 --script record_tour.gd' to write 384 frames to ../tour. Encode the sequence at 24 fps.
