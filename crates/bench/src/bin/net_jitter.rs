//! Deterministic WAN latency/jitter/loss simulation for command/reply traffic.
//!
//! Models the server-authoritative command path (D-004) as a client that sends
//! commands at a fixed rate and waits for a 1:1 reply. Each leg (client →
//! server, server → client) independently draws:
//!
//! - a one-way base latency (`--latency-ms`) plus uniform jitter
//!   `0..=--jitter-ms`;
//! - a delivery decision from `--loss` (the same probability in each
//!   direction).
//!
//! A command whose reply has not arrived by `--timeout-ms` is retransmitted,
//! up to `--max-retries` times. A late reply still completes the command, but
//! the retransmission has already been counted. Nothing sleeps: send, arrival,
//! timeout, and completion times are simulated on an integer microsecond clock
//! from an in-file SplitMix64 stream, so identical arguments produce
//! byte-identical output.
//!
//! The harness is a model, not a socket test. Real WAN numbers on operator or
//! reference hardware remain external evidence (see
//! `docs/90 - Network Jitter Benchmarks.md`).
//!
//! ```text
//! cargo run --release -p townsmith-bench --bin net_jitter -- --smoke
//! cargo run --release -p townsmith-bench --bin net_jitter -- --loss 0.2 --jitter-ms 80
//! ```

/// Default one-way base latency in milliseconds.
const DEFAULT_LATENCY_MS: u64 = 60;
/// Default one-way jitter width in milliseconds (uniform `0..=jitter`).
const DEFAULT_JITTER_MS: u64 = 20;
/// Default per-direction loss probability.
const DEFAULT_LOSS: f64 = 0.01;
/// Default reply timeout in milliseconds.
const DEFAULT_TIMEOUT_MS: u64 = 200;
/// Default retransmissions per command.
const DEFAULT_MAX_RETRIES: u32 = 3;
/// Default command send rate in commands per second.
const DEFAULT_RATE: u64 = 60;
/// Default simulated duration in seconds.
const DEFAULT_SECONDS: u64 = 30;
/// Default deterministic seed.
const DEFAULT_SEED: u64 = 1;

/// Smoke duration: short enough for CI.
const SMOKE_SECONDS: u64 = 3;
/// Smoke send rate.
const SMOKE_RATE: u64 = 16;
/// Smoke one-way latency: near-zero but non-zero so the model keeps an RTT.
const SMOKE_LATENCY_MS: u64 = 1;
/// Smoke jitter and loss: none, so delivery must be 100%.
const SMOKE_JITTER_MS: u64 = 0;
const SMOKE_LOSS: f64 = 0.0;

/// Measured runs. The simulation is deterministic, so all three runs must
/// match; the reported sample is their median.
const RUNS: usize = 3;
/// Upper bound on retransmissions, to keep a run bounded under total loss.
const MAX_RETRIES_LIMIT: u32 = 16;
/// Loss probabilities are compared against a fixed 1-in-1,000,000 draw.
const LOSS_DENOMINATOR: u32 = 1_000_000;
/// Upper bound on generated commands, so a typo cannot hang the harness.
const MAX_COMMANDS: u64 = 10_000_000;

#[derive(Clone, Copy, Debug)]
struct Config {
    latency_ms: u64,
    jitter_ms: u64,
    loss: f64,
    timeout_ms: u64,
    max_retries: u32,
    rate: u64,
    seconds: u64,
    seed: u64,
    smoke: bool,
}

impl Config {
    fn latency_us(&self) -> u64 {
        self.latency_ms.saturating_mul(1_000)
    }

    fn jitter_us(&self) -> u64 {
        self.jitter_ms.saturating_mul(1_000)
    }

    fn timeout_us(&self) -> u64 {
        self.timeout_ms.saturating_mul(1_000)
    }

    fn loss_threshold(&self) -> u32 {
        (self.loss * f64::from(LOSS_DENOMINATOR)).round() as u32
    }

