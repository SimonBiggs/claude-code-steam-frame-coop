"""game-crash-check: crashes, out-of-memory kills and failed launches of the family's games, per machine (2026-11-30).

Run: tools/game-crash-check [--collect] [--if-due MIN] [--report] [--debt] [--ack KEY|all] [--self-test]   (python3 -I)

Why: on 2026-11-30 03:52 earlyoom killed Outer Wilds on the Steam Machine and nobody heard about it until a person
noticed. Nothing collected game crashes; journals only keep a few days; Decks are asleep half the time.

Collects (read-only, hourly from duo-catch-up) from the Steam Machine ("tv", local) and every reachable Deck in
~/.config/duo-arena/decks (ssh alias, deck-addr handles renames):
  - earlyoom kills (journal `earlyoom: sending SIG...` + SteamOS log submitter earlyoom/*.json, which keeps them
    after the journal rotates; the json names the Steam AppId)
  - core dumps (coredumpctl: the game's folder under steamapps/common, a Proton .exe, a Godot game)
  - minidumps the SteamOS log submitter keeps (pending/uploaded/failed; named <unix>-<thread>-<pid>), counted only
    when they fall inside a game session on that machine (otherwise they are desktop programs)
  - Steam's own crash dumps (/tmp/dumps/crash_*.dmp), only inside a game session
  - failed launches from play-record's sessions (~/GodotProjects/play-record/data/sessions.json, all machines,
    including Decks that were reached earlier): a session under 60 s that is followed by another launch of the same
    game on the same machine within 30 min ("it didn't start, try again"), or that ends at a crash.
Not family problems (shown in --report, never in dev.debt): crashes of processes Claude launched (User Unit
brepl.service, test Godots), SteamVR's vrmonitor window (it segfaults when SteamVR closes), desktop programs.

State: ~/.cache/game-crash-check/{events.json,acked.json,state.json}, log ~/.cache/game-crash-check.log.
dev.debt runs --self-test and --debt: one `game-crash|...` line per new (unacked, last 14 days) event.
After looking into one: `game-crash-check --ack KEY` (KEY from --report / the debt line).
"""
import json, os, re, subprocess, sys, time

HOME = os.path.expanduser("~")
STATE_DIR = os.environ.get("GAME_CRASH_DIR", os.path.join(HOME, ".cache/game-crash-check"))
PLAY = os.environ.get("PLAY_RECORD_DATA", os.path.join(HOME, "GodotProjects/play-record/data"))
DECKS = os.path.join(HOME, ".config/duo-arena/decks")
LOG = os.path.join(HOME, ".cache/game-crash-check.log")
DAY = 86400
SHORT_S, RETRY_S, DEBT_DAYS, KEEP_DAYS = 60, 30 * 60, 14, 60
TOOL_APPIDS = {"228980", "1070560", "1391110", "1628350", "1493710", "2180100", "2805730", "3658110", "1161040", "1580130",
               "1887720", "2348590", "250820"}  # Steamworks Common, runtimes, Proton versions, SteamVR
# Desktop / session programs: a crash of these is not a game crash (unless the display server dies mid-game)
DISPLAY_COMMS = re.compile(r"^(gamescope|gamescope-wl|gamescope-xwm|kwin_wayland|Xwayland)$")
# Desktop programs whose minidumps land in the submitter too (thread names, cut to 15 chars): never a game crash
DESKTOP_COMMS = re.compile(r"^(plasmashell|wp-client|xdg-desktop-por.*|ksecretd|filelight|spectacle|kscreen-doctor|QSGRenderThread|"
                           r"pool-\d+|dolphin|konsole|krunner|kded6|kwalletd6|drkonqi|steamwebhelper|pipewire|wireplumber|baloo.*|discover)$")
# Companion AppIds that run beside the real game (Outer Wilds' Quantum Space Buddies mod starts Spacewar, AppId 480)
COMPANION_APPIDS = {"480"}

