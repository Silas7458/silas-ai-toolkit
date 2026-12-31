// claude-bar - the line under Claude Code's prompt box:
//   model | context bar, percent, tokens | cost | 5-hour and 7-day limits, time left
//
// Claude Code runs it after each update and sends the numbers as JSON; this only
// prints one line. The same line as claude-code-toolkit/configs/hooks/gsd-statusline.js,
// for PCs without Node. ASCII only.

use serde_json::Value;
use std::io::Read;
use std::time::{SystemTime, UNIX_EPOCH};

const GREEN: &str = "32";
const YELLOW: &str = "33";
const ORANGE: &str = "38;5;208";
const RED: &str = "31";
const DIVIDER: char = '\u{2502}';

/// The first color whose limit is above `x`.
fn pick(x: f64, limits: [f64; 3], colors: [&'static str; 4]) -> &'static str {
    limits.iter().position(|l| x < *l).map_or(colors[3], |i| colors[i])
}
const RISING: [&str; 4] = [GREEN, YELLOW, ORANGE, RED];

/// One limit. Its color compares what is used with how much of the window has passed:
/// green = room to spare, yellow = on pace, orange and red = it will run out early.
fn window(label: &str, w: &Value, length: f64, now: f64) -> Option<String> {
    let pct = (w["used_percentage"].as_f64()? + 0.5).floor();
    let Some(resets) = w["resets_at"].as_f64() else {
        return Some(format!("\x1b[{}m{label}:{pct}%\x1b[0m", pick(pct, [50.0, 75.0, 90.0], RISING)));
    };
    let left = (resets - now).max(0.0);
    let passed = (length - left).max(0.0) / length * 100.0;
    let color = if passed < 5.0 {
        pick(pct, [10.0, 25.0, 50.0], RISING)
    } else {
        pick(pct / passed, [0.9, 1.1, 1.5], RISING)
    };
    let s = left as u64;
    let (d, h, m) = (s / 86400, s % 86400 / 3600, s % 3600 / 60);
    let time = if length <= 86400.0 {
        format!("{}h{m}m", s / 3600)
    } else if d > 0 {
        format!("{d}d{h}h")
    } else {
        format!("{h}h")
    };
    Some(format!("\x1b[{color}m{label}:{pct}%\x1b[0m \x1b[2m{time} left\x1b[0m"))
}

fn line(v: &Value, now: f64) -> String {
    let mut out = format!("\x1b[2m{}\x1b[0m {DIVIDER}", v["model"]["display_name"].as_str().unwrap_or("Claude"));
    if let Some(used) = v["context_window"]["used_percentage"].as_f64() {
        let full = ((used / 10.0).floor().clamp(0.0, 10.0)) as usize;
        let bar = "\u{2588}".repeat(full) + &"\u{2591}".repeat(10 - full);
        out += &if used < 90.0 {
            format!(" \x1b[{}m{bar} {used}%\x1b[0m", pick(used, [50.0, 70.0, 90.0], RISING))
        } else {
            format!(" \x1b[5;31m\u{1f480} {bar} {used}%\x1b[0m")
        };
    }
    let use_now = &v["context_window"]["current_usage"];
    if use_now.is_object() {
        let sum: f64 = ["input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .iter()
            .filter_map(|k| use_now[*k].as_f64())
            .sum();
        out += &format!(" \x1b[34m{}K tok\x1b[0m", (sum / 1000.0 + 0.5).floor());
    }
    out += &format!(" {DIVIDER}");
    if let Some(cost) = v["cost"]["total_cost_usd"].as_f64() {
        let shown = if cost < 10.0 { format!("{cost:.2}") } else { format!("{cost:.1}") };
        out += &format!(" \x1b[{}m${shown}\x1b[0m", pick(cost, [2.0, 5.0, 10.0], RISING));
    }
    let limits = &v["rate_limits"];
    let parts: Vec<String> = [
        window("5h", &limits["five_hour"], 5.0 * 3600.0, now),
        window("7d", &limits["seven_day"], 7.0 * 86400.0, now),
    ]
    .into_iter()
    .flatten()
    .collect();
    if !parts.is_empty() {
        out += &format!(" {DIVIDER} {}", parts.join("  "));
    }
    out
}

fn main() {
    let mut text = String::new();
    let _ = std::io::stdin().read_to_string(&mut text);
    if let Ok(v) = serde_json::from_str::<Value>(text.trim_start_matches('\u{feff}')) {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |d| d.as_secs() as f64);
        print!("{}", line(&v, now));
    }
}
