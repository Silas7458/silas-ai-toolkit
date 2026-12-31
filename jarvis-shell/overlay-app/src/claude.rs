// claude.rs - reach a running Claude Code terminal and type into it.
//
// Works through the Windows console API: attach to claude.exe's own console,
// read what is on its screen, and put keys in its input queue. No window is
// focused, moved, or brought forward, and it works while minimized. Nothing here
// can close a window or end a Claude Code session: the only things ever typed are
// "/voice call" + Enter, the hang-up shortcut (Ctrl+X H), Backspace over our own
// text, and Ctrl+S (Claude Code's own "set my draft aside / put it back").
// ASCII only.

use std::sync::Mutex;
use std::thread::sleep;
use std::time::{Duration, Instant};
use windows::core::{w, HSTRING, PCWSTR};
use windows::Win32::Foundation::{CloseHandle, BOOL, HANDLE, HWND};
use windows::Win32::Storage::FileSystem::{
    CreateFileW, FILE_FLAGS_AND_ATTRIBUTES, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
};
use windows::Win32::System::Console::*;
use windows::Win32::System::Diagnostics::ToolHelp::*;
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::*;

pub const CALL: &str = "/voice call";
// The prompt arrow. Claude Code draws a plain ">" in a window that Windows opened
// from an icon (no WT_SESSION setting), which is how Jarvis opens one.
const PROMPT: [char; 2] = ['\u{276f}', '>'];
const RULE: char = '\u{2500}'; // the line above and below the prompt box

// A process can be attached to one console at a time.
static CONSOLE: Mutex<()> = Mutex::new(());

fn on_console<T>(pid: u32, f: impl FnOnce() -> T) -> Option<T> {
    let _one = CONSOLE.lock().unwrap_or_else(|e| e.into_inner());
    unsafe {
        let _ = FreeConsole();
        AttachConsole(pid).ok()?;
        let r = f();
        let _ = FreeConsole();
        Some(r)
    }
}

fn open(name: PCWSTR) -> Option<HANDLE> {
    const READ_WRITE: u32 = 0xC000_0000;
    unsafe {
        CreateFileW(
            name,
            READ_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            None,
            OPEN_EXISTING,
            FILE_FLAGS_AND_ATTRIBUTES(0),
            None,
        )
        .ok()
    }
}

/// The text currently on the terminal's screen, top to bottom.
pub fn screen(pid: u32) -> Vec<String> {
    on_console(pid, || unsafe {
        let mut lines = Vec::new();
        let Some(out) = open(w!("CONOUT$")) else { return lines };
        let mut info = CONSOLE_SCREEN_BUFFER_INFO::default();
        if GetConsoleScreenBufferInfo(out, &mut info).is_ok() {
            let mut row = vec![0u16; info.dwSize.X.max(1) as usize];
            for y in info.srWindow.Top..=info.srWindow.Bottom {
                let mut n = 0;
                if ReadConsoleOutputCharacterW(out, &mut row, COORD { X: 0, Y: y }, &mut n).is_ok() {
                    lines.push(String::from_utf16_lossy(&row[..n as usize]).trim_end().to_string());
                }
            }
        }
        let _ = CloseHandle(out);
        lines
    })
    .unwrap_or_default()
}