REMOTE = r'''
S=$1
echo "##earlyoom"; journalctl --since "@$S" -o short-unix --no-pager -q -t earlyoom 2>/dev/null | grep "sending SIG"
echo "##submitter"
for d in pending uploaded failed; do
  for f in /var/lib/steamos-log-submitter/$d/minidump/*.dmp; do [ -e "$f" ] && echo "M	$(basename "$f")"; done
  for f in /var/lib/steamos-log-submitter/$d/earlyoom/*.json; do [ -e "$f" ] && printf 'E\t%s\t%s\t%s\n' "$(stat -c %Y "$f")" "$(basename "$f")" "$(tr -d '\n' < "$f")"; done
done
echo "##coredump"; coredumpctl list --since "@$S" --no-pager --json=short 2>/dev/null; echo
echo "##coreinfo"; coredumpctl info --since "@$S" --no-pager 2>/dev/null | grep -E "^ +(PID|Command Line|Executable|User Unit|Control Group):"
echo "##steamdumps"; for f in /tmp/dumps/crash_*.dmp; do [ -e "$f" ] && echo "$(stat -c %Y "$f") $(basename "$f")"; done
echo "##end"
'''


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%m-%d %H:%M ") + msg + "\n")


def load(name, default):
    try:
        return json.load(open(os.path.join(STATE_DIR, name)))
    except (OSError, ValueError):
        return default


def save(name, data):
    os.makedirs(STATE_DIR, exist_ok=True)
    tmp = os.path.join(STATE_DIR, name + ".tmp")
    json.dump(data, open(tmp, "w"), indent=1)
    os.replace(tmp, os.path.join(STATE_DIR, name))


def fetch(machine, since):
    """Raw collector output for one machine, or None when it can't be reached."""
    cmd = ["bash", "-s", "--", str(int(since))] if machine == "tv" else \
        ["ssh", "-o", "ConnectTimeout=6", "-o", "BatchMode=yes", machine, "bash", "-s", "--", str(int(since))]
    try:
        r = subprocess.run(cmd, input=REMOTE, capture_output=True, text=True, timeout=90)
    except subprocess.TimeoutExpired:
        return None
    return r.stdout if "##end" in r.stdout else None


def sections(raw):
    out, cur = {}, None
    for line in raw.splitlines():
        if line.startswith("##"):
            cur = line[2:].strip()
            out[cur] = []
        elif cur:
            out[cur].append(line)
    return out


def game_of_path(exe, cmdline=""):
    """('Outer Wilds', 'OuterWilds.exe') style name from a crashed executable, or None for non-games."""
    m = re.search(r"steamapps/common/([^/]+)/", exe or "")
    if m and not re.match(r"(Proton|SteamLinuxRuntime|Steamworks|SteamVR)", m.group(1)):
        return m.group(1)
    if re.search(r"wine(64)?-preloader|wine64?$", exe or "") and re.search(r"\.exe\b", cmdline, re.I):
        exe_name = re.split(r"[\\/]", re.search(r"(\S+\.exe)", cmdline, re.I).group(1))[-1]
        if not re.match(r"(?i)(explorer|services|winedevice|plugplay|svchost|rpcss|tabtip|conhost|steam|wineboot|start)\.exe$", exe_name):
            return exe_name
    if re.search(r"/godot[^/]*$", exe or "", re.I):
        return "Godot game"
    if "/SteamVR/" in (exe or ""):
        return "SteamVR"
    return None


