// ears.rs - the microphone, open ONLY while the orb is on screen.
//
// Everything is local and offline. Sound is held in memory just long enough to
// check it for the phrases below, then dropped; nothing is recorded to disk or
// sent anywhere. The computer's own speaker output is checked the same way, so a
// phrase that came out of the speakers (a video, or Claude's voice on the call)
// is not mistaken for Silas. ASCII only.

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, SampleFormat, SizedSample};
use sherpa_onnx::{KeywordSpotter, KeywordSpotterConfig, OnlineStream};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::Arc;
use std::time::{Duration, Instant};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Phrase {
    Hey,
    Bye,
}

pub enum Sound {
    Heard(Phrase),
    FromSpeakers(Phrase),
    Level(f32, f32),
    Mic(bool),
}

// Phrases, spelled in the model's word pieces (the escaped mark starts a word).
// ":" is how hard to favor a phrase, "#" how sure to be. Goodbye is the looser one:
// a wrong goodbye only hangs up, a wrong hey opens a call.
const PHRASES: &str = "\u{2581}HE Y \u{2581}JA R VI S :1.5 #0.2 @hey
\u{2581}GOOD B Y E \u{2581}JA R VI S :2.0 #0.12 @bye
\u{2581}GOOD \u{2581}BY E \u{2581}JA R VI S :2.0 #0.12 @bye
\u{2581}B Y E \u{2581}JA R VI S :2.0 #0.12 @bye
\u{2581}BY E \u{2581}JA R VI S :2.0 #0.12 @bye
\u{2581}JA R VI S \u{2581}GOOD B Y E :2.0 #0.12 @bye
\u{2581}JA R VI S \u{2581}GOOD \u{2581}BY E :2.0 #0.12 @bye
\u{2581}JA R VI S \u{2581}S H U T \u{2581}DOWN :2.0 #0.12 @bye
\u{2581}JA R VI S \u{2581}S H U T D OW N :2.0 #0.12 @bye
";

pub fn spotter(model: &Path) -> Option<KeywordSpotter> {
    let file = |n: &str| Some(model.join(n).to_string_lossy().into_owned());
    let mut c = KeywordSpotterConfig::default();
    c.model_config.transducer.encoder = file("encoder.onnx");
    c.model_config.transducer.decoder = file("decoder.onnx");
    c.model_config.transducer.joiner = file("joiner.onnx");
    c.model_config.tokens = file("tokens.txt");
    c.model_config.num_threads = 1;
    c.keywords_score = 1.5;
    c.keywords_threshold = 0.2;
    c.keywords_buf = Some(PHRASES.into());
    if !model.join("encoder.onnx").exists() {
        return None;
    }
    KeywordSpotter::create(&c)
}

pub fn feed(k: &KeywordSpotter, s: &OnlineStream, rate: i32, audio: &[f32]) -> Option<Phrase> {
    s.accept_waveform(rate, audio);
    let mut hit = None;
    while k.is_ready(s) {
        k.decode(s);
        if let Some(r) = k.get_result(s) {
            match r.keyword.as_str() {
                "hey" => hit = Some(Phrase::Hey),
                "bye" => hit = Some(Phrase::Bye),
                _ => continue,
            }
            k.reset(s);
        }
    }
    hit
}

type Packet = (bool, Vec<f32>); // (from the microphone?, first channel)

fn open(dev: &cpal::Device, mic: bool, tx: Sender<Packet>, dead: Arc<AtomicBool>) -> Result<(cpal::Stream, i32), String> {
    fn build<T: SizedSample>(
        dev: &cpal::Device, cfg: cpal::StreamConfig, ch: usize, mic: bool, tx: Sender<Packet>, dead: Arc<AtomicBool>,
    ) -> Result<cpal::Stream, cpal::Error>
    where
        f32: FromSample<T>,
    {
        dev.build_input_stream(
            cfg,
            move |d: &[T], _: &_| {
                let _ = tx.send((mic, d.iter().step_by(ch).map(|s| cpal::Sample::from_sample(*s)).collect()));
            },
            move |e: cpal::Error| {
                if !matches!(e.kind(), cpal::ErrorKind::Xrun | cpal::ErrorKind::RealtimeDenied) {
                    dead.store(true, Ordering::Relaxed);
                }
            },
            None,
        )
    }
    let cfg = if mic { dev.default_input_config() } else { dev.default_output_config() }.map_err(|e| e.to_string())?;
    let (rate, ch) = (cfg.sample_rate() as i32, cfg.channels().max(1) as usize);
    let fmt = cfg.sample_format();
    let sc: cpal::StreamConfig = cfg.into();
    let s = match fmt {
        SampleFormat::F32 => build::<f32>(dev, sc, ch, mic, tx, dead),
        SampleFormat::I16 => build::<i16>(dev, sc, ch, mic, tx, dead),
        SampleFormat::I32 => build::<i32>(dev, sc, ch, mic, tx, dead),
        f => return Err(format!("sound format {f}")),
    }
    .map_err(|e| e.to_string())?;
    s.play().map_err(|e| e.to_string())?;
    Ok((s, rate))
}