/// What is in the prompt box, or None if no prompt box is showing (still
/// starting, or a question/permission dialog is up). The box is recognized by the
/// rules drawn directly above and below it, so a dialog's arrow never counts.
/// An empty box returns Claude Code's grey hint text, if it shows one.
pub fn prompt_in(lines: &[String]) -> Option<String> {
    let is_rule = |s: &str| s.trim_start().chars().take(3).filter(|c| *c == RULE).count() == 3;
    for i in (1..lines.len()).rev() {
        let line = lines[i].trim_start();
        if !line.starts_with(PROMPT) || !is_rule(&lines[i - 1]) {
            continue;
        }
        // no rule below it: this is the highlighted row of the command list, which the
        // normal (not full-screen) display draws right under the box. Keep looking up.
        let Some(end) = (i + 1..lines.len()).find(|&j| is_rule(&lines[j])) else { continue };
        // The box is as wide as the rule above it. What stands to the right of that is not in
        // the box: the /buddy pet sits there, and its face is not something the person typed.
        let width = lines[i - 1].chars().collect::<Vec<_>>().iter().rposition(|c| *c == RULE).map_or(0, |p| p + 1);
        let inside = |s: &str| s.chars().take(width).collect::<String>().trim().to_string();
        let first = inside(&lines[i]);
        let mut text = first.strip_prefix(PROMPT).unwrap_or(&first).to_string();
        for more in &lines[i + 1..end] {
            text.push('\n');
            text.push_str(&inside(more));
        }
        return Some(text.replace('\u{a0}', " ").trim().to_string());
    }
    None
}

/// Is a voice call on? Claude Code shows "Call . listening . ctrl+x h to hang up"
/// under the prompt box for as long as it is. None = cannot tell right now (a
/// question is covering the prompt box). A closed window counts as no call.
pub fn call_in(lines: &[String]) -> Option<bool> {
    if lines.is_empty() {
        return Some(false);
    }
    prompt_in(lines)?;
    let below = lines.iter().rposition(|l| l.trim_start().starts_with(RULE))?;
    Some(lines[below..].iter().any(|l| l.contains("Call \u{b7}")))
}

/// What Claude Code answered to `cmd`, to explain a call that did not open. Looks only
/// at the answer under that very command, or at "Unknown command" for it.
pub fn reply_in(lines: &[String], cmd: &str) -> Option<String> {
    let is_rule = |s: &str| s.trim_start().starts_with(RULE);
    let word = cmd.split(' ').next().unwrap_or(cmd);
    let at = (0..lines.len()).rev().find(|&i| {
        let l = lines[i].trim();
        let echo = l.strip_prefix(PROMPT).is_some_and(|r| r.replace('\u{a0}', " ").trim() == cmd);
        (echo && !(i > 0 && is_rule(&lines[i - 1]))) || (l.contains("Unknown command:") && l.contains(word))
    })?;
    let clean = |s: &str| s.chars().filter(char::is_ascii).collect::<String>().trim().to_string();
    let mut said = String::new();
    if lines[at].contains("Unknown command:") {
        said = clean(&lines[at]);
    } else {
        for (n, l) in lines[at + 1..].iter().enumerate() {
            let starts = l.trim_start().starts_with('\u{23bf}');
            if is_rule(l) || l.trim().is_empty() || (n == 0) != starts {
                break;
            }
            said = format!("{said} {}", clean(l));
        }
    }
    let said: String = said.trim().chars().take(200).collect();
    (!said.is_empty()).then_some(said)
}

pub fn reply(pid: u32, cmd: &str) -> Option<String> {
    reply_in(&screen(pid), cmd)
}

/// Is this answer "calls are not switched on for this account"? Then the desktop app can help.
pub fn not_switched_on(reply: &str) -> bool {
    reply.contains("Unknown mode: \"call\"")
        || reply.contains("Voice calls aren't available yet")
        || reply.contains("Voice calls aren't available for this account")
}

pub fn on_call(pid: u32) -> Option<bool> {
    call_in(&screen(pid))
}

pub fn prompt(pid: u32) -> Option<String> {
    prompt_in(&screen(pid))
}

fn wait_prompt(pid: u32, limit: Duration, ok: impl Fn(&str) -> bool) -> Option<String> {
    let t = Instant::now();
    loop {
        if let Some(p) = prompt(pid) {
            if ok(&p) {
                return Some(p);
            }
        }
        if t.elapsed() > limit {
            return None;
        }
        sleep(Duration::from_millis(80));
    }
}

