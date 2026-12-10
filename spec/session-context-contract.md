# Session Context Contract (v1.12 · M2)

> Language-neutral rules every Caliper SDK (Android, iOS, Flutter, React Native) MUST follow when emitting
> `session_id`, breadcrumbs, `launch_type`, `screen_load`, and `span` events. Golden vectors live in
> [`packages/sdk-core/fixtures/contract-vectors.json`](../packages/sdk-core/fixtures/contract-vectors.json)
> under `session_context` and were generated and cross-checked against Go `encoding/json` (the server encoder).
> Server-side validation is authoritative: see `server/internal/protocol/types.go`.

## 1. `session_id`

- Format: lowercase UUIDv4 string (36 chars, e.g. `3f2b8c1e-9a4d-4e7f-8b21-6c0d5e9a1f42`). It satisfies the server
  pattern `^[A-Za-z0-9-]{8,64}$`. Generated locally from a cryptographically secure random source; never derived
  from user, device, or install identifiers (Zero-PII).
- Attached as the optional envelope field `event.session_id` on **every** event emitted while the session is active.
- Rotation (vector key `session_rotation_cases`, timeout `session_inactivity_timeout_ms = 1_800_000`):
  1. `process_start` always starts a new session.
  2. `foreground` after a `background` starts a new session **iff** `foreground.t - background.t >= 1_800_000` ms.
  3. `foreground` without a preceding `background` keeps the current session.
- Timestamps for rotation MUST use a monotonic clock where available.

## 2. Breadcrumbs

- Ring buffer capacity **200**; appending to a full buffer drops the oldest crumb first (`breadcrumb_capacity`).
- Normalization on append (`breadcrumb_normalization_cases`):
  - `category`: truncated to **32 UTF-8 bytes** without splitting a code point; empty → `"custom"`.
  - `message`: truncated to **256 UTF-8 bytes** without splitting a code point.
  - `timestamp_ms`: wall-clock epoch milliseconds (> 0).
- Attachment to `crash` / `anr` / `abnormal_exit` payloads (`breadcrumb_attach_cases`, budget **32 768 bytes**):
  keep the most recent crumbs such that the exact Go `encoding/json` serialization of the JSON array
  `[{"timestamp_ms":N,"category":"…","message":"…"},…]` is `<= 32768` bytes, emitted in chronological order.
  SDKs compute the size exactly using Go's escaping rules:
  - `"` and `\` → 2 bytes; `\b`, `\f`, `\n`, `\r`, `\t` → 2 bytes; other control chars `< 0x20` → 6 bytes (`\u00XX`);
  - `<`, `>`, `&` → 6 bytes (Go escapes HTML characters by default); U+2028 / U+2029 → 6 bytes;
  - every other code point → its UTF-8 byte length.
- Messages SHOULD already be PII-scrubbed by the SDK's existing diagnostic ring-log scrubbing rules.

## 3. `launch_type` (startup events)

`launch_type_cases`:

| first foreground in this process | UI retained (activity/scene alive) | `launch_type` | `cold_start` |
|---|---|---|---|
| yes | any | `cold` | `true` |
| no | no | `warm` | `false` |
| no | yes | `hot` | `false` |

Warm/hot startups are emitted as `startup` events with `cold_start=false` and an explicit `launch_type`. The server
never mixes them into cold-start distributions (Zero-Lie).

## 4. `screen_load`

- `ttid_ms`: navigation start → first frame drawn for that screen (required when `result == "success"`).
- `ttfd_ms`: optional, only when the app explicitly reports full display; MUST be `>= ttid_ms`; never imputed.
- `result`: `success` | `aborted` (user left before first frame) | `timeout` (no first frame within 30 s).
- `screen_name`: 1–64 chars.

## 5. `span`

- `trace_id`: 32 lowercase hex, non-zero; `span_id` / `parent_span_id`: 16 lowercase hex, non-zero; a child inherits
  its parent's `trace_id`, and `parent_span_id != span_id`.
- `name` 1–64 chars; `status` ∈ `ok` | `error` | `cancelled`; `duration_ms` measured with a monotonic clock, in `[0, 600000]`.
- Attribute sanitization (`span_attribute_sanitize_cases`), fail-closed — never reject the span:
  drop keys not matching `^[a-z0-9_.]{1,32}$`; sort remaining keys ascending and keep the first **16**;
  truncate values to **128 UTF-8 bytes** without splitting a code point.
- Checkpoints: at most 16, name 1–48 chars, `offset_ms` clamped to `[0, duration_ms]`.

## 6. Safety

All of the above run off the main thread where I/O is involved, are bounded in memory, and are wrapped in the SDK's
fail-closed circuit breaker. Device OFF-vs-ON benchmark verification is required before these collectors are marked
`Benchmark-Verified` (AGENTS.md §4).
