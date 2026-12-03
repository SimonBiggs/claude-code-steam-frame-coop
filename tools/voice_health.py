#!/usr/bin/env python3
"""voice_health: is each voice feed really hearing the room? (2026-12-02)

Why: Samuel's Deck feed (deck-voice@samuel-deck, the room's only mic then) wrote nothing from 11-29 15:18 for 3 days.
The service was "active", the Deck online, the ssh link up and 32 KB/s of audio arriving - but the USB mic on the
Deck had gone dead (flat ~6 RMS, never a sound), while the Deck's own internal mic and the Frame heard people talking.
Nothing noticed, because every check looked at processes and links, none at the audio.

Bridges (deck-voice-bridge, voice-bridge) feed a Meter with the loudness (RMS) of every 30 ms frame, per input
channel, plus "an utterance was cut" and "a line was written". The Meter keeps only COUNTS - loud frames per hour per
channel - never audio, and writes ~/GodotProjects/duo-arena/.dev/voice-health/NAME.json every 30 s from its own
thread, so a bridge stuck on a read still says "updated now, last frame long ago".

problems(h, online) -> [(kind, text)]; kinds:
  stale     the bridge has not written its health for STALE_S (hung / crashed / not running)
  nolink    the device is online, but the bridge has had no audio link to it for NOLINK_S
  frames    the link is up but no audio frames have arrived for NOFRAMES_S
  silent    no transcript for QUIET_H hours although the ROOM was loud (>= LOUD_ROOM_S seconds of loud frames on
            the best channel in that time): a truly quiet room never alarms
  deaf      the link is up but this feed heard (almost) nothing loud for QUIET_H hours while ANOTHER feed heard the
            room for >= LOUD_ROOM_S seconds (one mic per feed can't tell dead from quiet; two feeds can)
  drops     hallu_guard dropped more than DROP_RATE of the judged lines (>= DROP_MIN drops, today + yesterday):
            it only drops unsure+quiet lines, so a high rate may mean real speech is being lost - read the side file
  deadmic   the bridge's own report: its main mic hears nothing while another mic on the device hears the room
            (deck-voice-bridge then transcribes the other mic and says so; this stays up until the main mic is back)
Used by: family-link watch (ALERT/OK lines, every 10 min), dev.debt() (`voice-health --debt`), `voice-health` (status,
incl. today's hallu_guard drop count/rate per feed).
Installed to ~/.local/share/voice-bridge/voice_health.py (+ ~/.local/bin/voice-health symlink); repo tools/voice_health.py.
Self-test: voice-health --self-test
"""
import json, os, subprocess, sys, threading, time
from pathlib import Path

DIR = Path(os.environ.get("VOICE_HEALTH_DIR", Path.home() / "GodotProjects/duo-arena/.dev/voice-health"))
LOUD_RMS = 300.0         # a 30 ms frame this loud is a sound in the room (talk, TV, game); dead/quiet mics sit at 1-15
FRAME_S = 0.03
STALE_S = 300
NOLINK_S = 600
NOFRAMES_S = 300
QUIET_H = float(os.environ.get("VOICE_QUIET_H", "3"))
LOUD_ROOM_S = 60.0       # this much loud sound in QUIET_H hours = people were around
KEEP_H = 48
GUARD_DAYS = 14          # daily hallu_guard counts kept this long
DROP_RATE = float(os.environ.get("VOICE_DROP_RATE", "0.6"))   # alert above this share of judged lines dropped ...
DROP_MIN = 30            # ... once at least this many were dropped in the last 24 h
WRITE_EVERY = 30.0


