#!/usr/bin/env python3
"""ow-mods-check: every family machine with Outer Wilds stays ready to join QSB multiplayer, with nothing for the kids
to do (2026-12-01; Outer Wilds via QSB was the family's main shared game that week: TV, david-deck, simon-deck,
nathanael-deck).

QSB refuses a join unless both players have the same QSB version, game build and non-cosmetic addons, so every Deck
needs exactly the Steam Machine's OWML + mods (the reference). This tool only WATCHES and QUEUES; the copying is
ow-mods-sync (one tool, same folder), which never touches a Deck while someone plays (deck_busy).

  ow-mods-check [--if-due MIN]   one pass: probe the Steam Machine + every reachable Deck (read-only), remember what
                                 each has, and queue `ow-mods-sync DECK` (a duo-catch-up job in ~/.cache/duo-pending-cmds)
                                 for a Deck with Outer Wilds whose mods differ: when the reference changes (after it
                                 has been stable SETTLE_S) or when a Deck comes online out of date. duo-catch-up runs
                                 the pass with --if-due 10.
  ow-mods-check --status         per machine: game build, OWML, QSB, mod set, Mod Manager, last seen, job queued
  ow-mods-check --debt           dev.debt lines "kind|what|fix": ow-qsb (QSB version / game build mismatch: joins are
                                 refused), ow-mods (other mod differences that outlive the auto-sync, check not running)
  ow-mods-check --self-test      fixtures only (no network): probe parsing on a fake HOME, decisions, debt lines,
                                 ow-mods-sync --queue + its busy gate

It never changes which mods are enabled on the Steam Machine, never installs mods there (NomaiVR is Simon's call), never
closes the Mod Manager or any game. The Steam Frame has no Outer Wilds and is not checked.
State ~/.cache/ow-mods-check/state.json, log ~/.cache/ow-mods-check.log.
"""
import hashlib, json, os, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

HOME = os.path.expanduser("~")
HERE = os.path.dirname(os.path.realpath(__file__))
STATE_DIR = f"{HOME}/.cache/ow-mods-check"
STATE = f"{STATE_DIR}/state.json"
LOG = f"{HOME}/.cache/ow-mods-check.log"
DECKS_FILE = f"{HOME}/.config/duo-arena/decks"
PENDING = f"{HOME}/.cache/duo-pending-cmds"
SYNC = os.path.join(HERE, "ow-mods-sync")
GAMECHECK = os.path.join(HERE, "deck-game-check")
QSB = "Raicuparta.QuantumSpaceBuddies"
SETTLE_S = 600            # the reference must be unchanged this long before Decks follow it (Mod Manager mid-install)
DEBT_AFTER_S = 6 * 3600   # non-QSB differences: dev.debt only once the auto-sync had time to fix them
STALE_S = 3 * 3600        # no pass for this long: dev.debt says so

# read-only probe; on a Deck deck-game-check goes first on stdin so BUSY= comes from the one deck_busy rule
PROBE = r'''
A=$HOME/.var/app/com.outerwildsmods.owmods_gui/data/OuterWildsModManager/OWML
for lib in $(sed -n 's/.*"path"[[:space:]]*"\(.*\)".*/\1/p' ~/.local/share/Steam/steamapps/libraryfolders.vdf 2>/dev/null) ~/.local/share/Steam; do
  a="$lib/steamapps/appmanifest_753640.acf"; [ -f "$a" ] || continue
  echo "GAME=$lib/steamapps/common/Outer Wilds"
  sed -n 's/.*"\(buildid\|StateFlags\)"[[:space:]]*"\([0-9]*\)".*/\1=\2/p' "$a"
  echo "MD5=$(md5sum "$lib/steamapps/common/Outer Wilds/OuterWilds_Data/Managed/Assembly-CSharp.dll" 2>/dev/null | cut -d' ' -f1)"
  break
done
echo "OWML=$(jq -r .version "$A/OWML.Manifest.json" 2>/dev/null)"
for m in "$A"/Mods/*/; do [ -d "$m" ] && echo "MOD $(basename "$m") $(jq -r .version "$m/manifest.json" 2>/dev/null) $(jq -r .enabled "$m/config.json" 2>/dev/null)"; done
echo "MGR=$(flatpak info com.outerwildsmods.owmods_gui 2>/dev/null | sed -n 's/^ *Version: //p')"
type deck_busy >/dev/null 2>&1 && echo "BUSY=$(deck_busy | head -1)"
echo END
'''