    fn commands(&self) -> u64 {
        self.seconds.saturating_mul(self.rate)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Stats {
    sent: u64,
    completed: u64,
    lost: u64,
    retries: u64,
    attempts: u64,
    forward_drops: u64,
    reply_drops: u64,
    rtt_p50_us: u64,
    rtt_p95_us: u64,
    rtt_p99_us: u64,
}

impl Stats {
    #[cfg(test)]
    fn delivery_pct(&self) -> f64 {
        if self.sent == 0 {
            0.0
        } else {
            self.completed as f64 * 100.0 / self.sent as f64
        }
    }
}

fn main() {
    if let Err(message) = run() {
        eprintln!("NET_JITTER status=error error={message}");
        std::process::exit(2);
    }
}

fn run() -> Result<(), String> {
    let Some(config) = parse_config()? else {
        return Ok(());
    };

    let mut runs = Vec::with_capacity(RUNS);
    for _ in 0..RUNS {
        runs.push(simulate(&config));
    }
    if runs.windows(2).any(|pair| pair[0] != pair[1]) {
        return Err("seeded simulation was not reproducible across runs".to_owned());
    }

    let sent = median_u64(&runs, |stats| stats.sent);
    let completed = median_u64(&runs, |stats| stats.completed);
    let lost = median_u64(&runs, |stats| stats.lost);
    let retries = median_u64(&runs, |stats| stats.retries);
    let attempts = median_u64(&runs, |stats| stats.attempts);
    let forward_drops = median_u64(&runs, |stats| stats.forward_drops);
    let reply_drops = median_u64(&runs, |stats| stats.reply_drops);
    let p50_ms = us_to_ms(median_u64(&runs, |stats| stats.rtt_p50_us));
    let p95_ms = us_to_ms(median_u64(&runs, |stats| stats.rtt_p95_us));
    let p99_ms = us_to_ms(median_u64(&runs, |stats| stats.rtt_p99_us));
    let delivery_pct = if sent == 0 {
        0.0
    } else {
        completed as f64 * 100.0 / sent as f64
    };
    let goodput = if config.seconds == 0 {
        0.0
    } else {
        completed as f64 / config.seconds as f64
    };

    if config.smoke {
        if completed != sent {
            return Err(format!(
                "smoke expected 100% delivery, got {completed}/{sent} ({delivery_pct:.2}%)"
            ));
        }
        if retries != 0 {
            return Err(format!("smoke expected no retransmits, got {retries}"));
        }
    }

    println!(
        "net_jitter: latency={}ms jitter=0..={}ms loss={:.3}/direction timeout={}ms retries={} rate={}/s seconds={} seed={}",
        config.latency_ms,
        config.jitter_ms,
        config.loss,
        config.timeout_ms,
        config.max_retries,
        config.rate,
        config.seconds,
        config.seed
    );
    println!(
        "  commands sent={sent} completed={completed} lost={lost} attempts={attempts} retransmits={retries}"
    );
    println!(
        "  forward_drops={forward_drops} reply_drops={reply_drops} delivery={delivery_pct:.2}% goodput={goodput:.2}/s"
    );
    println!("  rtt p50={p50_ms}ms p95={p95_ms}ms p99={p99_ms}ms (runs={RUNS})");

    let mode = if config.smoke { " mode=smoke" } else { "" };
    println!(
        "NET_JITTER{mode} latency_ms={} jitter_ms={} loss={:.3} completed={completed} delivery_pct={delivery_pct:.2} p50_ms={p50_ms} p95_ms={p95_ms} p99_ms={p99_ms} retries={retries} status=ok",
        config.latency_ms, config.jitter_ms, config.loss
    );
    Ok(())
}

/// Simulate every command once and collect deterministic statistics.
fn simulate(config: &Config) -> Stats {
    let total = config.commands();
    let timeout_us = config.timeout_us();
    let loss_threshold = config.loss_threshold();
    let mut rng = Lcg::new(config.seed);
    let mut rtts = Vec::with_capacity(usize::try_from(total).unwrap_or(0));
    let mut retries = 0_u64;
    let mut attempts = 0_u64;
    let mut forward_drops = 0_u64;
    let mut reply_drops = 0_u64;

    for index in 0..total {
        // Exact fixed-rate send time on the microsecond clock. Integer
        // division keeps the schedule deterministic for rates that do not
        // divide 1,000,000 evenly.
        let send_us = index.saturating_mul(1_000_000) / config.rate;
        let outcome = simulate_command(config, send_us, &mut rng, loss_threshold, timeout_us);
        retries += outcome.retries;
        attempts += outcome.attempts;
        forward_drops += outcome.forward_drops;
        reply_drops += outcome.reply_drops;
        if let Some(rtt_us) = outcome.rtt_us {
            rtts.push(rtt_us);
        }
    }

    rtts.sort_unstable();
    let completed = rtts.len() as u64;
    Stats {
        sent: total,
        completed,
        lost: total - completed,
        retries,
        attempts,
        forward_drops,
        reply_drops,
        rtt_p50_us: percentile(&rtts, 50),
        rtt_p95_us: percentile(&rtts, 95),
        rtt_p99_us: percentile(&rtts, 99),
    }
}

struct CommandOutcome {
    rtt_us: Option<u64>,
    attempts: u64,
    retries: u64,
    forward_drops: u64,
    reply_drops: u64,
}

/// One logical command: retransmit at each timeout boundary until a reply
/// arrives or the retry budget is exhausted. A reply that arrives after the
/// boundary still completes the command, but the retransmission is counted
/// because the client already sent it.
fn simulate_command(
    config: &Config,
    first_send_us: u64,
    rng: &mut Lcg,
    loss_threshold: u32,
    timeout_us: u64,
) -> CommandOutcome {
    let mut earliest_reply: Option<u64> = None;
    let mut send_us = first_send_us;
    let mut attempts = 0_u64;
    let mut retries = 0_u64;
    let mut forward_drops = 0_u64;
    let mut reply_drops = 0_u64;

    loop {
        // A late reply from an earlier attempt may have arrived by now.
        if let Some(reply_us) = earliest_reply {
            if reply_us <= send_us {
                break;
            }
        }

        attempts += 1;
        let forward_us = draw_latency_us(config, rng);
        let forward_lost = draw_loss(rng, loss_threshold);
        let reply_us = draw_latency_us(config, rng);
        let reply_lost = draw_loss(rng, loss_threshold);
        if forward_lost {
            forward_drops += 1;
        }
        if reply_lost {
            reply_drops += 1;
        }
        if !forward_lost && !reply_lost {
            let arrival_us = send_us.saturating_add(forward_us).saturating_add(reply_us);
            earliest_reply = Some(match earliest_reply {
                Some(previous) => previous.min(arrival_us),
                None => arrival_us,
            });
        }

        let deadline_us = send_us.saturating_add(timeout_us);
        if let Some(earliest) = earliest_reply {
            if earliest <= deadline_us {
                break;
            }
        }
        if retries >= u64::from(config.max_retries) {
            break;
        }
        retries += 1;
        send_us = deadline_us;
    }

    CommandOutcome {
        rtt_us: earliest_reply.map(|reply_us| reply_us.saturating_sub(first_send_us)),
        attempts,
        retries,
        forward_drops,
        reply_drops,
    }
}

fn draw_latency_us(config: &Config, rng: &mut Lcg) -> u64 {
    let jitter_us = config.jitter_us();
    let jitter = if jitter_us == 0 {
        0
    } else {
        // `jitter_us` is bounded by the CLI to well under u32::MAX.
        let span = u32::try_from(jitter_us).unwrap_or(u32::MAX - 1);
        u64::from(rng.next_below(span.saturating_add(1)))
    };
    config.latency_us().saturating_add(jitter)
}

fn draw_loss(rng: &mut Lcg, loss_threshold: u32) -> bool {
    loss_threshold != 0 && rng.next_below(LOSS_DENOMINATOR) < loss_threshold
}

/// Nearest-rank percentile over an ascending sample. Empty samples report 0.
fn percentile(sorted: &[u64], pct: u8) -> u64 {
    if sorted.is_empty() {
        return 0;
    }
    let pct = usize::from(pct.min(100));
    let count = sorted.len();
    let rank = (pct * count).div_ceil(100);
    let index = rank.saturating_sub(1).min(count - 1);
    sorted[index]
}

fn us_to_ms(us: u64) -> u64 {
    // Round half away from zero; times are non-negative.
    (us + 500) / 1_000
}

fn median_u64(runs: &[Stats], field: impl Fn(&Stats) -> u64) -> u64 {
    let mut values: Vec<u64> = runs.iter().map(&field).collect();
    values.sort_unstable();
    values[values.len() / 2]
}

/// SplitMix64-style generator: deterministic and dependency-free.
struct Lcg(u64);

impl Lcg {
    fn new(seed: u64) -> Self {
        Self(seed)
    }

    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    /// Uniform-enough value below `upper` (`upper` must be non-zero). The
    /// modulo bias is irrelevant for a synthetic network model.
    fn next_below(&mut self, upper: u32) -> u32 {
        let value = u32::try_from(self.next_u64() >> 32).expect("high half fits u32");
        value % upper
    }
}

fn parse_config() -> Result<Option<Config>, String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        print_usage();
        return Ok(None);
    }
    if let Some(unknown) = args.iter().find(|arg| {
        arg.starts_with("--")
            && !matches!(
                arg.as_str(),
                "--smoke"
                    | "--latency-ms"
                    | "--jitter-ms"
                    | "--loss"
                    | "--timeout-ms"
                    | "--max-retries"
                    | "--rate"
                    | "--seconds"
                    | "--seed"
            )
    }) {
        return Err(format!("unknown option {unknown}"));
    }

