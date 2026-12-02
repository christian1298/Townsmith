---
title: Network Jitter Benchmarks
project: Townsmith
status: draft
updated: 2026-12-02
tags:
  - townsmith
  - performance
  - benchmark
  - multiplayer
  - network
---

# 90 — Network Jitter Benchmarks

> [!abstract] What this is
> `net_jitter` is a deterministic **simulation** of one-way WAN latency, jitter, and per-direction loss for Townsmith's client→server command / server→client reply traffic. It reports completion, delivery, goodput, RTT percentiles, and retransmits for a fixed send rate. It does not open a socket and does not measure real network hardware. Related: [[15 - Benchmarks]], [[05 - Multiplayer]], [[10 - Decisions]] D-021/D-038, [[79 - Voxel Edit Sync]], [[83 - Remote Transport and Authentication]].

## 1. Why this exists

The authoritative server (D-004) makes every mutation a request/reply command. Two systems are sensitive to a slow or lossy link:

- **D-021 time votes** have a fixed 60 s window and a single authoritative result. A ballot that arrives after close is rejected, and a retried ballot can look like a duplicate even when the first attempt succeeded.
- **D-038 placed-blueprint voxel edits** are bounded batches (`at most 1,024` edits) guarded by an `expected_revision`. A lost reply followed by a blind retransmit is not safe: the first attempt may already have been applied, so the retry can be rejected as stale.

Before choosing client timeouts, retry counts, or a "wait for ack" policy, the team needs an order-of-magnitude answer for a typical WAN: how often commands finish, how long the tail is, and how many extra attempts loss costs. This harness gives a repeatable, CI-safe answer. Real WAN measurements on operator or reference hardware remain external evidence.

## 2. Model and assumptions

Each run sends `--rate` commands per second for `--seconds`. Every command gets one reply. For each attempt:

1. Client → server latency = `--latency-ms` + `Uniform{0..=--jitter-ms}`, in integer milliseconds.
2. That leg is dropped with probability `--loss`.
3. Server → client latency is drawn the same way; that leg is dropped with the same probability.
4. If both legs arrive, the reply completes the command at `send + forward + reply`.
5. If no reply has arrived by `send + --timeout-ms`, the client retransmits at that timeout boundary, up to `--max-retries` times.
6. A reply that arrives after a timeout still completes the command, but the retransmission is already counted.

Assumptions and non-goals:

- **One command = one small frame pair.** Payload size, bandwidth, MTU, fragmentation, and serialization cost are not modeled. A 1,024-edit D-038 batch is much larger on the wire than a vote command; treat the per-command numbers as a floor, not a bandwidth result.
- **The server is instantaneous.** No queueing, tick alignment, rate-limit rejection, CPU time, or lock contention.
- **Independence.** Loss is independent per leg and per attempt; jitter is independent per leg and per attempt. No bursts, correlation, reordering, or duplication beyond explicit retransmission.
- **Fixed send cadence.** New commands keep being sent while older commands retry. No think time, ramp-up, or adaptive rate.
- **No server-side dedupe.** A command whose reply was lost was still applied. The harness models the client's view; D-021 votes and D-038 edits must tolerate this at-least-once shape.
- **RTT is conditional on completion.** A never-completed command contributes no RTT sample, so the percentiles understate the worst waits. Delivery and loss are reported separately for that reason.
- **Simulated clock.** All times are integer microseconds derived from a SplitMix64 stream. Nothing sleeps or reads the wall clock. The same arguments and `--seed` produce byte-identical output; the harness also runs the simulation three times and fails if they differ.
- **`sent` is logical commands** (`rate × seconds`), not attempts. `retries` counts retransmissions; the human-readable `attempts` line includes first attempts.

## 3. Output

Human-readable summary plus exactly one machine-readable marker:

```text
NET_JITTER latency_ms=60 jitter_ms=20 loss=0.010 completed=1800 delivery_pct=100.00 p50_ms=140 p95_ms=156 p99_ms=343 retries=45 status=ok
```

