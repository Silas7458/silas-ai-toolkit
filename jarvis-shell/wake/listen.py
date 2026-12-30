# listen.py - Phase 2: the wake word, live.
#
# Listens to the default microphone LOCALLY and offline (openwakeword runs on
# this machine; no audio is recorded, saved, or sent anywhere). When it hears
# "Hey Jarvis" it broadcasts {"type":"wake"} over a localhost-only WebSocket
# (ws://127.0.0.1:4179) that the orb page connects to. Ctrl+C to stop.
#
# Privacy: the only thing that ever leaves this process is the word "wake" plus
# a confidence score. The audio buffer is 80ms long and is overwritten, never
# stored. ASCII only.

import json
import os
import socket
import subprocess
import sys
import threading
import time
from collections import deque

import numpy as np
import sounddevice as sd
from openwakeword.model import Model
from websockets.sync.server import serve

import speaker  # local: offline speaker verification (fail-open)

# --inject: on wake, also type /voice call into the Brother terminal via
# inject.ps1 (opt-in, so the wake word never sends surprise keystrokes).
INJECT = "--inject" in sys.argv
INJECT_PS1 = os.path.join(os.path.dirname(os.path.abspath(__file__)), "inject.ps1")
CREATE_NO_WINDOW = 0x08000000

# inject.ps1 sets this marker when a call starts and clears it on hangup. While
# it is fresh, the wake word is suppressed so a call cannot be double-triggered.
CALL_FLAG = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".call-active")
CALL_STALE_S = 900  # ignore a marker older than this (missed-hangup safety net)


def call_active():
    try:
        if not os.path.exists(CALL_FLAG):
            return False
        if (time.time() - os.path.getmtime(CALL_FLAG)) > CALL_STALE_S:
            os.remove(CALL_FLAG)  # stale -> auto-recover so wake never gets stuck off
            return False
        return True
    except Exception:
        return False


# Single-instance lock: bind a dedicated port. If it is already taken, another
# wake listener is running, so this one exits instead of double-reading the mic
# and double-firing the wake (the S455 double-listener failure mode).
LOCK_PORT = 4180
_lock_sock = None


def acquire_single_instance():
    global _lock_sock
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        s.bind(("127.0.0.1", LOCK_PORT))
        s.listen(1)
        _lock_sock = s  # keep a reference for the whole process lifetime
        return True
    except OSError:
        try:
            s.close()
        except Exception:
            pass
        return False


LOG_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "jarvis.log")
LOG_MAX = 500_000  # bytes; keep the log bounded so it never fills the disk


def log_line(msg):
    try:
        if os.path.exists(LOG_PATH) and os.path.getsize(LOG_PATH) > LOG_MAX:
            with open(LOG_PATH, "r", encoding="ascii", errors="replace") as f:
                data = f.read()
            with open(LOG_PATH, "w", encoding="ascii", errors="replace") as f:
                f.write(data[-200_000:])  # keep the most recent tail
        with open(LOG_PATH, "a", encoding="ascii", errors="replace") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S") + " [listen] " + msg + "\n")
    except Exception:
        pass


def fire_injector():
    try:
        subprocess.Popen(
            ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", INJECT_PS1],
            creationflags=CREATE_NO_WINDOW,
        )
    except Exception as e:
        print(f"inject failed: {e}", flush=True)


# greeting OFF by default - it bled into the call's speech recognizer and
# garbled transcription. Opt back in with --greet.
GREET = "--greet" in sys.argv
GREETING = "Hey Silas."

# Speaker gate: only wake for Silas's ENROLLED voice (speaker.py), so the TV,
# music, or another person can't open a call. On by default; disable with
# --no-speaker. Loaded once; FAIL-OPEN if not enrolled or the model is missing.
SPEAKER_GATE = "--no-speaker" not in sys.argv
SPEAKER_THRESHOLD = float(os.environ.get("JARVIS_SPEAKER_THRESHOLD", "0.45"))
_voiceprint = speaker.load_voiceprint() if SPEAKER_GATE else None
AUDIO_RING = deque(maxlen=25)   # ~2s of recent 80ms blocks, snapshotted on wake