fn key(pid: u32, ch: char, vk: u16, ctrl: bool) {
    on_console(pid, || unsafe {
        let Some(inp) = open(w!("CONIN$")) else { return };
        let rec = |down: bool| INPUT_RECORD {
            EventType: 1, // KEY_EVENT
            Event: INPUT_RECORD_0 {
                KeyEvent: KEY_EVENT_RECORD {
                    bKeyDown: BOOL(down as i32),
                    wRepeatCount: 1,
                    wVirtualKeyCode: vk,
                    wVirtualScanCode: 0,
                    uChar: KEY_EVENT_RECORD_0 { UnicodeChar: ch as u16 },
                    dwControlKeyState: if ctrl { 0x8 } else { 0 },
                },
            },
        };
        let mut n = 0;
        let _ = WriteConsoleInputW(inp, &[rec(true), rec(false)], &mut n);
        let _ = CloseHandle(inp);
    });
    sleep(Duration::from_millis(12));
}

pub fn text(pid: u32, s: &str) {
    s.chars().for_each(|c| key(pid, c, 0, false));
}
fn backspace(pid: u32, n: usize) {
    (0..n).for_each(|_| key(pid, '\u{8}', 0x08, false));
}
fn stash(pid: u32) {
    key(pid, '\u{13}', 0x53, true); // Ctrl+S
}

/// Type a slash command and press Enter, only once the prompt box shows exactly
/// that command. A half-written message is set aside first and put back after.
fn run_command(pid: u32, cmd: &str) -> Result<(), String> {
    let before = prompt(pid).ok_or("Claude Code is not at its prompt")?;
    let shows = |p: &str| p.contains(cmd);
    text(pid, cmd);
    let typed = wait_prompt(pid, Duration::from_secs(3), shows).ok_or("Claude Code did not take the text")?;
    let mut draft = None;
    if typed != cmd {
        // something was already in the box
        backspace(pid, cmd.chars().count());
        wait_prompt(pid, Duration::from_secs(2), |p| p == before).ok_or("could not set your draft aside")?;
        stash(pid);
        wait_prompt(pid, Duration::from_secs(2), |p| p != before).ok_or("could not set your draft aside")?;
        draft = Some(before);
        text(pid, cmd);
        if wait_prompt(pid, Duration::from_secs(3), |p| p == cmd).is_none() {
            backspace(pid, cmd.chars().count());
            stash(pid);
            return Err("could not clear the prompt box".into());
        }
    }
    sleep(Duration::from_millis(250)); // so Enter is not mistaken for part of a paste
    key(pid, '\r', 0x0D, false);
    let gone = Instant::now();
    while prompt(pid).as_deref() == Some(cmd) {
        if gone.elapsed() > Duration::from_secs(3) {
            return Err("Claude Code did not run the command".into());
        }
        sleep(Duration::from_millis(80));
    }
    if let Some(d) = draft {
        // Claude Code may put the draft back by itself; only ask if it did not
        if wait_prompt(pid, Duration::from_millis(1200), |p| p == d).is_none() {
            stash(pid);
        }
    }
    Ok(())
}

/// Every claude.exe that sits in a terminal window you can see (minimized counts).
fn consoles() -> Vec<(u32, isize)> {
    let mut pids = Vec::new();
    unsafe {
        if let Ok(snap) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) {
            let mut e = PROCESSENTRY32W { dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
            let mut more = Process32FirstW(snap, &mut e).is_ok();
            while more {
                let len = e.szExeFile.iter().position(|c| *c == 0).unwrap_or(0);
                if String::from_utf16_lossy(&e.szExeFile[..len]).eq_ignore_ascii_case("claude.exe") {
                    pids.push(e.th32ProcessID);
                }
                more = Process32NextW(snap, &mut e).is_ok();
            }
            let _ = CloseHandle(snap);
        }
    }
    pids.into_iter()
        .filter_map(|pid| {
            on_console(pid, || unsafe {
                let root = GetAncestor(GetConsoleWindow(), GA_ROOTOWNER);
                (!root.is_invalid() && IsWindowVisible(root).as_bool()).then_some((pid, root.0 as isize))
            })
            .flatten()
        })
        .collect()
}

