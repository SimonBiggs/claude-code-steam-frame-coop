"""voice_idle: let a speech-to-text bridge give its Whisper model back under memory pressure, and reload it on speech.

2026-11-30 03:52: earlyoom killed Outer Wilds after a long session (swap 9 GB full) while the two bridges held ~2.5 GB
(voice-bridge small.en + large-v3-turbo, deck-voice-bridge a second small.en), almost all of it swapped out and idle.
Simon's rule: the mics are ALWAYS listened to. So nothing here stops listening: audio is still read and cut into
utterances; only the model is dropped, and the next utterance waits for the reload (measured: small.en ~0.8 s,
large-v3-turbo ~5 s). Both the release and every reload are said out loud in the bridge's log (no silent changes).

Release happens only when ALL hold: the model has not been used for IDLE_S (default 5 min), it is not in use now,
and MemAvailable + SwapFree is under PRESSURE_MB (default 4096 MB; earlyoom kills at ~400 MB + 400 MB).
Installed to ~/.local/share/voice-bridge/voice_idle.py (repo: tools/voice_idle.py). Self-test: python3 voice_idle.py
"""
import ctypes, gc, os, threading, time

IDLE_S = float(os.environ.get("VOICE_IDLE_S", "300"))
PRESSURE_MB = float(os.environ.get("VOICE_PRESSURE_MB", "4096"))


def headroom_mb(path="/proc/meminfo"):
    """MemAvailable + SwapFree in MB (what is left before earlyoom starts killing)."""
    kv = {}
    for line in open(path):
        k, v = line.split(":", 1)
        kv[k] = int(v.split()[0])
    return (kv.get("MemAvailable", 0) + kv.get("SwapFree", 0)) / 1024


def under_pressure():
    try:
        return headroom_mb() < PRESSURE_MB
    except (OSError, ValueError):
        return False


def trim():
    gc.collect()
    try:
        ctypes.CDLL("libc.so.6").malloc_trim(0)   # hand freed model memory back to the OS (and out of swap)
    except OSError:
        pass


class IdleModel:
    """with idle.use() as model: ... -> loads the model if it was released (and says how long the clip waited).
    A watcher thread releases it when idle + under memory pressure. make() builds the model (call it in the thread
    whose priority the model's worker threads should inherit: get() runs it in the caller's thread)."""

    def __init__(self, name, make, say=print, idle_s=None, pressure=None, clock=time.time, watch=True, every=30):
        self.name, self.make, self.say, self.clock = name, make, say, clock
        self.idle_s = IDLE_S if idle_s is None else idle_s
        self.pressure = pressure or under_pressure
        self.lock = threading.RLock()
        self.model, self.busy, self.used, self.released_at = None, 0, clock(), None
        self.reloads = 0
        if watch:
            threading.Thread(target=self._watch, args=(every,), daemon=True).start()

    def load(self):
        with self.lock:
            if self.model is None:
                t = time.time()
                self.model = self.make()
                if self.released_at is not None:
                    self.reloads += 1
                    self.say(f"{self.name}: model reloaded for speech in {time.time() - t:.1f} s "
                             f"(it was released under memory pressure; this clip waited that long)")
                    self.released_at = None
            return self.model

    def use(self):
        idle = self

        class _Use:
            def __enter__(self):
                with idle.lock:
                    idle.busy += 1
                try:
                    return idle.load()
                except BaseException:
                    with idle.lock:
                        idle.busy -= 1
                    raise

            def __exit__(self, *exc):
                with idle.lock:
                    idle.busy -= 1
                    idle.used = idle.clock()
                return False
        return _Use()

    def maybe_release(self):
        """One watcher step: True if the model was released now."""
        with self.lock:
            if self.model is None or self.busy or self.clock() - self.used < self.idle_s:
                return False
        if not self.pressure():
            return False
        with self.lock:
            if self.model is None or self.busy:
                return False
            self.model = None
            self.released_at = self.clock()
        trim()
        try:
            room = f"{headroom_mb():.0f} MB"
        except (OSError, ValueError):
            room = "?"
        self.say(f"{self.name}: model released - memory is low (RAM+swap left {room}, under {PRESSURE_MB:.0f} MB) and it was "
                 f"idle {(self.clock() - self.used) / 60:.0f} min. Still listening: the next speech waits for a reload.")
        return True

    def _watch(self, every):
        while True:
            time.sleep(every)
            try:
                self.maybe_release()
            except Exception as e:  # noqa - never take the bridge down
                self.say(f"{self.name}: idle-release watcher error: {e}")


def _self_test():
    fails = []
    check = lambda c, w: c or fails.append(w)
    t, press, lines, made = [0.0], [False], [], []
    m = IdleModel("test", lambda: made.append(1) or object(), say=lines.append, idle_s=300, pressure=lambda: press[0],
                  clock=lambda: t[0], watch=False)
    with m.use() as a:
        check(a is not None and len(made) == 1, "first use must load")
    t[0] += 1000
    check(not m.maybe_release(), "released without memory pressure")
    press[0] = True
    with m.use():
        t[0] += 1000
        check(not m.maybe_release(), "released while in use")
    t[0] += 100
    check(not m.maybe_release(), "released before IDLE_S passed since last use")
    t[0] += 300
    check(m.maybe_release() and m.model is None, "idle + pressure must release")
    check(any("released" in l and "Still listening" in l for l in lines), f"release not said: {lines}")
    with m.use() as b:
        check(b is not None and len(made) == 2, "use after release must reload")
    check(any("reloaded" in l for l in lines), f"reload not said: {lines}")
    check(headroom_mb() > 0, "headroom_mb read nothing")
    for f in fails:
        print("FAIL:", f)
    print("voice_idle self-test:", "ok" if not fails else f"{len(fails)} failure(s)")
    return 1 if fails else 0


if __name__ == "__main__":
    raise SystemExit(_self_test())
