# speaker.py - local, offline speaker verification for the wake word (sherpa-onnx
# + a CAM++ voxceleb embedding model, no torch). Measured separation: same voice
# ~0.88-0.90, different voice ~0.28-0.31; threshold 0.5 splits them cleanly.
#
# Enroll Silas's voice once (enroll-voice.py). After that the wake word only opens
# a call when the voice that said "Hey Jarvis" matches his voiceprint - the TV,
# music, or another person can't trip it.
#
# FAIL-OPEN by design: no voiceprint, model missing, or a clip too short to judge
# -> verify() returns (None, score) = "can't decide", and the caller proceeds as
# before. The gate can only ADD safety; it never silently breaks the wake word.
# ASCII only.

import os
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, "models", "campplus_en.onnx")
VOICEPRINT = os.path.join(HERE, "voiceprint.npy")
SR = 16000

_ext = None
_state = "init"   # init | ready | unavailable


def _extractor():
    global _ext, _state
    if _state == "ready":
        return _ext
    if _state == "unavailable":
        return None
    try:
        import sherpa_onnx
        if not os.path.exists(MODEL):
            raise FileNotFoundError(f"speaker model missing: {MODEL}")
        cfg = sherpa_onnx.SpeakerEmbeddingExtractorConfig(model=MODEL, num_threads=1, provider="cpu")
        _ext = sherpa_onnx.SpeakerEmbeddingExtractor(cfg)
        _state = "ready"
        return _ext
    except Exception as e:
        print(f"speaker: model unavailable ({e}); wake runs WITHOUT a speaker gate", flush=True)
        _state = "unavailable"
        return None


def available():
    return _extractor() is not None


def embed(wav_int16):
    """wav_int16: 1-D int16 numpy at 16 kHz. Returns a 512-d float32 embedding or None."""
    ext = _extractor()
    if ext is None:
        return None
    try:
        samples = wav_int16.astype(np.float32) / 32768.0
        if samples.size < int(SR * 0.5):     # < 0.5s -> too short to judge
            return None
        st = ext.create_stream()
        st.accept_waveform(SR, samples)
        st.input_finished()
        return np.array(ext.compute(st), dtype=np.float32)
    except Exception as e:
        print(f"speaker: embed failed ({e})", flush=True)
        return None


def load_voiceprint():
    if not os.path.exists(VOICEPRINT):
        return None
    try:
        return np.load(VOICEPRINT)
    except Exception:
        return None


def is_enrolled():
    return os.path.exists(VOICEPRINT)


def similarity(a, b):
    a = a / (np.linalg.norm(a) + 1e-9)
    b = b / (np.linalg.norm(b) + 1e-9)
    return float(np.dot(a, b))


def verify(wav_int16, voiceprint, threshold):
    """Returns (decision, score). decision True/False, or None = cannot decide
    (caller fails open and proceeds)."""
    if voiceprint is None:
        return None, 0.0
    e = embed(wav_int16)
    if e is None:
        return None, 0.0
    s = similarity(e, voiceprint)
    return (s >= threshold), s