class Meter:
    """Loudness counters for one bridge. frame([rms per channel]), utt(), line(), state(**kw)."""

    def __init__(self, name, channels=("mic",), clock=time.time, path=None, writer=True):
        self.name, self.channels, self.clock = name, list(channels), clock
        self.path = Path(path) if path else DIR / f"{name}.json"
        self.lock = threading.Lock()
        old = {}
        try:
            old = json.loads(self.path.read_text())
        except (OSError, ValueError):
            pass
        now = clock()
        self.h = {"name": name, "channels": self.channels, "pid": os.getpid(), "started": now,
                  "updated": now, "link": False, "link_since": now, "src": None, "frames": 0, "last_frame": None,
                  "last_utt": old.get("last_utt"), "last_line": old.get("last_line"),
                  "last_loud": {c: (old.get("last_loud") or {}).get(c) for c in self.channels},
                  "hours": {k: v for k, v in (old.get("hours") or {}).items() if now - float(k) < KEEP_H * 3600},
                  "deadmic": old.get("deadmic"), "note": "",
                  "guard": old.get("guard") or {}}   # hallu_guard daily {date: {kept, dropped, reason: n}}   # a dead mic stays dead across a bridge restart
        if writer:
            threading.Thread(target=self._writer, daemon=True).start()

    def frame(self, rms):
        now = self.clock()
        with self.lock:
            h = self.h
            h["frames"] += 1
            h["last_frame"] = now
            hour = str(int(now // 3600 * 3600))
            b = h["hours"].setdefault(hour, {"frames": 0})
            b["frames"] += 1
            for c, r in zip(self.channels, rms):
                if r > LOUD_RMS:
                    b[c] = b.get(c, 0) + 1
                    h["last_loud"][c] = now

    def utt(self):
        with self.lock:
            self.h["last_utt"] = self.clock()

    def line(self):
        with self.lock:
            self.h["last_line"] = self.clock()

    def guard(self, dropped=None):
        """One transcript judged by hallu_guard: dropped = the reason, or None when kept. Daily counts (local date)."""
        day = time.strftime("%Y-%m-%d", time.localtime(self.clock()))
        with self.lock:
            g = self.h.setdefault("guard", {})
            d = g.setdefault(day, {"kept": 0, "dropped": 0})
            if dropped:
                d["dropped"] += 1
                d[dropped] = d.get(dropped, 0) + 1
            else:
                d["kept"] += 1
            for k in sorted(g)[:-GUARD_DAYS]:
                del g[k]

    def state(self, **kw):
        with self.lock:
            if "link" in kw and kw["link"] != self.h["link"]:
                self.h["link_since"] = self.clock()
            self.h.update(kw)
        self.write()

    def write(self):
        with self.lock:
            now = self.clock()
            self.h["updated"] = now
            self.h["hours"] = {k: v for k, v in self.h["hours"].items() if now - float(k) < KEEP_H * 3600}
            data = json.dumps(self.h)
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(f".{os.getpid()}.tmp")
            tmp.write_text(data)
            os.replace(tmp, self.path)
        except OSError:
            pass

    def _writer(self):
        while True:
            time.sleep(WRITE_EVERY)
            self.write()


def loud_seconds(h, since, now):
    """{channel: seconds of loud frames} since `since` (whole hours that overlap the window count in proportion)."""
    out = {c: 0.0 for c in h.get("channels", [])}
    for k, b in (h.get("hours") or {}).items():
        start = float(k)
        part = max(0.0, min(now, start + 3600) - max(since, start)) / 3600
        if part <= 0:
            continue
        for c in out:
            out[c] += b.get(c, 0) * FRAME_S * part
    return out


def drop_rate(h, now=None):
    """(rate, dropped, judged) over today + yesterday (local dates), or None when nothing was judged."""
    now = now or time.time()
    days = {time.strftime("%Y-%m-%d", time.localtime(now - d * 86400)) for d in (0, 1)}
    g = [v for k, v in (h.get("guard") or {}).items() if k in days]
    dropped = sum(v.get("dropped", 0) for v in g)
    judged = dropped + sum(v.get("kept", 0) for v in g)
    return (dropped / judged, dropped, judged) if judged else None


def ago(t, now):
    if not t:
        return "never"
    s = now - t
    return f"{s / 3600:.1f} h ago ({time.strftime('%a %H:%M', time.localtime(t))})" if s >= 3600 else f"{s / 60:.0f} min ago"


def problems(h, online=True, now=None, room=None):
    """[(kind, text)] for one feed's health dict. online: is the device the feed listens to reachable (None = unknown,
    e.g. the Steam Frame / this machine's own mic, where 'no link' is a state the bridge already announces).
    room: (feed name, loud seconds in the last QUIET_H h) of the loudest OTHER feed, for 'deaf'."""
    now = now or time.time()
    out = []
    if now - h.get("updated", 0) > STALE_S:
        return [("stale", f"bridge stopped reporting {ago(h.get('updated'), now)} (hung or not running) - restart its service")]
    if not h.get("link"):
        if online and now - h.get("link_since", now) > NOLINK_S:
            out.append(("nolink", f"device online but no audio link for {ago(h.get('link_since'), now).split(' (')[0]} - restart the bridge"))
        return out
    lf = h.get("last_frame") or h.get("link_since", now)
    if now - lf > NOFRAMES_S:
        out.append(("frames", f"link up but no audio frames since {ago(lf, now)} - mic stream stuck; restart the bridge"))
        return out
    if h.get("deadmic"):
        out.append(("deadmic", h["deadmic"]))
    dr = drop_rate(h, now)
    if dr and dr[1] >= DROP_MIN and dr[0] > DROP_RATE:
        out.append(("drops", f"hallu_guard dropped {dr[1]} of {dr[2]} lines ({dr[0]:.0%}) since yesterday - over {DROP_RATE:.0%} "
                             f"may mean REAL speech is being dropped: read .dev/voice-health/drops/{h.get('name')}-*.log"))
    win = QUIET_H * 3600
    since = max(now - win, h.get("started", now))
    if now - since >= win - 60:   # a full window of listening by THIS process
        last = h.get("last_line") or 0
        loud = loud_seconds(h, now - win, now)
        best = max(loud.values()) if loud else 0.0
        if now - last > win and best >= LOUD_ROOM_S:
            ch = max(loud, key=loud.get)
            out.append(("silent", f"no transcript for {ago(last, now).split(' (')[0] if last else 'ever'} although the room was loud "
                                  f"for {best:.0f} s in the last {QUIET_H:.0f} h ({ch} mic) - mic, threshold or whisper broken"))
        if room and best < 1.0 and room[1] >= LOUD_ROOM_S and now - (h.get("link_since") or now) >= win - 60:
            out.append(("deaf", f"heard nothing loud for {QUIET_H:.0f} h while {room[0]} heard the room for {room[1]:.0f} s - "
                                f"this mic is dead, muted or unplugged"))
    return out


def feeds():
    """{name: health dict} for every feed that has written one."""
    out = {}
    for p in sorted(DIR.glob("*.json")):
        try:
            out[p.stem] = json.loads(p.read_text())
        except (OSError, ValueError):
            pass
    return out


def device_of(name):
    """deck-voice@samuel-deck -> 'samuel-deck'; voice-bridge -> None (this machine / the Frame)."""
    return name.split("@", 1)[1] if name.startswith("deck-voice@") else None


def expected():
    """Feeds that should be running: enabled deck-voice@ units + voice-bridge."""
    names = {"voice-bridge"}
    try:
        r = subprocess.run(["systemctl", "--user", "list-units", "--all", "--plain", "--no-legend", "deck-voice@*"],
                           capture_output=True, text=True, timeout=10)
        for l in r.stdout.splitlines():
            u = l.split()[0] if l.split() else ""
            if u.startswith("deck-voice@") and u.endswith(".service"):
                names.add(u[:-len(".service")])
    except (OSError, subprocess.TimeoutExpired):
        pass
    return names


def ssh_online(deck):
    try:
        return subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", deck, "true"],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def all_problems(online=None, now=None):
    """{feed: [(kind, text)]}. online(device) -> bool; default: ssh check (only asked when it matters)."""
    now = now or time.time()
    online = online or ssh_online
    hs = feeds()
    out = {}
    win = QUIET_H * 3600
    heard = {n: max(loud_seconds(h, now - win, now).values() or [0.0]) for n, h in hs.items()
             if h.get("link") and now - h.get("updated", 0) <= STALE_S}
    for name in sorted(expected() | set(hs)):
        h = hs.get(name)
        if h is None:
            out[name] = [("stale", "bridge has never written its health (not running, or an old bridge without voice_health)")]
            continue
        dev = device_of(name)
        on = None
        if dev and not h.get("link"):
            on = online(dev)
        others = [(n, s) for n, s in heard.items() if n != name]
        out[name] = problems(h, on, now, max(others, key=lambda x: x[1]) if others else None)
    return out


KINDS = ("stale", "nolink", "frames", "silent", "deaf", "deadmic", "drops")


def status():
    now = time.time()
    for name, h in feeds().items():
        loud = loud_seconds(h, now - QUIET_H * 3600, now)
        print(f"{name}: link={'up' if h.get('link') else 'down'} src={h.get('src')} frames={h.get('frames')} "
              f"last frame {ago(h.get('last_frame'), now)}, last line {ago(h.get('last_line'), now)}, "
              f"loud last {QUIET_H:.0f} h: " + ", ".join(f"{c} {s:.0f} s" for c, s in loud.items())
              + (f"  DEADMIC: {h['deadmic']}" if h.get("deadmic") else ""))
        today = (h.get("guard") or {}).get(time.strftime("%Y-%m-%d"))
        if today:
            n = today["kept"] + today["dropped"]
            why = ", ".join(f"{k} {v}" for k, v in today.items() if k not in ("kept", "dropped"))
            print(f"  hallucination guard today: dropped {today['dropped']} of {n} lines ({today['dropped'] / n:.0%})"
                  + (f" [{why}]" if why else "") + f" - side file .dev/voice-health/drops/{name}-{time.strftime('%Y%m%d')}.log")
    for name, ps in all_problems().items():
        for k, t in ps:
            print(f"PROBLEM {name} {k}: {t}")


def self_test():
    import tempfile
    fails = []

    def check(c, m):
        if not c:
            fails.append(m)
    t = [1_800_000_000.0]
    clk = lambda: t[0]
    with tempfile.TemporaryDirectory() as d:
        m = Meter("deck-voice@x", ("default", "internal"), clock=clk, path=f"{d}/x.json", writer=False)
        m.state(link=True, src="default")
        # 4 h of a quiet room: frames, nothing loud -> no problem
        for i in range(4 * 3600 * 2):     # 2 frames per simulated second is plenty for counting
            t[0] += 0.5
            m.frame([6, 1])
        m.write()
        h = json.load(open(f"{d}/x.json"))
        check(problems(h, True, t[0]) == [], f"quiet room alarmed: {problems(h, True, t[0])}")
        # people talk (internal hears them, default doesn't) for 10 min, no lines -> silent after QUIET_H
        for i in range(600 * 34):
            t[0] += FRAME_S
            m.frame([6, 900])
        m.write()
        h = json.load(open(f"{d}/x.json"))
        ks = [k for k, _ in problems(h, True, t[0])]
        check(ks == ["silent"], f"loud room + no lines should be 'silent': {ks}")
        m.line(); m.write()
        h = json.load(open(f"{d}/x.json"))
        check(problems(h, True, t[0]) == [], "a line just now must clear 'silent'")
        # no frames for 6 min (writer still runs) -> frames
        t[0] += 360; m.write()
        h = json.load(open(f"{d}/x.json"))
        check([k for k, _ in problems(h, True, t[0])] == ["frames"], f"no frames: {problems(h, True, t[0])}")
        # bridge stopped writing -> stale
        t[0] += 400
        check([k for k, _ in problems(h, True, t[0])] == ["stale"], "stale health must say stale")
        # link down: online -> nolink after NOLINK_S; offline -> nothing
        m.state(link=False); t[0] += NOLINK_S + 5; m.write()
        h = json.load(open(f"{d}/x.json"))
        check([k for k, _ in problems(h, True, t[0])] == ["nolink"], "online device without link must say nolink")
        check(problems(h, False, t[0]) == [], "offline device must not alarm")
        check(problems(h, None, t[0]) == [], "unknown device (Frame) must not alarm on no link")
        m.state(link=True, deadmic="default mic dead")
        m.frame([6, 1]); m.write()
        h = json.load(open(f"{d}/x.json"))
        check([k for k, _ in problems(h, True, t[0])] == ["deadmic"], f"deadmic must show: {problems(h, True, t[0])}")
        # deaf: a feed hearing nothing for QUIET_H while another feed heard the room
        q = Meter("voice-bridge", ("mic",), clock=clk, path=f"{d}/q.json", writer=False)
        q.state(link=True, src="frame")
        t0 = t[0]
        for i in range(int(QUIET_H * 3600) + 120):
            t[0] = t0 + i
            q.frame([5])
        q.write()
        hq = json.load(open(f"{d}/q.json"))
        check([k for k, _ in problems(hq, None, t[0], ("deck-voice@x", 300.0))] == ["deaf"], f"deaf: {problems(hq, None, t[0], ('deck-voice@x', 300.0))}")
        check(problems(hq, None, t[0], ("deck-voice@x", 5.0)) == [], "a quiet room must not make a feed 'deaf'")
        t[0] = t0
        # counters survive a restart (hours + last_line), never audio
        m2 = Meter("deck-voice@x", ("default", "internal"), clock=clk, path=f"{d}/x.json", writer=False)
        check(m2.h["last_line"] and m2.h["hours"], "restart lost the counters")
        check(set(h) <= {"name", "channels", "pid", "started", "updated", "link", "link_since", "src", "frames", "last_frame",
                         "last_utt", "last_line", "last_loud", "hours", "deadmic", "note", "guard"}, f"unexpected fields: {set(h)}")
        # hallu_guard daily counts: a normal day of a few drops is fine; a day dropping most lines alarms ("drops")
        g = Meter("deck-voice@g", ("default",), clock=clk, path=f"{d}/g.json", writer=False)
        g.state(link=True, src="default")
        g.frame([6]); g.line()
        for i in range(40):
            g.guard(None)
        for i in range(10):
            g.guard("phrase")
        g.write()
        hg = json.load(open(f"{d}/g.json"))
        check(problems(hg, True, t[0]) == [], f"20% drops must not alarm: {problems(hg, True, t[0])}")
        for i in range(60):
            g.guard("floor")
        g.write()
        hg = json.load(open(f"{d}/g.json"))
        check([k for k, _ in problems(hg, True, t[0])] == ["drops"], f"70% drops must alarm: {problems(hg, True, t[0])}")
        day = time.strftime("%Y-%m-%d", time.localtime(t[0]))
        check(hg["guard"][day] == {"kept": 40, "dropped": 70, "phrase": 10, "floor": 60}, f"guard counts: {hg['guard']}")
        g2 = Meter("deck-voice@g", ("default",), clock=clk, path=f"{d}/g.json", writer=False)
        check(g2.h["guard"].get(day, {}).get("dropped") == 70, "guard counts lost on restart")
    for f in fails:
        print("FAIL", f)
    print("voice_health self-test:", "PASS" if not fails else f"{len(fails)} FAIL")
    return not fails


def main():
    a = sys.argv[1:]
    if a[:1] == ["--self-test"]:
        sys.exit(0 if self_test() else 1)
    if a[:1] == ["--debt"]:   # dev.debt(): kind|what|fix lines
        if not _quiet_self_test():
            print("voice-feed|voice_health self-test fails|run voice-health --self-test and fix tools/voice_health.py")
        try:   # the bridges' hallucination guard lives next to this file
            sys.path.insert(0, str(Path(os.path.realpath(__file__)).parent))
            import contextlib, io, hallu_guard
            with contextlib.redirect_stdout(io.StringIO()):
                ok = hallu_guard.self_test()
        except Exception as e:
            ok = False
        if not ok:
            print("voice-feed|hallu_guard self-test fails (the voice bridges' hallucination guard)|run "
                  "python3 ~/.local/share/voice-bridge/hallu_guard.py --self-test and fix tools/hallu_guard.py")
        for name, ps in all_problems().items():
            for k, t in ps:
                print(f"voice-feed|{name} {k}: {t}|look at .dev/voice-health/{name}.json + the bridge's .out log; "
                      f"restart its service (systemctl --user restart {name}) when the Deck is not busy is fine")
        return
    if a[:1] == ["--json"]:
        print(json.dumps({n: [list(p) for p in ps] for n, ps in all_problems().items()}))
        return
    status()


def _quiet_self_test():
    import contextlib, io
    with contextlib.redirect_stdout(io.StringIO()):
        return self_test()


if __name__ == "__main__":
    main()