fn level(a: &[f32], gain: f32) -> f32 {
    if a.is_empty() { 0.0 } else { ((a.iter().map(|x| x * x).sum::<f32>() / a.len() as f32).sqrt() * gain).min(1.0) }
}

/// Listening lasts exactly as long as this value lives; dropping it closes the mic.
pub struct Ears(Arc<AtomicBool>);

impl Drop for Ears {
    fn drop(&mut self) {
        self.0.store(true, Ordering::Relaxed);
    }
}

impl Ears {
    pub fn open(model: std::path::PathBuf, tell: impl Fn(Sound) + Send + 'static) -> Ears {
        let stop = Arc::new(AtomicBool::new(false));
        let s = stop.clone();
        std::thread::spawn(move || listen(&model, &s, tell));
        Ears(stop)
    }
}

fn listen(model: &Path, stop: &AtomicBool, tell: impl Fn(Sound)) {
    let stopped = || stop.load(Ordering::Relaxed);
    let Some(k) = spotter(model) else {
        tell(Sound::Mic(false));
        return;
    };
    let host = cpal::default_host();
    let mut working = None; // last mic status told
    while !stopped() {
        let (tx, rx) = channel();
        let dead = Arc::new(AtomicBool::new(false));
        let mic = host.default_input_device().ok_or("no microphone".to_string()).and_then(|d| open(&d, true, tx.clone(), dead.clone()));
        let out = host.default_output_device().and_then(|d| open(&d, false, tx, dead.clone()).ok());
        let (mic_s, out_s) = (k.create_stream(), k.create_stream());
        let (mut last_sound, mut last_tell) = (Instant::now(), Instant::now());
        let (mut m, mut o) = (0f32, 0f32);
        let mut pending: Option<(Phrase, Instant)> = None;
        let mut speakers: Option<(Phrase, Instant)> = None;
        while let Ok((_, mic_rate)) = &mic {
            if stopped() || dead.load(Ordering::Relaxed) || last_sound.elapsed() > Duration::from_secs(3) {
                break; // turned off, or the device changed or went quiet: reopen
            }
            match rx.recv_timeout(Duration::from_millis(60)) {
                Ok((true, a)) => {
                    last_sound = Instant::now();
                    if working != Some(true) {
                        working = Some(true);
                        tell(Sound::Mic(true));
                    }
                    m = m.max(level(&a, 18.0));
                    if let Some(p) = feed(&k, &mic_s, *mic_rate, &a) {
                        pending = Some((p, Instant::now()));
                    }
                }
                Ok((false, a)) => {
                    o = o.max(level(&a, 3.0));
                    if let Some(p) = feed(&k, &out_s, out.as_ref().map_or(48000, |x| x.1), &a) {
                        speakers = Some((p, Instant::now()));
                    }
                }
                Err(_) => {}
            }
            // hold a hit briefly so the speaker copy, if there is one, can show up
            if let Some((p, at)) = pending {
                if at.elapsed() > Duration::from_millis(350) {
                    pending = None;
                    let echo = speakers.is_some_and(|(q, t)| q == p && t.elapsed() < Duration::from_millis(2500));
                    tell(if echo { Sound::FromSpeakers(p) } else { Sound::Heard(p) });
                }
            }
            if last_tell.elapsed() > Duration::from_millis(60) {
                last_tell = Instant::now();
                tell(Sound::Level(m, o));
                (m, o) = (0.0, 0.0);
            }
        }
        if stopped() {
            break;
        }
        if mic.is_err() || last_sound.elapsed() > Duration::from_secs(3) {
            if working != Some(false) {
                working = Some(false);
                tell(Sound::Mic(false));
            }
            std::thread::sleep(Duration::from_secs(2));
        }
    }
}
