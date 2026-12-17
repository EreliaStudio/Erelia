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
