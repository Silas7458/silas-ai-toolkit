// Jarvis - a tray icon that brings up the orb; the orb starts and ends Claude
// Code's /voice call.
//
//   sign-in              one tray icon. No orb, microphone off.
//   click the tray icon  orb appears, microphone on, listening for "Hey Jarvis".
//   "Hey Jarvis"         /voice call in the open Claude Code window (opens the
//   or click the orb     Claude Code IDE icon first if none is open).
//   "Goodbye Jarvis"     hangs up the CALL, orb back to the tray, microphone off.
//   or the x             The Claude Code session is never touched.
//
// One program, no helpers. ASCII only.
#![windows_subsystem = "windows"]

mod claude;
mod desktop;
mod ears;

use ears::{Ears, Phrase, Sound};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tao::dpi::{LogicalPosition, LogicalSize, PhysicalPosition};
use tao::event::{Event, StartCause};
use tao::event_loop::{ControlFlow, EventLoopBuilder, EventLoopProxy, EventLoopWindowTarget};
use tao::platform::windows::{WindowBuilderExtWindows, WindowExtWindows};
use tao::window::{Window, WindowBuilder};
use tray_icon::menu::{Menu, MenuEvent, MenuItem};
use tray_icon::{Icon, MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};
use windows::core::{w, HSTRING};
use windows::Win32::Foundation::{GetLastError, ERROR_ALREADY_EXISTS, HWND};
use windows::Win32::Media::Speech::{ISpVoice, SpVoice};
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_ALL, COINIT_MULTITHREADED};
use windows::Win32::System::SystemInformation::GetLocalTime;
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::WindowsAndMessaging::{GetWindowLongPtrW, SetWindowLongPtrW, GWL_EXSTYLE, WS_EX_NOACTIVATE};
use wry::{WebView, WebViewBuilder};

const SIZE: f64 = 110.0;

enum Ev {
    Page(String),
    Sound(Sound),
    Call(Result<u32, String>),
    AppCall(Result<(), String>), // the same, in the desktop app
    CallOver,
    TrayClick,
    Menu(String),
}

fn home() -> PathBuf {
    std::env::current_exe().ok().and_then(|p| p.parent().map(|d| d.to_path_buf())).unwrap_or_default()
}

/// Events only (never sound, never what is on screen); kept small.
fn log(msg: &str) {
    use std::io::Write;
    let path = home().join("jarvis.log");
    let big = std::fs::metadata(&path).is_ok_and(|m| m.len() > 200_000);
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).write(true).append(!big).truncate(big).open(path) {
        let t = unsafe { GetLocalTime() };
        let _ = writeln!(f, "{}-{:02}-{:02} {:02}:{:02}:{:02} {msg}", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
    }
}

/// "Hey NAME." The name is the one line in name.txt beside the program.
fn greeting() -> String {
    let name = std::fs::read_to_string(home().join("name.txt")).unwrap_or_default();
    match name.trim() {
        "" => "Hey there.".into(),
        n => format!("Hey {n}."),
    }
}

