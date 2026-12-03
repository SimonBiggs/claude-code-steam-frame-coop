#!/usr/bin/env python3
"""hallu_guard: Whisper's standard hallucination guards for the voice bridges (2026-12-03).

Why: from 12-02 19:54 samuel-deck's feed ran on the Deck's internal mic (its USB mic died) and wrote lines like
"The end.", "Mm-hmm", "Thanks for your time.", "Silence. Silence.", "We'll see you next week." - Whisper making
text out of a click, a bump or near-silence. They flooded Claude's (deliberately UNFILTERED) voice monitor.
Simon's rule stays: the feed is never narrowed to "Claude" lines and real speech is never dropped. So the cause is
fixed here, at the bridge, with Whisper's own signals, and only for lines that are BOTH unsure AND quiet:

  never dropped: a LOUD clip (level >= LOUD) or a CONFIDENT one (avg_logprob >= SURE_LOGP and no_speech < SURE_NSP)
  "nospeech"  Whisper's own rule (as in openai/whisper transcribe()): no_speech_prob > NSP and avg_logprob < NSP_LOGP
  "floor"     the clip's level is at the mic's noise floor (level < FLOOR_LEVEL) and Whisper is unsure (logp < FLOOR_LOGP)
              and not sure it is speech (no_speech_prob > FLOOR_NSP)
  "phrase"    a short known hallucination ("the end", "mm-hmm", "thanks for watching", ...) that is unsure
              (logp < PHRASE_LOGP or nsp > PHRASE_NSP) and not loud (level < the bridge's LOUD)
  "loop"      Whisper stuck repeating (compression_ratio > COMP), unsure (logp < FLOOR_LOGP, nsp > FLOOR_NSP), not loud

level = 90th percentile of the clip's 30 ms frame RMS (int16 scale): how loud the voiced part is, robust to the
silence padding at either end. Nothing is lost silently: every drop goes to a side file with its scores
(DropLog -> .dev/voice-health/drops/NAME-YYYYMMDD.log) and the bridge's Meter keeps a daily kept/dropped count, which
voice-health shows and alerts on ("drops": a high drop rate could mean real speech is being dropped).
Used by tools/deck-voice-bridge and tools/voice-bridge. Installed to ~/.local/share/voice-bridge/hallu_guard.py.
Self-test (fixtures of real measured lines): hallu_guard.py --self-test
"""
import json, os, re, sys, time
from pathlib import Path

FRAME = 480            # 30 ms at 16 kHz
# Measured 2026-12-03 (see the commit): the Deck's internal mic gates silence to exact zeros and its hallucinated
# "Mm."/"Mm-hmm."/"Thank you." clips came from loud NON-speech noise (level 1191-3039, logp -1.07..-1.40, nsp .52-.59),
# not from near-silence; real lines on it measured 152-3777. The room mic (Frame / voice-bridge) is louder: real speech
# 867-14808, its few unsure "Thank you."/"Oh!" at 632-2673. So "loud" is per mic: each bridge passes its own.
LOUD = 4000.0                     # default "loud" (deck-voice-bridge): never dropped at/above this level
SURE_LOGP, SURE_NSP = -0.5, 0.5   # confident: never dropped
NSP, NSP_LOGP = 0.6, -1.0         # Whisper's own "no speech" rule (openai/whisper: no_speech_threshold, logprob_threshold)
FLOOR_LEVEL, FLOOR_LOGP, FLOOR_NSP = 400.0, -0.7, 0.3   # 30 ms frames under ~400 are the mics' noise floor; nsp: a
# whispered real "Hey Claude" (level 228) came back as "Take log." logp -0.73 but nsp 0.16 - every measured hallucination
# had nsp >= 0.28, so Whisper's own "this is speech" (nsp < 0.3) keeps a quiet clip
PHRASE_LOGP, PHRASE_NSP = -0.6, 0.5
COMP = 2.4                        # Whisper's compression_ratio_threshold