def parse(machine, raw):
    """Events (dicts) from one machine's collector output."""
    sec, ev = sections(raw), []
    for line in sec.get("earlyoom", []):
        m = re.match(r"([\d.]+) \S+ earlyoom\[\d+\]: sending (SIG\w+) to process (\d+) uid \d+ \"([^\"]+)\": oom_score (\d+), oom_score_adj (-?\d+), VmRSS (\d+) MiB", line)
        if m:
            t, sig, pid, name, score, adj, rss = m.groups()
            ev.append({"kind": "oom", "machine": machine, "t": float(t), "pid": int(pid), "proc": name,
                       "detail": f"earlyoom {sig}: RSS {rss} MiB, oom_score {score} (adj {adj})", "score": int(score), "adj": int(adj)})
    for line in sec.get("submitter", []):
        p = line.split("\t")
        if p[0] == "E" and len(p) >= 4:
            try:
                j = json.loads(p[3])
            except ValueError:
                continue
            ev.append({"kind": "oom", "machine": machine, "t": float(p[1]), "pid": int(j.get("pid", 0)), "proc": j.get("comm", "?"),
                       "appid": str(j.get("steamappid") or ""), "steam_appid": bool(j.get("steamappid")), "detail": "earlyoom kill (SteamOS log submitter record)"})
        elif p[0] == "M" and len(p) >= 2:
            m = re.match(r"(\d+)-(.+)-(\d+)-\w+\.dmp$", p[1])
            if m:
                ev.append({"kind": "minidump", "machine": machine, "t": float(m.group(1)), "pid": int(m.group(3)), "proc": m.group(2), "detail": f"minidump {p[1]}"})
    info, cur = {}, None
    for line in sec.get("coreinfo", []):
        k, _, v = line.strip().partition(": ")
        if k == "PID":
            cur = int(v.split()[0]); info[cur] = {"comm": (re.search(r"\((.*)\)", v) or [None, ""])[1]}
        elif cur is not None:
            info[cur][k] = v
    try:
        cores = json.loads("".join(sec.get("coredump", [])) or "[]")
    except ValueError:
        cores = []
    for c in cores:
        i = info.get(c.get("pid"), {})
        cmdline = i.get("Command Line", "")
        dev = "brepl.service" in (i.get("User Unit", "") + i.get("Control Group", "")) or \
            bool(re.search(r"--headless|--script|\s-s\s|godot-test", cmdline))
        ev.append({"kind": "core", "machine": machine, "t": c["time"] / 1e6, "pid": c["pid"], "proc": i.get("comm") or os.path.basename(c.get("exe") or "?"),
                   "exe": c.get("exe") or "", "cmd": cmdline[:200], "game": game_of_path(c.get("exe"), cmdline), "dev": dev,
                   "detail": f"core dump, signal {c.get('sig')}" + (" (launched by Claude: brepl.service)" if dev else "")})
    for line in sec.get("steamdumps", []):
        t, _, f = line.partition(" ")
        if t.isdigit():
            ev.append({"kind": "steamdump", "machine": machine, "t": float(t), "proc": "steam", "detail": f"Steam crash dump {f}"})
    return ev


def sessions():
    try:
        return json.load(open(os.path.join(PLAY, "sessions.json")))
    except (OSError, ValueError):
        return []


def names():
    try:
        return json.load(open(os.path.join(PLAY, "names.json")))
    except (OSError, ValueError):
        return {}


def session_at(ss, machine, t, slack=30):
    best = None
    for s in ss:
        if s.get("device") != machine or str(s.get("appid")) in TOOL_APPIDS | COMPANION_APPIDS:
            continue
        end = s.get("end") or time.time()
        if s["start"] - 5 <= t <= end + slack and (best is None or s["start"] > best["start"]):
            best = s
    return best