QUIET = False   # the self-test keeps its fixture log lines to itself


def log(msg):
    line = f"{time.strftime('%F %T')} {msg}"
    if not QUIET:
        print(line)
    try:
        with open(LOG, "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


def parse(out):
    """probe output -> dict (None if the probe didn't finish)"""
    if "END" not in out.split("\n"):
        return None
    kv, mods = {}, []
    for l in out.split("\n"):
        if l.startswith("MOD "):
            mods.append(l[4:].strip())
        elif "=" in l:
            k, v = l.split("=", 1)
            kv.setdefault(k, v.strip())
    mods.sort(key=lambda m: m.encode())   # same order as LC_ALL=C sort in ow-mods-sync
    qsb = next((m.split() for m in mods if m.split()[0] == QSB), None)
    return {"installed": bool(kv.get("GAME")), "build": kv.get("buildid", ""), "flags": kv.get("StateFlags", ""),
            "md5": kv.get("MD5", ""), "owml": kv.get("OWML", ""), "mods": mods, "mgr": kv.get("MGR", ""),
            "qsb": qsb[1] if qsb else "", "qsb_enabled": (qsb[2] if qsb and len(qsb) > 2 else ""),
            "busy": kv.get("BUSY", "")}


def fingerprint(p):
    return hashlib.md5(json.dumps([p["build"], p["md5"], p["owml"], p["mods"], p["mgr"]]).encode()).hexdigest()[:12]


def differences(ref, p):
    """what differs between the reference and a machine, short words"""
    d = []
    if p["build"] != ref["build"]:
        d.append(f"game build {p['build'] or '?'} vs {ref['build']}")
    if p["qsb"] != ref["qsb"] or p["qsb_enabled"] != ref["qsb_enabled"]:
        d.append(f"QSB {p['qsb'] or 'missing'}{'' if p['qsb_enabled'] in ('true', '') else ' (disabled)'} vs {ref['qsb']}")
    if p["owml"] != ref["owml"]:
        d.append(f"OWML {p['owml'] or 'missing'} vs {ref['owml']}")
    if p["md5"] != ref["md5"] and p["build"] == ref["build"]:
        d.append("game not OWML-patched like the Steam Machine")
    a, b = set(ref["mods"]), set(p["mods"])
    if a != b:
        names = sorted({m.split()[0] for m in a ^ b})
        d.append(f"{len(names)} mod(s) differ ({', '.join(names[:4])}{'...' if len(names) > 4 else ''})")
    if p["mgr"] != ref["mgr"]:
        d.append(f"Mod Manager {p['mgr'] or 'missing'} vs {ref['mgr']}")
    return d


def decide(ref, ref_since, now, probe, prev):
    """-> (action, note). action: queue | ok | none | blocked-build | wait-settle | no-ref
    probe = this pass's probe (None = offline); prev = last probe we have of it (None = never seen)"""
    if not ref or not ref["installed"] or not ref["owml"]:
        return "no-ref", "the Steam Machine's own Outer Wilds / OWML is missing"
    p = probe or prev
    if p is None:
        return "none", "never reached yet"
    if not p["installed"]:
        return "none", "Outer Wilds not installed"
    if p["flags"] != "4" or p["build"] != ref["build"]:
        return "blocked-build", f"game build {p['build'] or '?'} (StateFlags {p['flags'] or '?'}), Steam Machine {ref['build']}"
    if fingerprint(p) == fingerprint(ref):
        return "ok", "matches the Steam Machine"
    if now - ref_since < SETTLE_S:
        return "wait-settle", "the Steam Machine's mods changed under 10 min ago"
    why = "; ".join(differences(ref, p))
    if probe is None:
        return "queue", f"offline, last seen different: {why}"
    return "queue", why + (f" (someone is playing: the sync waits - {probe['busy'][:60]})" if probe["busy"] else "")


def load_state(path=None):
    try:
        return json.load(open(path or STATE))
    except (OSError, ValueError):
        return {"machines": {}}


def save_state(st, path=None):
    path = path or STATE
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    json.dump(st, open(tmp, "w"), indent=1)
    os.replace(tmp, path)


def probe_local():
    r = subprocess.run(["bash", "-s"], input=PROBE, capture_output=True, text=True, timeout=60)
    return parse(r.stdout)


def probe_deck(deck):
    try:
        script = open(GAMECHECK).read() + "\n" + PROBE
        r = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", deck, "bash -s"], input=script,
                           capture_output=True, text=True, timeout=90)
        return parse(r.stdout) if r.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def job_path(deck, pending=None):
    return f"{pending or PENDING}/{deck}-ow-mods.sh"