# Short things Whisper "hears" in near-silence / noise (YouTube-subtitle endings, fillers). Compared after norm().
PHRASES = {
    "the end", "this is the end", "this is the end of the video", "the end of the video", "thats the end",
    "mm", "mmm", "mhm", "mmhmm", "mm hmm", "mmhm", "mm hm", "hmm", "hm", "uh huh", "uhhuh", "um", "uh",
    "thank you", "thank you very much", "thanks", "thank you so much", "thanks for watching", "thank you for watching",
    "thanks for your time", "thank you for your time", "thank you for having me", "thanks for having me",
    "thanks for listening", "thank you for listening", "see you next time", "see you next week", "well see you next week",
    "well see you next time", "see you in the next video", "bye", "bye bye", "goodbye", "you", "i", "so", "okay",
    "silence", "silence silence", "music", "applause", "laughter", "please subscribe", "like and subscribe",
    "subtitles by the amaraorg community", "transcription by castingwords", "well be right back", "well be in touch",
    # non-word SOUND labels / sounds Whisper writes for a cough, laugh or gasp (samuel-deck 12-03 evening: "Ahem.",
    # "Coughing.", "Cough cough cough", "Hahaha", "Whoa." all came through as unsure "?" lines). Still dropped only
    # when unsure AND not loud, like every phrase: a loud "Whoa!" (level >= LOUD) is someone reacting and is kept.
    "ahem", "a hem", "coughing", "coughs", "cough", "clears throat", "throat clearing", "laughing", "laughs",
    "chuckles", "chuckling", "giggles", "giggling", "sigh", "sighs", "sighing", "gasp", "gasps", "sneeze", "sneezes",
    "sneezing", "sniff", "sniffs", "sniffing", "groan", "groans", "groaning", "breathing", "heavy breathing",
    "whoa", "woah", "whoa whoa",
}
_SND = r"(?:cough(?:s|ing)?|ahem|whoa|woah)"
SOUNDS = re.compile(rf"{_SND}(?: {_SND})*|(?:h[ae] ?){{2,}}h?")   # "cough cough cough", "hahaha", "ha ha ha", "hehe"


def norm(t):
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9 ]", "", t.lower().replace("-", " "))).strip()


def is_phrase(text):
    n = norm(text)
    if n in PHRASES or SOUNDS.fullmatch(n):   # "cough cough cough", "hahaha", "ha ha ha", "hehe", "whoa whoa"
        return True
    w = n.replace(" ", "")
    return bool(w) and re.fullmatch(r"(?:m+h*m*|h*m+)+", w) is not None   # "mmmhmmhmmhmm", "mhmhm"


def level(audio):
    """90th percentile 30 ms frame RMS on the int16 scale (audio: float32 -1..1 or int16)."""
    import numpy as np   # lazy: the verdict/self-test part runs on the system python too
    a = np.asarray(audio, dtype=np.float32)
    if a.size and np.abs(a).max() <= 1.0:
        a = a * 32768.0
    n = len(a) // FRAME
    if n == 0:
        return float(np.sqrt(np.mean(a * a))) if a.size else 0.0
    fr = np.sqrt(np.mean(a[: n * FRAME].reshape(n, FRAME) ** 2, axis=1))
    return float(np.percentile(fr, 90))


def scores(segs):
    """(logp char-weighted, max no_speech_prob, max compression_ratio) of faster-whisper segments with text."""
    n = sum(max(1, len(s.text)) for s in segs) or 1
    logp = sum(s.avg_logprob * max(1, len(s.text)) for s in segs) / n
    return logp, max((s.no_speech_prob for s in segs), default=0.0), max((s.compression_ratio for s in segs), default=0.0)


def verdict(text, logp, nsp, comp, lvl, loud=LOUD):
    """-> None to keep, else the reason to drop."""
    if lvl >= loud:
        return None
    if logp >= SURE_LOGP and nsp < SURE_NSP:
        return None
    if nsp > NSP and logp < NSP_LOGP:
        return "nospeech"
    if lvl < FLOOR_LEVEL and logp < FLOOR_LOGP and nsp > FLOOR_NSP:
        return "floor"
    if is_phrase(text) and (logp < PHRASE_LOGP or nsp > PHRASE_NSP):
        return "phrase"
    if comp > COMP and logp < FLOOR_LOGP and nsp > FLOOR_NSP:
        return "loop"
    return None


class DropLog:
    """Side file of every dropped line with its scores + daily kept/dropped counts in the bridge's Meter."""

    def __init__(self, name, meter=None, folder=None, loud=LOUD):
        self.name, self.meter, self.loud = name, meter, loud
        self.dir = Path(folder or Path(os.environ.get("VOICE_HEALTH_DIR", Path.home() / "GodotProjects/duo-arena/.dev/voice-health")) / "drops")

    def judge(self, text, logp, nsp, comp, lvl, dur=0.0, extra=""):
        """True = keep. Counts it either way; writes a drop to the side file."""
        why = verdict(text, logp, nsp, comp, lvl, self.loud)
        if self.meter is not None:
            self.meter.guard(dropped=why)
        if why:
            try:
                self.dir.mkdir(parents=True, exist_ok=True)
                with open(self.dir / f"{self.name}-{time.strftime('%Y%m%d')}.log", "a") as f:
                    f.write(f"{time.strftime('%H:%M:%S')} {why} logp={logp:.2f} nsp={nsp:.2f} comp={comp:.2f} "
                            f"level={lvl:.0f} dur={dur:.1f}{(' ' + extra) if extra else ''} | {text}\n")
            except OSError:
                pass
        return why is None


