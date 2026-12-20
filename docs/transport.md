# Transport Roadmap

Helmdeck Mobile starts with the existing encrypted WebSocket relay because it is already supported by
Helmdeck desktop and works through local or remote relay URLs.

This is not a browser dependency. In the Flutter app it is a native socket transport.

## Reliability Layer

The app should keep reliability above the transport:

- persistent device credentials in iOS secure storage
- reconnect after socket close
- RPC timeout and retry hooks
- durable local outbox for chat sends
- ordered desktop event journal in Helmdeck's local SQLite database
- per-project event sequence and acknowledgement after the phone applies an event
- `events.sync` catch-up after reconnects and detected sequence gaps
- snapshot fallback when the retained journal can no longer cover a gap
- snapshot fallback for individual events too large to retain in the journal
- ping/health events
- server-side revocation and lockdown from Helmdeck desktop

## Faster / More Direct Transport

The next transport to add is WebRTC DataChannel:

- direct local-network path when iPhone and desktop can reach each other
- existing relay remains as fallback and signaling channel
- lower latency for terminal/file streams
- same encrypted RPC envelope can stay in place

WebTransport/QUIC is not the first choice yet: iOS and self-hosted relay support are less predictable
than WebSocket/WebRTC for this use case.