def queue_sync(deck):
    r = subprocess.run([SYNC, deck, "--queue"], capture_output=True, text=True, timeout=30)
    return r.returncode == 0


def run_pass(decks, st, now, probe_ref, probe, queuer, pending=None):
    """one pass with injectable probes/queuer (the self-test drives it). Returns the per-deck (action, note)."""
    ref = probe_ref()
    if ref:
        fp = fingerprint(ref)
        if st.get("ref_fp") != fp:
            if not st.get("ref_fp"):   # first pass ever: nothing says the reference just changed
                st["ref_since"] = now - SETTLE_S
            else:
                log(f"the Steam Machine's Outer Wilds mods changed ({'; '.join(differences(st['ref'], ref)) if st.get('ref') else fp}): Decks follow after {SETTLE_S // 60} min")
                st["ref_since"] = now
            st["ref_fp"] = fp
        st["ref"] = ref
    st["last_run"] = now
    machines = st.setdefault("machines", {})
    with ThreadPoolExecutor(max_workers=max(1, len(decks))) as ex:
        probes = dict(zip(decks, ex.map(probe, decks)))
    res = {}
    for d in decks:
        m = machines.setdefault(d, {})
        p = probes[d]
        m["tried"] = now
        if p:
            m.update(probe=p, checked=now)
        action, note = decide(ref, st.get("ref_since", now), now, p, m.get("probe"))
        if action == "queue":
            m.setdefault("mismatch_since", now)
            if not os.path.exists(job_path(d, pending)):
                if queuer(d):
                    log(f"{d}: queued ow-mods-sync ({note})")
                    m["queued"] = now
                else:
                    log(f"⚠⚠ {d}: could not queue ow-mods-sync ({note})")
        elif action in ("ok", "none"):
            m.pop("mismatch_since", None)
        elif action == "blocked-build":
            m.setdefault("mismatch_since", now)
        if m.get("last_action") != action:
            log(f"{d}: {action} - {note}")
        m["last_action"], m["note"] = action, note
        res[d] = (action, note)
    return res


def decks_list():
    try:
        return [l.strip() for l in open(DECKS_FILE) if l.strip() and not l.lstrip().startswith("#")]
    except OSError:
        return []


def ago(t, now):
    if not t:
        return "never"
    s = now - t
    return f"{int(s // 60)} min ago" if s < 3600 else (f"{s / 3600:.1f} h ago" if s < 86400 else time.strftime("%m-%d %H:%M", time.localtime(t)))