    let smoke = args.iter().any(|arg| arg == "--smoke");
    let (default_latency, default_jitter, default_loss) = if smoke {
        (SMOKE_LATENCY_MS, SMOKE_JITTER_MS, SMOKE_LOSS)
    } else {
        (DEFAULT_LATENCY_MS, DEFAULT_JITTER_MS, DEFAULT_LOSS)
    };
    let (default_rate, default_seconds) = if smoke {
        (SMOKE_RATE, SMOKE_SECONDS)
    } else {
        (DEFAULT_RATE, DEFAULT_SECONDS)
    };

    let latency_ms = option_u64(&args, "--latency-ms")?.unwrap_or(default_latency);
    let jitter_ms = option_u64(&args, "--jitter-ms")?.unwrap_or(default_jitter);
    let loss = option_f64(&args, "--loss")?.unwrap_or(default_loss);
    let timeout_ms = option_u64(&args, "--timeout-ms")?.unwrap_or(DEFAULT_TIMEOUT_MS);
    let max_retries = option_u64(&args, "--max-retries")?
        .map(|value| u32::try_from(value).map_err(|_| "--max-retries is too large".to_owned()))
        .transpose()?
        .unwrap_or(DEFAULT_MAX_RETRIES);
    let rate = option_u64(&args, "--rate")?.unwrap_or(default_rate);
    let seconds = option_u64(&args, "--seconds")?.unwrap_or(default_seconds);
    let seed = option_u64(&args, "--seed")?.unwrap_or(DEFAULT_SEED);

