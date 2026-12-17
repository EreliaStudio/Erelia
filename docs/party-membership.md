# Player parties (ERE-56)

Parties are transient server-local groups independent of squad ownership and world membership. An authenticated player may invite using an opaque random server-local handle. The recipient alone receives the one-use invitation token. Only the leader may invite while grouped. Accept/decline and leave are synchronous authoritative mutations; capacity is four, including disconnected members still within their grace period. No party operation touches movement, entity authority, coordinates, world travel or persistence.

Invitations expire after 30 seconds; disconnected party members retain membership/handle for 60 seconds. On expiry or departure the next ordered member becomes leader, and a single remaining member dissolves the party. Disconnected accounts outside a party are forgotten. Invitations involving a disconnect or departing member are cancelled. Private views expose display labels and handles, not account identifiers. The Party tab displays membership, candidates, invite decisions and departure. Identical labels are distinguished by a handle prefix. The server suppresses unchanged party view notifications.

## Validation

Godot 4.5.1, `python3 tests/run_network.py /path/to/godot --squads-only`: account API, existing real squad integration, registry and party network tests all passed. Registry tests cover expired offers, duplicate/stolen tokens, same-label handles, leader-only invites, capacity, decline, grace and handoff. Five actual authenticated Godot connections exercise a last-slot race, private membership, no account ID disclosure, reconnect and leader departure.

Remaining acceptance: simultaneous twelve moving Heroes, cross-world separation/travel, fragmented actor snapshots, simulated RTT/jitter and sustained CPU/network/retirement benchmarks. This initial membership implementation is not the full multiplayer qualification.
