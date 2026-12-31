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
use std::sync::{Arc, OnceLock};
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
    Took(u128), // milliseconds from the click to the first sound
}

// Phrases, spelled in the model's word pieces (the escaped mark starts a word).
// ":" is how hard to favor a phrase, "#" how sure to be; both were tuned on
// continuous speech with look-alike sentences.
const PHRASES: &str = "\u{2581}HE Y \u{2581}JA R VI S :1.5 #0.2 @hey
\u{2581}HE LL O \u{2581}JA R VI S :1.5 #0.2 @hey
\u{2581}HE L LO \u{2581}JA R VI S :1.5 #0.2 @hey
\u{2581}GOOD B Y E \u{2581}JA R VI S :1.0 #0.25 @bye
\u{2581}GOOD \u{2581}BY E \u{2581}JA R VI S :1.0 #0.25 @bye
\u{2581}JA R VI S \u{2581}GOOD B Y E :1.0 #0.25 @bye
\u{2581}JA R VI S \u{2581}GOOD \u{2581}BY E :1.0 #0.25 @bye
\u{2581}JA R VI S \u{2581}S H U T \u{2581}DOWN :1.0 #0.25 @bye
\u{2581}JA R VI S \u{2581}S H U T D OW N :1.0 #0.25 @bye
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

/// The phrase model, loaded once and kept, so a click does not wait for it.
/// Loading it does not touch the microphone.
pub fn ready(model: &Path) -> Option<&'static KeywordSpotter> {
    static MODEL: OnceLock<Option<KeywordSpotter>> = OnceLock::new();
    MODEL.get_or_init(|| spotter(model)).as_ref()
}

/// Listens to one continuous sound source.
///
/// The model finds a phrase reliably only near the start of a stream: after other
/// talking, one long stream missed 7 of 24. So a fresh stream starts every half
/// second and lives 2.5 seconds, and every phrase falls whole inside one of them
/// (24 of 24). A trace of noise covers the pure silence noise filters send.
pub struct Ear {
    rate: i32,
    streams: Vec<(usize, OnlineStream)>,
    at: usize,
    quiet_until: usize,
    seed: u32,
}

impl Ear {
    pub fn new(rate: i32) -> Ear {
        Ear { rate, streams: Vec::new(), at: 0, quiet_until: 0, seed: 1 }
    }

    fn noisy(&mut self, audio: impl Iterator<Item = f32>) -> Vec<f32> {
        audio
            .map(|x| {
                self.seed = self.seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                x + (self.seed as f32 / u32::MAX as f32 - 0.5) * 0.002
            })
            .collect()
    }

    pub fn hear(&mut self, k: &KeywordSpotter, audio: &[f32]) -> Option<Phrase> {
        let second = self.rate as usize;
        if self.streams.last().is_none_or(|(t, _)| self.at - t >= second / 2) {
            let lead = self.noisy(std::iter::repeat_n(0.0, second / 2));
            let s = k.create_stream();
            s.accept_waveform(self.rate, &lead);
            self.streams.push((self.at, s));
        }
        let now = self.at;
        self.streams.retain(|(t, _)| now - t < second * 5 / 2);
        let audio = self.noisy(audio.iter().copied());
        self.at += audio.len();
        let mut hit = None;
        for (_, s) in &self.streams {
            s.accept_waveform(self.rate, &audio);
            while k.is_ready(s) {
                k.decode(s);
                match k.get_result(s).map(|r| r.keyword).as_deref() {
                    Some("hey") => hit = Some(Phrase::Hey),
                    Some("bye") => hit = Some(Phrase::Bye),
                    _ => continue,
                }
                k.reset(s);
            }
        }
        // neighboring streams hear the same phrase: count it once
        if hit.is_some() && self.at >= self.quiet_until {
            self.quiet_until = self.at + second * 3 / 2;
            return hit;
        }
        None
    }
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
    let asked = Instant::now();
    let stopped = || stop.load(Ordering::Relaxed);
    let Some(k) = ready(model) else {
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
        let mut mic_ear = Ear::new(mic.as_ref().map_or(48000, |x| x.1));
        let mut out_ear = Ear::new(out.as_ref().map_or(48000, |x| x.1));
        let (mut last_sound, mut last_tell) = (Instant::now(), Instant::now());
        let (mut m, mut o) = (0f32, 0f32);
        let mut pending: Option<(Phrase, Instant)> = None;
        let mut speakers: Option<(Phrase, Instant)> = None;
        while mic.is_ok() {
            if stopped() || dead.load(Ordering::Relaxed) || last_sound.elapsed() > Duration::from_secs(3) {
                break; // turned off, or the device changed or went quiet: reopen
            }
            match rx.recv_timeout(Duration::from_millis(60)) {
                Ok((true, a)) => {
                    last_sound = Instant::now();
                    if working != Some(true) {
                        if working.is_none() {
                            tell(Sound::Took(asked.elapsed().as_millis()));
                        }
                        working = Some(true);
                        tell(Sound::Mic(true));
                    }
                    m = m.max(level(&a, 18.0));
                    if let Some(p) = mic_ear.hear(k, &a) {
                        pending = Some((p, Instant::now()));
                    }
                }
                Ok((false, a)) => {
                    o = o.max(level(&a, 3.0));
                    if let Some(p) = out_ear.hear(k, &a) {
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
