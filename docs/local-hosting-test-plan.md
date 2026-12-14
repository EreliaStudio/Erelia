# Local hosting — acceptance coverage

This matrix describes release criteria, not passing results. Every row must have automated evidence before delivery; manual Windows and remote-network checks complement CI.

| Area | Required cases | Current automated coverage |
| --- | --- | --- |
| Account authority | register, login, bad credentials, duplicate account, persistence, logout | Existing API tests |
| Direct join tickets | malformed challenge, invalid session, expiry, revocation, wrong proof, replay, atomic concurrent redemption, no registered server | `tests/direct_ticket_test.py` |
| Game protocol | no credentials required, unauthenticated commands rejected, challenge isolation, valid join, wrong connection, consumed ticket, duplicate account, independent account, reconnect | `tests/direct_join_test.gd` |
| Dedicated process | real server starts without registration, restart with same database, database integrity | `tests/run_network.py` direct fixture |
| Main menu | mandatory login, New Game, Continue Game, Online, settings and quit; session expiry | Pending menu implementation |
| Local worlds | create two independent saves, same-name handling, cancel, reopen, stable seed, player position and progression, corrupt save, write failure | Pending local lifecycle implementation |
| Process lifecycle | free port, occupied port, missing executable, startup timeout, graceful shutdown, unexpected exit, no orphan, no dedicated server killed | Pending local lifecycle implementation |
| Direct endpoint UI | configured official endpoint, manual IP/port, saved private history, edit/remove, offline endpoint, invalid input, no central discovery | Pending menu implementation |
| Multiplayer | owner-only default, explicit opening to friends, authorization, WSS trust, inaccessible host, reconnect | Pending hosting implementation |
| Distribution | Windows client bundles independent server, correct content and SQLite, dedicated-only archive, source and exported tests | Existing packaging regressions; bundle-specific checks pending |
| Gameplay regression | exploration, movement, world state, city construction, networking | Existing regression suite |
| Portal integration | real flat-world solo process, three worlds, forward/back transitions, locked portal and saved arrival | Pending integration with independent portal branch |
| Visual evidence | Godot captures of login, main menu, local saves, private history, unreachable endpoint, actual local gameplay | Pending menu and lifecycle implementation |

Security: do not send the account session to a game server. A direct join ticket is short-lived, single-use, and bound to a connection challenge. Keep TLS for remote endpoints; a challenge is not a substitute for transport security. The legacy registered flow remains temporarily for migration and is not part of the final acceptance contract.
