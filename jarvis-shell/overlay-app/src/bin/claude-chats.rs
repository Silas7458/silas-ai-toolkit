// claude-chats - look things up in every past Claude Code conversation on this PC.
//
//   claude-chats search WORDS       conversations that hold all the words, best first
//   claude-chats read ID [WORDS]    one conversation as plain text, or only the parts with the words
//   claude-chats list [HOW MANY]    the most recent conversations
//
// Claude Code already writes every conversation to ~/.claude/projects. This only reads
// those files: nothing is copied, changed or sent anywhere. ASCII only.

use serde_json::Value;
use std::collections::HashSet;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use windows::Win32::Foundation::SYSTEMTIME;
use windows::Win32::System::Time::SystemTimeToTzSpecificLocalTime;

const PAGE: usize = 60_000; // characters printed at once, so one chat cannot flood another

struct Said {
    at: String,
    who: &'static str,
    text: String,
}

struct Chat {
    id: String,
    folder: String,
    said: Vec<Said>,
}

/// "2026-12-31T04:21:50.187Z" to local "2026-12-30 22:21".
fn local(utc: &str) -> String {
    let n = |a: usize, b: usize| utc.get(a..b).and_then(|s| s.parse::<u16>().ok()).unwrap_or(0);
    let t = SYSTEMTIME { wYear: n(0, 4), wMonth: n(5, 7), wDay: n(8, 10), wHour: n(11, 13), wMinute: n(14, 16), ..Default::default() };
    let mut l = SYSTEMTIME::default();
    if t.wYear == 0 || unsafe { SystemTimeToTzSpecificLocalTime(None, &t, &mut l) }.is_err() {
        return String::new();
    }
    format!("{}-{:02}-{:02} {:02}:{:02}", l.wYear, l.wMonth, l.wDay, l.wHour, l.wMinute)
}

/// Cut out every <tag>...</tag>.
fn without(mut s: String, tag: &str) -> String {
    let (open, close) = (format!("<{tag}>"), format!("</{tag}>"));
    while let Some(a) = s.find(&open) {
        let b = s[a..].find(&close).map_or(s.len(), |b| a + b + close.len());
        s.replace_range(a..b, "");
    }
    s
}

/// What was said aloud on a voice call is kept in a tool result, between these tags.
fn spoken(s: &str) -> Vec<String> {
    s.split("<voice-call-talk>").skip(1).filter_map(|p| p.split("</voice-call-talk>").next()).map(|p| p.trim().to_string()).collect()
}

fn text_of(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Array(a) => a.iter().filter_map(|x| x["text"].as_str()).collect::<Vec<_>>().join("\n"),
        _ => String::new(),
    }
}

fn parse(raw: &str, id: String, folder: String) -> Chat {
    let mut said = Vec::new();
    let mut heard = HashSet::new();
    for line in raw.lines() {
        let Ok(j) = serde_json::from_str::<Value>(line) else { continue };
        let kind = j["type"].as_str().unwrap_or("");
        if !matches!(kind, "user" | "assistant") || j["isSidechain"] == true {
            continue;
        }
        let at = local(j["timestamp"].as_str().unwrap_or(""));
        let content = &j["message"]["content"];
        for part in content.as_array().into_iter().flatten().filter(|p| p["type"] == "tool_result") {
            for t in spoken(&text_of(&part["content"])) {
                if heard.insert(t.clone()) {
                    said.push(Said { at: at.clone(), who: "ON A CALL", text: t });
                }
            }
        }
        if j["isMeta"] == true {
            continue;
        }
        let mut text = match content {
            Value::Array(a) => a.iter().filter(|p| p["type"] == "text").filter_map(|p| p["text"].as_str()).collect::<Vec<_>>().join("\n"),
            v => text_of(v),
        };
        for tag in ["system-reminder", "local-command-caveat", "local-command-stdout", "command-message", "command-args", "command-name", "task-notification"] {
            text = without(text, tag);
        }
        let text = text.trim();
        if !text.is_empty() {
            said.push(Said { at, who: if kind == "user" { "PERSON" } else { "CLAUDE" }, text: text.to_string() });
        }
    }
    Chat { id, folder, said }
}

