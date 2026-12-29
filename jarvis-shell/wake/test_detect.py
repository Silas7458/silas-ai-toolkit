# Offline detection test: feed a WAV (16kHz mono) to the hey_jarvis model and
# report the peak score. No microphone. ASCII only.
import sys
import wave
import numpy as np
from openwakeword.model import Model

path = sys.argv[1]
m = Model(wakeword_models=["hey_jarvis"], inference_framework="onnx")

wf = wave.open(path, "rb")
if wf.getframerate() != 16000 or wf.getnchannels() != 1:
    print(f"ERROR: need 16kHz mono, got {wf.getframerate()}Hz x{wf.getnchannels()}")
    sys.exit(1)

audio = np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)
# a little leading silence so the model's buffer fills before the phrase
audio = np.concatenate([np.zeros(16000, dtype=np.int16), audio, np.zeros(8000, dtype=np.int16)])

peak = 0.0
step = 1280  # 80ms at 16kHz
for i in range(0, len(audio) - step, step):
    scores = m.predict(audio[i:i + step])
    s = float(scores.get("hey_jarvis", 0.0))
    if s > peak:
        peak = s

print(f"peak hey_jarvis score: {peak:.3f}  ->  {'DETECTED' if peak > 0.5 else 'not detected'}")
