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
import subprocess
import sys
import threading
import time

import numpy as np
import sounddevice as sd
from openwakeword.model import Model
from websockets.sync.server import serve

# --inject: on wake, also type /voice call into the Brother terminal via
# inject.ps1 (opt-in, so the wake word never sends surprise keystrokes).
INJECT = "--inject" in sys.argv
INJECT_PS1 = os.path.join(os.path.dirname(os.path.abspath(__file__)), "inject.ps1")
CREATE_NO_WINDOW = 0x08000000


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


def greet():
    try:
        subprocess.Popen(
            ["powershell", "-NoProfile", "-Command",
             f"Add-Type -AssemblyName System.Speech; (New-Object System.Speech.Synthesis.SpeechSynthesizer).Speak('{GREETING}')"],
            creationflags=CREATE_NO_WINDOW,
        )
    except Exception as e:
        print(f"greet failed: {e}", flush=True)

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
    print("loading hey_jarvis model ...", flush=True)
    model = Model(wakeword_models=["hey_jarvis"], inference_framework="onnx")

    threading.Thread(target=run_ws_server, daemon=True).start()
    print(f"wake socket on ws://{WS_HOST}:{WS_PORT}", flush=True)

    last_fire = 0.0

    def callback(indata, frames, time_info, status):
        nonlocal last_fire
        if status:
            print(f"audio status: {status}", file=sys.stderr, flush=True)
        mono = indata[:, 0] if indata.ndim > 1 else indata
        global mic_level
        with level_lock:
            # mic runs much quieter than loopback, so a high gain to match
            mic_level = rms_level(mono.astype(np.float32) / 32768.0, 18.0)
        scores = model.predict(mono)
        s = float(scores.get("hey_jarvis", 0.0))
        now = time.time()
        if s >= THRESHOLD and (now - last_fire) > REFRACTORY_S:
            last_fire = now
            print(f"WAKE  (hey jarvis {s:.2f})", flush=True)
            broadcast({"type": "wake", "score": round(s, 3)})
            if GREET:
                greet()
            if INJECT:
                fire_injector()

    print(f"inject mode: {'ON - wake types /voice call into the Brother terminal' if INJECT else 'off (orb only)'}", flush=True)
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
    with sd.InputStream(samplerate=SAMPLE_RATE, channels=1, dtype="int16", blocksize=BLOCK, callback=callback):
        while True:
            time.sleep(0.5)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("stopped", flush=True)