fn files(dir: &Path, out: &mut Vec<PathBuf>) {
    for e in fs::read_dir(dir).into_iter().flatten().flatten() {
        let p = e.path();
        if p.is_dir() {
            // helpers' own transcripts repeat the conversation that started them
            if e.file_name() != "subagents" {
                files(&p, out);
            }
        } else if p.extension().is_some_and(|x| x == "jsonl") {
            out.push(p);
        }
    }
}

/// Every conversation, newest first.
fn all() -> Vec<PathBuf> {
    let home = std::env::var("USERPROFILE").unwrap_or_default();
    let base = std::env::var("CLAUDE_CONFIG_DIR").map(PathBuf::from).unwrap_or_else(|_| Path::new(&home).join(".claude"));
    let mut v = Vec::new();
    files(&base.join("projects"), &mut v);
    v.sort_by_key(|p| std::cmp::Reverse(fs::metadata(p).and_then(|m| m.modified()).ok()));
    v
}

fn name(p: &Path) -> String {
    p.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default()
}

fn load(p: &Path) -> Option<Chat> {
    let raw = String::from_utf8_lossy(&fs::read(p).ok()?).into_owned();
    let folder = p.parent()?.file_name()?.to_string_lossy().into_owned();
    Some(parse(&raw, name(p), folder))
}

fn title(c: &Chat) -> String {
    let first = c.said.iter().find(|s| s.who == "PERSON").or(c.said.first()).map_or("", |s| &s.text);
    one_line(first, 110)
}

fn one_line(s: &str, max: usize) -> String {
    let t = s.split_whitespace().collect::<Vec<_>>().join(" ");
    if t.chars().count() > max { t.chars().take(max).collect::<String>() + "..." } else { t }
}

/// The words around the first place one of them appears.
fn around(text: &str, words: &[String]) -> String {
    let t: Vec<char> = text.split_whitespace().collect::<Vec<_>>().join(" ").chars().collect();
    let low: String = t.iter().map(|c| c.to_ascii_lowercase()).collect();
    let at = words.iter().filter_map(|w| low.find(w.as_str())).min().map_or(0, |b| low[..b].chars().count());
    let from = at.saturating_sub(90);
    let cut: String = t.iter().skip(from).take(260).collect();
    format!("{}{cut}{}", if from > 0 { "..." } else { "" }, if t.len() > from + 260 { "..." } else { "" })
}

fn header(c: &Chat) -> String {
    let (a, b) = (c.said.first().map_or("", |s| &s.at), c.said.last().map_or("", |s| &s.at));
    format!("{a} to {b}  |  {}\n  id: {}\n  began: {}\n", c.folder, c.id, title(c))
}

fn search(words: &[String]) -> String {
    let me = std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default();
    let has = |s: &str| { let l = s.to_ascii_lowercase(); words.iter().filter(|w| l.contains(w.as_str())).count() };
    let mut found = Vec::new();
    for p in all() {
        if name(&p) == me {
            continue; // the chat that is asking
        }
        let Ok(bytes) = fs::read(&p) else { continue };
        let raw = String::from_utf8_lossy(&bytes);
        if has(&raw) < words.len() {
            continue;
        }
        let folder = p.parent().and_then(|d| d.file_name()).map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
        let c = parse(&raw, name(&p), folder);
        let mut hits: Vec<(usize, usize)> = c.said.iter().enumerate().map(|(i, s)| (has(&s.text), i)).filter(|h| h.0 > 0).collect();
        let union: usize = words.iter().filter(|w| c.said.iter().any(|s| s.text.to_ascii_lowercase().contains(w.as_str()))).count();
        if union < words.len() {
            continue;
        }
        hits.sort_by_key(|h| std::cmp::Reverse(h.0));
        let full = hits.iter().filter(|h| h.0 == words.len()).count();
        found.push((full, c, hits));
    }
    // more places with every word first; the list is newest first already, and the sort keeps that
    found.sort_by_key(|f| std::cmp::Reverse(f.0.min(5)));
    let mut out = format!("{} conversations hold: {}\n", found.len(), words.join(", "));
    for (full, c, hits) in found.iter().take(10) {
        out += &format!("\n{}  {full} messages with all the words\n", header(c));
        for (_, i) in hits.iter().take(3) {
            let s = &c.said[*i];
            out += &format!("  [{}] {}: {}\n", s.at, s.who, around(&s.text, words));
        }
    }
    if found.len() > 10 {
        out += &format!("\n{} more. Add a word to narrow it down.\n", found.len() - 10);
    }
    out
}

