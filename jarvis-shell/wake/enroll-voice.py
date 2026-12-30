# enroll-voice.py - record Silas's voice once and save his voiceprint, so the
# wake word only fires for HIM (not the TV, music, or other people). Run via
# enroll.cmd, or: wake\.venv\Scripts\python.exe wake\enroll-voice.py
# Talk naturally for ~15 seconds when it says SPEAK. ASCII only.

import time
import numpy as np
import sounddevice as sd
import speaker

SR = 16000
SECONDS = 15


def main():
    print("=== JARVIS voice enrollment ===")
    if not speaker.available():
        print("Speaker model not available - cannot enroll. (models/campplus_en.onnx missing?)")
        return 1
    print("When it says SPEAK, talk naturally - read anything out loud - for about")
    print(f"{SECONDS} seconds. Sit where you normally sit; a quiet-ish room is best.")
    try:
        input("Press Enter when you are ready... ")
    except EOFError:
        pass

    print("\nSPEAK NOW:")
    rec = sd.rec(int(SECONDS * SR), samplerate=SR, channels=1, dtype="int16")
    for i in range(SECONDS, 0, -1):
        print(f"  {i}", end="  ", flush=True)
        time.sleep(1)
    sd.wait()
    print("\n...done recording.")

    audio = rec[:, 0]
    # embed overlapping ~3s windows and average -> a robust, text-independent print
    win = int(SR * 3)
    hop = int(SR * 1.5)
    embs = []
    for start in range(0, max(1, len(audio) - win + 1), hop):
        e = speaker.embed(audio[start:start + win])
        if e is not None:
            embs.append(e / (np.linalg.norm(e) + 1e-9))
    if not embs:
        e = speaker.embed(audio)
        if e is not None:
            embs.append(e / (np.linalg.norm(e) + 1e-9))
    if not embs:
        print("Could not extract a voiceprint - try again, closer to the mic, speaking louder.")
        return 1

    vp = np.mean(np.stack(embs), axis=0)
    vp = vp / (np.linalg.norm(vp) + 1e-9)
    np.save(speaker.VOICEPRINT, vp)

    # sanity: the recording itself should score high against its own print
    checks = [speaker.similarity(e, vp) for e in embs]
    print(f"\nSaved voiceprint from {len(embs)} windows.")
    print(f"Self-consistency: avg {np.mean(checks):.2f}, min {np.min(checks):.2f} (want > 0.6).")
    print("Jarvis will now ignore the wake word unless it is YOUR voice.")
    print("If it ever ignores you, re-run enrollment, or lower JARVIS_SPEAKER_THRESHOLD.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