def classify(ev, ss, nm):
    """Name the game, decide whether it is a family problem (alert) and give it a stable key."""
    s = session_at(ss, ev["machine"], ev["t"])
    appid = ev.get("appid") or (str(s["appid"]) if s else "")
    game = nm.get(appid) or ev.get("game") or (f"App {appid}" if appid else None)
    alert, why = True, ""
    k = ev["kind"]
    if k == "core":
        if ev.get("dev"):
            alert, why = False, "Claude's own launch"
        elif "vrmonitor" in ev.get("exe", ""):
            alert, why = False, "SteamVR's monitor window (segfaults when SteamVR closes)"
        elif not ev.get("game"):
            if DISPLAY_COMMS.match(ev.get("proc", "")) and s:
                ev["kind"], why = "display-crash", f"{ev['proc']} crashed during the game"
            else:
                alert, why = False, "desktop program"
    elif k in ("minidump", "steamdump"):
        if k == "minidump" and DESKTOP_COMMS.match(ev["proc"]):
            alert, why = False, "desktop program"
        elif not s:
            alert, why = False, "no game running"
        elif k == "minidump" and DISPLAY_COMMS.match(ev["proc"]):
            ev["kind"] = "display-crash"
    ev.update(appid=appid, game=game or ev.get("proc"), alert=alert, why=why, person=(s or {}).get("person", ""))
    ev["key"] = f"{ev['machine']}:{ev['kind']}:{int(ev['t'])}:{ev.get('pid', 0)}"
    return ev


def short_launches(ss, nm, since):
    """Failed launches: a session under SHORT_S followed by another launch of the same game within RETRY_S."""
    out, by = [], {}
    for s in sorted(ss, key=lambda s: s["start"]):
        if s.get("end") and str(s.get("appid")) not in TOOL_APPIDS | COMPANION_APPIDS:
            by.setdefault((s["device"], str(s["appid"])), []).append(s)
    for (dev, appid), lst in by.items():
        for a, b in zip(lst, lst[1:]):
            if a["start"] >= since and a["end"] - a["start"] < SHORT_S and b["start"] - a["end"] < RETRY_S:
                out.append({"kind": "short", "machine": dev, "t": a["start"], "pid": 0, "appid": appid, "game": nm.get(appid, f"App {appid}"),
                            "person": a.get("person", ""), "alert": True, "why": "",
                            "detail": f"ran {int(a['end'] - a['start'])} s, relaunched {int((b['start'] - a['end']) / 60)} min later",
                            "key": f"{dev}:short:{int(a['start'])}:{appid}"})
    return out


def merge(events):
    """One event per real happening: earlyoom journal + submitter record of one kill, a Steam dump + core of one crash."""
    keep = []
    # cores / journal kills first, so a dump a second EARLIER than its core still folds into it
    for e in sorted(events, key=lambda e: (e["kind"] in ("steamdump", "minidump"), "score" not in e, e["t"])):
        dup = next((k for k in keep if k["machine"] == e["machine"] and abs(k["t"] - e["t"]) < 15 and (
            (k["kind"] == e["kind"] == "oom" and (k.get("pid") == e.get("pid") or k.get("proc") == e.get("proc"))) or
            (e["kind"] in ("steamdump", "minidump") and k["kind"] in ("core", "display-crash", "minidump", "steamdump")))), None)
        if dup:
            for f in ("appid", "game"):
                if e.get(f) and (not dup.get(f) or e.get("steam_appid")):  # the submitter's SteamAppId beats a guess
                    dup[f] = e[f]
            continue
        keep.append(e)
    return keep


def oom_gb(e):
    """Memory the killed process held incl. swap, from oom_score (kernel: (score - adj) / 1000 of RAM + swap)."""
    if "score" not in e:
        return None
    try:
        mem = {l.split(":")[0]: int(l.split()[1]) for l in open("/proc/meminfo")}
        total = (mem["MemTotal"] + mem["SwapTotal"]) / 1048576
    except (OSError, KeyError, ValueError):
        return None
    return round((e["score"] - e["adj"]) / 1000 * total, 1)


def machines():
    try:
        decks = [l.strip() for l in open(DECKS) if l.strip() and not l.startswith("#")]
    except OSError:
        decks = []
    return ["tv"] + decks


