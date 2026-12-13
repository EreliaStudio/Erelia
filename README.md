# Erelia v0.0.1 — Client-server foundation

A clean Godot 4.5.1 project. The former visual prototype is retained on archive/frontier-prototype.

## Run locally

- Server: `godot --headless -- --server --port=8765`
- Client: `godot` (or launch from the editor); connect to ws://127.0.0.1:8765. Open multiple clients.
- Exported dedicated server starts automatically; use --headless on Linux if needed.
- The server binds to loopback by default. Use --bind=0.0.0.0 only on a trusted network; there is no authentication or TLS in this milestone.

Send plain text to everyone or /ping, /help, /players, /echo <text> to the console. Session names are assigned by the server, not persisted. No gameplay or Content Studio yet.

## Tests

Run `godot --headless --import`, then `godot --headless --script tests/protocol_test.gd`.
With a server running on port 8765, run `godot --headless --script tests/multiplayer_test.gd`.
The integration test uses three actual WebSocket client connections and the production client transport.

## Protocol

One JSON text frame per message. Version 1 envelopes: request (id, method, params), response (id, ok, result or error), notification (event, data). Request IDs are client-local strings; responses are private, notifications are broadcast as appropriate. The server derives sender identity from the accepted connection. Max request frame 4096 bytes; max chat/command 512 characters; 64 connections; 20 requests per second per connection. This transport is a starting point for reliable requests, not a final movement replication design.

Production code and tests use typed GDScript. Do not mix UI with transport or put gameplay rules in the client. Add handlers through RequestRouter and commands through Commands. Keep contracts explicit; validate incoming data on the server. A new handler must have unit and real-client acceptance coverage.

This is a LAN development milestone, not an Internet-ready service. No account authentication, encryption, persistence, reconnect recovery, content pipeline or world simulation is provided.