def debt_lines(st, now, pending=None):
    out = []
    if not st.get("last_run") or now - st["last_run"] > STALE_S:
        out.append(f"ow-mods|ow-mods-check has not run since {ago(st.get('last_run'), now)}: Deck Outer Wilds mods are not being kept in step|"
                   "duo-catch-up runs `ow-mods-check --if-due 10`; run it by hand to see why")
        if not st.get("ref"):
            return out
    ref = st.get("ref")
    if not ref or not ref.get("installed"):
        out.append("ow-qsb|the Steam Machine's Outer Wilds / OWML is missing, so there is no mod set to copy|check ~/.var/app/com.outerwildsmods.owmods_gui")
        return out
    if not ref.get("qsb"):
        out.append("ow-qsb|QSB (Quantum Space Buddies) is not installed on the Steam Machine: no multiplayer|Simon's call; the kids installed it with the Mod Manager on 2026-11-28")
    for d, m in sorted(st.get("machines", {}).items()):
        p = m.get("probe")
        if not p or not p.get("installed"):
            continue
        seen = ago(m.get("checked"), now)
        job = os.path.exists(job_path(d, pending))
        fix = (f"queued: ow-mods-sync {d} runs from duo-catch-up when the Deck is online and nobody is playing "
               f"(log ~/.cache/duo-pending-status/{d}-ow-mods.sh.log)" if job else f"ow-mods-check queues it next pass; by hand: ow-mods-sync {d}")
        if p["build"] != ref["build"] or p.get("flags") != "4":
            out.append(f"ow-qsb|Outer Wilds game build differs: {d} {p['build'] or '?'} (StateFlags {p.get('flags') or '?'}), Steam Machine {ref['build']} "
                       f"(seen {seen}): QSB refuses the join and the mods can't be copied|let Steam update the older copy (a Deck updates when it is online with Steam open)")
        elif p["qsb"] != ref["qsb"] or p.get("qsb_enabled") != ref.get("qsb_enabled"):
            out.append(f"ow-qsb|QSB version mismatch: {d} has {p['qsb'] or 'no QSB'}{'' if p.get('qsb_enabled') in ('true', '') else ' (disabled)'}, "
                       f"the Steam Machine {ref['qsb']} (seen {seen}): QSB refuses the join|{fix}")
        elif fingerprint(p) != fingerprint(ref) and m.get("mismatch_since") and now - m["mismatch_since"] > DEBT_AFTER_S:
            out.append(f"ow-mods|{d} Outer Wilds mods still differ from the Steam Machine after {(now - m['mismatch_since']) / 3600:.0f} h "
                       f"(seen {seen}): {'; '.join(differences(ref, p))}|{fix}")
    return out


def status(st, now):
    ref = st.get("ref") or {}
    print(f"reference (Steam Machine): build {ref.get('build')}, OWML {ref.get('owml')}, QSB {ref.get('qsb')}, "
          f"{len(ref.get('mods', []))} mods ({sum(m.endswith(' true') for m in ref.get('mods', []))} enabled), Mod Manager {ref.get('mgr')}, "
          f"stable since {ago(st.get('ref_since'), now)}; last pass {ago(st.get('last_run'), now)}")
    for d, m in sorted(st.get("machines", {}).items()):
        p = m.get("probe")
        job = " [job queued]" if os.path.exists(job_path(d)) else ""
        if not p:
            print(f"  {d:16} never reached{job}")
            continue
        what = ("no Outer Wilds" if not p["installed"] else
                f"build {p['build']}, OWML {p['owml'] or '-'}, QSB {p['qsb'] or '-'}, Mod Manager {p['mgr'] or '-'}")
        print(f"  {d:16} {m.get('last_action', '?'):13} {what}; seen {ago(m.get('checked'), now)}{job}")
        if m.get("last_action") not in ("ok", "none"):
            print(f"  {'':16} {m.get('note')}")