def collect():
    st = load("state.json", {"since": {}})
    known = {e["key"]: e for e in load("events.json", [])}
    ss, nm = sessions(), names()
    reached = []
    for m in machines():
        since = st["since"].get(m, time.time() - 30 * DAY) - 3600
        raw = fetch(m, since)
        if raw is None:
            continue
        reached.append(m)
        # dump folders list everything they hold: only look at what is new since the last visit (an old Steam dump whose
        # core dump is now outside the window would otherwise come back as a new, unmerged event)
        for e in merge([classify(e, ss, nm) for e in parse(m, raw) if e["t"] >= since]):
            if e["kind"] == "oom" and e.get("score") is not None and m == "tv":
                e["detail"] += f" = ~{oom_gb(e)} GB incl. swap"
            if e["key"] not in known and not any(k["machine"] == m and abs(k["t"] - e["t"]) < 15 and k["kind"] == e["kind"] for k in known.values()):
                known[e["key"]] = e
                log(f"NEW {e['key']} {e['game']}: {e['detail']}" + (f" [{e['why']}]" if e["why"] else ""))
        st["since"][m] = time.time()
    for e in short_launches(ss, nm, time.time() - 30 * DAY):
        if e["key"] not in known:
            known[e["key"]] = e
            log(f"NEW {e['key']} {e['game']}: {e['detail']}")
    events = [e for e in known.values() if e["t"] > time.time() - KEEP_DAYS * DAY]
    save("events.json", sorted(events, key=lambda e: e["t"]))
    st["last"] = time.time()
    st["reached"] = reached
    st["hogs"] = hogs()
    for h in st["hogs"]:
        log(f"HOG tv: {h}")
    save("state.json", st)
    return events, reached


WHAT = {"oom": "killed: out of memory", "core": "crashed", "minidump": "crashed", "steamdump": "crashed (Steam dump)",
        "display-crash": "display server crashed mid-game", "short": "failed launch"}


def line(e):
    return f"{time.strftime('%m-%d %H:%M', time.localtime(e['t']))} {e['machine']}: {e['game']} {WHAT.get(e['kind'], e['kind'])}" + \
        (f" ({e['person']})" if e.get("person") else "") + f" - {e['detail']}"


def report(events):
    acked = acks()
    st = load("state.json", {})
    print(f"Game crashes, OOM kills and failed launches, last 30 days (collected {time.strftime('%m-%d %H:%M', time.localtime(st.get('last', 0)))}; reached: {', '.join(st.get('reached', [])) or '-'})")
    for h in st.get("hogs") or []:
        print(f"  background hog on tv now: {h}")
    by = {}
    for e in events:
        if e["t"] > time.time() - 30 * DAY:
            by.setdefault(e["machine"], []).append(e)
    for m in machines():
        evs = by.get(m, [])
        print(f"\n{m}: {sum(e['alert'] for e in evs)} family problem(s), {sum(not e['alert'] for e in evs)} other")
        for e in sorted(evs, key=lambda e: e["t"]):
            mark = "  " if not e["alert"] else ("ok" if e["key"] in acked else "!!")
            print(f"  {mark} {line(e)}" + (f" [not a family problem: {e['why']}]" if not e["alert"] else "") +
                  (f" [seen: {acked[e['key']]}]" if e["alert"] and acked.get(e["key"]) else "") + f"  key={e['key']}")


def acks():
    a = load("acked.json", {})
    return {k: "" for k in a} if isinstance(a, list) else a


def debt(events):
    acked = acks()
    st = load("state.json", {})
    if st.get("last", 0) < time.time() - 6 * 3600:
        print(f"game-crash|game-crash-check has not collected for {int((time.time() - st.get('last', 0)) / 3600)} h|duo-catch-up runs `game-crash-check --if-due 60`; run it by hand and read ~/.cache/game-crash-check.log")
    for h in (st.get("hogs") or []):
        print(f"game-hog|tv: {h}|close it when no one needs it (never mid-game), find what started it and stop it recurring")
    for e in events:
        if e["alert"] and e["key"] not in acked and e["t"] > time.time() - DEBT_DAYS * DAY:
            print(f"game-crash|{line(e)}|find the cause (game-crash-check --report; Steam/Proton logs on {e['machine']}), fix it so it stays fixed, then game-crash-check --ack {e['key']}")