# Fixtures: (text, logp, nsp, comp, level, keep?). Scores are real ones from samuel-deck-timing.log (internal mic,
# 2026-12-02/03) and the room mic's saved utterances; levels as measured (see the 2026-12-03 commit).
FIXTURES = [
    # (text, logp, nsp, comp, level, loud, keep?) - scores + levels as measured 2026-12-03; "int" = the Deck's internal
    # mic (samuel-deck-timing.log + a 5 min internal-mic recording run through the bridge), "room" = voice-bridge's
    # saved utterances re-scored with small.en.
    # Whisper hallucinations -> drop
    ("Mm-hmm.", -1.07, 0.54, 0.47, 3039, 4000, False),             # int, measured: loud NON-speech noise
    ("Mm.", -1.40, 0.59, 0.27, 2228, 4000, False),                 # int, measured
    ("Thank you.", -1.31, 0.52, 0.56, 1191, 4000, False),          # int, measured
    ("The end.", -1.61, 0.42, 0.50, 1500, 4000, False),            # int, scores from the log (3x 12-03 10:31-10:38)
    ("Mm hmm.", -0.78, 0.60, 0.47, 1500, 4000, False),             # int, scores from the log
    ("mmmhmmhmmhmmhmmhmmhmmh", -1.16, 0.44, 1.69, 1500, 4000, False),
    ("This is the end of the video.", -1.50, 0.28, 0.91, 1500, 4000, False),
    ("Silence. Silence.", -0.88, 0.47, 0.89, 1500, 4000, False),
    ("We'll see you next week.", -1.12, 0.52, 0.75, 1500, 4000, False),
    ("Thanks for your time.", -0.95, 0.55, 0.60, 1500, 4000, False),
    ("Thank you for having me.", -0.85, 0.65, 0.62, 1500, 4000, False),
    ("Let.", -1.24, 0.58, 0.33, 250, 4000, False),                 # floor: noise-floor level + unsure
    ("Your question is happening today.", -1.29, 0.66, 0.80, 1500, 4000, False),   # Whisper's no-speech rule
    ("Oh!", -1.16, 0.36, 0.5, 300, 2000, False),                   # room, at the floor
    # real speech -> keep
    ("Yeah.", -0.24, 0.44, 0.38, 152, 4000, True),                 # int, measured: very quiet but confident
    ("You like that?", -0.80, 0.51, 0.64, 3777, 4000, True),       # int, measured: unsure, not a phrase
    ("Where's Navio?", -1.23, 0.07, 0.64, 1500, 4000, True),       # unsure, but Whisper says it IS speech
    ("No, I'm kidding.", -0.90, 0.53, 0.67, 1500, 4000, True),     # quiet-ish unsure real speech: not a phrase
    ("Mm-hmm.", -0.70, 0.53, 0.47, 4500, 4000, True),              # a LOUD "mm-hmm" is someone answering
    ("The end.", -0.30, 0.10, 0.50, 900, 4000, True),              # confident "the end" (reading a story)
    ("Where's the microphone from? Where's the lights?", -0.32, 0.03, 1.12, 867, 2000, True),   # room, measured, quiet
    ("I want to be made beautiful.", -0.85, 0.52, 0.82, 1761, 2000, True),   # room, measured: quiet + unsure
    ("It's just shocking.", -1.31, 0.50, 0.70, 2286, 2000, True),  # room, measured: very unsure
    ("Oh, please, whoa.", -1.02, 0.55, 0.68, 2029, 2000, True),    # room, measured
    ("Thank you.", -0.64, 0.19, 0.5, 2143, 2000, True),            # room, measured: louder than the room mic's floor
    ("Bye!", -1.26, 0.32, 0.33, 8404, 2000, True),                 # room, measured: loud
    ("LIKE AND SUBSCRIBE", -1.01, 0.07, 0.5, 14808, 2000, True),   # room, measured: a kid shouting it - loud = kept
    ("hey Claude can you open the arcade", -0.80, 0.45, 0.85, 500, 4000, True),   # a quiet kid asking: kept
    # end-to-end (espeak "Hey Claude, can you open the arcade on the TV please" mixed into 1 min of real internal-mic
    # sound, run through deck-voice-bridge in DECK_VOICE_FILE mode): both quiet copies must come through
    ("Hey Claude, can you open the arcade on the TV please?", -0.12, 0.01, 0.95, 417, 4000, True),
    ("Who opened the arcade on the TV, please?", -0.22, 0.01, 0.91, 216, 4000, True),
    ("Take log.", -0.73, 0.16, 0.53, 228, 4000, True),   # = the whispered "Hey Claude": unsure, at the floor, but speech
    ("All right.", -1.35, 0.55, 0.56, 2629, 4000, True),  # int, measured: unsure, not a phrase -> kept with "?"
    # non-word sound labels, int, measured 12-03 17:37-19:34 (samuel-deck-timing.log; all came through as "?")
    ("Ahem.", -0.92, 0.19, 0.38, 2782, 4000, False),
    ("Ahem.", -1.04, 0.54, 0.38, 2790, 4000, False),
    ("Ahem.", -0.84, 0.16, 0.38, 3332, 4000, False),
    ("Coughing.", -0.98, 0.06, 0.53, 2849, 4000, False),
    ("Coughing.", -0.88, 0.06, 0.53, 3506, 4000, False),
    ("Cough cough cough", -1.05, 0.11, 1.06, 3654, 4000, False),
    ("Hahaha", -1.63, 0.43, 0.50, 3569, 4000, False),
    ("Whoa.", -1.94, 0.53, 0.38, 660, 4000, False),
    ("[Laughter]", -1.10, 0.50, 0.40, 1500, 4000, False),
    ("Sigh.", -1.00, 0.45, 0.40, 1200, 4000, False),
    ("mmmhmm…", -1.16, 0.44, 1.69, 1500, 4000, False),
    # ...but real short speech / reactions are kept
    ("Whoa!", -0.96, 0.48, 0.38, 5200, 4000, True),       # said LOUDLY: kept however unsure
    ("Whoa, whoa.", -0.30, 0.25, 0.65, 900, 4000, True),  # confident: kept
    ("Ha! Got you.", -0.95, 0.30, 0.50, 1500, 4000, True),   # a sound + words: not a phrase
    ("I have a cough", -0.90, 0.20, 0.60, 1500, 4000, True), # talking ABOUT a cough
    ("Mm. Mm. Yeah. Mm.", -1.16, 0.38, 0.85, 619, 4000, True),   # int, measured: has a real word
    ("Hi!", -0.90, 0.30, 0.40, 1500, 4000, True),         # "hi" is a word: the laugh pattern needs 2+ syllables
]


