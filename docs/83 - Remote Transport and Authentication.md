---
title: Remote Transport and Authentication
project: Townsmith
status: accepted
updated: 2026-12-26
tags:
  - townsmith
  - multiplayer
  - security
  - networking
  - planning
---

# 83 — Remote Transport and Authentication

> [!abstract] What this note is
> A design proposal for the Phase 6 **remote transport** and **authentication** contract: TLS, account identity, server-issued session tokens, resume rotation, rate limits, bans, and audit. It is planning only. No TLS listener, account store, token issuer, or ban list exists.
>
> It does not change the protocol v1 shapes, the loopback smokes, `ServerWorld.content_hash`, or any accepted ADR (D-004, D-021, D-032, D-033, D-034, D-035, D-040). It proposes additive commands and a transport mode that are gated on D-041 acceptance.

Related: [[05 - Multiplayer]], [[10 - Decisions]] D-041, [[09 - Open Questions]] Q-125/Q-126, [[12 - Technical Architecture]], [[78 - Code Audit Findings]] F-039, [[80 - Phase 6 Remaining Work]], [[82 - Journal and Rollback]].

## 1. Problem

The current server is a **loopback/debug** path, not a remote service. It is authoritative (D-004) and deterministic (D-020), but everything that makes a public or friend-hosted session safe is missing:

| Need | Today | Gap |
|---|---|---|
| Transport | Plain TCP, length-prefixed JSON | No TLS, no certificate validation, no hostname check; any on-path peer can read or alter traffic |
| Peer identity | `hello { protocol_version, player_name, content_hash }` | A client chooses any display name; a name is a label, not an account; two accounts cannot be told apart |
| Player identity | `PlayerRegistry` resolves one stable `PlayerId` per case-insensitive display name per save | The mapping is per-save and name-keyed; it does not survive a move to another save and cannot be owned by an account |
| Resume | `session_token` from `welcome`, reused by `resume { session_id, last_tick }` | The token is `session_id_for_seed(seed)` — derivable, constant for the default seed, and handed to every client. It is a reconnect handle, not authentication (F-039) |
| Revocation | None | A leaked resume token is valid until the process exits or the 300-tick window expires; there is no logout, kick, or ban that invalidates it |
| Abuse control | Per-session token bucket for selected commands; `resume` is exempt (F-039) | An unauthenticated peer can hammer hello/resume; there is no per-IP or per-account budget |
| Bans | None | A banned player can reconnect with a new name and a fresh connection |
| Audit | 256-entry per-session ring behind Admin `audit_log` | Auth successes/failures, bans, revocations, and TLS failures are not recorded |

F-039 in [[78 - Code Audit Findings]] is the audit gap this proposal closes: resume must be rate-limited and must stop being an authentication substitute.