HOG_CPU, HOG_SECS, HOG_GB, TMP_GB = 0.15, 2 * 3600, 3.0, 1.0
NOT_HOGS = re.compile(r"^(kwin_wayland|Xwayland|gamescope.*|steam|steamwebhelper|plasmashell|pipewire.*|wireplumber|claude|bun|brepl|"
                      r"systemd.*|earlyoom|vrserver|vrcompositor|vrmonitor)$")


def hogs(ps_lines=None, tmp_gb=None, game_lines=""):
    """Background programs on the Steam Machine that take CPU / RAM from the family's games (2026-11-30: the Outer
    Wilds Mod Manager window sat open 15 h burning half a core; leaked test copies held 2 GB of the /tmp tmpfs).
    ps_lines: "PID ETIMES CPUSECS RSS_KB SWAP_KB COMM" (tests pass fixtures). Running games never count."""
    if ps_lines is None:
        ps_lines = []
        r = subprocess.run(["ps", "-eo", "pid=,etimes=,times=,rss=,comm="], capture_output=True, text=True)
        for l in r.stdout.splitlines():
            p = l.split(None, 4)
            if len(p) == 5:
                sw = 0
                try:
                    sw = int(re.search(r"^VmSwap:\s+(\d+)", open(f"/proc/{p[0]}/status").read(), re.M).group(1))
                except (OSError, AttributeError):
                    pass
                ps_lines.append(f"{p[0]} {p[1]} {p[2]} {p[3]} {sw} {p[4]}")
        gc = os.path.join(HOME, ".local/bin/deck-game-check")
        game_lines = subprocess.run([gc], capture_output=True, text=True).stdout if os.access(gc, os.X_OK) else ""
    if tmp_gb is None:
        st = os.statvfs("/tmp")
        tmp_gb = (st.f_blocks - st.f_bfree) * st.f_frsize / 2**30
    game_pids = {l.split()[0] for l in game_lines.splitlines() if l.strip()}
    out = []
    for l in ps_lines:
        pid, et, cpu, rss, sw, comm = l.split(None, 5)
        et, cpu, gb = int(et), int(cpu), (int(rss) + int(sw)) / 2**20
        if pid in game_pids or NOT_HOGS.match(comm) or comm.endswith(".exe"):
            continue
        if et > HOG_SECS and cpu / et > HOG_CPU:
            out.append(f"{comm} (pid {pid}) has used {100 * cpu / et:.0f}% of a CPU core for {et / 3600:.0f} h")
        elif gb > HOG_GB:
            out.append(f"{comm} (pid {pid}) holds {gb:.1f} GB of RAM + swap")
    if tmp_gb > TMP_GB:
        out.append(f"/tmp (RAM-backed tmpfs) holds {tmp_gb:.1f} GB: leftover test/tool files take memory from games")
    return out