| Field | Meaning |
|---|---|
| `latency_ms` | One-way base latency |
| `jitter_ms` | One-way uniform jitter width (`0..=jitter`) |
| `loss` | Per-direction loss probability, three decimals |
| `completed` | Commands with a reply within the retry budget |
| `delivery_pct` | `completed / sent × 100` |
| `p50_ms`, `p95_ms`, `p99_ms` | Completed-command RTT percentiles, nearest rank, rounded to integer ms |
| `retries` | Total retransmissions |
| `status` | `ok`; errors print `NET_JITTER status=error error=…` and exit 2 |

Smoke mode adds `mode=smoke`, forces near-zero latency (1 ms), no jitter, and no loss, and fails unless delivery is 100% with zero retransmits:

```text
NET_JITTER mode=smoke latency_ms=1 jitter_ms=0 loss=0.000 completed=48 delivery_pct=100.00 p50_ms=2 p95_ms=2 p99_ms=2 retries=0 status=ok
```

## 4. How to run

The binary is auto-discovered from `crates/bench/src/bin`, so no `[[bin]]` section is needed.

```bash
# CI smoke: 48 commands, must be 100% delivered with zero retries
TMPDIR=/media/Y/tmp cargo run --release -p townsmith-bench --bin net_jitter -- --smoke

# Default: 60 ms one-way, 0..=20 ms jitter, 1% loss/direction, 200 ms timeout,
# 3 retries, 60 commands/s for 30 s, seed 1
TMPDIR=/media/Y/tmp cargo run --release -p townsmith-bench --bin net_jitter

# High-loss scenario used below
TMPDIR=/media/Y/tmp cargo run --release -p townsmith-bench --bin net_jitter -- --loss 0.2 --jitter-ms 80

# Other shapes
cargo run --release -p townsmith-bench --bin net_jitter -- --latency-ms 120 --jitter-ms 40
cargo run --release -p townsmith-bench --bin net_jitter -- --loss 0 --rate 30 --seconds 60 --seed 7
```

Smoke run twice, 2026-12-02, byte-identical marker both times:

```text
NET_JITTER mode=smoke latency_ms=1 jitter_ms=0 loss=0.000 completed=48 delivery_pct=100.00 p50_ms=2 p95_ms=2 p99_ms=2 retries=0 status=ok
```

## 5. Observed results (illustrative)

Recorded on **this dev host** (AMD Ryzen 9 7950X, 32 threads, Linux). The simulation is CPU-light and seed-deterministic, so these numbers describe the **model configuration**, not a network path or any particular machine's network stack. They are illustrative evidence, not a gate and not reference-hardware evidence.

Common: `latency=60 ms`, `timeout=200 ms`, `max-retries=3`, `rate=60/s`, `seconds=30`, `seed=1`, `sent=1800`.

| Scenario | Jitter | Loss/dir | Completed | Lost | Delivery | Goodput | Attempts | Retries | Fwd drops | Reply drops | p50 | p95 | p99 |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Default | 0–20 ms | 1% | 1800 | 0 | 100.00% | 60.00/s | 1845 | 45 | 25 | 20 | 140 ms | 156 ms | 343 ms |
| High loss | 0–80 ms | 20% | 1768 | 32 | 98.22% | 58.93/s | 3593 | 1793 | 758 | 711 | 223 ms | 618 ms | 814 ms |

Reading the rows:

- **Default behaves like a good WAN.** 45 retransmissions across 1,800 commands (+2.5% attempts) recover every dropped leg, so delivery is 100%. The p99 is 343 ms even though p50 is 140 ms (2 × 60 ms base + ~20 ms of combined jitter): the tail is a timed-out attempt plus a successful retry, not steady-state latency.
- **Loss raises attempts faster than it lowers delivery.** At 20% loss per direction, only 64% of attempts get both legs through, so the retry budget is exercised constantly: attempts nearly double, retransmits reach 1,793, and 32 commands exhaust all four attempts. Delivery still looks high (98.22%) because the client retries; the cost is the 814 ms p99 and the extra traffic.
- **Delivery is not the whole story.** A command counted as "completed" may have completed after one or more timeouts. Goodput counts it at completion, so it can equal the send rate even when p99 is three times p50.
- **The tail is censored.** The 32 commands that never completed are excluded from the RTT percentiles. The real experienced wait for those commands is unbounded.