    if rate == 0 {
        return Err("--rate must be at least 1".to_owned());
    }
    if seconds == 0 {
        return Err("--seconds must be at least 1".to_owned());
    }
    if timeout_ms == 0 {
        return Err("--timeout-ms must be at least 1".to_owned());
    }
    if max_retries > MAX_RETRIES_LIMIT {
        return Err(format!("--max-retries must be at most {MAX_RETRIES_LIMIT}"));
    }
    if !(0.0..=1.0).contains(&loss) {
        return Err(format!("--loss value {loss} must be in 0..=1"));
    }
    if jitter_ms > 3_600_000 {
        return Err("--jitter-ms must be at most 3,600,000 (one hour)".to_owned());
    }
    if latency_ms > 3_600_000 {
        return Err("--latency-ms must be at most 3,600,000 (one hour)".to_owned());
    }
    let commands = seconds.saturating_mul(rate);
    if commands > MAX_COMMANDS {
        return Err(format!(
            "--seconds × --rate = {commands} command(s); the limit is {MAX_COMMANDS}"
        ));
    }

    Ok(Some(Config {
        latency_ms,
        jitter_ms,
        loss,
        timeout_ms,
        max_retries,
        rate,
        seconds,
        seed,
        smoke,
    }))
}

fn option_raw<'a>(args: &'a [String], name: &str) -> Result<Option<&'a str>, String> {
    let Some(index) = args.iter().position(|arg| arg == name) else {
        return Ok(None);
    };
    let raw = args
        .get(index + 1)
        .ok_or_else(|| format!("{name} needs a value"))?;
    Ok(Some(raw))
}

fn option_u64(args: &[String], name: &str) -> Result<Option<u64>, String> {
    let Some(raw) = option_raw(args, name)? else {
        return Ok(None);
    };
    let value = raw
        .parse::<u64>()
        .map_err(|_| format!("{name} value {raw:?} is not a non-negative integer"))?;
    Ok(Some(value))
}

fn option_f64(args: &[String], name: &str) -> Result<Option<f64>, String> {
    let Some(raw) = option_raw(args, name)? else {
        return Ok(None);
    };
    let value = raw
        .parse::<f64>()
        .map_err(|_| format!("{name} value {raw:?} is not a number"))?;
    if !value.is_finite() {
        return Err(format!("{name} value {raw:?} must be finite"));
    }
    Ok(Some(value))
}