/// The Claude Code window used most recently (front-most in window order).
/// `skip` lets a check leave already-open windows alone.
pub fn last_used(skip: &[u32]) -> Option<u32> {
    let mut all = consoles();
    all.retain(|(pid, _)| !skip.contains(pid));
    unsafe {
        let mut h = GetTopWindow(HWND::default()).ok();
        while let Some(w) = h {
            if let Some((pid, _)) = all.iter().find(|(_, root)| *root == w.0 as isize) {
                return Some(*pid);
            }
            h = GetWindow(w, GW_HWNDNEXT).ok();
        }
    }
    all.first().map(|(pid, _)| *pid)
}

/// Same as clicking the "Claude Code IDE (2)" icon in the taskbar.
fn launch() -> Result<(), String> {
    let roam = std::env::var("APPDATA").unwrap_or_default();
    let home = std::env::var("USERPROFILE").unwrap_or_default();
    let icons = [
        format!("{roam}\\Microsoft\\Internet Explorer\\Quick Launch\\User Pinned\\TaskBar\\Claude Code IDE (2).lnk"),
        format!("{home}\\Desktop\\Claude Code IDE.lnk"),
    ];
    let icon = icons.iter().find(|p| std::path::Path::new(p).exists()).ok_or("the Claude Code IDE icon is missing")?;
    let r = unsafe { ShellExecuteW(None, w!("open"), &HSTRING::from(icon.as_str()), None, None, SW_SHOWNORMAL) };
    if r.0 as isize > 32 { Ok(()) } else { Err("the Claude Code IDE icon did not open".into()) }
}

/// Use the open Claude Code window, or open one, then run `cmd` in it.
/// `cancelled` is checked before anything is typed. Returns the process used.
pub fn start(cmd: &str, skip: &[u32], cancelled: impl Fn() -> bool) -> Result<u32, String> {
    let (pid, patience) = match last_used(skip) {
        Some(pid) => (pid, 3),
        None => {
            launch()?;
            let t = Instant::now();
            loop {
                sleep(Duration::from_millis(300));
                if let Some(pid) = last_used(skip) {
                    break (pid, 40);
                }
                if t.elapsed() > Duration::from_secs(20) {
                    return Err("Claude Code did not open".into());
                }
            }
        }
    };
    wait_prompt(pid, Duration::from_secs(patience), |_| true).ok_or("Claude Code is waiting on something in its window")?;
    if patience > 3 {
        sleep(Duration::from_millis(700)); // fresh window: let it finish drawing
    }
    if cancelled() {
        return Err("cancelled".into());
    }
    if cmd == CALL && on_call(pid) == Some(true) {
        return Ok(pid); // already on, started by hand
    }
    run_command(pid, cmd).map(|_| pid)
}

/// Hang up the voice call (Ctrl+X then H). The Claude Code session is untouched.
pub fn hang_up(pid: u32) {
    key(pid, '\u{18}', 0x58, true);
    sleep(Duration::from_millis(90));
    key(pid, 'h', 0x48, false);
}

