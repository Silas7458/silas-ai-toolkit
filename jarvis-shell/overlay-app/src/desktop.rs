// desktop.rs - the second way to make a call: the Claude desktop app.
//
// Terminal calls (/voice call) are switched on by Anthropic account by account. The
// desktop app has calls on every plan that includes Claude Code except Enterprise, so
// when the terminal refuses, Jarvis opens a session there with Claude Code's own
// "claude --desktop" and presses the app's "Talk to Claude" button through Windows'
// accessibility interface, the one screen readers use. It presses only that button and
// "End call", and never answers a question the app asks. ASCII only.

use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;
use std::thread::sleep;
use std::time::{Duration, Instant};
use windows::core::{Interface, PWSTR, VARIANT};
use windows::Win32::Foundation::{CloseHandle, BOOL, HWND, LPARAM, TRUE};
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_ALL, COINIT_MULTITHREADED};
use windows::Win32::System::Threading::{
    OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetClassNameW, GetWindowThreadProcessId, IsWindowVisible,
};

const TALK: &str = "Talk to Claude";
const END: &str = "End call";

/// The app's windows: drawn by Chromium and owned by a program called Claude.exe.
fn windows() -> Vec<HWND> {
    unsafe extern "system" fn each(h: HWND, out: LPARAM) -> BOOL {
        let out = &mut *(out.0 as *mut Vec<HWND>);
        let mut class = [0u16; 64];
        let n = GetClassNameW(h, &mut class) as usize;
        if IsWindowVisible(h).as_bool() && String::from_utf16_lossy(&class[..n]).starts_with("Chrome_WidgetWin") {
            let mut pid = 0;
            GetWindowThreadProcessId(h, Some(&mut pid));
            if let Ok(p) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) {
                let (mut path, mut len) = ([0u16; 600], 600u32);
                let ok = QueryFullProcessImageNameW(p, PROCESS_NAME_WIN32, PWSTR(path.as_mut_ptr()), &mut len).is_ok();
                let _ = CloseHandle(p);
                if ok && String::from_utf16_lossy(&path[..len as usize]).to_lowercase().ends_with("\\claude.exe") {
                    out.push(h);
                }
            }
        }
        TRUE
    }
    let mut out: Vec<HWND> = Vec::new();
    unsafe {
        let _ = EnumWindows(Some(each), LPARAM(&mut out as *mut _ as isize));
    }
    out
}

/// The button with exactly this name, if the app is showing it and it can be pressed.
fn button(name: &str) -> Option<IUIAutomationElement> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let ui: IUIAutomation = CoCreateInstance(&CUIAutomation, None, CLSCTX_ALL).ok()?;
        let named = ui.CreatePropertyCondition(UIA_NamePropertyId, &VARIANT::from(name)).ok()?;
        let kind = ui.CreatePropertyCondition(UIA_ControlTypePropertyId, &VARIANT::from(UIA_ButtonControlTypeId.0)).ok()?;
        let both = ui.CreateAndCondition(&named, &kind).ok()?;
        windows().into_iter().find_map(|h| {
            let e = ui.ElementFromHandle(h).ok()?.FindFirst(TreeScope_Descendants, &both).ok()?;
            e.CurrentIsEnabled().is_ok_and(|b| b.as_bool()).then_some(e)
        })
    }
}

fn press(name: &str) -> bool {
    let Some(b) = button(name) else { return false };
    unsafe {
        b.GetCurrentPattern(UIA_InvokePatternId)
            .and_then(|p| p.cast::<IUIAutomationInvokePattern>())
            .and_then(|p| p.Invoke())
            .is_ok()
    }
}

fn wait(limit: u64, stop: &impl Fn() -> bool, ok: impl Fn() -> bool) -> bool {
    let t = Instant::now();
    while t.elapsed() < Duration::from_secs(limit) && !stop() {
        if ok() {
            return true;
        }
        sleep(Duration::from_millis(500));
    }
    false
}

/// Open a session in the app, in the folder Claude windows use.
fn open() -> Result<(), String> {
    let home = PathBuf::from(std::env::var("USERPROFILE").unwrap_or_default());
    let folder = Some(home.join("Claude")).filter(|f| f.is_dir()).unwrap_or(home.clone());
    let native = home.join(".local\\bin\\claude.exe");
    let exe = if native.exists() { native } else { "claude.exe".into() };
    // it insists on a real console, so cmd gives it one: minimized, gone in a second
    let ok = Command::new("cmd.exe")
        .raw_arg(format!("/c start \"Claude\" /min /wait \"{}\" --desktop", exe.display()))
        .current_dir(folder)
        .creation_flags(0x0800_0000) // no window for cmd itself
        .status()
        .is_ok_and(|s| s.success());
    ok.then_some(()).ok_or("the Claude desktop app did not open".into())
}

/// Start a call in the app. `stop` is checked all the way through.
pub fn call(stop: impl Fn() -> bool, tell: impl Fn(&str), press_it: bool) -> Result<(), String> {
    if on_call() {
        return Ok(());
    }
    open()?;
    sleep(Duration::from_secs(3)); // the app may still show the previous session's button
    if !wait(15, &stop, || button(TALK).is_some()) && !stop() && !windows().is_empty() {
        tell("The Claude app needs you. Sign in, or answer what it asks, and I will carry on.");
    }
    if !wait(120, &stop, || button(TALK).is_some()) {
        return Err(if stop() {
            "cancelled".into()
        } else if windows().is_empty() {
            "the Claude desktop app is not installed or did not open".into()
        } else {
            "the Claude app is open, but its Talk to Claude button is not there yet. Sign in, answer anything it asks, then try again".into()
        });
    }
    if !press_it {
        return Ok(());
    }
    if press(TALK) && wait(8, &stop, on_call) {
        return Ok(());
    }
    // the first time, the app asks a question or two; those are the person's to answer
    if !stop() {
        tell("The Claude app is asking you something. Please answer it on the screen.");
    }
    if wait(90, &stop, on_call) {
        return Ok(());
    }
    Err(if stop() { "cancelled".into() } else { "the Claude app did not start the call. Press Talk to Claude there".into() })
}

pub fn on_call() -> bool {
    button(END).is_some()
}

pub fn hang_up() {
    press(END);
}
