# Eventium — project instructions for Claude Code

<!-- GENERATED FROM _shared-agent-instructions.md BY scripts/build-agent-files.sh -- DO NOT EDIT -->

## Working with the Eventium API

Eventium is a governed memory and agent platform. Atlas is the authoritative
memory representation; all access is identity-scoped and enforced server-side.

### Credentials

Read the key from the environment. Never hardcode one, never commit one, never
put one in a browser bundle.

```
EVENTIUM_API_KEY=evk_…      # https://api.eventium.ai/keys
```

REST sends it as `X-Api-Key`. The base URL is `https://api.eventium.ai`.

Sandbox keys are deliberately bounded: no billing bypass, no administrative
permissions, no standing MCP privileges. A sandbox key will not acquire tool
access, and code that assumes it can is wrong rather than unlucky.

### Only call what the contract publishes

The pinned contract (`2026-08-11`) publishes **34 paths / 39 operations**, and
each SDK ships a copy plus a test asserting the path table matches it.

- There is **no** `/projects` collection. Writing one is the single most common
  invented endpoint here.
- `/api/mcp/tools*` is **not** protocol discovery — it reads an installable
  tool table that is empty in production. It is not the MCP integration.
- The `/api/rules` placeholders were removed on 2026-11-10; they answered 405.

If an operation is not in the contract, it does not exist. Do not synthesise a
plausible path.

### Reading collections

A list response nests its rows under a key that varies by operation — `items`,
`data`, `results`, `threads`, **`keys`**, and others. Use the SDK's page reader;
do not index a hand-written key.

This is not a style note. Four SDKs once omitted `keys`, so `api_keys.list()`
returned an **empty** collection from a perfectly successful response, and three
green test suites certified the bug because every fixture had been written from
the code instead of from the contract. If you add a key, **append** it — never
insert — because precedence is observable when a response carries two.

### Streaming chat

`POST /api/chat/stream` is **NDJSON**, not SSE: one JSON object per line.

```json
{"type":"response.delta","event_id":"e1","sequence":1,"data":{"delta":"Hel"}}
```

Three things will bite you:

1. **The payload is under `data`**, not at the top level. Read
   `data.delta`, then `data.text`, then `data.content`. A top-level `text` is
   not the payload.
2. **The HTTP status is sent before the first token exists.** A failed turn
   arrives *inside* a 200 as an `error` event. Checking only the status reports
   a failure as an empty success.
3. **A stream that stops early looks exactly like one that finished.** The
   difference is the terminal event (`done`, `error`, `request.cancelled`).
   Treat a stream that ends without one as an error, or you will store a
   truncated answer as a complete one. Resume from the last `event_id`.

### Errors

Three dialects reach a client, and the SDKs normalise them to one type:

| Shape | From |
|---|---|
| `eventium.error.v1` | documented envelope |
| `{"error": "...", "detail": "..."}` | the credential layer — every 401 |
| `{"code": 405, "message": "..."}` | the framework |

A `503` is both a transient failure and a permanent fail-closed gate, so the
normalised error carries *whether it is retryable* and *whether the server said
so* as two separate facts. Retry on the server's statement, not on the status
number alone. Back off with full jitter — uniform over `[0, capped exponential]`.

### Idempotency

Thread creation does not take an `Idempotency-Key` header. Idempotency is the
gateway's, keyed on `client_thread_id`, which the SDK mints.

### Logging

The SDKs refuse to log the `authorization` and `x-api-key` headers and redact
known secret body keys. If you add logging, do not defeat that — and remember
that Go's `%+v` reflects into unexported fields and skips `Stringer`, so a
struct holding a credential leaks unless it defines a value-receiver
`String()`.

### Memory operations are MCP, not REST

`memory_recall`, `memory_recent`, `memory_consolidate`, `memory_persist`,
`rule_add` and `rules_list` have **no REST equivalent**. Recall happens inside
governed chat, which returns a grounded answer rather than evidence rows;
`POST /api/documents/ingest` records document evidence. Do not look for a REST
memory API — it is not merely undocumented, it is absent.

### Installing the SDKs

The Eventium SDKs are **not published to any registry yet**. Build from source
in this repository. Any `pip install eventium` / `npm install eventium` command
is not usable today, whatever an older document suggests.