# ---------------- self-test ----------------
def self_test():
    fails = []
    def check(c, msg):
        if not c:
            fails.append(msg)
    tmp = tempfile.mkdtemp(prefix="owcheck-")
    global LOG, QUIET
    LOG, QUIET = f"{tmp}/log", True
    try:
        # 1. the real probe on a fake HOME
        h = f"{tmp}/home"
        A = f"{h}/.var/app/com.outerwildsmods.owmods_gui/data/OuterWildsModManager/OWML"
        lib = f"{h}/sd"
        for d in (f"{A}/Mods/{QSB}", f"{A}/Mods/xen.QSBSkins", f"{h}/.local/share/Steam/steamapps", f"{lib}/steamapps/common/Outer Wilds/OuterWilds_Data/Managed"):
            os.makedirs(d, exist_ok=True)
        json.dump({"version": "2.16.3"}, open(f"{A}/OWML.Manifest.json", "w"))
        for mod, v, en in ((QSB, "1.5.1", True), ("xen.QSBSkins", "0.2.2", False)):
            json.dump({"version": v}, open(f"{A}/Mods/{mod}/manifest.json", "w"))
            json.dump({"enabled": en}, open(f"{A}/Mods/{mod}/config.json", "w"))
        open(f"{h}/.local/share/Steam/steamapps/libraryfolders.vdf", "w").write(f'"libraryfolders"\n{{\n "0"\n {{\n  "path"\t\t"{lib}"\n }}\n}}\n')
        open(f"{lib}/steamapps/appmanifest_753640.acf", "w").write('"AppState"\n{\n\t"StateFlags"\t\t"4"\n\t"buildid"\t\t"20230391"\n}\n')
        open(f"{lib}/steamapps/common/Outer Wilds/OuterWilds_Data/Managed/Assembly-CSharp.dll", "w").write("x")
        env = dict(os.environ, HOME=h)
        r = subprocess.run(["bash", "-s"], input=PROBE, capture_output=True, text=True, env=env, timeout=30)
        p = parse(r.stdout)
        check(p and p["installed"] and p["build"] == "20230391" and p["flags"] == "4", f"probe: game on a second library not found: {p}")
        check(p and p["qsb"] == "1.5.1" and p["qsb_enabled"] == "true" and p["owml"] == "2.16.3", f"probe: QSB/OWML not read: {p}")
        check(p and p["mods"] == [f"{QSB} 1.5.1 true", "xen.QSBSkins 0.2.2 false"], f"probe: mod list {p and p['mods']}")
        check(p and p["md5"] == hashlib.md5(b"x").hexdigest(), "probe: Assembly-CSharp.dll md5")
        check(parse("OWML=1\n") is None, "a probe cut short (no END) must count as unreachable, not 'no Outer Wilds'")
        shutil.rmtree(f"{lib}/steamapps")
        p0 = parse(subprocess.run(["bash", "-s"], input=PROBE, capture_output=True, text=True, env=env, timeout=30).stdout)
        check(p0 and not p0["installed"], "probe: no appmanifest -> not installed")

        # 2. decisions
        ref = dict(p, busy="", mgr="0.16.0")
        old = dict(ref, mods=[f"{QSB} 1.5.0 true", "xen.QSBSkins 0.2.2 false"], qsb="1.5.0")
        T = 1_800_000_000
        check(decide(ref, T - 9999, T, dict(ref), None)[0] == "ok", "same mods -> ok")
        a, n = decide(ref, T - 9999, T, old, None)
        check(a == "queue" and "QSB 1.5.0 vs 1.5.1" in n, f"older QSB -> queue, says the versions: {a} {n}")
        a, n = decide(ref, T - 9999, T, dict(old, busy="1234 OuterWilds.exe"), None)
        check(a == "queue" and "someone is playing" in n, f"a busy Deck is still queued (ow-mods-sync waits for idle): {a} {n}")
        check(decide(ref, T - 9999, T, None, old)[0] == "queue", "offline Deck last seen out of date -> queue (job waits)")
        check(decide(ref, T - 9999, T, None, None)[0] == "none", "a Deck never reached -> nothing queued")
        check(decide(ref, T - 9999, T, p0, None)[0] == "none", "Deck without Outer Wilds -> nothing (Steam Frame / samuel-deck)")
        check(decide(ref, T - 9999, T, dict(old, build="1"), None)[0] == "blocked-build", "other game build -> blocked, no copy")
        check(decide(ref, T - 60, T, old, None)[0] == "wait-settle", "reference changed a minute ago -> wait")
        check(decide(None, T, T, old, None)[0] == "no-ref", "no reference -> nothing")
        check(decide(ref, T - 9999, T, dict(ref, mgr=""), None)[0] == "queue", "Mod Manager missing -> queue")

        # 3. passes: a Deck in step, then the Steam Machine's mods change -> queued only after SETTLE_S
        pend = f"{tmp}/pending"; os.makedirs(pend)
        st, q = {"machines": {}}, []
        cur = {"ref": ref}
        decks_now = {"a-deck": dict(ref), "b-deck": None, "c-deck": p0}
        queuer = lambda d: (q.append(d), open(job_path(d, pend), "w").close(), True)[-1]
        r = run_pass(list(decks_now), st, T, lambda: cur["ref"], lambda d: decks_now[d], queuer, pend)
        check(r["a-deck"][0] == "ok" and q == [], f"pass 1: in step, nothing queued: {r} {q}")
        new = dict(ref, mods=[f"{QSB} 1.5.2 true", "xen.QSBSkins 0.2.2 false"], qsb="1.5.2")
        cur["ref"] = new
        decks_now["a-deck"] = None   # gone offline
        r = run_pass(list(decks_now), st, T + 120, lambda: cur["ref"], lambda d: decks_now[d], queuer, pend)
        check(r["a-deck"][0] == "wait-settle" and q == [], f"pass 2: reference just changed -> wait: {r} {q}")
        r = run_pass(list(decks_now), st, T + 120 + SETTLE_S, lambda: cur["ref"], lambda d: decks_now[d], queuer, pend)
        check(q == ["a-deck"], f"pass 3: offline Deck last seen with QSB 1.5.1 is queued once the reference settled: {q}")
        r = run_pass(list(decks_now), st, T + 240 + SETTLE_S, lambda: cur["ref"], lambda d: decks_now[d], queuer, pend)
        check(q == ["a-deck"], f"pass 4: an existing job is not queued twice: {q}")
        dl = debt_lines(st, T + 240 + SETTLE_S, pend)
        check(any(l.startswith("ow-qsb|QSB version mismatch: a-deck has 1.5.1, the Steam Machine 1.5.2") and "queued" in l for l in dl),
              f"debt: QSB mismatch line names both versions + the queued job: {dl}")
        check(all(l.count("|") == 2 for l in dl), f"debt lines are kind|what|fix: {dl}")
        check(not any("c-deck" in l or "b-deck" in l for l in dl), f"no debt for Decks without the game / never seen: {dl}")
        decks_now["a-deck"] = dict(new)   # synced
        os.remove(job_path("a-deck", pend))
        r = run_pass(list(decks_now), st, T + 360 + SETTLE_S, lambda: cur["ref"], lambda d: decks_now[d], queuer, pend)
        check(r["a-deck"][0] == "ok" and debt_lines(st, T + 360 + SETTLE_S, pend) == [], f"after the sync: ok, no debt: {r}")
        decks_now["a-deck"] = dict(new, build="1")
        run_pass(list(decks_now), st, T + 480 + SETTLE_S, lambda: cur["ref"], lambda d: decks_now[d], queuer, pend)
        dl = debt_lines(st, T + 480 + SETTLE_S, pend)
        check(any("game build differs" in l for l in dl) and q == ["a-deck"], f"game build mismatch -> debt, no job: {dl} {q}")
        check(any("has not run" in l for l in debt_lines(st, T + 480 + SETTLE_S + STALE_S + 1, pend)), "stale check -> debt")

        # 4. ow-mods-sync: executable, --queue writes the catch-up job, busy gate before any copy
        check(os.access(SYNC, os.X_OK), f"{SYNC} is not executable (catch-up jobs `exec` it)")
        inst = f"{HOME}/.local/bin/ow-mods-sync"
        check(not os.path.exists(inst) or os.access(inst, os.X_OK), f"{inst} is not executable: queued jobs fail with 'Permission denied'")
        r = subprocess.run(["bash", SYNC, "fake-deck", "--server-ip", "123", "--queue"], capture_output=True, text=True, env=env, timeout=30)
        jf = f"{h}/.cache/duo-pending-cmds/fake-deck-ow-mods.sh"
        jt = open(jf).read() if os.path.exists(jf) else ""
        check(r.returncode == 0 and "catch-up-timeout: 1800" in jt and "fake-deck --server-ip 123" in jt and "--queue" not in jt,
              f"ow-mods-sync --queue job: rc={r.returncode} {r.stderr.strip()[-200:]} job={jt!r}")
        src = open(SYNC).read()
        i_busy, i_copy = src.find("deck_busy | head -1"), src.find("rsync_retry -a")
        check(0 < i_busy < i_copy, "ow-mods-sync must ask deck_busy before its first rsync (never sync mid-game)")
        check("$(deck_game)" not in src, "ow-mods-sync must use deck_busy, not deck_game")
    except Exception as e:  # a crash is a failure, not a pass
        fails.append(f"self-test crashed: {type(e).__name__}: {e}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    for f in fails:
        print("FAIL", f)
    print("ow-mods-check self-test:", "PASS" if not fails else f"{len(fails)} FAILED")
    return 0 if not fails else 1


def main(argv):
    now = time.time()
    if "--self-test" in argv:
        return self_test()
    st = load_state()
    if "--debt" in argv:
        for l in debt_lines(st, now):
            print(l)
        return 0
    if "--status" in argv:
        status(st, now)
        return 0
    if "--if-due" in argv:
        mins = float(argv[argv.index("--if-due") + 1])
        if now - st.get("last_run", 0) < mins * 60:
            return 0
    run_pass(decks_list(), st, now, probe_local, probe_deck, queue_sync)
    save_state(st)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