def speak_blocking(text):
    # Speak and WAIT until the TTS finishes (subprocess.run blocks). Run only on
    # a worker thread so the audio callback is never blocked.
    try:
        subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             f"Add-Type -AssemblyName System.Speech; (New-Object System.Speech.Synthesis.SpeechSynthesizer).Speak('{text}')"],
            creationflags=CREATE_NO_WINDOW, timeout=8,
        )
    except Exception as e:
        print(f"greet failed: {e}", flush=True)


def handle_wake(wav=None, score=0.0):
    # SPEAKER GATE: if a voiceprint is enrolled, only proceed when the wake came
    # from Silas's voice. Fail-open (proceed) whenever we cannot decide.
    if SPEAKER_GATE and _voiceprint is not None and wav is not None:
        decision, sim = speaker.verify(wav, _voiceprint, SPEAKER_THRESHOLD)
        if decision is False:
            print(f"WAKE rejected - not your voice (sim {sim:.2f} < {SPEAKER_THRESHOLD})", flush=True)
            log_line(f"wake IGNORED - voice {sim:.2f} < {SPEAKER_THRESHOLD} (not the enrolled speaker)")
            return
        if decision is True:
            log_line(f"wake voice-matched (sim {sim:.2f})")
    # Only now does the orb react - so it ignores the TV / other voices too.
    broadcast({"type": "wake", "score": round(score, 3)})
    # Greeting first, and it FINISHES before the call starts, so the spoken
    # "Hey Silas" never bleeds into the voice call's speech recognizer. Then the
    # call is typed into the Brother terminal.
    if GREET:
        speak_blocking(GREETING)
        time.sleep(0.25)
    if INJECT:
        fire_injector()

WS_HOST = "127.0.0.1"
WS_PORT = 4179
SAMPLE_RATE = 16000
BLOCK = 1280            # 80ms at 16kHz (openwakeword's step)
THRESHOLD = 0.5
REFRACTORY_S = 2.0      # ignore repeats within this window

# live audio levels (0..1) streamed to the orb so it reacts to real talking
mic_level = 0.0
out_level = 0.0
level_lock = threading.Lock()


def rms_level(float_samples, gain):
    if float_samples.size == 0:
        return 0.0
    r = float(np.sqrt(np.mean(float_samples * float_samples)))
    v = r * gain
    return 1.0 if v > 1.0 else (0.0 if v < 0.0 else v)

clients = set()
clients_lock = threading.Lock()


def broadcast(obj):
    data = json.dumps(obj)
    with clients_lock:
        dead = []
        for ws in clients:
            try:
                ws.send(data)
            except Exception:
                dead.append(ws)
        for ws in dead:
            clients.discard(ws)


def ws_handler(ws):
    with clients_lock:
        clients.add(ws)
    try:
        for _ in ws:  # keep the connection open; we don't expect inbound messages
            pass
    except Exception:
        pass
    finally:
        with clients_lock:
            clients.discard(ws)


def run_ws_server():
    with serve(ws_handler, WS_HOST, WS_PORT) as server:
        server.serve_forever()