> [!warning] Status
> D-041 is **Accepted** (2026-11-30) and Q-125/Q-126 are answered Option A. The rustls foundation (#585), TLS listener (#596), account/token modules (#568), `--accounts` check (#572), `auth_join` with hello gating and 24 h rotating tokens (#600), developer certificates (#614), pinned-CA probes (#615, TLS world view #622), four-player account roles (#606), persisted identity and IP bans (including CIDR ranges), `created_by` attribution, served ban/unban/ban_ip/unban_ip/list_bans, and logout/kick revocation are merged. **Not implemented:** a listener-level TLS matrix and the combined TLS+auth client, which is being added separately. The shipped protocol remains additive and does not change the frozen v1 frames or the existing loopback transcripts.

## 2. Threat model

The v1 contract is scoped to a self-hosted server that a small group can reach over the internet or a LAN. It is not an MMO edge, a matchmaking service, or an anti-cheat system.

| # | Threat | Today | Proposed control |
|---|---|---|---|
| T1 | **Spoofed hello or display name** — a client claims another player's name | Names are free-form labels; a duplicate is rejected across connections (`player_name.duplicate`, F-040 fixed) but nothing ties a name to an owner | A display name is claimable only through an authenticated account; a different account receives `auth.invalid` or a name-conflict code and never inherits the `PlayerId` |
| T2 | **Stolen resume token** — a token copied from a log, a crash dump, or another client | Bearer token, derivable from the seed, valid for the process lifetime | Opaque random token, hashed at rest, short absolute expiry, channel-bound to the TLS connection, rotated on every resume, reuse detected and the session family revoked |
| T3 | **Replay** — re-send a captured auth or resume frame | No nonce, no expiry, no generation | Server nonce plus client nonce in the auth transcript; resume generation counter; `last_tick` must fall inside the retained window |
| T4 | **MITM / eavesdropping** — read or alter game traffic | Plain TCP | TLS with certificate and hostname validation; no plaintext fallback off loopback |
| T5 | **Malformed frames** — oversized length, bad JSON, truncated body, bad UTF-8 | Length cap and validation exist in protocol v1 (F-001 fixed) | Keep the existing bounded framing; apply the same bounds before auth, close on violation, count the rejection |
| T6 | **Resource exhaustion** — connection flood, slow handshakes, auth brute force | No pre-auth budget | Per-IP and per-account token buckets, pre-auth connection cap, handshake deadline, bounded pending-auth table, global accept budget |
| T7 | **Banned player reconnect** — same person, new name or new connection | Nothing to ban | Ban checked after account identification and again on resume; `auth.banned` before a token is issued |
| T8 | **Mod/content mismatch** — a client with a different pack joins | `--content-hash` hello pin rejects a mismatch before player registration (D-034) | Keep the pin and its fail-closed order; negotiate version/content before auth, then authenticate |
| T9 | **Server impersonation** — a fake server harvests credentials | Nothing verifies the server | Clients validate the certificate chain and hostname; self-hosted servers may pin a certificate fingerprint in the server entry, with a visible change warning |
| T10 | **Credential stuffing / password guessing** | No accounts | Argon2id password hashes, uniform `auth.invalid`, per-IP/per-account limits, lockout backoff, audit entries without passwords |

Out of scope for this threat model: DDoS scrubbing, kernel-level cheats, a malicious server operator (the operator owns the world by definition), and traffic analysis.

## 3. Design principles

1. **Encrypt every non-loopback byte.** TLS is required for any bind address that is not loopback. There is no implicit downgrade and no plaintext fallback by default.
2. **Authenticate the account, not the name.** A display name is presentation. The account is identity; the per-save `PlayerId` is the game-facing key.
3. **The server issues and owns every token.** Clients never mint, extend, or choose a token, expiry, account id, or role.
4. **Tokens are opaque and revocable.** A token the server cannot revoke is not a session token. The server stores a hash, never the token itself.
5. **Fail closed.** Missing certificate, invalid config, unavailable account store, or a failed ban check refuses the connection. A degraded auth mode is an explicit operator choice, never silent.
6. **Cheap rejects first.** Version and content negotiation run before authentication so a mismatched or wrong-version client is rejected without spending password or ticket verification.
7. **No secrets in logs.** Tokens, passwords, Steam tickets, and private keys never enter logs, metrics labels, audit entries, saves, or the journal.
8. **Keep the loopback path working.** Existing smokes and the single-player local server keep their plaintext loopback mode and their pinned transcripts.
9. **Additive protocol only.** Auth commands and fields are new; the v1 frames stay valid until a versioned change is accepted.

## 4. Proposed v1 contract

### 4.1 Transport

| Item | Proposal |
|---|---|
| Library | **rustls** (pure Rust, no OpenSSL dependency) with `tokio-rustls`; a platform-TLS backend may be added behind the same trait if a target needs it |
| Bind | `--listen HOST:PORT` (explicit host, not just port); `--tls-cert PATH --tls-key PATH`; TLS is mandatory when the host is not loopback |
| Minimum version | TLS 1.2 floor, TLS 1.3 preferred; no renegotiation; no compression |
| ALPN | `townsmith/1` |
| Certificate | PEM chain plus PKCS#8 key; startup validates the pair and fails closed on mismatch or expiry |
| Client validation | System trust store by default; an optional per-server fingerprint pin for self-hosted deployments; hostname required |
| Loopback | Plaintext remains allowed only for an explicit loopback bind (`127.0.0.1`/`::1`) in dev/loopback mode; it is not a fallback and cannot be enabled by a client request |
| Proxy | A TLS-terminating proxy is an operator option, not the default; when enabled, the process must trust a documented header only from a configured proxy address (Q-126) |

### 4.2 Account identity provider

One abstraction, `AccountProvider`, resolves an authentication request to an `AccountId` or a uniform failure:

| Method | v1 status | Notes |
|---|---|---|
| `local` account file | **First** | JSON or line-oriented file of `{ account_id, display_name, argon2id_hash, salt, created_at, disabled }`; file mode `0600`; no default passwords; an operator provisions accounts with a CLI helper |
| Steam ticket | Later | `steam:<steamid64>`; ticket verification behind the same provider; no Workshop auth |
| OpenID / OAuth | Later | Explicitly not at launch; adding one is a new provider, not a protocol change |
| Server console / operator token | Optional | Local-only break-glass admin; audited separately; never a network credential |

`AccountId` is namespaced: `local:<uuid>`, `steam:<steamid64>`. The namespace is part of the id so a provider migration is explicit and never silently reuses an id.

### 4.3 Session token

- 32 random bytes from the OS CSPRNG, encoded base64url; shown to the client once.
- Server-side record: `BLAKE3(token)` plus claims `{ account_id, server_id, issued_at, expires_at, generation, session_family, bound_channel }`. The plaintext token is never stored.
- `server_id` is a stable, non-secret instance id persisted with the server configuration/save. It prevents a token from one server being replayed against another; a mismatch is `server.identity_mismatch`.
- `bound_channel` is a TLS exporter value (RFC 9266) plus the client nonce from the auth transcript. When binding is enabled, a token presented on a different TLS connection fails `auth.invalid`. Binding is disabled only when TLS terminates at a trusted proxy, and that mode is visible in config and audit (Q-126).
  > [!warning] Implementation note (2026-12-05)
  > Strict exporter binding is **not enabled** in the shipped listener yet. A TLS exporter is per-connection, so enforcing it would reject every cross-connection `resume`, including `godot/mp_client.gd --reconnect --tls` and the new-connection resume in `crates/server/tests/tls_listen_matrix.rs`. Tokens currently carry `bound_channel: None`; [[09 - Open Questions]] Q-131 tracks the contract choice. AUTH-03 remains deferred until that choice has a listener-level replay test; [[10 - Decisions]] D-055 (proposed) recommends enforcing the binding and re-authenticating cross-connection TLS resume.
- Absolute expiry is enforced server-side. Client clocks are never authoritative.
- The token maps to an account; the server resolves the per-save `PlayerId` on every welcome. The token never carries a `PlayerId`, role, or permission bit.

### 4.4 Resume rotation

- Every successful `resume` issues a new token (generation + 1) and invalidates the previous generation.
- A presented token older than the current generation is **reuse**: the server revokes the whole `session_family`, audits it, and returns `resume.revoked`. A lost rotation response requires a fresh authentication; there is no silent replay grace.
- Resume also requires the session to be inside the retained window and the `last_tick` to be at or before the last snapshot tick. This holds in auth mode too: a valid, unexpired token is not enough, and the window is the one opened when that session disconnected, whether it is still in the active slot or parked under another connection id. An expired window is cleared and returns `resume.expired`; a missing one returns `resume.unknown`. A gap forces a full snapshot resync (D-040's rule); the token rotation does not extend the window.
- Disconnect, `logout`, Admin kick, ban, server restart, and token expiry all invalidate resume. Resume state remains process-local in v1, matching today's behavior.

### Proposed next step (D-055, proposed)

[[10 - Decisions]] D-055 (proposed) recommends enforcing `bound_channel` instead of issuing it as `None`: a token minted on an in-process TLS connection would carry the digest of that connection's exporter and could not be resumed from another connection. TLS clients would re-authenticate through the existing `auth_join`; plaintext loopback and explicitly configured proxy termination would keep the window-bounded resume, with a bounded per-account budget beside D-054's per-IP budget. The ADR narrows D-041 §4.4 for TLS without changing D-041 itself. AUTH-03 stays deferred until it is accepted and a listener-level replay test exists.

### 4.5 Rate limits and abuse budgets

| Budget | Shipped default | Applies to |
|---|---|---|
| Per-name failed logins | 5 failures in 60 s; 30 s cooldown, doubling, 15 min ceiling | `auth_join` for a known account or an unknown submitted name; checked before Argon2 work |
| Concurrent pre-auth connections | 16 per peer IP, 256 global | Accepted sockets until `hello`/`auth_join`/`resume` succeeds or the socket closes |
| Authentication deadline | 10 s from accept | TLS plus the first successful `hello`/`auth_join`/`resume`; a silent or slowloris socket is closed and releases its slot |
| Authenticated commands | Existing per-session token bucket | Unchanged |
| Ban check | Every connect, every resume, and every live-session command | Installing a ban revokes live token families; `kick` closes sockets immediately |

The pre-auth slot is released as soon as authentication succeeds, so a
long-lived authenticated session does not consume a connection budget. A
rejected pre-auth socket receives one best-effort `auth.rate_limited` `reject`
frame on plaintext (a TLS socket is closed before the handshake) and never
receives a connection id or touches the world. The listener half-closes and
drains a small client frame before closing so the rejection is not lost to an
RST.

Known accounts and unknown submitted names share the same cooldown tracker:
known names are keyed by `AccountId`, unknown names by a normalized, truncated
name. Both return `auth.rate_limited` after the threshold, so the code does not
reveal whether a name is registered. The tracker is bounded at 4,096 entries;
when full, only unblocked entries are evicted, and a new name may be left
untracked rather than weakening an active cooldown. A successful login clears
that key. Entries are retained for the 15 min ceiling after the last failure so
an unrelated login cannot reset the escalation ladder.

The per-name lockout is also a targeted denial-of-service lever: someone who
knows a display name can keep that account cooling down with cheap failures.
The per-IP attempt budget that would mitigate this is tracked as
[[09 - Open Questions]] Q-132; the concurrent pre-auth cap, 10 s deadline, and
global 256 limit bound the v1 exposure. Native IPv6 peers are keyed per address;
a routed `/64`, NAT, or reverse proxy can share or rotate the effective budget,
so operators should account for that deployment shape. These are process
constants, not operator-configurable values yet.

### 4.6 Bans and revocation

- A server-local `bans.json` keyed by `account_id`, with optional `expires_at`, `reason`, `created_at`, and optional `created_by`. IP bans are a separate, clearly labeled `ip_bans` map keyed by the normalized address; it is not account identity and is checked before credentials.
- `created_by` is optional on both identity and IP records and records the acting admin/account/session identity: an Admin command persists the authenticated session's account id (or the stable `admin` marker if a harness has no account), and the offline CLI persists `cli`. It is trimmed, bounded to 1–128 printable ASCII characters without whitespace, and empty/invalid/oversized values are rejected (`account.file_invalid`). Client-supplied values are ignored. Legacy files without the field load and re-save unchanged; new records carry an explicit actor, and the field is omitted when absent.
- Admin commands `ban`, `unban`, `ban_ip`, `unban_ip`, and `list_bans` are additive and served over protocol v1. A ban is checked after account identification, before token issue, and again on resume; an IP ban is checked before any credential work.
- `list_bans` returns one bounded page (50 records): identity bans first (ascending account id), then IP bans (ascending normalized-address text), with `expires_at` absent meaning permanent. Only the stored id/address, reason, timestamps, and optional `created_by` actor id (never a secret) are exposed; `created_by` is omitted for legacy records. `truncated` reports that the file holds more.
- A ban revokes every live token for that account and closes its connections with `auth.banned`. An IP ban closes a live connection from that address on its next non-exit command.
- An explicit `logout` or Admin `kick` revokes the session family immediately. Deleting the account record disables future logins but does not rewrite the save; the `PlayerId` remains for audit.

### 4.7 Audit

- Auth success, auth failure (code only), ban/unban, kick, token rotation failure, reuse detection, TLS handshake failure, and config change produce durable audit entries with `{ tick_or_wallclock, account_id, remote_addr, code }`.
- Tokens, passwords, tickets, and key material are never recorded. Chat and personal text are never part of an auth entry.
- General logs redact tokens and credentials; remote addresses are kept in the audit path, not in metrics labels.

## 5. Identity mapping

```
account_id  --(provider)-->  authenticated account
     |
     +-- persisted link in ServerSave --> per-save PlayerId (D-033)
     |
     +-- display_name (label, unique per save, changeable by its account)
```

- `AccountId` is global to the deployment; `PlayerId` is per save. The link is an optional additive `ServerSave` field, so a world that never enables accounts stays byte-identical (same rule as D-033/D-034).
- On first authenticated join, the server either finds the existing `account_id -> PlayerId` link or creates a new `PlayerId` and records the link. A name alone never creates or claims a link.
- Reconnect with a valid token resolves the same `PlayerId` even if the display name changed. The name change is audited; settlement ownership and permissions (D-033) stay with the `PlayerId`.
- A different account that asks for an already-linked display name is rejected; it cannot take over the name or the id. An Admin rename may move a label, never the link.
- If the account store is unavailable, the server refuses authenticated joins. It does not fall back to name-keyed identity.

> [!note] Relation to D-033
> D-033 already gives the server a stable `PlayerId` per case-insensitive display name and persists it. This proposal adds the missing owner above that id. It does not change settlement commands, permission bits, or save checksums.

## 6. Handshake order

**Choice: negotiate version and content first, then authenticate, then issue a session.** This keeps the existing fail-closed order and spends expensive verification only on clients that could actually join.

| Step | Frame (proposed unless marked existing) | Server behavior |
|---|---|---|
| 1 | TCP + TLS | Validate certificate/key config; reject plaintext off loopback with `tls.required`; handshake failure closes with `tls.handshake_failed` |
| 2 | `hello { protocol_version, player_name, content_hash }` — **existing shape** | Validate version and the `ServerWorld.content_hash` pin before registering a player. A mismatch is rejected without auth work. With auth enabled, a valid hello returns `auth.required` instead of `welcome`; it issues no token |
| 3 | `auth_begin { account_id, method }` — additive | Look up the account, apply the per-IP/per-account budget; return `auth_challenge { server_nonce }` or a uniform `auth.invalid` |
| 4 | `auth_proof { client_nonce, proof }` — additive | Verify the password/ticket over the TLS channel; bind the transcript to both nonces and the TLS exporter; on success issue `welcome { session_id, session_token, account_id, player_id, tick, protocol_version, resumed:false }` |
| 5 | `resume { session_id, last_tick }` — **existing frame, token now required** | Present the token in the resume credential field; check account, server id, expiry, generation, ban, and window; rotate the token and return a resumed `welcome` |
| 6 | Normal commands | Existing executor, roles, and per-session token bucket unchanged |

**Why negotiation before auth:**

- It preserves the existing `--content-hash` behavior (#331): a mismatched client is rejected before any player or session state is created.
- Version/content data is not secret; the server pin is already observable by any peer that can reach the port, and the protocol version is advertised in every hello.
- It protects the auth budget: a wrong-version or wrong-content client never reaches password verification.
- It keeps the security boundary where it belongs: no `PlayerId`, session token, role, or world state exists until auth succeeds.

The cost is that an unauthenticated scanner learns the protocol version and content hash. If an operator considers that unacceptable, an `auth_first` config can require authentication before content negotiation; it is not the default because it breaks the existing fail-closed placement/content flow and the loopback goldens.

## 7. Failure codes

Stable, bounded strings; no account detail and no token detail in the text.

| Code | When | Notes |
|---|---|---|
| `auth.required` | A valid hello on an auth-enabled server, or a command before auth | Not an error for a well-behaved client; it is the transition to `auth_begin` |
| `auth.invalid` | Unknown account, wrong password/ticket, bad proof | Uniform for unknown account and wrong secret; no enumeration. Channel-binding mismatch is reserved for when AUTH-03/Q-131 enables binding |
| `auth.expired` | The session token's absolute expiry passed | The client must authenticate again; resume cannot extend expiry |
| `auth.banned` | The account is on the ban list | Returned at connect and at resume; the connection closes |
| `auth.rate_limited` | Per-name cooldown or pre-auth connection cap | The message says to retry later; there is no numeric retry-after field yet. Counted, not audited per attempt beyond a sampled entry |
| `tls.required` | Plaintext on a non-loopback bind, or a client that skipped TLS | The listener may also close without a frame; the code exists for the loopback/proxy edge |
| `tls.handshake_failed` | Certificate mismatch, unsupported version, bad SNI/ALPN | Never includes key material or the peer certificate body |
| `resume.revoked` | Old token generation, logout/kick, ban-revoked family, or server restart | The client must authenticate again; the family is dead |
| `server.identity_mismatch` | Token `server_id` differs from this instance | Prevents cross-server replay after a save or config move |

Ban management adds these codes, all stable:

| Code | When | Notes |
|---|---|---|
| `ban.file_required` | A served `ban`/`unban`/`ban_ip`/`unban_ip`/`list_bans` on a server without `--bans` | Nothing is written |
| `ban.reason_invalid` | A served ban reason is empty or over 200 characters | The list is untouched |
| `ban.ip_invalid` | A served or offline IP ban address is not an IPv4/IPv6 literal after trimming | The list is untouched |
| `ban.duration_invalid` | A served `ban_ip` duration is not `30m`, `24h`, `7d`, or `never` | The list is untouched |

Existing codes (`hello.*`, `content_hash.*`, `role.forbidden`, `rate_limited`, `resume.*`) are unchanged. New codes are additive and frozen only when D-041 is accepted.

## 8. Non-goals

- **Public server browser or matchmaking.** Discovery, NAT punch-through, and listing services are separate products.
- **Steam Workshop authentication or entitlement checks.** Steam identity may arrive as an `AccountProvider`; Workshop auth does not.
- **Account recovery, password reset email, MFA, or parental controls.** An operator resets a local account out of band.
- **OAuth providers at launch.** No Discord/Google/Epic login in v1.
- **End-to-end encryption of game state beyond TLS.** The server is authoritative and must read every command; there is no client-to-client secrecy layer.
- **Anti-cheat, kernel attestation, and DDoS scrubbing.** Out of scope for a self-hosted co-op game.
- **A second identity system in the client UI.** The existing name field stays a label; account login is the gate.
- **Changing protocol v1 frames or the loopback transcripts.** All auth commands are additive.

## 9. Security and operations

**Secret storage**

- TLS private keys, the local account file, and the ban file are files with mode `0600`, referenced by path, never embedded in the save, a mod, or a blueprint. On Unix each is stat'ed before it is read and any group/other permission bit is rejected (`tls.key_insecure`, `account.file_insecure`, `ban.file_insecure`); the check is skipped only on platforms without Unix mode bits.
- The account file stores Argon2id hashes with per-account salts; no plaintext or reversible password material.
- The server refuses to start with TLS enabled if the certificate, key, or trust configuration is missing or unreadable. It never generates a self-signed certificate silently.
- Tokens exist in memory as hashes plus claims; only the hash is persisted if resume ever becomes restart-persistent (it is not in v1).
- No secret is printed by `--help`, config dumps, audit, metrics, or crash messages.

**Certificate rotation**

- Reload the certificate/key on `SIGHUP` (or an Admin command) without dropping established TLS sessions; new handshakes use the new pair.
- Keep the old certificate valid for an overlap window; publish expiry and remaining-days metrics.
- ACME is a later integration; for v1, operators rotate files and reload.
- A failed reload keeps the old pair and logs an error; it never stops serving with a broken certificate.

**Logs**

- Structured fields, stable codes, and an explicit redaction list: token, password, ticket, private key, authorization header.
- General logs may include a truncated remote address; full addresses live in the audit path with a retention setting.
- Failed auth logs the code and the account id, never the attempted password or the token.

**Metrics**

- Counters: `auth_ok`, `auth_fail`, `resume_rotated`, `resume_reuse_detected`, `banned_attempt`, and `rate_limited`. The shipped `server_status` object is unlabeled; per-code (`auth_fail{code}`) and per-scope (`rate_limited{scope}`) labels remain a future metrics-backend refinement, not part of the current wire object.
- `auth_fail` counts failed credential verifications, including banned passwords; a banned password attempt also increments `banned_attempt`. `resume_reuse_detected` counts any reuse of a revoked or superseded token family (stale generation, logout, kick, or ban), not only stale-generation reuse. `banned_attempt` also counts a banned resume or live-session eviction.
- The shipped `server_status` carries `auth` (or `null` with no account store) with `auth_ok`, `auth_fail`, `resume_rotated`, `resume_reuse_detected`, `banned_attempt`, and `rate_limited`. The pre-auth connection cap can reject before a world exists, so those rejections are not in this per-world object; `ListenReport.tls_handshake_failures` reports TLS failures.
- Gauges: active authenticated sessions, pending pre-auth connections, certificate expiry seconds.
- No account ids, player names, or IP addresses as metric labels (high cardinality and privacy).

**Graceful shutdown**

- Stop accepting new connections, close the listener, send a best-effort close frame, finish in-flight commands, write the atomic save, then exit.
- Ephemeral session tokens are dropped. Because resume is process-local, a restart invalidates every token and requires authentication; that is current behavior, not a regression.
- A shutdown marker in the audit log records the reason (signal, Admin, fatal error).

**Clock skew**

- Expiry, `issued_at`, and ban windows use the server clock only.
- Auth transcripts carry both nonces and an optional client timestamp; the server tolerates ±5 minutes of client skew for display/diagnostics and rejects a transcript older than the handshake deadline.
- A skew warning metric and a startup check (NTP/offset) help operators; a client clock never extends a token.

## 10. Test plan

Unit and integration tests are deterministic; no test opens a real remote socket.

| Level | Cases |
|---|---|
| Unit — tokens | Claims encode/decode; absolute expiry at the boundary; wrong `server_id`; generation increment; family revocation on reuse; hash-at-rest round trip; no plaintext token in `Debug` output |
| Unit — accounts | Argon2id verify; unknown account and wrong password return the same `auth.invalid`; disabled account; namespace parsing (`local:`/`steam:`); account-file validation errors |
| Unit — bans | Active/expired ban; ban on connect; ban on resume; unban; ban revokes live family; IP list is separate from account list; duration parsing; one-page ordering (identity first, then IP) and truncation; IPv4-mapped normalization; `created_by` validation/persistence/legacy compatibility and additive `list_bans` exposure |
| Served bans (`crates/server/tests/served_ban_ip_listen.rs`) | Admin `ban_ip` persists a normalized, expiring record; live victim evicted; reconnect refused; `list_bans` shows both halves; `unban_ip` restores the join; non-admin denied before address validation; malformed address leaves no file (`SERVED_BANS status=ok …`) |
| Unit — limits | Per-name cooldown and escalation; known/unknown names return the same threshold code; authentication deadline; per-IP/global pre-auth cap and release; canonical IPv4-mapped address |
| TLS integration | Handshake with a test CA (`rcgen`); wrong hostname; expired certificate; untrusted chain; TLS 1.1 rejected; plaintext off loopback rejected with `tls.required` |
| Resume | Rotation issues a new token; old token reuse revokes the family (`resume.revoked`); expired token (`auth.expired`); `last_tick` gap forces resync; restart invalidates resume |
| Replay | Replayed `auth_proof` with a stale nonce fails; captured frame replayed after rotation fails. The token-copied-to-a-second-connection channel-binding case is deferred with AUTH-03/Q-131 and has no listener-level test yet. |
| Identity | Same account reconnects to the same `PlayerId`; different account cannot claim the name; name change keeps the id; account link survives save/load; base-only save stays byte-identical |
| Malformed frames | Oversized length, truncated body, invalid JSON/UTF-8, unknown auth method, auth frame before hello, hello after auth — all close or reject with a bounded code and no panic |
| Load | 64 concurrent authenticated connections on loopback/TLS with a fixed script: authenticate sockets as they open so only a handful are pre-auth at once (the cap counts unauthenticated sockets), and assert no unbounded memory, handshake p95 within budget, per-session state isolated |
| Determinism | Fake clock, in-memory account store, and an injected transport for every unit test; no wall-clock sleeps and no external network. Loopback listener tests are allowed and deterministic |

Existing pins must stay green: protocol v1 loopback goldens (`SERVER_PROTOCOL`, `SERVER_AUTHORITY`, `SERVER_ROLES`, `SERVER_RESUME`), the interest/vote/placement smokes, and `ServerWorld.content_hash` behavior. The auth path is exercised by new tests plus one loopback TLS harness, not by changing the old transcripts.

## 11. Existing pins and compatibility

| Pin | Status under this proposal |
|---|---|
| Protocol v1 framing and validation | Unchanged. Auth frames are additive and only active when auth is configured |
| Loopback smokes and `--loopback-smoke` / `--resume-smoke` | Unchanged; they remain plaintext loopback and keep their checksums |
| `ServerWorld.content_hash` hello pin (#331) | Unchanged and still fail-closed before player registration |
| `resume` token semantics | Changed only in auth-enabled mode: the token becomes a credential and rotates. Loopback mode keeps the current handle |
| D-004 (authoritative server) | Unchanged; auth decides who may connect, not what the server accepts |
| D-021 (time control) | Unchanged; role checks and votes keep their current model |
| D-032 (server placement) | Unchanged; an authenticated `PlayerId` feeds the existing role and settlement checks |
| D-033 (settlement ownership) | Unchanged; the account link sits above the persisted `PlayerId` |
| D-034/D-035 (content identity) | Unchanged; negotiation stays before auth and preserves fail-closed load/join |
| D-040 (journal) | Unchanged; auth and ban events are audit entries, not journal command entries |

> [!important] No protocol shape changes here
> This doc does not add fields to `hello`, `welcome`, `resume`, or any world command. `auth_begin`/`auth_proof`/`auth_challenge`, the failure codes, and the token-in-resume credential are proposals for a later versioned change. Until D-041 is accepted and that change is specified, the frozen v1 shapes and checksums remain the contract.

## 12. Open questions

| ID | Question | Current recommendation |
|---|---|---|
| Q-125 | Which account provider ships at launch, and is a local account file enough? | Ship the local account file with Argon2id; treat Steam as the first later provider; no OAuth at launch |
| Q-126 | What are the token lifetime and renewal rules, and does TLS terminate in the process or at a proxy? | 24 h absolute token, rotation on every resume, reuse revokes the family; rustls in-process by default, proxy termination only with an explicit trusted-proxy config and documented channel-binding caveat |
| — (unfiled) | Is a ban scoped to one server or to an account across servers? | Server-local v1; a shared ban list needs an operator service and is not launch scope. File a Q when a second server deployment exists |
| — (unfiled) | Is plaintext allowed on a LAN, not just loopback? | No by default. An explicit `--allow-plaintext-lan` dev flag may exist, but it must warn and must never be reachable from the default config. File a Q if a LAN-only deployment ships |

The two unfiled items will take the next Q IDs if they remain open when D-041 is reviewed; they are listed here so the gap is visible rather than silently answered.

## 13. Review trigger

Accept D-041 before the first non-loopback listener, account file, or token issuer lands. Revisit when Q-125/Q-126 are answered, when a TLS-terminating proxy or shared ban list is proposed, when the protocol version changes, or when a deployment needs restart-persistent resume. If the contract cannot be implemented without changing a frozen v1 frame, stop and write a protocol-version ADR instead of extending this proposal.


## Implemented modules (2026-12-01)

`crates/server/src/tls.rs` provides the transport foundation: PEM certificate/file loading with stable codes (`tls.cert_missing`, `tls.key_missing`, `tls.cert_invalid`, `tls.key_invalid`, `tls.key_mismatch`, `tls.handshake_failed`, `tls.required`), ALPN `townsmith/1`, a TLS 1.2 floor with TLS 1.3, a 10 s handshake deadline, and a `TlsStream` that delegates protocol v1 framing to `protocol::{read_frame, read_json_frame, write_json_frame}` (partial frames across TLS records are safe). `require_tls` is the guard a future listener uses to reject plaintext when TLS is required. Tests cover missing/unreadable paths, invalid PEM, a mismatched key, and an rcgen loopback handshake with JSON frame round trips. The listener now accepts optional `--tls-cert`/`--tls-key` (both or neither), requires TLS for non-loopback binds, prints `SERVER_TLS status=ok alpn=townsmith/1` before `SERVER_LISTEN`, and serves TLS sessions through the same frame/apply/deliver path as plaintext. A failed handshake closes only that connection, increments the handshake-failure counter, and leaves tick/checksum unchanged. Listener-level TLS integration tests and auth-join account verification remain follow-ups.

`crates/server/src/auth/accounts.rs` provides the local operator account file (argon2id, 0600, duplicate-id/name rejection) and `token.rs` provides 32-byte CSPRNG session tokens with BLAKE3 hashes at rest, 24 h absolute expiry, generation rotation, stale-generation family revocation, and injected-clock tests. Listener/TLS wiring remains a follow-up.

### Additive move command (2026-12-28)

`move_building { placement_id, x, z, rotation }` is an additive protocol-v1 command (docs/101 B-134). It does not change `hello`, `welcome`, `resume`, `auth_join`, `PROTOCOL_VERSION`, or any frozen v1 frame; it is authorized by the existing per-session role matrix (Mayor; `role.forbidden` otherwise, including Viewer), consumes the same per-session token bucket, and is audited as `move_building` on the existing 256-entry ring. Ban/eviction checks run before it like every non-exit command, and the listener journals it through the same decoded-command path. The transport-only session rejects it with `MOVE_UNAVAILABLE` without mutation. The move applies the existing placement rules, refuses an open/incomplete construction site with `MOVE_NOT_COMPLETED` before policy or mutation (completed sites, no-site placements, and exact no-op stay accepted), charges nothing, and returns the additive `move_building_result` message; the full command contract is in [[05 - Multiplayer]]. The Godot multiplayer client sends it through the opt-in `--move-id` path and the scripted `--place-ui` move tokens.


## Account CLI (2026-11-30)

`--accounts PATH` validates the local account file before bind and prints `SERVER_ACCOUNTS accounts=N status=ok`; `--account-add NAME` provisions a deterministic `local:<hash>` account using `TOWNSMITH_ACCOUNT_PASSWORD` and exits without serving. No TLS or join handshake is wired yet.

### Auth-join frame (2026-12-01)

`auth_join { account, credential }` is a Viewer-class pre-auth command and `auth_joined { account_id, player_id, session_token, expires_at }` is its response. The client cannot supply a role; an extra `role` field is `command.invalid_fields`. Account names are bounded to 71 characters and credentials to 1,024 bytes; empty, control-character, or oversize values are `auth.invalid`, and the credential is never echoed. The transport-only session and the authoritative executor currently reject the command with `auth.required`; account verification, role resolution, and token issuance are the next wiring slice.


### Account roles (2026-12-01)

Each account file record may carry an optional lowercase `role` of `viewer`, `mayor`, or `admin`; omitted means `mayor`. Roles are operator data, never client input: an `auth_join` frame has no role field and an extra field is `command.invalid_fields`. Unknown, uppercase, padded, or non-string roles fail the whole load with `account.role_invalid`. `--accounts` prints `SERVER_ACCOUNTS accounts=N roles=viewer:a mayor:b admin:c status=ok` before bind; `--account-add` provisions the default `mayor` role unless an explicit `--role viewer|mayor|admin` is supplied (see the offline account management CLI below).


### Account verification and join (2026-12-02)

With an account store enabled, `auth_join { account, credential }` verifies Argon2id with uniform `auth.invalid` for unknown accounts and bad passwords, maps the operator role to the client role, resolves or registers the stable player id from the display name, and issues a 24 h token. The reply is `auth_joined { account_id, player_id, session_token, expires_at }`; the client never supplies a role or player id. Without an account store the command remains `auth.required`. Rejections leave hello/player/role/online and the checksum untouched. An accepted join records an `auth_join` audit entry with code `auth.joined` on the session ring, so `audit_log { tag: "auth_join" }` shows successful joins; a failed join has no session audit ring. Ban rejections are operator-file state and are not audited on a client ring.



### Offline account management CLI (2026-12-20)

The operator account file can be inspected and maintained offline without starting a listener or loading a world. All three modes require `--accounts PATH`, accept optional `--json` (before or after other flags), reject `--flag=VALUE` spellings, unknown flags, duplicate modes, and dangling values before reading the file, load/validate the file with the same 0600, strict JSON, Argon2id-hash, duplicate-id/name, and role rules as startup, and print the marker for the requested mode with exit 2 on any error. None of them emits a password hash, salt, token, or other secret material.

- `--account-list --accounts PATH [--json]` is read-only. It prints one `ACCOUNT account_id=<id> name="<name>" role=<role>` line per record in stable account-id order, then `SERVER_ACCOUNT_LIST status=ok accounts=N roles=viewer:A mayor:B admin:C path=PATH`. JSON is `{status, path, count, accounts:[{account_id, name, role}]}` in the same order.
- `--account-remove NAME --accounts PATH [--json]` removes one record by logical display name (trimmed, validated, case-insensitive unique match). Missing (`account.not_found`) or ambiguous (`account.ambiguous`) names fail without writing; success preserves every other record and hash and atomically rewrites the file at mode `0600` through a sibling `.tmp` + rename. Text prints `SERVER_ACCOUNT_REMOVE status=ok account_id=… name="…" accounts=N path=PATH`; JSON is `{status, account_id, name, accounts, path}`. The last account may be removed (`accounts=0`).
- `--account-set-role NAME ROLE --accounts PATH [--json]` parses ROLE strictly as `viewer`, `mayor`, or `admin` and resolves NAME like remove. A real change updates only that record's role and writes atomically at `0600`; setting the current role is an explicit `changed=0` no-op that leaves the file byte-identical. Text prints `SERVER_ACCOUNT_ROLE status=ok account_id=… name="…" role=… previous=… changed=<0|1> accounts=N path=PATH`; JSON is `{status, account_id, name, role, previous, changed, accounts, path}`.

`--account-add NAME --accounts PATH [--role viewer|mayor|admin] [--json]` provisions one deterministic `local:<hash>` account at mode `0600` from `TOWNSMITH_ACCOUNT_PASSWORD` (or `--account-password-env VAR`), prints `SERVER_ACCOUNT_ADD account_id=local:… name=<name> accounts=N status=ok path=PATH`, and exits without serving. Omitting `--role` keeps the legacy default `mayor`; explicit `--role mayor` writes the same role-omitted record (serialized JSON without a `role` field) as the default, while `viewer` and `admin` persist in that record as lowercase `"role"` values that `--account-list`, `--account-set-role`, and the `--accounts` startup role counts observe. With `--json` (in any flag position), success replaces the text marker with one deterministic compact single-line object in stable key order: `{"status":"ok","account_id":"local:…","name":"…","role":"viewer|mayor|admin","accounts":N,"path":"…"}`, where `role` is the logical role (`mayor` even when the record omits the default `role` field); no password, hash, salt, or other secret material is emitted. Within `--account-add` mode, `--role` and `--accounts PATH` are accepted only there; serving's existing `--role ROLE` option is unchanged when `--account-add` is absent, and `--json` belongs only to the mode that typed it. All add options are parsed strictly before the password variable is read or the account file is touched: unknown/uppercase/padded roles exit 2 with `account.role_invalid`, while `--role=VALUE`, `--json=VALUE`, a duplicate `--json`, a missing or duplicate `--role` within `--account-add` mode, unknown or duplicate add flags, `--accounts=PATH`, and dangling values exit 2 with `account.argument_invalid`; missing `--accounts` is `account.path_required` and a missing/empty password variable is `account.password_missing`. Every failure prints `SERVER_ACCOUNT_ADD status=error code=… error=…`, exits 2, and leaves an existing store byte-identical (or creates nothing when absent). When `--json` was validly requested, a failure also prints one bounded stdout error object `{"status":"error","code":"…","error":"…"}` (error text capped at 512 characters, JSON-escaped); `--json=VALUE` is rejected without an error object because the presence flag was not validly requested.

These modes run before `--account-add`, smokes, save loads, and any listener bind. A server already running keeps its in-memory account store, so an offline edit is observed only after restart. Integration coverage in `crates/server/tests/account_cli.rs` drives the real binary for deterministic ordering, hash-free/secret-free output, strict argument parsing, atomic/0600 preservation, invalid/corrupt/duplicate/insecure file fail-closed behavior, and no-listener execution.

### Hello gating and token resume (2026-12-02)

An auth-enabled server (`--accounts PATH`) rejects plain `hello` with
`auth.required`; a client must send `auth_join` first. The flag also prints
`SERVER_AUTH status=ok accounts=<n>` after the store loads, and the listener
refreshes the injected auth clock from the wall clock before each command, so a
24 h token expires in production without making unit tests time-dependent.

`resume { session_id, last_tick }` carries the token issued by `auth_joined`.
Under auth the server validates it, rotates it to generation + 1 with the same
absolute expiry, and returns the rotated token in `welcome.session_token`; the
presented token is then stale. Presenting a stale generation revokes the whole
family (`resume.revoked`), including the token issued a moment earlier. Unknown
tokens, expired tokens (`auth.expired`), disabled accounts, and a `last_tick`
ahead of the authority are rejected without changing the session. Non-auth
servers keep the seed-derived resume handle.

### Client authentication probe (2026-12-02)

`godot/mp_client.gd` accepts `--auth ACCOUNT:PASSWORD`. On a server started with
`--accounts PATH` it first sends a plain `hello` and requires the
`auth.required` reject, then sends `auth_join { account, credential }` and
requires `auth_joined` with a `local:` account id, `player_id >= 1`, a non-empty
token, and a future `expires_at`. With `--reconnect`, `resume` carries that
token; the resumed `welcome` must return a different token
(`resume_token_not_rotated` otherwise). A third connection replays the first
token and must be refused with `resume.revoked`. The client never prints the
password or the tokens; the reconnect marker reports `token=redacted` and the
final marker is:

```text
MP_CLIENT_AUTH status=ok account_id=local:<32 hex> player_id=<n> \
  token_rotated=true auth_required=true old_token=revoked frames_sent=9 frames_received=10
```

`scripts/smoke_mp_auth_client.sh` provisions one account with
`--account-add` and `TOWNSMITH_ACCOUNT_PASSWORD`, starts
`townsmith-server --listen … --sessions 3 --accounts <file>`, asserts the
`SERVER_ACCOUNTS`/`SERVER_AUTH` markers, and requires two identical runs. It
keeps the account file on a chmod-honoring temp filesystem because the store
must be `0600`. The non-auth `scripts/smoke_mp_client.sh` path is unchanged.


### TLS authenticated client (2026-12-02)

`godot/mp_client.gd --tls --ca <cert.pem> [--server-name localhost]` runs the full `--auth ACCOUNT:PASSWORD --reconnect` probe from the section above over the pinned-CA TLS listener instead of plain loopback. The phase machine, resume rotation, revocation replay, and the `MP_CLIENT_AUTH` line are unchanged; the transport is a `StreamPeerTCP` upgraded to `StreamPeerTLS` with `TLSOptions.client(ca, server_name)`, and the client drains before polling so the final frame survives the mbedTLS close. A missing `--ca` fails before the socket opens.

TLS mode adds exactly one line after the auth marker:

```text
MP_CLIENT_TLS_AUTH status=ok handshake=ok account_id=local:<32 hex> player_id=<n> \
  token_rotated=true old_token=revoked frames_sent=9 frames_received=8
```

The TLS frame count is one lower than plain (9/8 versus 9/10) because mbedTLS consumes the server's final `goodbye` behind `close_notify`; the client completes only when every command except the final disconnect has its response. The plain path and its `frames_sent=9 frames_received=10` pin are unchanged.

`scripts/smoke_mp_auth_tls.sh` mints a dev pair with `scripts/gen_dev_tls.sh`, provisions one account with `--account-add` and `TOWNSMITH_ACCOUNT_PASSWORD`, starts `townsmith-server --listen <port> --sessions 3 --accounts <path> --tls-cert ... --tls-key ...`, runs the client twice, requires one `MP_CLIENT_TLS_AUTH` per run, and diffs the markers before printing `MP_CLIENT_TLS_AUTH_SMOKE status=ok runs=2 accounts=1 token_rotated=true old_token=revoked`. The plain `scripts/smoke_mp_auth_client.sh` remains the regression check for the non-TLS path.

### TLS client probe (2026-12-02)

`godot/mp_tls_client.tscn` (+ `mp_tls_client.gd`) is a standalone pinned-CA probe for the rustls listener. It opens TCP to `127.0.0.1`, loads the supplied CA with `X509Certificate.load`, wraps the stream in `StreamPeerTLS` with `TLSOptions.client(cert, server_name)`, sends `hello` and one `ping`, and prints one line:

```text
MP_TLS_CLIENT status=ok handshake=ok hello=ok ping=ok closed=1 frames_sent=3 frames_received=2 server_name=localhost
```

`--expect-fail handshake` with a different self-signed CA must print `MP_TLS_CLIENT status=ok handshake=fail reason=certificate_rejected` (or `reason=handshake_closed`), proving the pin is enforced rather than falling back to the platform store. Any failure before the handshake completes (`tcp_error`, `tcp_lost`, `ca_load_*`, `tls_start_*`) or a `handshake_timeout` prints `status=fail handshake=fail reason=...` and exits non-zero, because it proves neither a certificate refusal nor that pinning was exercised. The probe finishes as soon as the pong arrives: mbedTLS can discard the server's `goodbye` behind `close_notify`, so waiting for it would test the TLS close path instead of the handshake. `scripts/smoke_mp_tls_client.sh` generates two ECDSA P-256 dev certificates, starts `townsmith-server --tls-cert ... --tls-key ...`, requires each marker exactly once, repeats the positive case, rejects a closed port, and prints `MP_TLS_CLIENT_SMOKE status=ok positive=1 negative=1`.


## Logout (2026-12-03)

`logout` ends an authenticated session. The server revokes the whole token family (every generation, including the current one), clears hello/player/player id, removes the player from the online roster, records an `auth_logout` audit entry with code `auth.logout`, and replies `goodbye`; the listener then closes the connection. No reconnect window opens, so a later `resume` with any token from that family is rejected with `resume.revoked` rather than restored. A pre-hello `logout` is rejected with `auth.required` and mutates nothing. The command is exempt from the token bucket, like `disconnect`, so a client can always end its session.

The family pointer is per connection and travels with the parked session state, so switching connections cannot revoke another player's family. `crates/server/tests/auth_logout_listen.rs` proves join → logout → goodbye → `resume.revoked` over one listener and repeats the scenario deterministically.

## Kick (2026-12-03)

An Admin disconnects one player with `kick { player_id, reason? }`. The listener intercepts the command before the world evaluator, so it never advances the tick, changes the world checksum, or appends a journal entry. A pre-hello caller is rejected with `auth.required`; a non-Admin caller is rejected with `role.forbidden`; an id with no live session is rejected with `auth.player_unknown`.

On success the server revokes every generation of the target's token family, clears its hello/player/player-id/auth-family, removes it from the online roster, drops any resume window, and closes every live connection for that player. Each target connection receives `kicked { reason }` and the issuing Admin receives `kick_report { player_id, disconnected, reason }`. Because the family is revoked, replaying any token from that session is rejected with `resume.revoked`; the player must authenticate again. The kick is recorded on the Admin's audit ring with tag `auth_kick` and code `auth.kicked`, which counts as an accepted command for `audit_log` filtering. A kicked player cannot be resumed, and no ban record is written — bans remain separate D-041 work. `crates/server/tests/auth_kick_listen.rs` covers the role gate, unknown id, disconnect, token replay, and audit entry, and repeats the scenario deterministically.

## Bans (2026-12-03)

An operator ban file (`--bans PATH`) is process configuration keyed by namespaced `account_id`, never by display name. The JSON is `{"format_version":1,"bans":[{"account_id":"local:...","reason":"...","created_at":0,"expires_at":0,"created_by":"local:..."}],"ip_bans":{"203.0.113.7":{"reason":"...","created_at_unix":0,"expires_at_unix":0,"created_by":"local:..."}}}` (`expires_at`/`expires_at_unix` optional and omitted when permanent; `created_by` optional and omitted when absent; `ip_bans` optional and omitted when empty). Unknown fields, duplicate ids/addresses, non-namespaced ids, invalid IP literals, empty or over-200-character reasons, and empty/invalid/over-128-character `created_by` values are rejected. `created_by` is trimmed and limited to printable ASCII without whitespace; served `ban`/`ban_ip` record the authenticated admin account id (or `admin` fallback), while the offline CLI records `cli`; a client-supplied `created_by` field is ignored. IPv4-mapped IPv6 (`::ffff:1.2.3.4`) and surrounding whitespace normalize to the IPv4 key. The file is written atomically (`.tmp` + rename) with mode `0600` on Unix, and `--bans` requires `--accounts`. On load the server stats the file first and rejects any group/other permission bit with `ban.file_insecure`, the same policy as the account file. Startup prints `SERVER_BANS status=ok bans=N`.

`--ban-add ACCOUNT_ID --bans PATH [--reason TEXT] [--for 30m|24h|7d|never] [--json]` inserts one identity ban (with `created_by="cli"`) and exits without listening, printing `SERVER_BAN_ADD status=ok account=... bans=N`; `--ban-reason` and `--ban-minutes` remain as legacy spellings, and each pair is mutually exclusive. `--ban-ip ADDR --bans PATH [--reason TEXT] [--for ...] [--json]` inserts one normalized IP ban (also `created_by="cli"`) and prints `SERVER_BAN_IP status=ok ip=... expires=... ip_bans=N`. `--ban-list [PATH]` validates and lists both kinds with `expires=<unix|never>` and `created_by=<actor>` when present without a listener, and `--ban-list [PATH] --json` (or `--ban-list --bans PATH --json`) prints one deterministic stable-key object instead (see [[104 - Dedicated Server Runbook#5b. Moderation commands]]), `--ban-remove ACCOUNT_ID` deletes one identity ban, and `--ban-remove-ip ADDR` deletes one IP ban (an absent record is a `removed=0` no-op). All need no `--accounts`; a live server keeps its in-memory list, so an out-of-band edit needs a restart unless you use the served path. Served Admin `ban` accepts `duration_minutes` (1–525600); `ban_ip` accepts the shared `30m|24h|7d|never` duration string with an optional reason, normalizes the address, persists first, and answers `ip_ban_report`; `unban_ip` removes it; and Admin `list_bans` returns one bounded page of both kinds (each record carrying its optional `created_by` actor id) after pruning expired entries.

`--ban-list [PATH] [--json]` keeps the existing text lines and exit codes unchanged; `--json` replaces them with one line: `{"status":"ok","file":"PATH","missing":false,"counts":{"identity":N,"ip_exact":N,"ip_cidr":N},"identity_bans":[…],"ip_bans":[…]}`. Identity records expose `account_id`, `reason`, `created_at`, `expires_at` (`null` when permanent), and optional `created_by` (omitted when absent); IP records add `kind` (`ip` or `cidr`), normalized `address`, `reason`, `created_at`, `expires_at`, and optional `created_by`. `identity_bans` follows ascending account id and `ip_bans` follows the text list's canonical-network order; expired records are pruned identically, and no secret is exposed. A missing file yields `"missing":true` with zero counts and empty arrays, creates nothing, and exits 0. `--ban-list=PATH`, `--bans=PATH`, `--json=VALUE`, duplicate flags, combined `--ban-list PATH --bans PATH`, and unknown arguments exit 2 with `account.argument_invalid`; corrupt/insecure files exit 2 with the existing `SERVER_BANS status=error` stderr marker and, with `--json`, a bounded one-object stdout error `{"status":"error","code":"…","error":"…"}`.

`--ban-add`, `--ban-remove`, `--ban-ip`, and `--ban-remove-ip` accept optional `--json` in any flag position; it replaces the text marker with one deterministic compact line and exits 0 on success: `--ban-add` `{"status":"ok","account_id":"local:…","expires_at":null|UNIX,"bans":N,"path":"…"}`, `--ban-remove` `{"status":"ok","account_id":"local:…","removed":true|false,"bans":N,"path":"…"}`, `--ban-ip` `{"status":"ok","kind":"ip"|"cidr","address":"…","expires_at":null|UNIX,"ip_bans":N,"path":"…"}`, and `--ban-remove-ip` `{"status":"ok","kind":"ip"|"cidr","address":"…","removed":true|false,"ip_bans":N,"path":"…"}`. `expires_at` is `null` for permanent bans; IP `kind`/normalized `address` match the ban-list naming; absent removals are `removed:false` no-ops that never rewrite the file, and a missing file is never created. Argument handling is strict (rejects `--ban-*=VALUE`, `--bans=VALUE`, `--json=VALUE`, duplicate/combined mode flags, duplicate option flags, unknown flags, and missing values) and exits 2 with the command's `SERVER_BAN_* status=error code=…` stderr marker; when `--json` was requested, any usage, validation, corrupt/insecure-file, duplicate, or write error also emits one bounded stdout object `{"status":"error","code":"…","error":"…"}` (512-character cap, JSON-escaped). No hash, password, secret, or `created_by` actor is emitted; full schemas and error rules are in [[104 - Dedicated Server Runbook#5b. Moderation commands]].

Expired records no longer reject a join even before pruning; they are dropped when a list is loaded with the injected server clock and pruned again before every write. A legacy file without expiry, `ip_bans`, or `created_by` re-saves byte-identically. IP bans are checked before any credential work on `auth_join` and `resume`, and a live session from a banned address is evicted on its next non-exit command. Both kinds are served: `ban`/`unban` manage identity records, `ban_ip`/`unban_ip` manage normalized address records through the same atomic sidecar, and `list_bans` reports a bounded page of both. `crates/server/tests/served_ban_ip_listen.rs` and `scripts/smoke_served_bans.sh` pin the served IP path end to end.

A ban is checked in three places. `auth_join` verifies the password first and only then rejects a banned account with `auth.banned`, so an attacker without the credential cannot distinguish a banned account from an unknown one. An IP ban is checked before the credential instead, because the peer address is not a secret. Installing a ban revokes every live token family for the account, so a later `resume` of an old token (or of a superseded generation) is rejected with `resume.revoked`; lifting the ban does not resurrect the token, and the player must authenticate again. A live session whose account is in the ban list is evicted on its next non-exit command: that command is rejected with `auth.banned`, the rejection is audited, and the listener closes the socket after writing it. `logout` and `disconnect` still run so the session releases its blueprint locks and online roster entry. Admin `kick` remains separate and immediate: it revokes the session family and closes the target's sockets. A banned account never receives a new token. Ban checks are process state; they are not saved, journaled, or included in the world checksum. `crates/server/tests/auth_ban_listen.rs` covers join, resume, and live eviction, and the ban-file unit tests cover format, duplicate, and mode validation.

## Per-IP failed-attempt budget (2026-12-31)

D-054 accepts a process-local, deterministic per-IP failed-handshake/auth
attempt budget on top of the existing pre-auth concurrency caps and per-name
cooldown. The listener canonicalizes the peer IP (IPv4-mapped IPv6 collapses to
IPv4), keeps at most 4,096 tracking entries, and allows 10 failures per 60 s
sliding window. An entry is charged on a failed TLS handshake, a rejected
pre-auth `hello` handshake, a rejected `auth_join`/`resume`, or expiry of the
pre-auth deadline; successful authentication, the normal `auth.required`
transition, `not_hello` probes, and already-authenticated sessions are not
charged. When exhausted, new connections are refused at accept and held
pre-auth frames receive a closed `auth.rate_limited` step without reaching the
world. Expired entries are pruned on lookup and at capacity; active blocked
entries are retained while unblocked entries may be evicted. The budget is
session/process-local and never enters a save, checksum, heartbeat format, or
protocol transcript.

Unit tests in `crates/server/src/listen.rs` cover refusal, window recovery, IP
isolation, canonicalization, bounded cleanup, non-charging transitions and
shared pre-auth ordering; `crates/server/tests/ip_attempt_budget_listen.rs`
proves the real listener charges failures, returns `auth.rate_limited` after the
tenth failure while leaving an authenticated session usable, and keeps existing
auth/ban/TLS smokes green.