def self_test():
    fails = []
    def eq(what, got, want):
        if got != want:
            fails.append(f"{what}: got {got!r}, want {want!r}")
    raw = "\n".join([
        "##earlyoom",
        '1796010778.900000 SteamMachine earlyoom[1372]: sending SIGTERM to process 1150415 uid 1000 "OuterWilds.exe": oom_score 1328, oom_score_adj 900, VmRSS 197 MiB, cmdline "S:\\steamapps\\common\\Outer Wilds\\OuterWilds.exe"',
        "##submitter",
        'E\t1796010779\tOuterWilds.exe 1796010779202083147.json\t{"steamappid": 753640, "pid": 1150415, "uid": 1000, "comm": "OuterWilds.exe"}',
        "M\t1795894565-spectacle-63717-None.dmp",
        "M\t1795116380-Thread (pooled)-531545-None.dmp",
        "M\t1793811985-gamescope-wl-4733-None.dmp",
        "M\t1795628795-plasmashell-115215-None.dmp",
        "##coredump",
        json.dumps([{"time": 1795895085284046, "pid": 84446, "sig": 6, "exe": "/home/deck/.local/share/Steam/steamapps/common/Proton 11.0/files/lib/wine/i386-unix/wine64-preloader"},
                    {"time": 1795947566000000, "pid": 442942, "sig": 11, "exe": "/home/deck/.local/share/Steam/steamapps/common/SteamVR/bin/linux64/vrmonitor"},
                    {"time": 1795700000000000, "pid": 5000, "sig": 11, "exe": "/home/deck/.local/share/Steam/steamapps/common/Sable/Sable.x86_64"},
                    {"time": 1795700100000000, "pid": 5001, "sig": 6, "exe": "/home/deck/.local/share/Steam/steamapps/common/Proton 9.0/files/bin/wine64-preloader"}]),
        "##coreinfo",
        "           PID: 84446 (OuterWilds.exe)", "  Command Line: OuterWilds.exe",
        " Control Group: /user.slice/user-1000.slice/user@1000.service/app.slice/brepl.service", "     User Unit: brepl.service",
        "           PID: 442942 (vrmonitor)", "  Command Line: vrmonitor",
        "           PID: 5000 (Sable.x86_64)", "  Command Line: ./Sable.x86_64",
        "           PID: 5001 (FFR.exe)", "  Command Line: Z:\\home\\deck\\games\\FFR.exe -dx12",
        "##steamdumps", "1795947565 crash_20261129093925_2.dmp", "##end"])
    ss = [{"appid": "753640", "device": "tv", "start": 1795968600.0, "end": 1796010780.0, "person": "David"},
          {"appid": "480", "device": "tv", "start": 1795968610.0, "end": 1796010780.0, "person": "David"},  # QSB's Spacewar beside it
          {"appid": "480", "device": "tv", "start": 1795897638.0, "end": 1795897671.0, "person": "David"},  # companion: never a failed launch
          {"appid": "480", "device": "tv", "start": 1795897700.0, "end": 1795898000.0, "person": "David"},
          {"appid": "1118310", "device": "tv", "start": 1795628000.0, "end": 1795629000.0, "person": "Simon"},  # plasmashell dump inside
          {"appid": "1118310", "device": "tv", "start": 1795800000.0, "end": 1795800030.0, "person": "TV"},   # 30 s, retried 2 min later
          {"appid": "1118310", "device": "tv", "start": 1795800150.0, "end": 1795803000.0, "person": "TV"},
          {"appid": "674940", "device": "tv", "start": 1795810000.0, "end": 1795810040.0, "person": "TV"},     # 40 s, quit (no retry)
          {"appid": "674940", "device": "tv", "start": 1795900000.0, "end": 1795903000.0, "person": "TV"},
          {"appid": "1293160", "device": "tv", "start": 1795699000.0, "end": 1795700001.0, "person": "Abigail"},  # Sable crash at its end
          {"appid": "999", "device": "tv", "start": 1795793000.0, "end": 1795794000.0, "person": "TV"}]
    nm = {"753640": "Outer Wilds", "1118310": "RetroArch", "674940": "Stick Fight: The Game", "1293160": "Sable", "999": "Unravel Two"}
    evs = merge([classify(e, ss, nm) for e in parse("tv", raw)])
    ooms = [e for e in evs if e["kind"] == "oom"]
    eq("one earlyoom kill from journal + submitter", len(ooms), 1)
    if ooms:
        eq("oom names the game via the session / AppId", (ooms[0]["game"], ooms[0]["alert"], ooms[0]["person"]), ("Outer Wilds", True, "David"))
    by_pid = {e.get("pid"): e for e in evs}
    eq("Claude's own Outer Wilds launch is not a family problem", (by_pid.get(84446) or {}).get("alert"), False)
    eq("vrmonitor segfault is not a family problem", (by_pid.get(442942) or {}).get("alert"), False)
    eq("a native game core dump is a crash of that game", ((by_pid.get(5000) or {}).get("game"), (by_pid.get(5000) or {}).get("alert")), ("Sable", True))
    eq("a Proton .exe core dump names the exe", (by_pid.get(5001) or {}).get("game"), "FFR.exe")
    eq("desktop minidumps are ignored", [(e["proc"], e["alert"]) for e in evs if e["kind"] == "minidump"],
       [("gamescope-wl", False), ("Thread (pooled)", False), ("plasmashell", False), ("spectacle", False)])
    eq("Steam dump folds into the vrmonitor core at the same moment", [e for e in evs if e["kind"] == "steamdump"], [])
    sh = short_launches(ss, nm, 0)
    eq("retry after a short session = failed launch; a short quit is not", [(e["game"], e["kind"]) for e in sh], [("RetroArch", "short")])
    eq("game_of_path skips Proton helpers", game_of_path("/x/wine64-preloader", "C:\\windows\\system32\\explorer.exe"), None)
    eq("game_of_path Godot", game_of_path("/home/deck/.local/bin/godot"), "Godot game")
    # state round trip in a temp dir, never the real one
    import tempfile
    global STATE_DIR
    real, STATE_DIR = STATE_DIR, tempfile.mkdtemp()
    try:
        save("acked.json", {ooms[0]["key"]: "test"} if ooms else {})
        save("state.json", {"last": time.time(), "since": {}})
        import io, contextlib
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            debt([dict(e, t=time.time()) for e in evs] + sh)
        out = buf.getvalue()
        eq("acked oom stays quiet", "Outer Wilds" in out, False)
        eq("debt lists the Sable crash", "Sable crashed" in out, True)
        eq("debt never lists Claude's/vrmonitor crashes", ("OuterWilds.exe" in out, "SteamVR" in out), (False, False))
    finally:
        import shutil
        shutil.rmtree(STATE_DIR, ignore_errors=True)
        STATE_DIR = real
    h = hogs(["1213454 53880 10900 63840 0 owmods_gui", "1213491 53879 15600 54152 0 WebKitWebProces", "5599 130000 2900 88172 0 steam",
              "777 9000 8000 900000 0 StickFight.exe", "888 9000 8000 900000 0 godot", "999 600 500 100 0 busy-but-new",
              "2083262 90000 900 1400000 2200000 python"], tmp_gb=2.0, game_lines="888 /home/deck/.local/bin/godot --path x\n")
    eq("hogs: mod manager + its WebKit, a 3.4 GB python, a full /tmp; never Steam, games or young processes",
       [x.split(" (")[0] if not x.startswith("/tmp") else "/tmp" for x in h], ["owmods_gui", "WebKitWebProces", "python", "/tmp"])
    for f in fails:
        print("FAIL:", f)
    print("game-crash-check self-test:", "PASS" if not fails else f"{len(fails)} FAIL")
    return 0 if not fails else 1


def main(a):
    if "--self-test" in a:
        return self_test()
    if "--ack" in a:
        i = a.index("--ack")
        k, why = a[i + 1], " ".join(a[i + 2:])
        acked = acks()
        events = load("events.json", [])
        for key in ([e["key"] for e in events if e["alert"] and e["key"] not in acked] if k == "all" else [k]):
            acked[key] = why
        save("acked.json", acked)
        print(f"acked {k}")
        return 0
    if "--if-due" in a:
        due = float(a[a.index("--if-due") + 1]) * 60
        if time.time() - load("state.json", {}).get("last", 0) < due:
            return 0
    events = load("events.json", [])
    if "--collect" in a or "--if-due" in a or not a:
        events, reached = collect()
        if not a:
            print(f"collected from {', '.join(reached)}")
    if "--report" in a or not a:
        report(events)
    if "--debt" in a:
        debt(events)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