fn print_usage() {
    println!("usage: net_jitter [--smoke] [--latency-ms N] [--jitter-ms N] [--loss F]");
    println!(
        "                  [--timeout-ms N] [--max-retries N] [--rate N] [--seconds N] [--seed N]"
    );
    println!(
        "  default: latency {DEFAULT_LATENCY_MS}ms, jitter 0..={DEFAULT_JITTER_MS}ms, \
         loss {DEFAULT_LOSS}/direction, timeout {DEFAULT_TIMEOUT_MS}ms, \
         {DEFAULT_MAX_RETRIES} retries, {DEFAULT_RATE}/s for {DEFAULT_SECONDS}s, seed {DEFAULT_SEED}"
    );
    println!(
        "  smoke:   latency {SMOKE_LATENCY_MS}ms, jitter 0ms, loss 0, \
         {SMOKE_RATE}/s for {SMOKE_SECONDS}s; asserts 100% delivery"
    );
    println!("  times are simulated on an integer microsecond clock; nothing sleeps");
}

#[cfg(test)]
mod tests {
    use super::{simulate, Config, DEFAULT_LOSS, DEFAULT_RATE, DEFAULT_SECONDS, RUNS};

    fn defaults() -> Config {
        Config {
            latency_ms: 60,
            jitter_ms: 20,
            loss: DEFAULT_LOSS,
            timeout_ms: 200,
            max_retries: 3,
            rate: DEFAULT_RATE,
            seconds: DEFAULT_SECONDS,
            seed: 1,
            smoke: false,
        }
    }

    #[test]
    fn seeded_simulation_is_byte_for_byte_reproducible() {
        let config = defaults();
        let first = simulate(&config);
        let second = simulate(&config);
        let third = simulate(&config);
        assert_eq!(first, second);
        assert_eq!(second, third);
        assert_eq!(RUNS, 3, "the run loop still takes three samples");
    }

    #[test]
    fn loss_counts_fall_inside_expected_bounds() {
        let config = defaults();
        let stats = simulate(&config);

        // 1,800 commands, 1% loss per direction: about 18 forward drops and 18
        // reply drops on the first attempt, plus a small number on retries.
        // Bounds are wide enough to survive generator changes but tight enough
        // to catch a broken loss threshold.
        assert_eq!(stats.sent, 1_800);
        assert_eq!(stats.completed + stats.lost, stats.sent);
        assert!(
            (5..=60).contains(&stats.forward_drops),
            "forward drops {} outside 5..=60",
            stats.forward_drops
        );
        assert!(
            (5..=60).contains(&stats.reply_drops),
            "reply drops {} outside 5..=60",
            stats.reply_drops
        );
        let expected_losses = stats.forward_drops + stats.reply_drops;
        assert!(
            (2..=(expected_losses * 2)).contains(&stats.retries),
            "retries {} inconsistent with {} drops",
            stats.retries,
            expected_losses
        );
        assert!(
            (1_750..=1_800).contains(&stats.completed),
            "completed {} outside 1,750..=1,800",
            stats.completed
        );
        assert!(stats.delivery_pct() > 90.0);
        assert!(stats.rtt_p50_us >= 120_000, "base RTT is 2 × 60 ms");
        assert!(stats.rtt_p50_us <= stats.rtt_p95_us);
        assert!(stats.rtt_p95_us <= stats.rtt_p99_us);
    }

    #[test]
    fn zero_loss_never_retransmits() {
        let config = Config {
            loss: 0.0,
            jitter_ms: 0,
            ..defaults()
        };
        let stats = simulate(&config);
        assert_eq!(stats.completed, stats.sent);
        assert_eq!(stats.retries, 0);
        assert_eq!(stats.attempts, stats.sent);
        assert_eq!(stats.rtt_p50_us, 120_000);
    }

    #[test]
    fn total_loss_uses_the_retry_budget() {
        let config = Config {
            loss: 1.0,
            max_retries: 2,
            ..defaults()
        };
        let stats = simulate(&config);
        assert_eq!(stats.completed, 0);
        assert_eq!(stats.lost, stats.sent);
        assert_eq!(stats.retries, stats.sent * 2);
        assert_eq!(stats.attempts, stats.sent * 3);
    }

    #[test]
    fn a_different_seed_changes_the_stream() {
        let first = simulate(&defaults());
        let second = simulate(&Config {
            seed: 2,
            ..defaults()
        });
        assert_ne!(first, second);
    }
}
