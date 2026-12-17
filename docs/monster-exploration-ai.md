# Monster exploration AI (ERE-55)

This slice is scoped to the P15 AI-02 sample fixture, not encounters,
damage, enemy claims or procedural population. One mobile monster per
active World uses the physical profile and shared locomotion controller
from PR #46; the stationary NPC is unchanged.

## Runtime

The server builds same-World actor and eligible Hero lists once per fixed
tick. Only ready, active, non-transferring slots participate; Follow, Stay
and manual control are equivalent perception targets. The monster uses a
12-tick staggered decision cadence, range/cone rejection before collision
queries, collision-ready sampling along the eye-to-body ray, and the
existing terrain collision layer. Unknown geometry is conservative.
The nearest visible candidate wins, with ID tie-break, and a visible target
is retained. A lost target's live position is never used for navigation;
the remembered position is searched until expiry. On removal or transfer
the actor returns home. Return is nonteleporting, patrol waypoints are home
offsets and blocked patrol legs are skipped after bounded retries. Failed
chase targets receive a short cooldown. Out-of-interest monsters stop
intentional movement and do not request new paths.

Locomotion remains a fixed-rate walking controller: the shared motor
handles path requests, guards, clearance and retries. Nearby ready entities
produce soft yielding and a short terrain-certified sidestep preference,
not hard multiplayer body collision. No client can submit monster motion;
the existing streamed snapshot and native creature animation path supplies
actual physical position, facing and pose. No new public AI state or hidden
target coordinates are exposed.

## Content

The Creatures editor exposes a validated server behavior JSON document.
Save it in a writable workspace to `behaviors/monster.json`; package with
`tools/package_content.py --creature-workspace <workspace>` to install the
behavior on both server builds. Missing files use backward-compatible
defaults. Invalid values reject server configuration. Distances are world
units, vision angle is the full cone in degrees, times are seconds, and
patrol offsets are relative XYZ feet positions (at most eight). These are
technical defaults rather than approved gameplay tuning.

## Review and validation

The focused native physics suite tests actual wall occlusion, FOV, movement,
target invalidation on World change, return, and decision cadence. Existing
shared locomotion tests cover detours, loaded geometry and bounded requests.
Full capacity qualification, integrated squad transfer (ERE-53), exact
two-client evidence and 60 Hz measurements must not be inferred from these
focused tests alone; see ERE-57 for the integrated qualification matrix.

### Local verification

Godot 4.5.1 (f62fdbde1): focused monster fixture (including dirty
collision and retained target), shared motor fixture, squad and party
network tests, and a graphical two-client native animation scenario passed.
The latter drives ordinary client movement and verifies the same moving
monster's native animation on both clients. Reproduce with
`python tests/run_network.py "$GODOT" --monsters-only`, or under a graphical
display with `ERELIA_MONSTER_CAPTURE=1 ... --monsters-only --visual`.
The capture is produced by Godot, not a synthetic renderer.

Preliminary local 10-player / 30-Hero / 1-monster flat, clustered
10-second smoke (no RTT/jitter): minimum 59.984 Hz, worst tick-work
p99 14.492 ms, two overruns, peak monster work 2.456 ms. The nominal
frequency held, but the 10 ms p99 target did **not** pass. There were
no completed graph searches. See `monster-load-smoke-evidence.json`.
This is not representative many-monster qualification. ERE-57 still
requires generated terrain, distributed actors, multiple monsters,
matched baseline, RTT/jitter and endurance.

Second smoke after removing per-neighbor/per-LOS profile allocations:
59.904 Hz minimum, 9.370 ms worst work p99, zero tick-work overruns,
53.499 ms worst tick gap. The short smoke met its nominal timing
threshold, but the first sample did not and no graph searches completed.
This is not a stable capacity guarantee. Raw data retains both runs.
The expanded focused fixture also passes actual stacked-floor occlusion,
loss of sight (an unchanged remembered coordinate), search expiry, patrol,
and a terrain-certified sidestep around a stationary NPC, under 4.5.1.