## 6. What this means

### D-021 time votes

- The server's 60 s vote window is authoritative and does not stretch with latency. A ballot sent at second 59 on the default profile can miss; on the high-loss profile, p99 814 ms and a 1.8% never-complete rate make a last-second ballot unreliable.
- **Cast early.** A comfortable margin is a few p99s before close (for these profiles, ≥ 1 s), not one p50.
- **Treat a retried ballot as ambiguous, not failed.** Reply loss followed by retransmission can produce `vote.duplicate` for a ballot that was already counted. The client should refresh vote status (`snapshot`/`server_status`) and show the authoritative tally rather than surface a generic error or a false "not counted".
- **Do not block the UI on the ack.** The vote panel should update optimistically, then reconcile; at 20% loss the p99 ack is ~0.8 s and some acks never arrive.

### D-038 voxel edit batches

- A 1,024-edit batch is one command here; the model does not price its bytes. Real edit traffic adds serialization and bandwidth on top, and the server's scratch-copy validation adds CPU. Use these numbers as a **latency/retry floor**, not an edit throughput estimate.
- **A blind retry is wrong.** At 20% loss, roughly one in five replies is lost on each leg. Some of those batches were applied; resending with the old `expected_revision` earns `blueprint.revision_stale` (last-writer-loses, no merge). On a retry the client must re-read revision/checksum or fetch deltas with `placement_edits { after_revision }` (up to 4,096 entries) before deciding whether to resend.
- **Do not gate input on the ack.** Apply the batch locally, keep undo local, and reconcile by revision. Waiting for a reply would inject up to ~0.8 s p99 stalls at 20% loss; the 4,096-entry delta page is large enough to recover the missed window after a timeout.
- **Budget retries, not just timeouts.** Four attempts at 20% loss still leave ~1.8% of commands incomplete on this model. An editor that must not lose work should keep the local undo/state until a revision/checksum confirms the server state, rather than assuming the third retry succeeded.
- **The current implementation is partial.** The pure edit model and protocol types exist (#468/#492/#586); the server apply path, save store, bridge call, and editor are unwired. These numbers are design input, not a validation of that path.

### Both

The useful knob is usually the **retry budget and deadline margin**, not a lower base latency. A 200 ms timeout is shorter than the high-loss p95 RTT (618 ms), which is why so many retransmits fire; that is a deliberate, visible trade-off in this harness. Changing the timeout changes attempts and the tail, and the harness makes that comparison repeatable.

## 7. Limits and external evidence

This is a simulation. It does not exercise TCP, TLS ([[83 - Remote Transport and Authentication]]), the server's rate bucket, JSON framing, or a real congestion-control stack. Loss is memoryless, so it does not reproduce bursty outages or bufferbloat. Cross-traffic, asymmetric links, mobile handovers, and Wi-Fi retransmission are out of scope.

Real WAN results on operator or reference hardware remain external evidence and should be recorded separately if a decision depends on them. The deterministic harness is the regression baseline: identical arguments must keep producing byte-identical markers, and a changed generator or model must update this document and the pinned unit-test bounds in the same PR.

## 8. Tests

`cargo test -q -p townsmith-bench --bin net_jitter` covers:

- the seeded simulation is reproducible across three runs;
- fixed-seed loss counts fall inside expected bounds (forward 5–60, reply 5–60, retries consistent with drops, 1,750–1,800 completed);
- zero loss never retransmits and p50 equals the 120 ms base RTT;
- total loss uses the full retry budget and completes nothing;
- a different seed changes the stream.

`cargo fmt --all --check` and the full `cargo test -q -p townsmith-bench` run on the PR.
