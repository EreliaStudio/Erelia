# Erelia · Frontier 01

Local Godot 4.7.2 visual and traversal experiment. Import project.godot and press F5. No addons or asset downloads required.

Use ZQSD or WASD, hold the right mouse button to orbit, scroll to zoom, F2 to hide the overlay, R to reset and Escape to quit.

Walk forward from spawn to climb the stairs. The adjacent stone routes demonstrate a half block and a ramp. The three heroes use rigid parts. The barrel is loaded from a small JSON volume. The terrain is a fixed-seed height field split into four 16 by 16 horizontal patches. The mesh builder accepts scaled solid boxes and wedges and retains hidden faces.

This is a local visual study. Movement is confined to the central clearing. Followers use fixed offsets along the previous path and can clip props. No pathfinding, multiplayer, combat, full chunk streaming, production art or persistence yet.

Run terrain checks with godot --headless --script checks.gd. Run godot -- --capture in a writable project folder with a display to reproduce the scripted staircase walk. It writes three PNG files and exits. Frame numbers are scenario markers, not performance targets.

## Windows playtest

Open [Windows builds](https://github.com/EreliaStudio/Erelia/actions/workflows/windows.yml), select a successful run and download Erelia-Windows-x64 under Artifacts while signed in. Extract the archive and run Erelia.exe. The game data is embedded. No Godot editor or installation is required. This is an unsigned development build.

Hold Z or W to climb the steps. Verify both followers reach the upper terrace. Reset with R and try the ramp and half block. The test area is bounded.
