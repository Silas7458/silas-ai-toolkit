// orb-overlay - a small, frameless, always-on-top, no-taskbar floating orb.
// Draggable (press anywhere) and closeable (x button), pinned bottom-right.
// Replaces the Chrome hack that would not hold always-on-top on Windows.
// ASCII only.
#![windows_subsystem = "windows"] // no console window

use tao::dpi::{LogicalPosition, LogicalSize};
use tao::event::{Event, WindowEvent};
use tao::event_loop::{ControlFlow, EventLoopBuilder};
use tao::platform::windows::{WindowBuilderExtWindows, WindowExtWindows};
use tao::window::WindowBuilder;
use wry::WebViewBuilder;

// Make the orb a no-activate overlay: it stays visible and clickable, but it
// NEVER takes keyboard focus. Without this the always-on-top orb holds the
// foreground and the wake listener cannot focus the Brother terminal to type
// /voice call (proven S#458: SetForegroundWindow/SwitchToThisWindow both fail
// against it).
const GWL_EXSTYLE: i32 = -20;
const WS_EX_NOACTIVATE: isize = 0x0800_0000;
#[link(name = "user32")]
extern "system" {
    fn GetWindowLongPtrW(hwnd: isize, index: i32) -> isize;
    fn SetWindowLongPtrW(hwnd: isize, index: i32, new: isize) -> isize;
}
fn make_no_activate(hwnd: isize) {
    unsafe {
        let ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex | WS_EX_NOACTIVATE);
    }
}

const URL: &str = "http://localhost:4178/overlay.html";
const W: f64 = 110.0; // pet-sized
const H: f64 = 110.0;

#[derive(Debug)]
enum UserEvent {
    Drag,
    Hangup, // x button: end the voice call, leave everything else running
    Close,  // right-click: fully close the orb
}

const INJECT_PS1: &str = "C:\\Users\\silas\\silas-ai-toolkit\\jarvis-shell\\wake\\inject.ps1";
// Written right before a DELIBERATE close (right-click) so the launcher can tell
// a real shutdown from a crash: no sentinel => crash => restart the orb, keep the mic.
const ORB_CLOSE_FLAG: &str = "C:\\Users\\silas\\silas-ai-toolkit\\jarvis-shell\\wake\\.orb-close";
const JARVIS_LOG: &str = "C:\\Users\\silas\\silas-ai-toolkit\\jarvis-shell\\wake\\jarvis.log";

fn log_orb(msg: &str) {
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(JARVIS_LOG) {
        use std::io::Write;
        let _ = writeln!(f, "[orb] {}", msg);
    }
}

fn main() -> wry::Result<()> {
    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let proxy = event_loop.create_proxy();

    let window = WindowBuilder::new()
        .with_title("Brother Orb")
        .with_inner_size(LogicalSize::new(W, H))
        .with_decorations(false)
        .with_resizable(false)
        .with_always_on_top(true)
        .with_skip_taskbar(true)
        .with_focused(false) // do not steal focus when the orb appears
        .build(&event_loop)
        .expect("failed to build window");

    // Keep the orb from holding the foreground (proven: this is what lets the
    // call land in the terminal; with_focused(false) alone does NOT prevent it).
    // Mouse clicks still reach a no-activate window (NOACTIVATE blocks keyboard
    // activation, not mouse routing).
    make_no_activate(window.hwnd());

    // Position bottom-right using the monitor the window actually landed on
    // (primary_monitor() can be None before a window exists -> was centering it).
    if let Some(m) = window.current_monitor() {
        let s = m.size();
        let f = m.scale_factor();
        let mp = m.position();
        let lw = s.width as f64 / f;
        let lh = s.height as f64 / f;
        let ox = mp.x as f64 / f;
        let oy = mp.y as f64 / f;
        window.set_outer_position(LogicalPosition::new(
            ox + lw - W - 16.0,
            oy + lh - H - 52.0, // clear the taskbar
        ));
    }

    let _webview = WebViewBuilder::new()
        .with_url(URL)
        .with_ipc_handler(move |req| {
            let body = req.body().as_str();
            // log every control the webview sends, so a click that does (or does
            // not) reach the orb is visible in jarvis.log
            if body == "hangup" || body == "close" {
                log_orb(&format!("ipc: {}", body));
            }
            match body {
                "drag" => {
                    let _ = proxy.send_event(UserEvent::Drag);
                }
                "hangup" => {
                    let _ = proxy.send_event(UserEvent::Hangup);
                }
                "close" => {
                    let _ = proxy.send_event(UserEvent::Close);
                }
                _ => {}
            }
        })
        .build(&window)?;

    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        match event {
            Event::UserEvent(UserEvent::Drag) => {
                let _ = window.drag_window();
            }
            Event::UserEvent(UserEvent::Hangup) => {
                // end the call only: inject.ps1 maps "/voice hangup" to the Ctrl+X H hotkey
                let _ = std::process::Command::new("powershell")
                    .args([
                        "-NoProfile",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-File",
                        INJECT_PS1,
                        "/voice hangup",
                        "-NoLaunch",
                    ])
                    .spawn();
            }
            Event::UserEvent(UserEvent::Close) => {
                // mark this exit as a DELIBERATE close so the launcher tears down
                // instead of treating it as a crash and restarting the orb
                let _ = std::fs::write(ORB_CLOSE_FLAG, "1");
                // closing the orb ALSO hangs up the call, so it never orphans one
                let _ = std::process::Command::new("powershell")
                    .args([
                        "-NoProfile",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-File",
                        INJECT_PS1,
                        "/voice hangup",
                        "-NoLaunch",
                    ])
                    .spawn();
                *control_flow = ControlFlow::Exit;
            }
            Event::WindowEvent {
                event: WindowEvent::CloseRequested,
                ..
            } => {
                // a graceful OS close (e.g. Task Manager "end task") is deliberate:
                // mark it so the launcher tears down instead of resurrecting the orb
                let _ = std::fs::write(ORB_CLOSE_FLAG, "1");
                *control_flow = ControlFlow::Exit;
            }
            _ => {}
        }
    });
}
