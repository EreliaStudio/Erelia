# Shared authoritative locomotion (ERE-52 / ERE-55)

The walking mechanism is independent of the actor's behavior. A behavior
selects a destination; it never implements pathfinding, moves the body
directly, or uses client positions. The companion policy now supplies a
preferred wedge position and a single-file alternative. A future patrol,
escort, chase, search-last-seen or return-home policy supplies its own
destination in the actor's World and configures its arrival radius.

## Contracts

- `navigation/locomotion_controller.gd` owns one actor's transient walking
  state, one physical probe and at most one outstanding shared navigation
  request. Its constructor takes a ready physical RuntimeEntity, its
  ChunkStore and the region's NavigationService. It reads the actual body's
  capsule/step/slope profile through `CharacterMotion.navigation_profile()`.
- `step(goal, simulation_tick, stopping_distance = 0.65, alternate_goal = null)`
  executes at most one fixed 60 Hz physical step. Both destinations are
  world-space feet positions, not entity references. An optional secondary
  destination is attempted after a failed preferred direct segment.
- `idle(simulation_tick)` cancels navigation and steps neutral input with
  gravity. `reset()` cancels pending work and clears transient navigation
  without teleporting the actor; call on control handoff, target identity
  change or externally committed action. `close()` additionally frees the
  probe; the behavior owner must close before removing/transferring the
  actor or retiring its region. Recreate for the destination region.
- Status is idle, arrived, moving, waiting or blocked. Arrival requires
  both the configured horizontal radius and vertical tolerance; it is not
  permission to attack through an obstacle. The companion wrapper exposes
  the existing Follow/Stay status vocabulary. The future monster behavior
  owns perception, target choice, leash, engagement and loss/return logic.
- Direct physical probes and asynchronous paths reuse the existing
  NavigationService and CharacterMotion. Every segment is checked against
  region publication stamps and capsule sweep. Short local segments guard
  a conservative physical probe envelope instead of requiring a full graph
  tile halo; unknown or changed collision within that envelope still blocks
  motion immediately. Graph searches retain their full tile halos. A route's first node
  is not assumed to be the actor's current position. Safe partial paths
  and useful detours are consumed across multiple waypoints. A moving goal
  does not cancel every pending search; a materially displaced target
  whose old route endpoint is no longer useful triggers a bounded replan
  at a waypoint. Path failure, stuck and request admission use cooldowns.
  Unknown collision suspends motion, not teleportation.
- Registry spawn accepts an optional validated physical profile for
  unowned NPC/monster lifetimes. With a profile the same checked placement
  body is retained as their authoritative CharacterMotion; without it the
  fixture remains stationary and cheap. A Hero continues to use the normal
  owned slot/controller path. Snapshots now include ready non-Hero entities
  regardless of mobility, deriving pose from the same real motion fields.

## Scope and tests

This is the independent shared walking foundation of ERE-55, not the
monster behavior state machine. Existing NPC/monster fixtures are still
stationary unless a server-side policy explicitly creates and steps a
mobile instance. Stationary NPC behavior is unchanged. Neither vision,
aggression, patrol scheduling, dynamic actor separation nor targeted
jump/shaft execution is introduced by this change. Locomotion uses the
existing speed and collision rules and remains walking-only. Aggregate
AI decision/probe budgets and representative loaded-world performance
must be qualified before enabling many monsters (ERE-55 / ERE-57).

The Godot 4.5.1 headless `tests/shared_locomotion_test.gd` fixture creates
a real collision wall and supported opening, an owned companion, mobile NPC
and monster, and a moving owned Hero target. It checks actual detour,
arrival, nonteleport motion, duplicate-tick suppression, changes during
search, bounded replans, profile-specific creation, Stay/target loss,
pending request cancellation, unloaded collision and body cleanup.
The streamed navigation regression also verifies that a local segment
can be guarded before unrelated chunks load, that a seam requires both
chunks, and that unloading a required chunk invalidates the guard.
The test is part of the ordinary validation workflow. Existing real
account/server/client squad and party tests remain the regression gate
for ownership, network visibility, Follow/Stay and control switching.