def self_test():
    fails = []
    for text, lp, ns, cp, lv, loud, keep in FIXTURES:
        why = verdict(text, lp, ns, cp, lv, loud)
        if (why is None) != keep:
            fails.append(f"{'dropped' if why else 'kept'} {text!r} (logp={lp} nsp={ns} level={lv}) - expected {'keep' if keep else 'drop'}")
    # level(): silence-padded quiet speech still measures its voiced part (needs numpy: the bridges' uv env)
    try:
        import numpy as np
    except ImportError:
        np = None
        print("hallu_guard self-test: no numpy here - level() not tested (run under uv: the bridges' env)")
    if np is not None:
        t = np.arange(16000) / 16000
        a = np.concatenate([np.zeros(8000), 0.03 * np.sin(2 * np.pi * 200 * t), np.zeros(8000)]).astype(np.float32)
        lv = level(a)
        if not 600 < lv < 800:
            fails.append(f"level of a 0.03-amplitude tone padded with silence = {lv:.0f}, expected ~690")
    if not is_phrase("mmmhmmhmmhmmhmmhmmhmmh") or is_phrase("mum") or not is_phrase("Ha ha ha!") or is_phrase("Hey"):
        fails.append("is_phrase hum pattern wrong")
    # DropLog writes the side file + counts
    import tempfile

    class M:
        def __init__(self):
            self.c = []

        def guard(self, dropped):
            self.c.append(dropped)
    with tempfile.TemporaryDirectory() as d:
        m = M()
        dl = DropLog("x", m, d)
        k1 = dl.judge("The end.", -1.6, 0.4, 0.5, 100, 1.2)
        k2 = dl.judge("Daniel, can we have breakfast?", -0.45, 0.1, 0.8, 1800, 2.0)
        files = list(Path(d).glob("x-*.log"))
        if k1 or not k2 or m.c != ["floor", None] or len(files) != 1 or "The end." not in files[0].read_text():
            fails.append(f"DropLog: keep={k1},{k2} counts={m.c} files={files}")
    for f in fails:
        print("FAIL", f)
    print(f"hallu_guard self-test: {len(FIXTURES)} fixtures,", "PASS" if not fails else f"{len(fails)} FAIL")
    return not fails


if __name__ == "__main__":
    if sys.argv[1:2] == ["--self-test"]:
        sys.exit(0 if self_test() else 1)
    if sys.argv[1:2] == ["--judge"]:   # hallu_guard.py --judge "text" logp nsp comp level
        t, *n = sys.argv[2:]
        print(verdict(t, *map(float, n)) or "keep")
        sys.exit(0)
    print(__doc__)