#[cfg(test)]
mod tests {
    use super::{call_in, prompt_in, reply_in};
    fn s(l: &[&str]) -> Vec<String> {
        l.iter().map(|x| x.replace("---", &"\u{2500}".repeat(60)).replace('>', "\u{276f}")).collect()
    }
    #[test]
    fn reads_the_prompt_box() {
        assert_eq!(prompt_in(&s(&["hi", "---", ">\u{a0}/voice call", "---", " bar"])).as_deref(), Some("/voice call"));
        assert_eq!(prompt_in(&s(&["---", ">", "---"])).as_deref(), Some(""));
        assert_eq!(prompt_in(&s(&["---", "> one", "  two", "---"])).as_deref(), Some("one\ntwo"));
    }
    #[test]
    fn reads_a_plain_arrow_too() {
        let p = |l: &[&str]| prompt_in(&l.iter().map(|x| x.replace("---", &"\u{2500}".repeat(60))).collect::<Vec<_>>());
        assert_eq!(p(&["hi", "---", ">", "---", " bar"]).as_deref(), Some(""));
        assert_eq!(p(&["---", ">\u{a0}/voice call", "---"]).as_deref(), Some("/voice call"));
        assert_eq!(p(&["---", "> > quoted", "---"]).as_deref(), Some("> quoted"));
        assert_eq!(p(&["---", " Do you want to proceed?", " > 1. Yes", "   2. No"]), None);
        assert_eq!(p(&["> /voice call", "  output"]), None);
    }
    #[test]
    fn the_command_list_is_not_the_prompt() {
        let l = ["hi", "---", "> /voice call", "---", "  > /voice call   Start a call", "    /voice   Dictate"];
        assert_eq!(prompt_in(&s(&l)).as_deref(), Some("/voice call"));
    }
    #[test]
    fn reads_why_a_call_did_not_open() {
        let e = "  \u{23bf}  ";
        let r = |l: &[&str]| reply_in(&s(l), "/voice call");
        let no = format!("{e}Unknown mode: \"call\". Use hold, tap,");
        assert_eq!(r(&["> /voice call", &no, "     or off.", "---", ">", "---"]).as_deref(), Some("Unknown mode: \"call\". Use hold, tap, or off."));
        assert_eq!(r(&["\u{2237} Unknown command: /voice.", "---", ">", "---"]).as_deref(), Some("Unknown command: /voice."));
        // never anything else that is on the screen
        assert_eq!(r(&["> something private", &format!("{e}private"), "---", ">", "---"]), None);
        assert_eq!(r(&["---", "> /voice call", "---", " Opus"]), None);
        assert_eq!(r(&["> /voice call", "private text", "---", ">", "---"]), None);
    }
    #[test]
    fn knows_when_the_app_can_help() {
        use super::not_switched_on as no;
        assert!(no("Unknown mode: \"call\". Use hold, tap, or off."));
        assert!(!no("Unknown mode: \"nonsense\". Use hold, tap, or off."));
        assert!(!no("Voice calls need a Claude.ai account. Run /login."));
        assert!(!no("Started a call with Claude."));
    }
    #[test]
    fn knows_when_a_call_is_on() {
        let on = ["---", ">", "---", " Opus", " bypass", " \u{2714} Call \u{b7} listening \u{b7} ctrl+x h to hang up"];
        assert_eq!(call_in(&s(&on)), Some(true));
        assert_eq!(call_in(&s(&[":: Call ended.", " Call \u{b7} old text", "---", ">", "---", " Opus"])), Some(false));
        assert_eq!(call_in(&s(&["---", " Pick one", " > 1. Yes"])), None);
        assert_eq!(call_in(&[]), Some(false));
    }
    #[test]
    fn the_pet_beside_the_box_is_not_typed_text() {
        let rule = "\u{2500}".repeat(40);
        let screen = |typed: &str| {
            vec![
                format!("{rule}    (\\__/)"),
                format!("{:<40}   ( .  . )", format!(">\u{a0}{typed}")),
                format!("{rule}  =(  ..  )="),
                "  Opus 5.6".to_string(),
            ]
        };
        assert_eq!(prompt_in(&screen("")).as_deref(), Some(""));
        assert_eq!(prompt_in(&screen("/voice call")).as_deref(), Some("/voice call"));
        assert_eq!(prompt_in(&screen("my draft")).as_deref(), Some("my draft"));
        assert_eq!(call_in(&screen("")), Some(false));
    }
    #[test]
    fn a_dialog_or_old_message_is_not_the_prompt() {
        assert_eq!(prompt_in(&s(&["---", " Do you want to proceed?", " > 1. Yes", "   2. No"])), None);
        assert_eq!(prompt_in(&s(&["> /voice call", "  output"])), None);
        assert_eq!(prompt_in(&[]), None);
    }
}