/// Say something out loud and wait until it is finished.
fn say(text: &str) {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        if let Ok(v) = CoCreateInstance::<_, ISpVoice>(&SpVoice, None, CLSCTX_ALL) {
            let _ = v.Speak(&HSTRING::from(text), 0, None);
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Look {
    Off,
    Ready,
    Call,
}

/// A small glowing ball: grey = microphone off, blue = listening, white-hot = on a call.
fn icon(look: Look) -> Icon {
    const N: i32 = 32;
    let (edge, core) = match look {
        Look::Off => ([92, 100, 112], [150, 158, 170]),
        Look::Ready => ([20, 110, 200], [90, 200, 255]),
        Look::Call => ([40, 170, 255], [255, 255, 255]),
    };
    let mut px = Vec::with_capacity((N * N * 4) as usize);
    for y in 0..N {
        for x in 0..N {
            let (dx, dy) = (x as f32 - 15.5, y as f32 - 15.5);
            let r = (dx * dx + dy * dy).sqrt() / 14.5;
            let k = (1.0 - r).clamp(0.0, 1.0).powf(0.8);
            for c in 0..3 {
                px.push((edge[c] as f32 + (core[c] - edge[c]) as f32 * k) as u8);
            }
            px.push((((1.0 - r) * 14.5 + 0.5).clamp(0.0, 1.0) * 255.0) as u8);
        }
    }
    Icon::from_rgba(px, N as u32, N as u32).expect("icon")
}

/// Follow Claude Code's own call line, so the orb never claims a call that is over.
fn watch(pid: u32, cancel: Arc<AtomicBool>, tell: EventLoopProxy<Ev>) {
    std::thread::spawn(move || {
        let (began, mut seen, mut missing, mut refused) = (Instant::now(), false, 0, 0);
        while !cancel.load(Ordering::Relaxed) {
            std::thread::sleep(Duration::from_millis(500));
            match claude::on_call(pid) {
                Some(true) => (seen, missing) = (true, 0),
                Some(false) => missing += 1,
                None => {}
            }
            // calls are not switched on for this account in the terminal: use the app
            if !seen && claude::reply(pid, claude::CALL).is_some_and(|r| claude::not_switched_on(&r)) {
                refused += 1;
                if refused == 2 {
                    log("the terminal has no calls on this account yet: using the Claude app");
                    say("Calls are not on in the terminal for your account yet. I will use the Claude app.");
                    let r = desktop::call(|| cancel.load(Ordering::Relaxed), say, true);
                    if cancel.load(Ordering::Relaxed) {
                        desktop::hang_up();
                    } else {
                        let _ = tell.send_event(Ev::AppCall(r));
                    }
                    return;
                }
            }
            if seen && missing >= 3 {
                let _ = tell.send_event(Ev::CallOver);
                return;
            }
            if !seen && began.elapsed() > Duration::from_secs(12) {
                let _ = tell.send_event(Ev::Call(Err(match claude::reply(pid, claude::CALL) {
                    Some(why) => format!("the call did not open. Claude Code says: {why}"),
                    None => "the call did not open".into(),
                })));
                return;
            }
        }
    });
}

#[derive(Clone, Copy, PartialEq)]
enum Phase {
    Idle,
    Starting,
    OnCall,
}

struct Orb {
    view: WebView, // dropped before its window
    window: Window,
    _ears: Ears, // microphone closes with the orb
    cancel: Arc<AtomicBool>,
}

struct Jarvis {
    tell: EventLoopProxy<Ev>,
    tray: Option<TrayIcon>,
    orb: Option<Orb>,
    phase: Phase,
    mic_ok: bool,
    pid: Option<u32>, // the Claude Code window the call was started in
    in_app: bool,     // the call is in the desktop app instead
    spot: Option<PhysicalPosition<i32>>,
    last_click: Option<Instant>,
}

impl Jarvis {
    fn show(&mut self, target: &EventLoopWindowTarget<Ev>) {
        if self.orb.is_some() {
            return;
        }
        let clicked = Instant::now();
        // microphone first: it is live while the orb is still being drawn
        let tell = self.tell.clone();
        let ears = Ears::open(home().join("model"), move |s| {
            let _ = tell.send_event(Ev::Sound(s));
        });
        let window = match WindowBuilder::new()
            .with_title("Jarvis")
            .with_inner_size(LogicalSize::new(SIZE, SIZE))
            .with_decorations(false)
            .with_resizable(false)
            .with_always_on_top(true)
            .with_skip_taskbar(true)
            .with_focused(false)
            .with_visible(false)
            .build(target)
        {
            Ok(w) => w,
            Err(e) => return log(&format!("orb window failed: {e}")),
        };
        // clickable, but never takes the keyboard away from what Silas is typing in
        unsafe {
            let h = HWND(window.hwnd() as *mut _);
            SetWindowLongPtrW(h, GWL_EXSTYLE, GetWindowLongPtrW(h, GWL_EXSTYLE) | WS_EX_NOACTIVATE.0 as isize);
        }
        if let Some(p) = self.spot {
            window.set_outer_position(p);
        } else if let Some(m) = window.primary_monitor().or_else(|| window.current_monitor()) {
            let (s, f, p) = (m.size(), m.scale_factor(), m.position());
            window.set_outer_position(LogicalPosition::new(
                (p.x as f64 + s.width as f64) / f - SIZE - 16.0,
                (p.y as f64 + s.height as f64) / f - SIZE - 52.0,
            ));
        }
        let html = include_str!("../../public/overlay.html").replace("/*BUNDLE*/", include_str!("../../public/bundle.js"));
        let tell = self.tell.clone();
        let view = match WebViewBuilder::new()
            .with_html(html)
            .with_ipc_handler(move |r| {
                let _ = tell.send_event(Ev::Page(r.body().clone()));
            })
            .build(&window)
        {
            Ok(v) => v,
            Err(e) => return log(&format!("orb page failed: {e}")),
        };
        window.set_visible(true);
        log(&format!("orb drawn {} ms after the click", clicked.elapsed().as_millis()));
        self.orb = Some(Orb { view, window, _ears: ears, cancel: Arc::new(AtomicBool::new(false)) });
        self.phase = Phase::Idle;
        self.mic_ok = true;
        log("orb shown, microphone on");
        self.refresh(None);
    }

    /// Goodbye: hang up, put the orb away, close the microphone.
    fn goodbye(&mut self, why: &str) {
        let Some(orb) = self.orb.take() else { return };
        orb.cancel.store(true, Ordering::Relaxed);
        self.spot = orb.window.outer_position().ok();
        drop(orb);
        log(&format!("{why}: orb in tray, microphone off"));
        // Also covers a call Silas started by typing: the keys go to the window he
        // used last, and do nothing if no call is on.
        let pid = self.pid.take();
        if std::mem::take(&mut self.in_app) {
            if why != "the call ended" {
                std::thread::spawn(desktop::hang_up);
            }
            self.phase = Phase::Idle;
            return self.refresh(None);
        }
        if self.phase != Phase::Starting && !matches!(why, "tray click" | "the call ended") {
            std::thread::spawn(move || {
                if let Some(pid) = pid.or_else(|| claude::last_used(&[])) {
                    claude::hang_up(pid);
                }
            });
        }
        self.phase = Phase::Idle;
        self.refresh(None);
    }

    fn talk(&mut self, why: &str) {
        let Some(orb) = &self.orb else { return };
        if self.phase != Phase::Idle {
            return;
        }
        self.phase = Phase::Starting;
        log(&format!("{why}: starting /voice call"));
        let (tell, cancel) = (self.tell.clone(), orb.cancel.clone());
        std::thread::spawn(move || {
            say(&greeting()); // finishes before the call opens, so the call never hears it
            let r = claude::start(claude::CALL, &[], || cancel.load(Ordering::Relaxed));
            if !cancel.load(Ordering::Relaxed) {
                let _ = tell.send_event(Ev::Call(r));
            } else if let Ok(pid) = r {
                // Goodbye came while the call was opening. It may not be up yet, so
                // ask twice; the hang-up keys do nothing when no call is on.
                for _ in 0..2 {
                    std::thread::sleep(Duration::from_millis(2000));
                    claude::hang_up(pid);
                }
                log("goodbye came while the call was opening: hung up");
            }
        });
        self.refresh(None);
    }

    /// Make the orb and tray icon show what is really happening.
    fn refresh(&self, problem: Option<&str>) {
        let (mode, look, tip) = match (&self.orb, self.phase) {
            (None, _) => ("idle", Look::Off, "Jarvis - click to bring up the orb (microphone off)"),
            (_, Phase::OnCall) => ("call", Look::Call, "Jarvis - on a call"),
            (_, Phase::Starting) => ("starting", Look::Call, "Jarvis - starting the call"),
            _ if !self.mic_ok => ("nomic", Look::Off, "Jarvis - cannot hear the microphone. Click the orb to talk."),
            _ => ("idle", Look::Ready, "Jarvis - listening for Hey Jarvis"),
        };
        if let Some(t) = &self.tray {
            let _ = t.set_icon(Some(icon(look)));
            let _ = t.set_tooltip(Some(problem.unwrap_or(tip)));
        }
        self.script(&format!("jarvisMode('{}')", if problem.is_some() { "error" } else { mode }));
    }

    fn script(&self, js: &str) {
        if let Some(o) = &self.orb {
            let _ = o.view.evaluate_script(&format!("window.jarvisMode && {js}"));
        }
    }

    fn on(&mut self, ev: Ev, target: &EventLoopWindowTarget<Ev>, flow: &mut ControlFlow) {
        match ev {
            Ev::TrayClick => {
                // a double-click must not open and close it again
                let again = self.last_click.is_some_and(|t| t.elapsed() < Duration::from_millis(700));
                self.last_click = Some(Instant::now());
                if again {
                } else if self.orb.is_none() {
                    self.show(target);
                } else if self.phase == Phase::Idle {
                    self.goodbye("tray click");
                }
            }
            Ev::Menu(id) => match id.as_str() {
                "quit" => {
                    let busy = self.orb.is_some();
                    self.goodbye("quit");
                    if busy {
                        std::thread::sleep(Duration::from_millis(600)); // let the hang-up go out
                    }
                    log("quit");
                    self.tray = None;
                    *flow = ControlFlow::Exit;
                }
                _ => self.show(target),
            },
            Ev::Page(m) => match m.as_str() {
                "ready" => self.refresh(None),
                "drag" => {
                    if let Some(o) = &self.orb {
                        let _ = o.window.drag_window();
                    }
                }
                "talk" => self.talk("orb click"),
                "goodbye" => self.goodbye("x"),
                _ => {}
            },
            Ev::Sound(Sound::Level(m, o)) => self.script(&format!("jarvisSound({m:.3},{o:.3})")),
            Ev::Sound(Sound::Took(ms)) => log(&format!("listening {ms} ms after the click")),
            Ev::Sound(Sound::Mic(ok)) => {
                log(if ok { "microphone working" } else { "microphone NOT working, retrying" });
                self.mic_ok = ok;
                self.refresh(None);
            }
            Ev::Sound(Sound::FromSpeakers(p)) => log(&format!("ignored {p:?}: it came from the computer's speakers")),
            Ev::Sound(Sound::Heard(Phrase::Bye)) => self.goodbye("heard goodbye"),
            Ev::Sound(Sound::Heard(Phrase::Hey)) => {
                if self.phase == Phase::Idle {
                    self.talk("heard Hey Jarvis");
                } else {
                    log("heard Hey Jarvis, already on a call");
                }
            }
            Ev::Call(Ok(pid)) => {
                let Some(orb) = &self.orb else {
                    return claude::hang_up(pid); // goodbye landed in the same instant
                };
                log("call started");
                watch(pid, orb.cancel.clone(), self.tell.clone());
                self.pid = Some(pid);
                self.phase = Phase::OnCall;
                self.refresh(None);
            }
            Ev::AppCall(Ok(())) => {
                let Some(orb) = &self.orb else { return desktop::hang_up() };
                log("call started in the Claude app");
                let (cancel, tell) = (orb.cancel.clone(), self.tell.clone());
                std::thread::spawn(move || {
                    let mut missing = 0;
                    while !cancel.load(Ordering::Relaxed) && missing < 3 {
                        std::thread::sleep(Duration::from_secs(1));
                        missing = if desktop::on_call() { 0 } else { missing + 1 };
                    }
                    if !cancel.load(Ordering::Relaxed) {
                        let _ = tell.send_event(Ev::CallOver);
                    }
                });
                self.pid = None;
                self.in_app = true;
                self.phase = Phase::OnCall;
                self.refresh(None);
            }
            Ev::AppCall(Err(e)) => self.on(Ev::Call(Err(e)), target, flow),
            // Claude's own voice can end the call, and so can the keyboard
            Ev::CallOver if self.phase == Phase::OnCall => self.goodbye("the call ended"),
            Ev::CallOver => {}
            Ev::Call(Err(e)) => {
                log(&format!("call NOT started: {e}"));
                if self.orb.is_some() {
                    self.phase = Phase::Idle;
                    self.refresh(Some(&format!("Jarvis - {e}")));
                    std::thread::spawn(move || say(&format!("Sorry. {e}.")));
                }
            }
        }
    }
}

/// Checks that need no microphone and no call; results go to standard output.
fn check(args: &[String]) -> bool {
    match args.first().map(String::as_str) {
        Some("--spot") => {
            let k = ears::spotter(&home().join("model")).expect("model");
            for f in &args[1..] {
                let w = sherpa_onnx::Wave::read(f).expect("wav");
                let mut ear = ears::Ear::new(w.sample_rate());
                let mut hits = Vec::new();
                let quiet = vec![0f32; w.sample_rate() as usize];
                for c in w.samples().chunks(1600).chain(quiet.chunks(1600)) {
                    hits.extend(ear.hear(&k, c));
                }
                println!("{f} {hits:?}");
            }
        }
        // --type COMMAND [process ids to leave alone]
        Some("--type") => {
            let skip: Vec<u32> = args[2..].iter().filter_map(|a| a.parse().ok()).collect();
            println!("{:?}", claude::start(&args[1], &skip, || false));
        }
        Some("--hangup") => claude::hang_up(args[1].parse().expect("pid")),
        // --listen SECONDS: what the microphone and speakers pick up; starts nothing
        Some("--listen") => {
            let (tx, rx) = std::sync::mpsc::channel();
            let _ears = Ears::open(home().join("model"), move |s| drop(tx.send(s)));
            let (end, mut mic, mut out) = (Instant::now() + Duration::from_secs(args[1].parse().expect("seconds")), 0f32, 0f32);
            while Instant::now() < end {
                match rx.recv_timeout(Duration::from_millis(200)) {
                    Ok(Sound::Level(m, o)) => (mic, out) = (mic.max(m), out.max(o)),
                    Ok(Sound::Heard(p)) => println!("heard {p:?}"),
                    Ok(Sound::FromSpeakers(p)) => println!("ignored {p:?} from the speakers"),
                    Ok(Sound::Took(ms)) => println!("listening after {ms} ms"),
                    Ok(Sound::Mic(ok)) => println!("microphone working: {ok}"),
                    Err(_) => {}
                }
            }
            println!("loudest: microphone {mic:.2}, speakers {out:.2}");
        }
        Some("--keys") => claude::text(args[1].parse().expect("pid"), &args[2]),
        Some("--screen") => claude::screen(args[1].parse().expect("pid")).iter().for_each(|l| println!("{l}")),
        // --reply PID COMMAND: what Claude Code answered to that command
        Some("--reply") => println!("{:?}", claude::reply(args[1].parse().expect("pid"), &args[2])),
        // --app: open the desktop app and find its call button; --app call: also press it,
        // wait 8 seconds and hang up
        Some("--app") => {
            let go = args.get(1).is_some_and(|a| a == "call");
            println!("{:?}", desktop::call(|| false, |t| println!("would say: {t}"), go));
            if go {
                std::thread::sleep(Duration::from_secs(8));
                println!("on a call: {}", desktop::on_call());
                desktop::hang_up();
                std::thread::sleep(Duration::from_secs(3));
                println!("on a call after hanging up: {}", desktop::on_call());
            }
        }
        // --prompt PID: what Jarvis thinks is in the typing box
        Some("--prompt") => println!("{:?}", claude::prompt(args[1].parse().expect("pid"))),
        Some("--oncall") => println!("{:?}", claude::on_call(args[1].parse().expect("pid"))),
        Some("--which") => println!("{:?}", claude::last_used(&[])),
        _ => return false,
    }
    true
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if check(&args) {
        return;
    }
    let _only_one = unsafe {
        let m = CreateMutexW(None, true, w!("Local\\JarvisTray"));
        if GetLastError() == ERROR_ALREADY_EXISTS {
            return;
        }
        m
    };
    let event_loop = EventLoopBuilder::<Ev>::with_user_event().build();
    let tell = event_loop.create_proxy();
    TrayIconEvent::set_event_handler(Some(move |e| {
        if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = e {
            let _ = tell.send_event(Ev::TrayClick);
        }
    }));
    let tell = event_loop.create_proxy();
    MenuEvent::set_event_handler(Some(move |e: MenuEvent| {
        let _ = tell.send_event(Ev::Menu(e.id.0));
    }));
    let mut jarvis = Jarvis {
        tell: event_loop.create_proxy(),
        tray: None,
        orb: None,
        phase: Phase::Idle,
        mic_ok: true,
        pid: None,
        in_app: false,
        spot: None,
        last_click: None,
    };
    event_loop.run(move |event, target, flow| {
        *flow = ControlFlow::Wait;
        match event {
            Event::NewEvents(StartCause::Init) => {
                let menu = Menu::new();
                let _ = menu.append_items(&[
                    &MenuItem::with_id("show", "Bring up the orb", true, None),
                    &MenuItem::with_id("quit", "Quit Jarvis", true, None),
                ]);
                // at sign-in the taskbar may not be there yet, so keep trying a while
                for _ in 0..30 {
                    match TrayIconBuilder::new().with_menu(Box::new(menu.clone())).with_menu_on_left_click(false).with_icon(icon(Look::Off)).build() {
                        Ok(t) => {
                            jarvis.tray = Some(t);
                            break;
                        }
                        Err(_) => std::thread::sleep(Duration::from_secs(1)),
                    }
                }
                log(if jarvis.tray.is_some() { "started in the tray, microphone off" } else { "could not add the tray icon" });
                jarvis.refresh(None);
                std::thread::spawn(|| ears::ready(&home().join("model")).is_some());
            }
            Event::UserEvent(ev) => jarvis.on(ev, target, flow),
            _ => {}
        }
    });
}