def main():
    if not acquire_single_instance():
        print("another wake listener is already running - exiting", flush=True)
        return
    print("loading hey_jarvis model ...", flush=True)
    model = Model(wakeword_models=["hey_jarvis"], inference_framework="onnx")

    threading.Thread(target=run_ws_server, daemon=True).start()
    print(f"wake socket on ws://{WS_HOST}:{WS_PORT}", flush=True)

    last_fire = 0.0
    suppressed = 0   # consecutive wakes ignored because a call looked active

    def callback(indata, frames, time_info, status):
        nonlocal last_fire, suppressed
        if status:
            print(f"audio status: {status}", file=sys.stderr, flush=True)
        mono = indata[:, 0] if indata.ndim > 1 else indata
        global mic_level
        with level_lock:
            # mic runs much quieter than loopback, so a high gain to match
            mic_level = rms_level(mono.astype(np.float32) / 32768.0, 18.0)
        AUDIO_RING.append(mono.copy())   # recent audio for the speaker gate
        scores = model.predict(mono)
        s = float(scores.get("hey_jarvis", 0.0))
        now = time.time()
        if s >= THRESHOLD and (now - last_fire) > REFRACTORY_S:
            if call_active():
                suppressed += 1
                last_fire = now  # debounce, but count the attempt
                log_line(f"wake ignored - call active (attempt {suppressed})")
                if suppressed < 2:
                    return
                # the user keeps asking -> the marker is almost certainly stale
                # (a call that never started, or ended without the orb x). Clear it
                # and fire, so a stuck marker can never lock the wake word out.
                try:
                    os.remove(CALL_FLAG)
                except Exception:
                    pass
                log_line("repeated wakes -> cleared stale call marker, firing")
            suppressed = 0
            last_fire = now
            print(f"WAKE  (hey jarvis {s:.2f})", flush=True)
            log_line(f"WAKE score={s:.3f} -> speaker-check + greet + /voice call")
            # snapshot the recent audio (the "Hey Jarvis" utterance) for the
            # speaker gate; greet + inject run on a worker so the callback stays live
            recent = np.concatenate(list(AUDIO_RING)).astype(np.int16) if len(AUDIO_RING) else None
            threading.Thread(target=handle_wake, args=(recent, s), daemon=True).start()

    print(f"inject mode: {'ON - wake types /voice call into the Brother terminal' if INJECT else 'off (orb only)'}", flush=True)
    _gate = ("ON (enrolled) - wakes only for your voice"
             if (SPEAKER_GATE and _voiceprint is not None and speaker.available())
             else ("not enrolled yet (run enroll.cmd) - wakes for any voice" if SPEAKER_GATE else "OFF (--no-speaker)"))
    print(f"speaker gate: {_gate}", flush=True)
    log_line(f"speaker gate: {_gate}")
    # loopback capture of system output (Brother's voice) via soundcard (WASAPI),
    # so the orb pulses when he speaks. Runs in its own thread (blocking record).
    def loopback_thread():
        global out_level
        try:
            import soundcard as sc
            spk = sc.default_speaker()
            loop = sc.get_microphone(spk.name, include_loopback=True)
            with loop.recorder(samplerate=48000, channels=2, blocksize=1024) as rec:
                print("loopback capture (Brother's voice): ON", flush=True)
                while True:
                    data = rec.record(numframes=1024)  # float32, -1..1
                    lvl = rms_level(data.flatten(), 3.0)
                    with level_lock:
                        out_level = lvl
        except Exception as e:
            print(f"loopback unavailable ({e}); orb reacts to your mic only", flush=True)

    threading.Thread(target=loopback_thread, daemon=True).start()

    def audio_broadcaster():
        while True:
            with level_lock:
                m, o = mic_level, out_level
            broadcast({"type": "audio", "mic": round(m, 3), "out": round(o, 3)})
            time.sleep(0.06)

    threading.Thread(target=audio_broadcaster, daemon=True).start()

    print("LISTENING - say 'Hey Jarvis'  (Ctrl+C to stop). Mic is local/offline; no audio is saved.", flush=True)
    log_line("listening - armed (mic open, wake model loaded)")
    # Mic-open retry: at boot the audio device may not be ready yet. Keep trying
    # instead of dying, and recover if the device drops out later.
    attempts = 0
    while True:
        try:
            with sd.InputStream(samplerate=SAMPLE_RATE, channels=1, dtype="int16", blocksize=BLOCK, callback=callback):
                attempts = 0
                while True:
                    time.sleep(0.5)
        except Exception as e:
            attempts += 1
            # never give up: keep retrying so the listener recovers on its own
            # whenever the mic comes back (device unplugged/replugged, driver reset).
            if attempts <= 3 or attempts % 20 == 0:
                print(f"mic open failed ({e}); retry {attempts} in 3s", flush=True)
                log_line(f"mic open failed (attempt {attempts}) - will keep retrying")
            time.sleep(3)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("stopped", flush=True)
