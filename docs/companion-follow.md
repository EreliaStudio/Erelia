# Companion movement (ERE-52)

The authoritative exploration stream steps each companion independently using the existing character controller. The owner selects Follow or Stay through a revision-checked command; the controlled hero still uses the normal predicted input stream. The private roster conveys each hero's mode and status. Remote clients receive the regular entity transforms and locomotion animation state.

Follow targets use a wedge behind the controlled hero, with a single-file fallback. The policy delegates movement to the [shared locomotion controller](shared-locomotion.md), also usable by NPCs and monsters. Before a short direct movement, the physical surface probe certifies a bounded segment; longer detours use the streamed navigation service. Region and halo revisions guard route validity. Unknown or invalid terrain stops the companion rather than teleporting it. Blocked movement triggers a bounded delayed retry; Stay retains gravity and neutral input. Switching control resets the companion's transient route state without replacing its entity.

## Validation

Godot 4.5.1: `python3 tests/run_network.py /path/to/godot --squads-only` passed (`ACCOUNT_API_TESTS_PASSED`, `SQUAD_NETWORK_TEST_PASSED`). The network test verifies independent entities, ownership, control switching, Stay, subsequent movement of both followers toward the leader, remote observation and reconnection. This is a real headless account/server/client test, not a visual capture.

Remaining acceptance work: crowded obstacle courses and stairs with multiple moving squads, dynamic separation, explicit destination commands, long-range route latency and aggregate server CPU budgets, portal transfer and rendered proof. Do not treat the initial network test as evidence of all complex formation or 60 Hz load requirements.