fn read(id: &str, words: &[String], page: usize) -> String {
    let Some(c) = all().iter().find(|p| name(p).starts_with(id)).and_then(|p| load(p)) else {
        return format!("No conversation has the id {id}.\n");
    };
    let mut body = String::new();
    for s in &c.said {
        let l = s.text.to_ascii_lowercase();
        if words.iter().all(|w| l.contains(w.as_str())) {
            body += &format!("[{}] {}: {}\n\n", s.at, s.who, s.text);
        }
    }
    let n = body.chars().count();
    let shown: String = body.chars().skip((page - 1) * PAGE).take(PAGE).collect();
    let pages = n.div_ceil(PAGE).max(1);
    let more = if page < pages { format!("Page {page} of {pages}. Next: read {id} --page {}\n", page + 1) } else { String::new() };
    format!("{}\n{shown}{more}", header(&c))
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut page = 1;
    let mut rest = Vec::new();
    let mut it = args.iter().skip(1);
    while let Some(a) = it.next() {
        if a == "--page" {
            page = it.next().and_then(|p| p.parse().ok()).unwrap_or(1).max(1);
        } else {
            rest.push(a.clone());
        }
    }
    let words = |v: &[String]| v.iter().flat_map(|a| a.split_whitespace()).map(str::to_ascii_lowercase).collect::<Vec<_>>();
    let out = match args.first().map(String::as_str) {
        Some("search") if !rest.is_empty() => search(&words(&rest)),
        Some("read") if !rest.is_empty() => read(&rest[0], &words(&rest[1..]), page),
        Some("list") => {
            let n = rest.first().and_then(|n| n.parse().ok()).unwrap_or(15);
            all().iter().filter_map(|p| load(p)).filter(|c| !c.said.is_empty()).take(n).map(|c| header(&c) + "\n").collect()
        }
        _ => "claude-chats search WORDS | read ID [WORDS] [--page N] | list [HOW MANY]\n".into(),
    };
    let _ = std::io::stdout().write_all(out.as_bytes());
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn keeps_what_people_said_and_nothing_else() {
        let raw = [
            r#"{"type":"user","timestamp":"2026-06-01T12:00:00Z","message":{"content":"The boat is blue<system-reminder>hidden</system-reminder>"}}"#,
            r#"{"type":"user","isMeta":true,"timestamp":"2026-06-01T12:00:00Z","message":{"content":"machine text"}}"#,
            r#"{"type":"assistant","timestamp":"2026-06-01T12:01:00Z","message":{"content":[{"type":"text","text":"Noted."},{"type":"tool_use","name":"Bash","input":{"command":"dir"}}]}}"#,
            r#"{"type":"user","timestamp":"2026-06-01T12:02:00Z","message":{"content":[{"type":"tool_result","content":"x <voice-call-talk>\nUser (voice): call it Sally\n</voice-call-talk>"}]}}"#,
            r#"{"type":"assistant","isSidechain":true,"message":{"content":"helper"}}"#,
            "not json",
        ].join("\n");
        let c = parse(&raw, "a".into(), "f".into());
        let all: Vec<_> = c.said.iter().map(|s| (s.who, s.text.as_str())).collect();
        assert_eq!(all, [("PERSON", "The boat is blue"), ("CLAUDE", "Noted."), ("ON A CALL", "User (voice): call it Sally")]);
    }
    #[test]
    fn shows_the_words_in_place_even_with_accents() {
        let t = format!("{} caf\u{e9} the red Boat sails", "\u{e9}".repeat(300));
        assert!(around(&t, &["boat".into()]).contains("red Boat sails"));
    }
}
