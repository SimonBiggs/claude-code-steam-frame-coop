// dev.ts: Claude's dev-loop helpers, preloaded in brepl as `dev` (Simon, 2026-10-24: "pull in a bunch of
// deck-busy-exempt: changes Decks only through duo-deploy-deck / game-deploy-deck, which ask deck_busy first
// dev loop tooling into your brepl"). Everything returns data (or image paths, which the brepl MCP tool
// shows as pictures). dev.help() lists it all.
import { $ } from "bun";
import { mkdir, readdir, readFile, stat, writeFile } from "node:fs/promises";
import { join } from "node:path";
// Fresh copy on every dev (re)load: brepl cache-busts only top-level modules, so a static import kept the OLD
// multibot after it changed (2026-10-31: "Export named 'engineErrors' not found").
const { runGroup, verdict, engineErrors } = await import(`./multibot.ts?t=${Date.now()}`);  // installed next to this file (TOOL_COPIES)

const HOME = process.env.HOME!;
const GP = join(HOME, "GodotProjects");
const LIVE = join(GP, "duo-arena");
const STAGE = join(GP, ".duo-arena-stage");
const BIN = join(HOME, ".local/bin");
const DEPLOYED = ["core", "games", "arcade", "tests"];  // what duo-deploy copies stage -> live
// root files + docs/ staging keeps in step with live (dev.land copies them; dev.debt "stage-root" checks). 2026-11-20: staging's launch.sh still pinned DUO_JOIN=frame, docs a month old.
const STAGE_ROOT_FILES = ["launch.sh", "launch-vr.sh", "openxr_action_map.tres", "README.md", ".gitignore", ".gitattributes"];
const TOOL_COPIES: Record<string, string> = {  // installed file -> repo copy (keep in sync)
  [join(BIN, "gdev")]: "tools/gdev", [join(HOME, ".local/share/gdev/bridge.gd")]: "tools/gdev-bridge.gd",
  [join(HOME, ".local/share/gdev/control.gd")]: "tools/control.gd",
  [join(HOME, ".local/share/gdev/gdev_main.gd")]: "addons/gdev/gdev_main.gd", [join(HOME, ".local/share/gdev/caption.gd")]: "tools/caption.gd", [join(HOME, ".local/share/gdev/godot.ts")]: "tools/godot.ts",
  [join(BIN, "brepl")]: "tools/brepl", [join(BIN, "duo-deploy")]: "tools/duo-deploy", [join(BIN, "merge-game")]: "tools/merge-game",
  [join(BIN, "voice-bridge")]: "tools/voice-bridge", [join(BIN, "claude-watchdog")]: "tools/claude-watchdog",
  [join(HOME, ".local/share/gdev/recsheet.py")]: "tools/recsheet.py", [join(HOME, ".local/share/brepl/dev.ts")]: "tools/brepl-dev.ts",
  [join(HOME, ".local/share/brepl/mcp.ts")]: "tools/brepl-mcp.ts", [join(HOME, ".local/share/brepl/multibot.ts")]: "tools/multibot.ts", [join(HOME, ".local/share/brepl/alerts.ts")]: "tools/brepl-alerts.ts",
  [join(HOME, ".local/share/brepl/peers.ts")]: "tools/brepl-peers.ts", [join(HOME, ".local/share/brepl/channel-watch.ts")]: "tools/brepl-channel-watch.ts", [join(BIN, "brepl-tunnel")]: "tools/brepl-tunnel",
  [join(HOME, ".config/systemd/user/brepl-tunnel@.service")]: "tools/systemd/brepl-tunnel@.service",
  [join(BIN, "test-throttle")]: "tools/test-throttle", [join(BIN, "duo-nightly-tests")]: "tools/duo-nightly-tests",
  [join(HOME, ".config/systemd/user/duo-nightly-tests.service")]: "tools/systemd/duo-nightly-tests.service", [join(HOME, ".config/systemd/user/duo-nightly-tests.timer")]: "tools/systemd/duo-nightly-tests.timer", [join(BIN, "duo-deploy-deck")]: "tools/duo-deploy-deck",
  [join(HOME, "GodotProjects/duo-arena-deck-build/run.sh")]: "tools/deck-run.sh", [join(HOME, "GodotProjects/duo-arena-deck-build/claude-rc.sh")]: "tools/deck/claude-rc.sh",
  [join(HOME, ".config/systemd/user/brepl.service")]: "tools/systemd/brepl.service", [join(BIN, "frame-at")]: "tools/frame-at", [join(BIN, "session-env")]: "tools/session-env", [join(HOME, "GodotProjects/duo-arena-deck-build/session-env")]: "tools/session-env", [join(BIN, "duo-deploy-frame")]: "tools/duo-deploy-frame",
};

/** Run a shell command: {code, out} (stdout+stderr, trimmed). Never throws, except inside a brepl job the reaper has
 *  timed out (brepl core: jobCheck), so a `while (true) { await dev.sh(...) }` loop ends there. */
export async function sh(cmd: string, cwd = HOME) {
  (globalThis as any).jobCheck?.();
  const { safeCwd } = await import(`${HOME}/.local/share/gdev/godot.ts`);
  const r = await $`bash -c ${cmd}`.cwd(safeCwd(cwd)).nothrow().quiet();  // a deleted cwd (removed worktree) falls back to HOME
  return { code: r.exitCode, out: (r.stdout.toString() + r.stderr.toString()).trim() };
}
const lastPath = async (out: string) => {
  for (const l of out.split("\n").map(l => l.trim()).reverse()) if (/\.(jpe?g|png)$/i.test(l) && (await Bun.file(l).exists())) return l;
};

// --- Bot tests (headless, in the staging copy, at low priority) ------------------------------------

/** Bots whose runs may end without a BOT RESULT line (multibot verdict allowNoResult). Every other bot run, local, host
 *  or joining, FAILs without one: a run without a verdict tests nothing (2026-11-11: penalty_shootout's networked runs
 *  "passed" that way; tests/bot_end.gd now gives every bot one). Keep this short, with a reason for each. */
export const NET_NO_RESULT_OK: Record<string, string> = {
};

export const bots = {
  /** Game ids that have a bot test. */
  async list(): Promise<string[]> {
    return (await readdir(join(STAGE, "tests"))).filter(f => f.endsWith("_bot.tscn")).map(f => f.replace(/_bot\.tscn$/, "")).sort();
  },
  /** Run one bot test. net: also run it as ONE shared game: a host + `joiners` (default 1, up to 6) joining machines,
   *  each its own process (tools/multibot.ts). Returns pass/fail, failed checks, errors, per machine. */
  async run(id: string, o: { net?: boolean; joiners?: number; seconds?: number; project?: string } = {}) {
    const t0 = Date.now();
    const proj = o.project ?? STAGE;  // staging by default; a worktree path tests a branch before it lands
    const scene = `res://tests/${id}_bot.tscn`;
    const one = async (env: Record<string, string>, extra = "") => {
      const r = await $`nice -n 19 timeout ${o.seconds ?? 150} godot-test --headless --path ${proj} ${{ raw: extra }} ${scene}`.env({ ...process.env, ...env }).nothrow().quiet();
      return { out: r.stdout.toString() + r.stderr.toString(), code: r.exitCode };
    };
    // Pass (docs/GAME_DEV_GUIDE.md "Testing"): multibot.verdict, the one shared rule.
    const allowNoResult = NET_NO_RESULT_OK[id];
    const parse = ({ out, code }: { out: string; code: number }, mode: string) => ({ mode, ...verdict(out, code, { allowNoResult }) });
    // A bot that changes game files names its own multibot --copies run in its header ("##   tools/multibot.ts --copies
    // ..."): run exactly that, never a plain run that fails by design (2026-11-26: dev.land(..., ["safe_apply"]) FAILed
    // "this bot changes game files" although the branch was fine).
    const header = await Bun.file(join(proj, "tests", id + "_bot.gd")).text().catch(() => "");
    const own = header.match(/^##\s+tools\/multibot\.ts (--copies[^\n]*res:\/\/tests\/\S+_bot\.tscn)\s*$/m);
    if (own) {
      const r = await $`${process.execPath} tools/multibot.ts ${{ raw: own[1] }} --json`.cwd(proj).env({ ...process.env }).nothrow().quiet();
      const out = r.stdout.toString() + r.stderr.toString();
      let j: any = null;
      try { j = JSON.parse(r.stdout.toString().trim().split("\n").filter(l => l.startsWith("{")).pop() ?? ""); } catch {}
      const runs = j ? j.machines.map((m: any) => ({ mode: `copies:${m.machine}`, ...m })) : [{ mode: "copies", pass: false, result: `multibot --copies gave no JSON (exit ${r.exitCode}): ${out.slice(-300)}`, failed: [], errors: [] }];
      if (j) for (const [k, a] of Object.entries(j.agree ?? {}) as [string, any][]) if (!a.ok) runs.push({ mode: `agree ${k}`, pass: false, result: a.values.join(" / "), failed: [], errors: [] });
      return { id, pass: !!j?.pass && runs.every((x: any) => x.pass), secs: Math.round((Date.now() - t0) / 1000), runs };
    }
    const runs: any[] = [parse(await one({}, "--fixed-fps 60 --quit-after 3600"), "local")];
    if (o.net) {
      const g = await runGroup({ scene, project: proj, joiners: o.joiners ?? 1, seconds: o.seconds ?? 180, quiet: true, allowNoResult });
      runs.push(...g.machines.map(m => ({ mode: m.machine, ...m })));
      for (const [k, a] of Object.entries(g.agree)) if (!a.ok) runs.push({ mode: `agree ${k}`, pass: false, result: a.values.join(" / "), failed: [], errors: [] });
    }
    return { id, pass: runs.every(r => r.pass), secs: Math.round((Date.now() - t0) / 1000), runs };
  },
  /** Run many (default all) bot tests, `concurrency` at a time. Returns {pass, fail: [...details], table}. */
  async all(o: { only?: string[]; net?: boolean; concurrency?: number } = {}) {
    // Bots that change game files refuse plain runs ("run it with tools/multibot.ts --copies" / tools/hot-everything-test):
    // they have their own runners, so a sweep skips them instead of reporting two FAILs every time.
    const own = new Set<string>();
    // (So do bots that are one half of a tools/ runner: "## Own runner: tools/<name>" in their header, e.g. lan_update
    // and telemetry_push, which FAIL on purpose without their runner's receiver / update server, 2026-11-11.)
    if (!o.only) for (const id of await bots.list()) if (/this bot changes game files|^## Own runner: /m.test(await Bun.file(join(STAGE, "tests", id + "_bot.gd")).text().catch(() => ""))) own.add(id);
    const ids = (o.only ?? (await bots.list())).filter(id => !own.has(id));
    const results: any[] = [];
    let next = 0;
    await Promise.all(Array.from({ length: o.concurrency ?? 3 }, async () => {
      while (next < ids.length) results.push(await bots.run(ids[next++], { net: o.net }));
    }));
    results.sort((a, b) => a.id.localeCompare(b.id));
    return {
      pass: results.filter(r => r.pass).map(r => r.id),
      fail: results.filter(r => !r.pass),
      ownRunner: [...own],
      table: results.map(r => `${r.pass ? "ok  " : "FAIL"} ${r.id.padEnd(20)} ${r.secs}s`).join("\n"),
    };
  },
};

// --- Staging copy <-> live game ----------------------------------------------------------------

export const stage = {
  /** Files that differ between staging and live (deployed folders), split by which side is newer. */
  async diff() {
    const r = await sh(`for d in ${DEPLOYED.join(" ")}; do diff -rq --exclude='*.uid' ${STAGE}/$d ${LIVE}/$d; done; cmp -s ${STAGE}/arcade.tscn ${LIVE}/arcade.tscn || echo "Files ${STAGE}/arcade.tscn and ${LIVE}/arcade.tscn differ"`);
    const liveNewer: string[] = [], stageNewer: string[] = [], onlyLive: string[] = [], onlyStage: string[] = [];
    for (const l of r.out.split("\n").filter(Boolean)) {
      let m = l.match(/^Files (\S+) and (\S+) differ/);
      if (m) { ((await stat(m[2])).mtimeMs > (await stat(m[1])).mtimeMs ? liveNewer : stageNewer).push(m[1].slice(STAGE.length + 1)); continue; }
      m = l.match(/^Only in (\S+): (.*)/);
      if (m) (m[1].startsWith(STAGE) ? onlyStage : onlyLive).push(join(m[1], m[2]).replace(/^.*?(duo-arena-stage|duo-arena)\//, ""));
    }
    return { inSync: !liveNewer.length && !stageNewer.length && !onlyLive.length && !onlyStage.length, liveNewer, stageNewer, onlyLive, onlyStage };
  },
  /** Copy live -> staging (after merging agent work into live). */
  async pull() {
    return sh(DEPLOYED.map(d => `rsync -a --exclude '*.uid' ${LIVE}/${d}/ ${STAGE}/${d}/`).join(" && "));
  },
  /** duo-deploy: staging -> live + Frame, commit, push. */
  deploy(message: string) { return sh(`duo-deploy ${JSON.stringify(message)}`); },
};

// --- The game running on the TV (gdev) ---------------------------------------------------------------

export const live = {
  status: () => sh("gdev status"),
  start: (project = "duo-arena") => sh(`gdev start ${join(GP, project)}`),
  stop: () => sh("gdev stop"),
  restart: (hard = false) => sh(`gdev restart${hard ? " --hard" : ""}`),
  log: async (n = 40, errorsOnly = false) => (await sh(`gdev log -n ${n}${errorsOnly ? " -e" : ""}`)).out,
  /** Screenshot of the running game: image path. */
  shot: async () => (await lastPath((await sh("gdev shot")).out)) ?? (await sh("gdev shot")).out,
  /** Frames + change maps around TIME (HH:MM:SS or -30s). */
  at: async (time: string, o: { span?: number; count?: number } = {}) => {
    const r = await sh(`gdev at ${time}${o.span ? ` --span ${o.span}` : ""}${o.count ? ` --count ${o.count}` : ""}`);
    return (await lastPath(r.out)) ?? r.out;
  },
};

// --- Whole TV screen, Steam Frame, room ----------------------------------------------------------------

/** A recorder command's image path, or THROW with its message: never hand back an old sheet or an error string that
 *  reads like a result (2026-12-14: screen-rec was dead for 7 weeks and screen.at kept showing 10-28 frames). */
const recorderPath = async (what: string, r: { code: number; out: string }) => {
  const p = r.code === 0 ? await lastPath(r.out) : undefined;
  if (!p) throw new Error(`${what} failed: ${r.out.split("\n").filter(Boolean).pop() ?? `exit ${r.code}`}`);
  return p;
};
export const screen = {
  /** Contact sheet of the TV screen ending at TIME (HH:MM:SS or -10s). Throws when the record is stale (screen-rec
   *  dead, or paused in Gaming Mode: use dev.screen.shot() there). */
  at: async (time: string, n = 6) => recorderPath("screen.at", await sh(`screen-rec at ${time} ${n}`)),
  range: async (from: string, to: string, every = "") => recorderPath("screen.range", await sh(`screen-rec range ${from} ${to} ${every}`)),
  /** ONE screenshot of the TV right now (tv-shot; works in both modes). Never call it in a loop. */
  shot: async (out = `${HOME}/.cache/screen-rec/shot.png`) => recorderPath("screen.shot", await sh(`tv-shot ${out}`)),
  /** Recorder health: "screen-rec ok: ..." or the problems. */
  status: async () => (await sh("screen-rec status")).out,
};
export const frame = {
  /** What the Steam Frame headset showed around TIME. */
  at: async (time: string, o: { before?: number; after?: number; count?: number } = {}) => {
    const r = await sh(`frame-at ${time}${o.before ? ` --before ${o.before}` : ""}${o.after ? ` --after ${o.after}` : ""}${o.count ? ` --count ${o.count}` : ""}`);
    return recorderPath("frame.at", r);  // throws with frame-at's reason (no frames then / Frame offline)
  },
  online: async () => (await sh("ssh -o ConnectTimeout=3 -o BatchMode=yes -i ~/.config/steamos-devkit/devkit_rsa steamos@frame true")).code === 0,
};

const VOICE_LOG = join(LIVE, ".dev/voice.log");
export const voice = {
  /** Last n transcript lines. */
  tail: async (n = 20) => (await readFile(VOICE_LOG, "utf8")).trimEnd().split("\n").slice(-n),
  /** Transcript lines since HH:MM[:SS] today. */
  since: async (time: string) => (await readFile(VOICE_LOG, "utf8")).split("\n").filter(l => (l.match(/^\[(\d\d:\d\d:\d\d)\]/)?.[1] ?? "") >= time.padEnd(8, ":00").slice(0, 8)),
  /** Speak on the TV (text only unless audio). */
  say: (text: string, audio = false) => sh(`${audio ? "CLAUDE_SAY_AUDIO=1 " : ""}claude-say ${JSON.stringify(text)}`),
  /** Is a mic plugged in and is the bridge transcribing? */
  health: async () => ({
    mic: !!(await sh("arecord -l | grep -q card && echo y")).out,
    bridge: (await sh("systemctl --user is-active voice-bridge")).out,
    lastLine: (await voice.tail(1))[0],
  }),
};

// --- Usage pacing, backlog, history -----------------------------------------------------------------

/** claude-pace as data: used %, ideal %, recommended agents. */
export async function pace() {
  const out = (await sh("claude-pace")).out;
  const win = (name: string) => {
    const m = out.match(new RegExp(`${name}: (\\d+)% used, (\\d+) min to reset, ideal now (\\d+)%`));
    return m ? { used: +m[1], minToReset: +m[2], ideal: +m[3] } : null;
  };
  return { fiveHour: win("5-hour"), weekly: win("weekly"), agents: +(out.match(/RECOMMENDED AGENTS: (\d+)/)?.[1] ?? 0), raw: out };
}

const BACKLOG = join(GP, ".backlog.md");
export const backlog = {
  open: async () => (await readFile(BACKLOG, "utf8")).split("\n").filter(l => l.startsWith("- [ ]")).map((l, i) => `${i + 1}. ${l.slice(6)}`),
  /** Tick the first open item containing `match`, with a note. */
  async done(match: string, note = "") {
    const s = await readFile(BACKLOG, "utf8");
    const i = s.split("\n").findIndex(l => l.startsWith("- [ ]") && l.includes(match));
    if (i < 0) throw new Error(`no open item contains "${match}"`);
    const lines = s.split("\n");
    lines[i] = lines[i].replace("- [ ]", `- [x]${note ? ` (${new Date().toISOString().slice(0, 10)}: ${note})` : ""}`);
    await writeFile(BACKLOG, lines.join("\n"));
    return lines[i].slice(0, 160);
  },
  async add(text: string) { await writeFile(BACKLOG, (await readFile(BACKLOG, "utf8")).trimEnd() + `\n- [ ] ${text}\n`); return (await backlog.open()).length; },
};

/** Full-text search over every past Claude session on this machine. */
export const history = async (query: string, n = 10) => (await sh(`claude-history search ${JSON.stringify(query)} -n ${n}`)).out;

// --- Tech-debt scan (Simon's rule: fix debt the moment it's found) -----------------------------------

// --- Real play from every machine (core/telemetry_push.gd -> tools/duo-telemetry-recv) --------------------------
const TELEMETRY_STORE = join(HOME, ".cache/duo-arena/telemetry");

/** Every machine's real RUN lines, as the Steam Machine received them: [{device, recv, ...run}] (test lines never
 *  arrive; "push_test" is the receiver's own test game and is left out). */
export async function playRuns(o: { since?: string; game?: string; standalone?: boolean } = {}) {
  const out: any[] = [];
  for (const f of await readdir(TELEMETRY_STORE).catch(() => [] as string[])) {
    if (!f.endsWith(".jsonl")) continue;
    for (const l of (await readFile(join(TELEMETRY_STORE, f), "utf8").catch(() => "")).split("\n")) {
      if (!l) continue;
      try {
        const e = JSON.parse(l), r = e.run || {};
        if (r.game === "push_test" || (o.game && r.game !== o.game) || (o.since && String(r.date) < o.since)) continue;
        if (!!r.standalone !== !!o.standalone) continue;  // standalone games' PlayReport lines only with {standalone: true}
        out.push({ device: e.device, recv: e.recv, ...r });
      } catch {}
    }
  }
  return out.sort((a, b) => (a.t || 0) - (b.t || 0));
}

/** How the family really played (all machines): per device (runs, last run, lines the device had to drop), per game
 *  (runs, devices, how rounds ended, minutes played) and the newest runs. dev.playstats({since: "2026-11-01", game}). */
export async function playstats(o: { since?: string; game?: string; recent?: number } = {}) {
  const runs = await playRuns(o);
  const devices: Record<string, any> = {};
  for (const f of await readdir(TELEMETRY_STORE).catch(() => [] as string[])) {
    if (!f.endsWith(".meta.json")) continue;
    const m = JSON.parse(await readFile(join(TELEMETRY_STORE, f), "utf8").catch(() => "{}"));
    const iso = (t: number) => t ? new Date(t * 1000).toISOString().slice(0, 16) : "never";
    devices[f.slice(0, -10)] = { runs: 0, last_run: "", last_seen: iso(m.last_seen), last_checkin: iso(m.last_checkin), build: m.build || "?", dropped: m.dropped || 0 };
  }
  const games: Record<string, any> = {};
  for (const r of runs) {
    const dv = (devices[r.device] ??= { runs: 0, last_run: "", last_seen: "?", dropped: 0 });
    dv.runs++; dv.last_run = String(r.date || "").slice(0, 16);
    const g = (games[r.game] ??= { runs: 0, devices: {} as Record<string, number>, ends: {} as Record<string, number>, minutes: 0, last: "" });
    g.runs++; g.devices[r.device] = (g.devices[r.device] || 0) + 1;
    if (r.end) g.ends[r.end] = (g.ends[r.end] || 0) + 1;
    // per-line secs only; "seconds" is some games' round BUDGET (Paper Planes 100 s for a 37 s flight) and quit lines
    // repeat the whole time: real sittings + minutes come from play-record (sittings, below), 2026-11-25
    g.minutes += (Number(r.secs ?? r.played_s ?? 0) || 0) / 60;
    g.last = String(r.date || "").slice(0, 16);
  }
  for (const g of Object.values(games)) g.minutes = Math.round(g.minutes);
  // A RUN line is a round / maze / wave, not a go at the game: play-record counts sittings (consecutive rounds, gaps <= 5 min)
  const prs = JSON.parse(await readFile(join(HOME, "GodotProjects/play-record/data/summary.json"), "utf8").catch(() => "{}"));
  for (const [id, g] of Object.entries<any>(games)) { const a = prs.arcade?.[id]; if (a) { g.sittings = a.sittings; g.sitting_minutes = a.mins; } }
  const byRuns = Object.fromEntries(Object.entries(games).sort((a: any, b: any) => b[1].runs - a[1].runs));
  return { store: TELEMETRY_STORE, total: runs.length, devices, games: byRuns,
    recent: runs.slice(-(o.recent ?? 10)).map(r => `${String(r.date).slice(0, 16)} ${r.device} ${r.game} ${r.mode ?? ""} ${r.end ?? ""}`) };
}

/** Who plays what (~/GodotProjects/play-record, refreshed every 15 min by duo-catch-up): MEASURED play first (last 30
 *  days, all machines + our games: Steam sessions, arcade sittings, standalone reports), then per person + the TV, the
 *  arcade's estimated vs measured hours. `chatter` = voice-log lines about games: talk, NOT play evidence, and only
 *  lines with evidence (title said, or that game running in earshot) are counted; keyword-only lines (2026-11-26:
 *  "snake", Babe's "sheepdog", Valve's "portal") are not. dev.favourites({full: true}) = the whole favourites.md. */
export async function favourites(o: { full?: boolean } = {}) {
  const dir = join(HOME, "GodotProjects/play-record");
  if (o.full) return await readFile(join(dir, "favourites.md"), "utf8").catch(() => "no favourites.md yet: run play-record collect");
  const s = JSON.parse(await readFile(join(dir, "data/summary.json"), "utf8").catch(() => "{}"));
  const fm = (m: number) => m >= 60 ? `${Math.floor(m / 60)}h${String(Math.round(m % 60)).padStart(2, "0")}` : `${Math.round(m)}m`;
  const list = (xs: any[]) => (xs || []).map(([g, m]: any) => `${g} ${fm(m)}`).join(", ") || "-";
  const people: Record<string, any> = {};
  for (const [p, v] of Object.entries<any>(s.people || {}))
    people[p] = { week: list(v.top7), month: list(v.top30), comeback: (v.comeback || []).map(([g, n]: any) => `${g} (${n} days)`).join(", ") || "-", steam_2wks: list(v.steam_2wks) };
  const arcade: Record<string, string> = {};
  for (const d of Object.values<any>(s.arcade_depth || {}))
    arcade[d.title] = `est ${d.estimate[0]}-${d.estimate[1]} h, projected ${d.projection ? d.projection.toFixed(1) + " h" : "-"}: ${d.verdict}`;
  const m30 = s.measured_30d || {};
  return { updated: s.updated ? new Date(s.updated * 1000).toISOString().slice(0, 16) : "never", report: join(dir, "favourites.md"),
    measured_30d: { all_machines: list(m30.all), our_games: list(m30.ours) }, people, arcade,
    chatter: { note: s.voice_note || "voice-log talk, not play evidence", confirmed: s.voice || {}, unconfirmed_not_counted: s.voice_unconfirmed ?? 0 } };
}

/** Everything that needs tidying: unmerged finished branches, stale worktrees, uncommitted work, staging drift,
 *  tool copies out of sync, broken services. Returns {clean, issues: [{kind, what, fix}]}. */
/** Worktrees that live for good (merged branch or not): wt-merge is the deploy steward's permanent merge worktree
 *  (branch merge-arcade, fast-forwarded to main after every landing), so it must never be flagged as stale. */
const PERMANENT_WORKTREES = new Set([join(GP, "wt-merge")]);

const SYNC_CALL = /\b(spawnSync|execSync|execFileSync|readFileSync|writeFileSync|appendFileSync|readdirSync|statSync|lstatSync|existsSync|mkdirSync|unlinkSync|rmSync|copyFileSync|renameSync|openSync|readSync|writeSync|closeSync|accessSync|realpathSync|scanSync|gzipSync|gunzipSync)\b\s*[(:,}]/;  // sync-ok: the pattern itself
/** Lines in brepl's server-side code (core, modules, gdev/godot.ts) that call a *Sync function without "sync-ok". */
export async function syncCallsInBrepl(): Promise<string[]> {
  const dir = join(HOME, ".local/share/brepl");
  const files = [join(BIN, "brepl"), join(HOME, ".local/share/gdev/godot.ts"),
    ...(await readdir(dir).catch(() => [] as string[])).filter(f => f.endsWith(".ts") && !/\.(check|chk)/.test(f)).map(f => join(dir, f))];
  const out: string[] = [];
  for (const f of files) {
    const lines = (await readFile(f, "utf8").catch(() => "")).split("\n");
    lines.forEach((l, i) => { if (SYNC_CALL.test(l) && !/sync-ok/.test(l) && !/^\s*(\/\/|\*)/.test(l)) out.push(`${f.replace(HOME, "~")}:${i + 1}: ${l.trim().slice(0, 120)}`); });
  }
  return out;
}

// In-place installs (2026-12-02, two ants): a plain `cp` over ~/.local/bin/duo-catch-up while it ran made the running
// bash (which reads its script as it goes) carry on in the middle of the new text. Every install of an executable /
// script / module must copy beside it and rename (cp X D.new && mv -f D.new D; os.replace; rename()), or use rsync
// (atomic per file) without --inplace and without plain --partial (an interrupted copy is renamed over the real
// file: use --partial-dir). `install` is fine too (it unlinks first). A line that really is safe says "atomic-ok: why".
// Targets: the install dirs, run.sh launchers, BepInEx, and installers' own dest/dst variables (installTools's
// `cp ${JSON.stringify(src)} ${JSON.stringify(dest)}` was the original bug).
const INPLACE_TARGET = /(\.local\/(bin|share\/(brepl|gdev))\/|\$\{?BIN\}?\/|\/run\.sh$|BepInEx\/|^\$\{?(JSON\.stringify\()?(dest|dst)\)?\}?$)/;
const INPLACE_TEMP = /\.(new|tmp|installing|building|flnew|flold)$|mktemp|^\/tmp\//;
/** Why this source line installs in place, or null. */
export function inPlaceInstallLine(line: string): string | null {
  const l = line.trim();
  if (!l || /^(#|\/\/|\*)/.test(l) || /atomic-ok/.test(l)) return null;
  if (/--inplace\b/.test(l)) return "rsync --inplace overwrites in place";  // atomic-ok: the guard itself
  if (/\brsync\b/.test(l) && /--partial(?![-\w])/.test(l) || /["']--partial["']/.test(l)) return "rsync --partial renames an interrupted copy over the real file (use --partial-dir=.rsync-partial)";  // atomic-ok: the guard itself
  const bad = (d: string) => { d = d.replace(/^["'(]+|["'\\)]+$/g, "").replace(/"/g, ""); return INPLACE_TARGET.test(d) && !INPLACE_TEMP.test(d) ? d : null; };
  for (const m of l.matchAll(/(?<![\w.-])(cp|scp)\s+([^;&|`\n]+)/g)) {   // shell copies: the destination is the last word
    const w = m[2].trim().split(/\s+/); const d = bad(w[w.length - 1]);
    if (w.length >= 2 && d) return `${m[1]} writes ${d} in place`;
  }
  for (const m of l.matchAll(/(?:^|\s)>>?\s*([^\s;|&)<]+)/g)) { const d = bad(m[1]); if (d) return `a redirect writes ${d} in place`; }
  for (const m of l.matchAll(/\b(copyFile|copyfile|copy2?|copy)\(([^()]*(\([^()]*\))?[^()]*)\)/g)) {   // js / python copies: last argument
    const a = m[2].split(","); const d = bad(a[a.length - 1].trim());
    if (a.length >= 2 && d) return `${m[1]}() writes ${d} in place`;
  }
  return null;
}
/** Self-test of inPlaceInstallLine on lines it must and must not flag. */
export function inPlaceInstallSelfTest(): string[] {
  const BAD = [
    'cp tools/x ~/.local/bin/x', 'ssh d \'cp /tmp/a ~/.local/bin/a\'', 'cat foo > ~/.local/bin/foo', 'rsync -a --inplace a b',  // atomic-ok: fixture
    'subprocess.run(["rsync", "-tLz", "--partial", src])', 'await copyFile(src, `${BIN}/gdev`)',  // atomic-ok: fixture
    'shutil.copy2(src, HOME + "/.local/share/brepl/dev.ts")', 'cp "$G/a" "$H/.local/share/gdev/godot.ts" && echo ok',  // atomic-ok: fixture
    'cat > "$G/run.sh" <<RUN', 'printf x > "$G/run.sh"; chmod +x "$G/run.sh"',  // atomic-ok: fixture
    'await sh(`cp --preserve=mode ${JSON.stringify(src)} ${JSON.stringify(dest)}`)', 'cp "$SRC" "$dst"'];  // atomic-ok: fixture (the 2026-12-02 bug)
  const GOOD = ['cp x ~/.local/bin/x.new && mv -f ~/.local/bin/x.new ~/.local/bin/x', 'install -m755 /tmp/a ~/.local/bin/', 'rsync -a x d:.local/bin/x',  // atomic-ok: fixture
    'rsync -t --partial-dir=.rsync-partial a b', 'scp -q ~/.local/bin/a ~/.local/bin/b host:/tmp/', 'cmd 2>/dev/null', '# cp x ~/.local/bin/x',  // atomic-ok: fixture
    'cat > "$G/run.sh.new" <<RUN', 'cp x ~/.local/bin/x  # atomic-ok: test fixture', 'shutil.copyfile(src, tmp)', 'grep -q x ~/.local/bin/duo-catch-up',  // atomic-ok: fixture
    'Games = every ~/Games/<Slug>/run.sh with a .desktop'];  // atomic-ok: fixture
  return [...BAD.filter(l => !inPlaceInstallLine(l)).map(l => `not flagged: ${l}`), ...GOOD.filter(l => inPlaceInstallLine(l)).map(l => `wrongly flagged: ${l} (${inPlaceInstallLine(l)})`)];
}
/** Every in-place install in the tool sources: duo-arena tools/ (and its git hooks), MinecraftKit/bin, WobblyMods/wl,
 *  OuterWildsMods build scripts, CalcGames scripts. "file:line: why". */
export async function inPlaceInstalls(): Promise<string[]> {
  const files = [
    ...(await sh(`git ls-files tools addons/gdev | grep -vE '\\.(gd|uid|png|json|md|html|service|timer|path)$'`, LIVE)).out.split("\n").filter(Boolean).map(f => join(LIVE, f)),
    ...(await sh(`ls -d ${HOME}/MinecraftKit/bin/* ${HOME}/WobblyMods/wl ${HOME}/WobblyMods/*/build.sh ${HOME}/OuterWildsMods/*/*.py ${HOME}/OuterWildsMods/*/*.sh ${HOME}/CalcGames/*.sh ${HOME}/CalcGames/tools/* 2>/dev/null`)).out.split("\n").filter(Boolean),
  ];
  const out: string[] = [];
  for (const f of files) {
    const txt = await readFile(f, "utf8").catch(() => "");
    if (txt.includes("\0")) continue;
    txt.split("\n").forEach((l, i) => { const why = inPlaceInstallLine(l); if (why) out.push(`${f.replace(HOME, "~")}:${i + 1}: ${why}`); });
  }
  return out;
}

/** dev.debt(): one scan at a time. Calls made while a scan runs (the hourly alerts.ts scan + an agent's dev.debt(), or
 *  two agents) share that scan's result: they used to run side by side, and checks that save scratch files or watch
 *  modules tripped over each other (2026-11-30: moduleWatchFailures reported "atomic-rename save #1 did not reload"
 *  because two scans watched ONE scratch module name). Kept on globalThis so a dev.ts reload mid-scan still shares it. */
export async function debt() {
  const g = globalThis as any;
  if (!g.__debtInFlight) g.__debtInFlight = debtScan().finally(() => { g.__debtInFlight = null; });
  return await g.__debtInFlight;
}

async function debtScan() {
  const issues: { kind: string; what: string; fix: string }[] = [];
  // The shared-globals guard (see installGlobalsGuard) must be live: without it agents' generic globals clash again.
  try { (globalThis as any).__breplLint?.("(async () => (WT = 1\n))"); issues.push({ kind: "brepl-guard", what: "brepl's shared-globals guard is not refusing generic globals (WT = ...)", fix: "reload dev.ts (loadModule('dev')) and check installGlobalsGuard()" }); } catch {}
  if (!(globalThis as any).__evalGuard) issues.push({ kind: "brepl-guard", what: "brepl's shared-globals guard is not installed", fix: "loadModule('dev')" });
  // Background jobs have a time limit (brepl core reaper, 2026-11-26: an endless polling job ran 3.5 h). An older core
  // without it still runs (core edits need a restart), and any job past 24 h means the reaper isn't working.
  if (typeof (globalThis as any).jobCheck !== "function") issues.push({ kind: "brepl-reaper", what: "the running brepl core has no job reaper (jobs can run forever)", fix: "brepl --restart when no jobs are running (tools/brepl is installed already)" });
  for (const j of ((globalThis as any).jobs?.() ?? []).filter((j: any) => j.status === "running" && j.secs > 24 * 3600)) issues.push({ kind: "brepl-reaper", what: `job #${j.id} ${j.name} has run ${Math.round(j.secs / 3600)} h`, fix: "brepl --restart when nothing else runs; check the reaper in tools/brepl" });
  for (const f of globalsGuardFailures()) issues.push({ kind: "brepl-guard", what: `shared-globals guard test case fails: ${f}`, fix: "fix genericGlobals / declaredNames in dev.ts (tools/brepl-dev.ts) until GLOBALS_GUARD_CASES all pass" });
  // Bun.$ must run bash, not Bun's own shell (which refuses two redirects / case, and silently mis-runs for loops, $?): installShellFix.
  // Saving a brepl module must reload it every time, not just the first (2026-11-29: alerts.ts edits after the first never reloaded).
  for (const f of await moduleWatchFailures()) issues.push({ kind: "brepl-watch", what: f, fix: f.includes("brepl --restart") ? "brepl --restart when no family game is running (tools/brepl is installed already)" : "fix watchModule in tools/brepl (the save-to-reload watcher) until moduleWatchFailures() is empty" });
  for (const f of await shellFixFailures()) issues.push({ kind: "brepl-shell", what: `Bun.$ shell case fails: ${f}`, fix: "fix installShellFix / bashScript in dev.ts (tools/brepl-dev.ts) until SHELL_CASES all pass" });
  // Channel followers must never replay old entries (2026-11-26: `tail -n0 -F channel.jsonl` re-printed the whole
  // file each time brepl's startup trimmed it, flooding the main session with 11-02..11-10 alerts). The cases follow a
  // fake channel through appends, a shrinking rewrite, a rename and a renumber: channel-watch.ts followChannel and
  // family-link follow_channel. Plus: no installed tool may follow the channel with tail again.
  try { const { channelCaseFailures } = await import(`${HOME}/.local/share/brepl/channel-watch.ts?t=${Date.now()}`); for (const f of await channelCaseFailures()) issues.push({ kind: "channel-replay", what: f, fix: "fix followChannel in ~/.local/share/brepl/channel-watch.ts (tools/brepl-channel-watch.ts) until channelCaseFailures() is empty" }); }
  catch (e: any) { issues.push({ kind: "channel-replay", what: `channel-watch cases could not run: ${String(e?.message ?? e).split("\n")[0]}`, fix: "see channelCaseFailures in channel-watch.ts" }); }
  { const r = await sh(`timeout 30 ${BIN}/family-link channel-test 2>&1`); if (r.code !== 0) issues.push({ kind: "channel-replay", what: `family-link channel-test: ${r.out.trim().split("\n").pop()}`, fix: "fix follow_channel in ~/.local/bin/family-link (same rules as channel-watch.ts followChannel)" }); }
  // family-link watch fixes drift by itself (install / Wi-Fi / deck-addr --fix), once per Deck per hour, never mid-game.
  { const r = await sh(`timeout 30 ${BIN}/deck-addr --self-test 2>&1`); if (r.code !== 0) issues.push({ kind: "family-autofix", what: `deck-addr --self-test: ${r.out.trim().split("\n").slice(0, 2).join("; ")}`, fix: "fix the drift rules in ~/.local/bin/deck-addr (tools/deck-addr)" }); }
  { const r = await sh(`timeout 30 ${BIN}/family-link autofix-test 2>&1`); if (r.code !== 0) issues.push({ kind: "family-autofix", what: `family-link autofix-test: ${r.out.trim().split("\n").pop()}`, fix: "fix AutoFix / drifts / GAME_CHECK in ~/.local/bin/family-link (tools/family-link)" }); }
  // which Decks a deploy reaches (deck-targets): naming some Decks must queue the rest (2026-11-30, Sheepdog Scramble)
  // Never mid-game (2026-12-01): every tool that copies to / changes a Deck asks deck_busy first (deck-game-check
  // --guard reads the tools), and the deploy tools prove it on fake Decks (busy: nothing copied, job kept; idle: copied).
  { const r = await sh(`timeout 30 ${BIN}/deck-game-check --guard ${LIVE}/tools 2>&1; timeout 60 ${BIN}/game-deploy-deck --selftest 2>&1; timeout 60 ${BIN}/duo-deploy-deck --selftest 2>&1`); const bad = r.out.split("\n").filter((l) => l.startsWith("FAIL")); if (bad.length || (r.out.match(/selftest ok|guard ok/g) ?? []).length < 3) issues.push({ kind: "deck-busy", what: `a Deck-changing tool skips the "is someone playing?" check: ${bad.join("; ") || r.out.trim().split("\n").pop()}`, fix: "ask deck-game-check --busy-on HOST (exit 0 busy -> queue + retry) before copying; read-only tools say '# deck-busy-exempt: why'; install the tools to ~/.local/bin" }); }
  { const r = await sh(`timeout 30 ${BIN}/deck-targets --selftest 2>&1`); if (r.code !== 0) issues.push({ kind: "deck-targets", what: `deck-targets --selftest: ${r.out.trim().split("\n").filter((l) => l.startsWith("FAIL")).join("; ") || r.out.trim().split("\n").pop()}`, fix: "fix ~/.local/bin/deck-targets (tools/deck-targets) or the deploy script it names" }); }
  // Stardew (2026-11-30): rolling save backups of every machine + SMAPI/mod/launch-option health (both run hourly from duo-catch-up).
  { const r = await sh(`timeout 60 ${BIN}/stardew-save-backup --self-test 2>&1`); if (r.code !== 0) issues.push({ kind: "stardew-backup", what: `stardew-save-backup --self-test: ${r.out.trim().split("\n").filter(l => l.startsWith("FAIL")).join("; ") || r.out.trim().split("\n").pop()}`, fix: "fix ~/.local/bin/stardew-save-backup (tools/stardew-save-backup)" }); }
  // RetroArch (2026-11-30): the same rolling backups (save-backup-lib.sh) + blanking warnings (kinds retroarch-backup, retroarch-save).
  { const r = await sh(`timeout 60 ${BIN}/retroarch-save-backup --self-test 2>&1`); if (r.code !== 0) issues.push({ kind: "retroarch-backup", what: `retroarch-save-backup --self-test: ${r.out.trim().split("\n").filter(l => l.startsWith("FAIL")).join("; ") || r.out.trim().split("\n").pop()}`, fix: "fix ~/.local/bin/retroarch-save-backup / save-backup-lib.sh (tools/)" }); }
  // Every other most-played game + our Godot games (2026-11-30): game-save-backup, same lib; kinds game-backup (no entry /
  // save folder unknown / not backed up lately), game-save (blanked save).
  { const r = await sh(`timeout 90 ${BIN}/game-save-backup --self-test 2>&1`); if (r.code !== 0) issues.push({ kind: "game-backup", what: `game-save-backup --self-test: ${r.out.trim().split("\n").filter(l => l.startsWith("FAIL")).join("; ") || r.out.trim().split("\n").pop()}`, fix: "fix ~/.local/bin/game-save-backup / save-backup-lib.sh (tools/)" }); }
  // Game crashes / earlyoom kills / failed launches per machine + background hogs on the Steam Machine (2026-11-30):
  // game-crash-check (hourly from duo-catch-up); kinds game-crash, game-hog; mem-gate keeps the nightly tests off a full machine.
  { const r = await sh(`timeout 60 ${BIN}/game-crash-check --self-test 2>&1; timeout 30 ${BIN}/mem-gate --self-test 2>&1`); if (r.code !== 0 || !/game-crash-check self-test: PASS[\s\S]*mem-gate self-test: PASS/.test(r.out)) issues.push({ kind: "game-crash", what: `game-crash-check / mem-gate self-test: ${r.out.trim().split("\n").filter(l => l.startsWith("FAIL")).join("; ") || r.out.trim().split("\n").pop()}`, fix: "fix ~/.local/bin/game-crash-check(.py) / mem-gate (tools/)" }); }
  // ow-mods-check (every 10 min from duo-catch-up): Outer Wilds QSB version / game build / mod set per machine vs the Steam Machine; kinds ow-qsb, ow-mods.
  { const r = await sh(`timeout 60 ${BIN}/screen-rec --self-test 2>&1`); if (r.code !== 0 || !/screen-rec self-test: PASS/.test(r.out)) issues.push({ kind: "screen-rec", what: `screen-rec self-test: ${r.out.trim().split("\n").filter(l => l.startsWith("FAIL")).join("; ") || r.out.trim().split("\n").pop()}`, fix: "fix stale_reason / problems in ~/.local/bin/screen-rec (tools/screen-rec)" }); }
  { const r = await sh(`timeout 60 ${BIN}/ow-mods-check --self-test 2>&1`); if (r.code !== 0 || !/ow-mods-check self-test: PASS/.test(r.out)) issues.push({ kind: "ow-mods", what: `ow-mods-check self-test: ${r.out.trim().split("\n").filter(l => l.startsWith("FAIL")).join("; ") || r.out.trim().split("\n").pop()}`, fix: "fix tools/ow-mods-check.py / ow-mods-sync, then copy both to ~/.local/bin" }); }
  // TV screen record (2026-12-14, screen-rec --debt): service disabled/dead, shots failing, or frames stale (kind screen-rec).
  // Voice feeds (2026-12-02, voice-health): a feed whose device is online but hears no audio, or writes nothing while the room is loud, or whose main mic died (kind voice-feed).
  for (const l of (await sh(`${BIN}/stardew-save-backup --debt 2>&1; ${BIN}/stardew-smapi-deck --debt 2>&1; ${BIN}/retroarch-save-backup --debt 2>&1; ${BIN}/game-save-backup --debt 2>&1; ${BIN}/game-crash-check --debt 2>&1; ${BIN}/ow-mods-check --debt 2>&1; timeout 60 ${BIN}/voice-health --debt 2>&1; timeout 30 ${BIN}/screen-rec --debt 2>&1`)).out.trim().split("\n").filter(l => l.includes("|"))) { const [kind, what, fix] = l.split("|"); issues.push({ kind, what, fix }); }
  for (const f of await channelTailFollowers()) issues.push({ kind: "channel-replay", what: `${f} follows the brepl channel with tail -F (replays the whole file when brepl rewrites it)`, fix: "use followChannel (channel-watch.ts) / follow_channel (family-link): a seq cursor, never the file position" });
  // g.eval must run every statement (control.gd _eval): `a(); b()` used to run only a() (godot.evalCaseFailures).
  try { const { evalCaseFailures } = (globalThis as any).godot?.evalCaseFailures ? (globalThis as any).godot : await import(`${HOME}/.local/share/gdev/godot.ts?t=${Date.now()}`); for (const f of await evalCaseFailures())issues.push({ kind: "g.eval", what: `g.eval case fails: ${f}`, fix: "fix _eval / _split_statements in ~/.local/share/gdev/control.gd (tools/control.gd) until EVAL_CASES in godot.ts all pass" }); }
  catch (e: any) { issues.push({ kind: "g.eval", what: `g.eval cases could not run: ${String(e?.message ?? e).split("\n")[0]}`, fix: "see evalCaseFailures in godot.ts" }); }
  // A headless godot-test -s run with a SCRIPT ERROR must exit non-zero within seconds, never hang (godot-test's error
  // watch, 2026-11-26), and every test runner must cap every Godot it starts with `timeout` (runnerTimeoutFailures).
  try { const { scriptHangFailures } = (globalThis as any).godot?.scriptHangFailures ? (globalThis as any).godot : await import(`${HOME}/.local/share/gdev/godot.ts?t=${Date.now()}`); for (const f of await scriptHangFailures()) issues.push({ kind: "godot-test-hang", what: `godot-test hang case fails: ${f}`, fix: "fix the SCRIPT ERROR watch in ~/.local/bin/godot-test (tools/godot-test) until HANG_CASES in godot.ts all pass" }); }
  catch (e: any) { issues.push({ kind: "godot-test-hang", what: `godot-test hang cases could not run: ${String(e?.message ?? e).split("\n")[0]}`, fix: "see scriptHangFailures in godot.ts" }); }
  for (const f of await runnerTimeoutFailures()) issues.push({ kind: "runner-no-timeout", what: `Godot started without a timeout: ${f}`, fix: "prefix it with `timeout N` (a stuck Godot must never hold a runner forever)" });
  // Known bug patterns ("never just one ant"): flag every instance in the staging copy, not just the one we saw.
  const PATTERNS: { kind: string; files: string; bad: string; unless?: string; fix: string; dirs?: string }[] = [
    { kind: "pad-A", files: "grab_focus", bad: "grab_focus", unless: "JOY_BUTTON_A|ui_input.gd|UiInput", fix: "should now work by design (UiKit.ensure_pad_ui_actions at startup); check the menu reaches it" },
    { kind: "anchors", files: "set_anchors_preset", bad: "add_child\\([a-z_]+\\)\\n\\s*[a-z_]+\\.set_anchors_preset\\(Control\\.PRESET_(CENTER|RIGHT|BOTTOM)", fix: "use UiKit.pin(control, preset) (core/ui_kit.gd): one helper, offsets always reset" },
    { kind: "set_meta-null", files: "_meta(", bad: "set_meta\\([^\\n]*(,\\s*null\\)|else null\\))|get_meta\\([^)\\n]*,\\s*null\\)", fix: "set_meta(k, null) DELETES the key and get_meta(k, null) has NO default (errors when missing): store false and test with get_meta(k, false) is <Type>" },
    { kind: "dir-list-unchecked", files: "get_(directories|files)_at\\(", bad: "get_(directories|files)_at\\(", unless: "dir_exists_absolute|make_dir_recursive_absolute", fix: "check DirAccess.dir_exists_absolute(path) (or make the folder) before get_directories_at / get_files_at: listing a missing folder logs \"Couldn't open directory\" (2026-10-30: user://test_saves/)" },
    { kind: "test-timing-spike", dirs: "tests", files: "get_ticks_(usec|msec)", bad: "(\\w+) = max[fi]\\(\\1, [^\\n]*(get_ticks_usec|get_ticks_msec|\\bus / 1000)(?![^\\n]*timing-spike-ok)", unless: "^extends RefCounted\\n## Timing in generator tests", fix: "time with TestTime.worst(worst_ms, ms, func() -> Variant: return <the call>) (tests/test_time.gd): one slow call on a busy machine re-runs twice and the fastest counts (Mini Golf's 42 ms failed a landing, 2026-11-11)" },
    // A test that waits on the wall clock passes or fails with the machine's load: a busy machine runs fewer frames and
    // fewer game seconds per real second (arcade_bot's 3 s wait for a 0.4 s game-time start, 2026-11-29, found with the
    // vr_view_check_test flake). Wait in frames or game time; a real-time wait (audio, threads, network) says why.
    { kind: "test-wall-clock-wait", dirs: "tests", files: "get_ticks_(usec|msec)", bad: "(^|\\n)[^#\\n]*\\bwhile\\b[^\\n]*Time\\.get_ticks_(msec|usec)\\(\\)(?![^\\n]*wall-clock-ok)", fix: "wait in frames or game time (add up get_process_delta_time(), or create_timer), not Time.get_ticks_*: a busy machine runs fewer frames and game seconds per real second; a wait that really is real time (sounds, loader threads, HTTP) gets `# wall-clock-ok: why` on the while line" },
    { kind: "test-timing-retry-counted", dirs: "tests", files: "TestTime\\.worst", bad: "TestTime\\.worst\\([^\\n]*\\n[^\\n]*\\+= *\\(?Time\\.get_ticks_(usec|msec)\\(\\) - ", fix: "take the elapsed time into a var BEFORE TestTime.worst and add that to totals: its retries (+ 40 ms gaps) otherwise count in averages (whack_a_mole_deep_test failed the nightly at 14.3 ms 'average', 2026-11-15)" },
    // A budget checked on a get_ticks difference fails whenever the machine is busy for a while (2026-12-02: a landing's
    // busy spell made every ghost_lantern house 2.7x slower on the wall clock, 60 ms against gen_budget's 40). Time it in
    // on-CPU time x the machine's slowness: TestTime.start() / ms_since(), settle(), best_ms() (tests/test_time.gd).
    { kind: "test-timing-wall-budget", dirs: "tests", files: "get_ticks_(usec|msec)", bad: "(\\w+) :?= (?![^\\n]*TestTime\\.)[^\\n]*Time\\.get_ticks_(?:usec|msec)\\(\\) - [^\\n]*\\n(?:[^\\n]*\\n){0,6}?[^\\n#]*(?:_expect\\(|assert_true\\(|if )[^\\n]*\\b\\1 *[<>]=? *[\\d.A-Z_](?![^\\n]*timing-ok)", fix: "time a budget with TestTime.start() + TestTime.ms_since(t) (an average / a loop), TestTime.settle(ms, budget, again) (one call) or TestTime.best_ms(again) (per-frame work), tests/test_time.gd: on-CPU time x the machine's slowness, so a busy spell (landing bots, the nightly) can't fail it; a print-only note gets '# timing-ok: why'" },
    { kind: "raw-look_at", files: "look(ing)?_at\\(", bad: "(^|\\n)[^#\\n]*(\\blooking_at\\(|[^A-Za-z0-9_]look_at\\()", unless: "static func aim\\(dir", fix: "use UiKit.aim(dir) / aim_from(from, at) / look(node, target) (core/ui_kit.gd): raw looking_at / look_at go NaN or error when the direction is vertical (tests/core_math_test.gd fails on any)" },
  ];
  // Slow landing tests (SLOW_TEST_S) not changed since they were slow, and the nightly full sweep's failures / absence.
  const slow = JSON.parse(await readFile(SLOW_FILE, "utf8").catch(() => "{}"));
  for (const [t, v] of Object.entries(slow) as [string, any][]) {
    const m = await stat(join(LIVE, `tests/${t}.gd`)).then(x => x.mtime.toISOString().slice(0, 16), () => "");
    if (m && m <= v.at) issues.push({ kind: "slow-landing-test", what: `${t} took ${v.secs} s in a landing (${v.branch}, ${v.at})`, fix: `give it a quick mode: Seeded.test_count(n) / Seeded.sampled(i) (core/seeded.gd, GEN_QUICK=1 in landings); the nightly full sweep keeps every seed. Then delete its entry in ~/.cache/duo-arena/slow-tests.json` });
  }
  const nl = JSON.parse(await readFile(NIGHTLY, "utf8").catch(() => "null"));
  const nightlyPartial = JSON.parse(await readFile(NIGHTLY.replace("latest.json", "partial.json"), "utf8").catch(() => "null"));
  if (!nl || Date.now() - Date.parse(nl.date) > 36 * 3600e3)
    issues.push({ kind: "nightly-missing", what: nl ? `the last full test sweep was ${nl.date}` : "no full test sweep has run yet", fix: "systemctl --user status duo-nightly-tests.timer; run one: bg('x', () => dev.nightly())" });
  else for (const [t, r] of Object.entries(nl.tests) as [string, any][]) {
    // A later re-run of just that test (dev.nightly([t]) -> partial.json) that passed clears it (2026-11-20).
    const pr = (nightlyPartial && nightlyPartial.date > nl.date) ? nightlyPartial.tests?.[t] : null;
    if (!r.pass && !(pr && pr.pass)) issues.push({ kind: "nightly-fail", what: `${t} failed the full sweep (${nl.date} @${nl.commit}): ${String(r.tail).split("\n").pop()}`, fix: `GEN_QUICK only samples: fix the seed/date in ~/.cache/duo-arena/nightly/logs/${t}.log, then dev.nightly(["${t}"])` });
  }
  // Voice echo (2026-11-11): every TTS player must log to ~/.claude/said.log, or the room/Deck mics feed Claude's own words back.
  for (const f of (await sh(`grep -lIE "say\\.py|piper |\\bespeak\\b" ~/.local/bin/* 2>/dev/null | grep -v '\\.bak' | xargs -r grep -L said.log`, LIVE)).out.split("\n").filter(Boolean))
    issues.push({ kind: "tts-no-said-log", what: f, fix: "append 'ts<TAB>text' to ~/.claude/said.log at start and end of playback (saidecho.py drops echoes)" });
  // Sync calls in brepl (2026-11-13, two ants): brepl is ONE event loop for every agent, so a spawnSync / execSync /
  // readFileSync on a timer or in a job freezes everyone (alerts.ts's freeze watchdog names the culprit afterwards).
  // Every server-side brepl file must use async versions; startup-only or CLI-side ones say "// sync-ok: <why>".
  for (const f of await syncCallsInBrepl()) issues.push({ kind: "sync-in-brepl", what: f, fix: "use the async version (Bun.spawn / Bun.$ / fs/promises / Bun.file): sync calls freeze every agent's brepl; startup- or CLI-only lines may say // sync-ok: <why>" });
  for (const f of [...inPlaceInstallSelfTest().map(e => `inPlaceInstallLine self-test: ${e}`), ...await inPlaceInstalls()])
    issues.push({ kind: "inplace-install", what: f, fix: "install atomically: copy beside it and rename (cp X D.new && mv -f D.new D / os.replace / rename()), or rsync without --inplace and with --partial-dir instead of --partial; a running script or loaded module must never be overwritten in place. Truly safe lines say 'atomic-ok: why'" });
  for (const pt of PATTERNS) {
    const hits = (await sh(`grep -rlE ${JSON.stringify(pt.files)} --include=*.gd ${pt.dirs ?? "core games arcade"}`, STAGE)).out.split("\n").filter(Boolean);
    for (const f of hits) {
      const txt = await readFile(join(STAGE, f), "utf8").catch(() => "");
      if (!new RegExp(pt.bad).test(txt)) continue;
      if (pt.unless && new RegExp(pt.unless).test(txt)) continue;
      issues.push({ kind: pt.kind, what: f, fix: pt.fix });
    }
  }
  // Shared picks (2026-11-11, two ants): games built their own pick orbs / pods / altars, warning rings / telegraphs
  // and mode colours (BRAVE was orange in two games, blue in two). tests/shared_picks_test.gd scans every game.
  if (await stat(join(STAGE, "tests/shared_picks_test.gd")).then(() => true, () => false)) {
    const sp = (await sh(`DUO_PORT=${20000 + Math.floor(Math.random() * 9999)} timeout 120 godot-test --headless --path . -s res://tests/shared_picks_test.gd 2>&1 | grep "SHARED PICKS: FAIL res://"`, STAGE)).out;
    for (const l of sp.split("\n").filter(Boolean))
      issues.push({ kind: "own-picks-or-warnings", what: l.replace("SHARED PICKS: FAIL ", "").slice(0, 200), fix: "use core/pick_orbs.gd (show_orbs opts keep the look) / core/warn_rings.gd (warn / shape + style) / PickOrbs.mode(); a truly different thing gets '## shared-picks-ok: <func> (why)'" });
  }
  // Viewport grabs: get_image() straight off get_texture() returns null / empty before the first draw or after the
  // viewport is gone (2026-10-30 offscreen runs: "tex is null at texture_get_data", then get_width on null in
  // _save_frame). Grab through FrameGrab.image(vp) (core/frame_grab.gd) or the gdev addon's _grab(vp).
  const grabs = (await sh(`grep -rnE "get_texture\\(\\)\\.get_image\\(\\)" --include=*.gd core games arcade tests addons tools 2>/dev/null | grep -v -e '^[^:]*:[0-9]*:\\s*#'`, LIVE)  /* the repo: staging has no addons/ sync */).out;
  for (const l of grabs.split("\n").filter(Boolean))
    issues.push({ kind: "unguarded-get_image", what: l.slice(0, 160), fix: "use FrameGrab.image(vp) (core/frame_grab.gd): null when nothing is drawn yet or the viewport is gone" });
  // Frame-count waits after an input in bots: networked bots run WITHOUT --fixed-fps (frames fly by far faster than
  // game time), so "press A, await frames(40), check the game started" raced the lobby host's 0.4 s start delay
  // (2026-10-30 arcade_bot). Wait in seconds (create_timer / a ticks_msec loop). Bots that only ever run with
  // --fixed-fps say "## fixed-fps only" in their header.
  for (const f of (await sh(`ls tests/*_bot.gd 2>/dev/null`, LIVE)).out.split("\n").filter(Boolean)) {
    const txt = await readFile(join(LIVE, f), "utf8").catch(() => "");
    if (/## fixed-fps only/.test(txt)) continue;
    for (const m of txt.matchAll(/(?:tap|press)\([^\n]*\)\n\s*await (?:kit\.)?frames\((\d+)\)/g))
      if (Number(m[1]) >= 20) issues.push({ kind: "bot-frame-wait", what: `${f}: ${m[0].replace(/\s+/g, " ").slice(0, 120)}`, fix: "wait in seconds after an input (create_timer / Time.get_ticks_msec loop until the thing happens): networked bots have no --fixed-fps" });
  }
  // Screenshots: spectacle only works in Desktop Mode (it SIGABRTs in Gaming Mode / without a Wayland display), so
  // every tool takes its one shot through tv-shot, which picks gamescopectl or spectacle. Flag any direct call: argv /
  // spawn("spectacle", ...) / "spectacle -..." / shell `spectacle -...` -- not the bare name as data (process-name
  // lists and test tuples like ("spectacle", False) in game-crash-check.py were false positives, 2026-12-01).
  const spec = (await sh(`grep -rnIE "[[(]\\s*[\\"']spectacle[\\"']\\s*(,\\s*[\\"'[]|\\))|[\\"']spectacle\\s+-|(^|[;&|(]|\\s)spectacle\\s+-" ${BIN} ${HOME}/.local/share/brepl ${HOME}/.local/share/gdev ${LIVE}/tools 2>/dev/null | grep -v -e '/tv-shot:' -e '^[^:]*:[0-9]*:\\s*#' -e '^[^:]*:[0-9]*:\\s*//'`)).out;
  for (const l of spec.split("\n").filter(Boolean))
    issues.push({ kind: "direct-spectacle", what: l.replace(HOME, "~").slice(0, 160), fix: "take the screenshot with tv-shot OUT.png (one shot, right tool for the mode), never spectacle directly" });
  // Godots (tests or offscreen runs) running from a deleted folder: a removed worktree as cwd or --path logs
  // "getcwd(...) is null" / can't open res:// (2026-10-29). godot.ts / dev.sh / multibot now always pick a folder
  // that exists and the godot.ts reaper quits orphans; anything left here was started some other way.
  const dead = (await sh(`for p in $(pgrep -x godot); do c=$(readlink /proc/$p/cwd); a=$(tr '\\0' ' ' < /proc/$p/cmdline); pp=$(echo "$a" | grep -oP '(?<=--path )\\S+'); if [[ "$c" == *"(deleted)"* ]] || { [ -n "$pp" ] && [ ! -d "$pp" ]; }; then echo "$p $c $pp"; fi; done`)).out;
  for (const l of dead.split("\n").filter(Boolean))
    issues.push({ kind: "dead-cwd-godot", what: `godot ${l.replace(HOME, "~")}`, fix: "quit it (its folder is gone); start test Godots via godot.launch / dev.sh / multibot (they set a cwd that exists)" });
  const repos: string[] = [];
  for (const d of await readdir(GP)) if ((await stat(join(GP, d, ".git")).catch(() => null))?.isDirectory()) repos.push(d);
  for (const r of repos) {
    const dir = join(GP, r);
    const dirty = (await sh("git status --porcelain | grep -v '\\.uid$'", dir)).out;
    if (dirty) issues.push({ kind: "uncommitted", what: `${r}: ${dirty.split("\n").length} changed files (${dirty.split("\n").slice(0, 3).map(l => l.replace(/^\s*\S+\s+/, "")).join(", ")})`, fix: "commit or discard" });
    const ahead = (await sh("git rev-list --count @{u}..HEAD 2>/dev/null", dir)).out;
    if (r === "duo-arena") {
      const noUid = (await sh(`git ls-files '*.gd' | while read f; do [ -n "$(git ls-files "$f.uid")" ] || echo "$f"; done | head -5`, dir)).out.trim();
      if (noUid) issues.push({ kind: "missing-uid", what: `${r}: scripts with no .uid in git: ${noUid.split("\n").join(", ")}`, fix: "import in a worktree (godot-test --headless --path . --import), commit the .uid files and land" });
    }
    // Stray files: a tool's options object or a bare file name used as an output path writes junk into the repo and
    // git add -A commits it (a 450 KB PNG named '{ "stereo": true }' sat in duo-arena from 2026-11-12). Tracked names
    // with JSON/quote characters, or shots/videos at the repo root, are never real work.
    const stray = (await sh(`git ls-files | grep -E '[{}"\\\\]|^[^/]*\\.(png|jpe?g|mp4|webm|gif)$' | head -5`, dir)).out.trim();
    if (stray) issues.push({ kind: "stray-file", what: `${r}: junk tracked files: ${stray.split("\n").join(", ")}`, fix: "git rm them and land; find the tool that wrote them (godot.ts outPath refuses non-string paths) and fix it" });
    if (+ahead > 0) issues.push({ kind: "unpushed", what: `${r}: ${ahead} commits not pushed`, fix: "git push" });
    const main = (await sh("git symbolic-ref --short HEAD", dir)).out;
    for (const b of (await sh(`git branch --format='%(refname:short)' --no-merged ${main}`, dir)).out.split("\n").filter(Boolean)) {
      const n = (await sh(`git rev-list --count ${main}..${b}`, dir)).out;
      const age = (await sh(`git log -1 --format=%cr ${b}`, dir)).out;
      // Work in progress, not debt: an agent's branch checked out in a worktree that moved in the last 12 h (its
      // agent hands it to the steward when done; 2026-10-29: every running deep-* agent was listed as debt).
      const wt = (await sh(`git worktree list --porcelain | grep -B2 "^branch refs/heads/${b}$" | sed -n 's/^worktree //p'`, dir)).out;
      if (wt && Date.now() / 1000 - +(await sh(`git log -1 --format=%ct ${b}`, dir)).out < 12 * 3600) continue;
      issues.push({ kind: "unmerged", what: `${r}: branch ${b} is ${n} commits ahead (${age})`, fix: "merge if finished, else leave parked" });
    }
    for (const w of (await sh("git worktree list --porcelain", dir)).out.split("\n\n").slice(1)) {
      const path = w.match(/^worktree (.*)$/m)?.[1], br = w.match(/^branch refs\/heads\/(.*)$/m)?.[1];
      if (!path || !br) continue;
      if (PERMANENT_WORKTREES.has(path)) continue;  // kept on purpose (the steward's merge worktree), never stale
      const merged = (await sh(`git merge-base --is-ancestor ${br} ${main} && echo y`, dir)).out === "y";
      // A worktree an agent just made from main has no commits yet, so its branch also "is merged": it is only stale
      // when nobody works in it (no uncommitted files) and its branch hasn't moved for 12 h (2026-10-29: fresh
      // wt-deep-* worktrees were flagged for removal minutes after their agents started).
      // (A branch with commits of its own that main merged IS stale at once: land() removes those.)
      // A worktree made in the last 12 h is busy too (its agent may not have edited anything yet, and a reused
      // branch name keeps an old reflog: 2026-11-26 a fresh .wt/portal-deep2 was listed as stale).
      const busy = merged && ((await sh("git status --porcelain | head -1", path)).out !== ""
        || Date.now() - (await stat(join(path, ".git")).then((s) => s.mtimeMs, () => 0)) < 12 * 3600 * 1000
        || ((await sh(`git rev-list --first-parent ${main} | grep -qx "$(git rev-parse ${br})" && echo y`, dir)).out === "y"
          && Date.now() / 1000 - +(await sh(`git log -g -1 --format=%ct ${br}`, dir)).out < 12 * 3600));
      if (merged && !busy) issues.push({ kind: "stale-worktree", what: `${r}: worktree ${path} (branch ${br} already merged)`, fix: `dev.removeWorktree(${JSON.stringify(path)}, ${JSON.stringify(br)}) (quits its Godots first)` });
    }
  }
  // brepl modules on disk must compile: the loader keeps a running copy when a save doesn't, so a broken file
  // only shows at the next brepl start (2026-10-29). Edit them with writeModule(path, text) (build-checked).
  for (const f of [join(HOME, ".local/share/gdev/godot.ts"), ...["dev", "alerts", "peers", "multibot"].map(n => join(HOME, `.local/share/brepl/${n}.ts`))]) {
    const b = await sh(`${process.execPath} build --no-bundle ${f} >/dev/null 2>/tmp/brepl-build-check.err || head -c 300 /tmp/brepl-build-check.err`);
    if (b.out) issues.push({ kind: "module-broken", what: `${f.replace(HOME, "~")}: ${b.out}`, fix: "fix it (write with writeModule(path, text)); brepl runs the last good copy until then" });
  }
  const d = await stage.diff();
  if (d.liveNewer.length || d.onlyLive.length) issues.push({ kind: "stage-behind", what: `live has newer files than staging: ${[...d.liveNewer, ...d.onlyLive].slice(0, 5).join(", ")}`, fix: "dev.stage.pull()" });
  if (d.stageNewer.length || d.onlyStage.length) issues.push({ kind: "undeployed", what: `staging has changes not deployed: ${[...d.stageNewer, ...d.onlyStage].slice(0, 5).join(", ")}`, fix: "test, then dev.stage.deploy(msg)" });
  // tools/ is not in stage.diff (not game code) but dev.land rsyncs it from wt-merge: a direct commit to live leaves staging's copy behind.
  const toolDrift = (await sh(`diff -rq --exclude=__pycache__ ${LIVE}/tools ${STAGE}/tools | wc -l`)).out;
  if (+toolDrift > 0) issues.push({ kind: "stage-tools", what: `${toolDrift} tools/ files differ between live and staging`, fix: "rsync -a --delete --exclude __pycache__ ~/GodotProjects/duo-arena/tools/ ~/GodotProjects/.duo-arena-stage/tools/" });
  // 2026-11-30: that drift came back after every direct commit of tools to live main. The live repo's post-commit +
  // post-merge hooks (tools/git-hooks) now sync staging's tools/ automatically; they must stay installed.
  const hooksOk = (await sh(`cd ${LIVE}; for h in post-commit post-merge; do [ "$(readlink .git/hooks/$h)" = ../../tools/git-hooks/post-commit ] || echo $h; done`)).out.trim();
  if (hooksOk) issues.push({ kind: "stage-tools", what: `live repo git hook(s) missing: ${hooksOk.split("\n").join(", ")} (they keep staging's tools/ in sync)`, fix: "~/GodotProjects/duo-arena/tools/git-hooks/install" });
  const rootDrift = (await sh(`cd ${LIVE}; for f in ${STAGE_ROOT_FILES.join(" ")}; do [ -e $f ] && ! cmp -s $f ${STAGE}/$f && echo $f; done; diff -rq docs ${STAGE}/docs >/dev/null 2>&1 || echo docs/`)).out.trim();
  if (rootDrift) issues.push({ kind: "stage-root", what: `staging's root files differ from live: ${rootDrift.split("\n").join(", ")}`, fix: `cd ~/GodotProjects/duo-arena && rsync -a --delete docs/ ../.duo-arena-stage/docs/ && cp ${STAGE_ROOT_FILES.join(" ")} ../.duo-arena-stage/` });
  // Standalone games (game-deploy-deck): a commit to a game's repo after its last deploy to a Deck never reaches the
  // Deck by itself (2026-11-20: Portal Explorer's launch.sh). Notes (*.md, e.g. FEEDBACK.md) never change the game. Markers ~/.cache/game-deployed/<Slug>.<deck> = commit, dir, title.
  const sb = (await sh(`for m in ~/.cache/game-deployed/*.*; do [ -f "$m" ] || continue; c=$(sed -n 1p "$m"); dir=$(sed -n 2p "$m"); t=$(sed -n 3p "$m"); [ -d "$dir/.git" ] || continue; git -C "$dir" diff --quiet "$c" HEAD -- . ':(exclude)tests' ':(exclude)*.md' 2>/dev/null || echo "$(basename "$m")|$dir|$t"; done`)).out.trim();
  for (const l of sb ? sb.split("\n") : []) { const [m, dir, title] = l.split("|"); const deck = m.slice(m.indexOf(".") + 1);
    // Already queued for an offline Deck (game-deploy-deck queue -> duo-cmd job, reported as device-behind): not separate debt.
    if (await stat(join(HOME, ".cache/duo-pending-cmds", `${deck}-game-${m.slice(0, m.indexOf("."))}.sh`)).then(() => true, () => false)) continue;
    issues.push({ kind: "standalone-behind", what: `${title} on ${deck} is behind its repo (${dir.replace(HOME, "~")})`, fix: `test it (tests/run.sh), then game-deploy-deck ${dir} "${title}" ${deck}` }); }
  // Our games in every Steam library (family-games-sync, 2026-11-25): every game project is listed in
  // ~/.config/family-games/games.tsv (or on a '# skip: ~/GodotProjects/x' line), has Steam art (game-art), and every
  // Steam account on the TV and every Deck (last answer per machine, logged-in account too: 2026-12-01) has its
  // shortcut + art + Family Games collection. Lines come from family-games-sync --debt.
  const fg = (await sh(`~/.local/bin/family-games-sync --debt`)).out.trim();
  for (const l of fg ? fg.split("\n") : []) { const [k, a, b] = l.split("|");
    if (k === "unlisted") issues.push({ kind: "family-game-unlisted", what: `${a.replace(HOME, "~")} is not in ~/.config/family-games/games.tsv (not in the TV's Steam libraries)`, fix: "add 'Title<TAB>dir' (or '# skip: dir'), then family-games-sync" });
    else if (k === "noart") issues.push({ kind: "game-art-missing", what: `${b} has no Steam library art (${a.replace(HOME, "~")}/art)`, fix: `game-art ${a} "${b}", commit art/, then family-games-sync` });
    else if (k === "never") issues.push({ kind: "steam-library-gap", what: `${a}: its Steam library has never been checked (family games may be missing there)`, fix: "nothing to do while it is offline: duo-catch-up runs family-games-sync every 15 min and fixes it when it is back" });
    else issues.push({ kind: "steam-library-gap", what: `${a === "local" ? "TV" : a} Steam account ${b}`, fix: `family-games-sync ${a} (duo-catch-up runs it every 15 min, offline Decks when they are back; the logged-in account waits until nobody is playing; log ~/.cache/family-games-sync.log)` }); }
  // Staging must run like the TV: addons/boot (services) and project.godot (autoloads) match live (2026-10-31: no Boot in staging).
  const bootDrift = (await sh(`diff -rq --exclude=*.uid --exclude=*.import ${LIVE}/addons/boot ${STAGE}/addons/boot 2>&1 | wc -l; diff <(sed 's|^config/name=.*||' ${LIVE}/project.godot) <(sed 's|^config/name=.*||' ${STAGE}/project.godot) | wc -l`)).out.split("\n").map(Number);
  if (bootDrift.some(n => n > 0)) issues.push({ kind: "stage-boot", what: "staging's addons/boot or project.godot differs from live (bots there run without the TV's services)", fix: "rsync -a ~/GodotProjects/duo-arena/addons/boot/ ~/GodotProjects/.duo-arena-stage/addons/boot/; sed 's|^config/name=\"Duo Arena\"$|config/name=\"Duo Arena Stage\"|' ~/GodotProjects/duo-arena/project.godot > ~/GodotProjects/.duo-arena-stage/project.godot" });
  // Plus every tools/ file named like an installed command (~/.local/bin) and every tools/systemd unit, so a new
  // tool never drifts just because nobody added it to TOOL_COPIES.
  const copies: Record<string, string> = { ...TOOL_COPIES };
  for (const f of await readdir(join(LIVE, "tools")).catch(() => [] as string[]))
    if (!Object.values(copies).includes(`tools/${f}`)) copies[join(BIN, f)] = `tools/${f}`;
  for (const f of await readdir(join(LIVE, "tools/systemd")).catch(() => [] as string[]))
    if (!Object.values(copies).includes(`tools/systemd/${f}`)) copies[join(HOME, ".config/systemd/user", f)] = `tools/systemd/${f}`;
  for (const [src, rel] of Object.entries(copies)) {
    const repo = join(LIVE, rel);
    const [a, b] = await Promise.all([readFile(src).catch(() => null), readFile(repo).catch(() => null)]);
    if (a && b && !a.equals(b))
      issues.push({ kind: "tool-copy", what: `${rel} differs from ${src.replace(HOME, "~")}`, fix: `cp ${src} ${repo} and commit` });
  }
  // The gdev addon in the repo and every worktree matches its real source ~/.local/share/gdev: godot.launch / gdev
  // start skip a newer edited project copy (with a warning), so a checkout behind the installed gdev would quietly
  // test against an old one (2026-11-12). Every file, not just the TOOL_COPIES ones.
  {
    const GD = join(HOME, ".local/share/gdev");
    const wts = (await sh("git worktree list --porcelain", LIVE)).out.split("\n").filter(l => l.startsWith("worktree ")).map(l => l.slice(9));
    for (const wt of [...new Set([LIVE, ...wts])]) {
      for (const f of ["bridge.gd", "caption.gd", "control.gd", "gdev_main.gd"]) {
        const [a, b] = await Promise.all([readFile(join(GD, f)).catch(() => null), readFile(join(wt, "addons/gdev", f)).catch(() => null)]);
        if (a && !b) issues.push({ kind: "gdev-addon", what: `${wt.replace(HOME, "~")}/addons/gdev/${f} is missing (installed: ~/.local/share/gdev/${f})`, fix: `cp ~/.local/share/gdev/${f} ${wt}/addons/gdev/ (and commit in the repo)` });
        else if (a && b && !a.equals(b)) issues.push({ kind: "gdev-addon", what: `${wt.replace(HOME, "~")}/addons/gdev/${f} differs from ~/.local/share/gdev/${f}`, fix: `whichever is newer is the real one: cp it over the other (commit the repo copy; land, which installs it)` });
      }
    }
  }
  // The same for the standalone games (2026-11-25: Sprout Hop, Continents of Power and Portal Explorer still had the
  // 11-04 gdev without the _exit_tree task waits that stop a quit crash). Only the files a game has.
  {
    const GD = join(HOME, ".local/share/gdev");
    for (const ent of await readdir(GP, { withFileTypes: true }).catch(() => [] as any[])) {
      const dir = join(GP, ent.name);
      if (!ent.isDirectory() || dir === LIVE || ent.name.startsWith(".")) continue;
      for (const f of ["control.gd", "gdev_main.gd"]) {
        const [a, b] = await Promise.all([readFile(join(GD, f)).catch(() => null), readFile(join(dir, "addons/gdev", f)).catch(() => null)]);
        if (a && b && !a.equals(b)) issues.push({ kind: "gdev-addon", what: `~/GodotProjects/${ent.name}/addons/gdev/${f} differs from ~/.local/share/gdev/${f}`, fix: `cp ~/.local/share/gdev/${f} ${dir}/addons/gdev/, run its tests/run.sh, commit (and game-deploy-deck it if it is on the Decks)` });
      }
      // Hot reload is checked in every game (2026-11-26: Sprout Hop's new class_name journey.gd and Continents of Power's
      // daily jobs needed a relaunch): its tests/run.sh runs the bridge's reload_selftest (GDEV_RELOAD_TEST=1 on main.tscn).
      const runSh = await readFile(join(dir, "tests/run.sh"), "utf8").catch(() => null);
      const hasGdev = await stat(join(dir, "addons/gdev/gdev_main.gd")).then(() => true, () => false);
      if (hasGdev && runSh !== null && !runSh.includes("GDEV_RELOAD_TEST=1"))
        issues.push({ kind: "hot-reload-untested", what: `~/GodotProjects/${ent.name}/tests/run.sh does not run the hot reload self-test`, fix: `add the GDEV_RELOAD_TEST=1 "GDEV RELOAD TEST: PASS" run on res://main.tscn (copy it from ~/GodotProjects/jump-platformer/tests/run.sh), fix what it finds, commit` });
    }
  }
  // duo-arena's own bridge logic (core/dev/gdev_main.gd = the shared gdev_main.gd + the TV-screen / run additions) has
  // every function of the shared copy: a copy that fell behind would miss hot reload fixes (new classes, setup hooks).
  {
    const shared = await readFile(join(HOME, ".local/share/gdev/gdev_main.gd"), "utf8").catch(() => "");
    const own = await readFile(join(LIVE, "core/dev/gdev_main.gd"), "utf8").catch(() => "");
    const missing = [...shared.matchAll(/^(?:static )?func (\w+)\(/gm)].map(m => m[1]).filter(fn => own && !new RegExp(`^(?:static )?func ${fn}\\(`, "m").test(own));
    if (own && missing.length) issues.push({ kind: "gdev-main-behind", what: `duo-arena core/dev/gdev_main.gd lacks ${missing.slice(0, 5).join(", ")}${missing.length > 5 ? "..." : ""} from ~/.local/share/gdev/gdev_main.gd`, fix: "port the shared gdev_main.gd changes into core/dev/gdev_main.gd (keep its tv_screen / run additions), run tests/gdev_reload_test.tscn, land" });
  }
  // Real-play telemetry (2026-11-11: no family RUN lines reached the Steam Machine for 2 weeks and nobody noticed):
  // every machine pushes its RUN lines to duo-telemetry-recv; warn when nothing real has arrived for 7 days, or a
  // device had to drop lines it couldn't send.
  {
    const runs = await playRuns();
    const newest = runs.reduce((m, r) => Math.max(m, Number(r.recv) || 0, Number(r.t) || 0), 0);
    const days = Math.floor((Date.now() / 1000 - newest) / 86400);
    // A test run leaking into the family's real lines (2026-11-11: an offscreen Deck-size run on the Steam Machine
    // arrived as a "deck" round from steammachine; godot.ts now sets SAVE_TEST + DUO_TELEMETRY_PUSH=0). The Steam
    // Machine only really plays as the TV (or a flat host / with a Frame), never as a Deck.
    const leaks = runs.filter((r: any) => r.device === "steammachine" && r.machine && !["tv", "frame", "host"].includes(String(r.machine)));
    if (leaks.length) issues.push({ kind: "telemetry-test-leak", what: `${leaks.length} RUN line(s) from steammachine claim machine "${leaks[0].machine}" (${leaks.map((r: any) => r.game).slice(0, 3).join(", ")}): a test run pushed into the family's real telemetry`,
      fix: "find the runner that started Godot without SAVE_TEST/DUO_TELEMETRY_PUSH=0 (godot-test and godot.ts set them), fix it, then delete those lines from ~/.cache/duo-arena/telemetry/steammachine.jsonl" });
    // Check-ins (every arcade start says hello even with nothing to send) tell "nobody played" from "can't reach us".
    const checkins: string[] = [];
    for (const f of await readdir(TELEMETRY_STORE).catch(() => [] as string[])) {
      if (!f.endsWith(".meta.json") || f.startsWith("lan-test-")) continue;
      const m = JSON.parse(await readFile(join(TELEMETRY_STORE, f), "utf8").catch(() => "{}"));
      if (m.last_checkin && Date.now() / 1000 - m.last_checkin < 7 * 86400) checkins.push(`${f.slice(0, -10)} ${new Date(m.last_checkin * 1000).toISOString().slice(0, 10)}`);
    }
    // The Steam Machine's firewall must let the Decks in on 7870 (UDP hello + HTTP); firewalld's zone allowed
    // 1024-65535 on 2026-11-11. A missing firewall-cmd (no firewalld) is fine.
    for (const proto of ["udp", "tcp"]) {
      const q = await sh(`command -v firewall-cmd >/dev/null || { echo yes; exit; }; firewall-cmd --query-port=7870/${proto} 2>&1`);
      if (!/^yes/.test(String(q.out ?? "").trim())) issues.push({ kind: "telemetry-firewall", what: `the Steam Machine's firewall doesn't allow ${proto} 7870 (${String(q.out ?? "").trim().slice(0, 80)}): Decks can't push RUN lines`,
        fix: `ask Simon to run: sudo firewall-cmd --permanent --add-port=7870/${proto} && sudo firewall-cmd --reload` });
    }
    // Launched but silent (2026-11-12 audit): every TV arcade launch (Steam's gameprocess_log, launch.sh) must reach the
    // receiver (a check-in at start), and a long TV session should leave RUN lines. Decks: many check-ins, no lines.
    {
      const PUSH_LANDED = Date.parse("2026-11-11T12:00:00") / 1000, now = Date.now() / 1000;
      const gl = await readFile(join(HOME, ".local/share/Steam/logs/gameprocess_log.txt"), "latin1").catch(() => "");
      const sess = new Map<string, { a: number; b: number }>();
      // "AppID X adding PID N as a tracked process "...duo-arena/launch.sh"" ... "AppID X no longer tracking PID N"
      for (const m of gl.matchAll(/^\[(\d{4}-\d\d-\d\d) (\d\d:\d\d:\d\d)\] AppID \d+ (?:adding PID (\d+) as a tracked process "[^\n]*duo-arena\/launch\.sh|no longer tracking PID (\d+))/gm)) {
        const t = Date.parse(`${m[1]}T${m[2]}`) / 1000;
        if (m[3]) sess.set(m[3], { a: t, b: 0 }); else if (sess.has(m[4]!) && !sess.get(m[4]!)!.b) sess.get(m[4]!)!.b = t;
      }
      const sm = JSON.parse(await readFile(join(TELEMETRY_STORE, "steammachine.meta.json"), "utf8").catch(() => "{}"));
      const tvRuns = runs.filter((r: any) => r.device === "steammachine" && !r.copy).map((r: any) => Number(r.recv) || 0);
      const iso = (t: number) => new Date(t * 1000).toISOString().slice(0, 16).replace("T", " ");
      for (const s of [...sess.values()].filter(s => s.a > PUSH_LANDED && now - s.a > 300)) {
        if (!(Number(sm.last_seen) >= s.a - 60)) { issues.push({ kind: "telemetry-silent", what: `the TV started the arcade at ${iso(s.a)} but never reached duo-telemetry-recv (no check-in): its RUN lines aren't arriving`,
          fix: "on the TV: grep 'TELEMETRY PUSH' ~/GodotProjects/duo-arena/.dev/game.log; check duo-telemetry-recv and that launch.sh doesn't set SAVE_TEST / DUO_TELEMETRY_PUSH=0" }); break; }
        const end = s.b || now;
        if (end - s.a > 20 * 60 && !tvRuns.some(t => t >= s.a && t <= end + 900)) issues.push({ kind: "telemetry-no-runs", what: `the TV ran the arcade ${Math.round((end - s.a) / 60)} min from ${iso(s.a)} but no RUN line arrived from it`,
          fix: "look in .dev/game.log for RUN:/TELEMETRY PUSH lines: a game that ends rounds without Telemetry.run, or the push failing" });
      }
      for (const f of await readdir(TELEMETRY_STORE).catch(() => [] as string[])) {
        if (!f.endsWith(".meta.json") || f.startsWith("lan-test-") || f === "steammachine.meta.json") continue;
        const m = JSON.parse(await readFile(join(TELEMETRY_STORE, f), "utf8").catch(() => "{}"));
        if ((m.checkins || []).filter((t: number) => now - t < 7 * 86400 && t > (m.last_new || 0)).length >= 3)
          issues.push({ kind: "telemetry-no-runs", what: `${f.slice(0, -10)} started the arcade 3+ times this week since its last RUN line (${m.last_new ? iso(m.last_new) : "never"})`,
            fix: "only menus, or rounds end without Telemetry.run / the push fails: ask, or run tools/telemetry-lan-test on that Deck while it's idle" });
      }
    }
    // Every device, every game of ours (2026-11-20 audit): Steam says a device played the arcade or a standalone game
    // (play-record's sessions.json: gameprocess_log of the TV and every Deck), so that device must have checked in
    // with duo-telemetry-recv around then (arcade: core/telemetry_push.gd; standalone games: tools/play_report.gd,
    // checks-ins under meta.apps[slug]). Receiver names are host names (samuel-steamdeck); play-record's are aliases.
    {
      const now = Date.now() / 1000, ARCADE_PUSH = Date.parse("2026-11-11T12:00:00") / 1000;
      // Hostnames can be anything a kid types on the Deck ("dino" = nathanael-deck): deck-addr's deck-ids.json maps them.
      const ids = JSON.parse(await readFile(join(HOME, ".config/duo-arena/deck-ids.json"), "utf8").catch(() => "{}"));
      const byHost: Record<string, string> = Object.fromEntries(Object.entries(ids).filter(([, r]: any) => r.hostname).map(([a, r]: any) => [r.hostname, a]));
      const alias = (h: string) => h === "steammachine" ? "tv" : byHost[h] ?? (h.endsWith("-steamdeck") ? h.slice(0, -10) + "-deck" : h);
      const metas: Record<string, any> = {};
      for (const f of await readdir(TELEMETRY_STORE).catch(() => [] as string[])) {
        if (!f.endsWith(".meta.json") || f.startsWith("lan-test-")) continue;
        metas[alias(f.slice(0, -10))] = JSON.parse(await readFile(join(TELEMETRY_STORE, f), "utf8").catch(() => "{}"));
      }
      const sessions: any[] = JSON.parse(await readFile(join(HOME, "GodotProjects/play-record/data/sessions.json"), "utf8").catch(() => "[]"));
      const norm = (x: string) => x.toLowerCase().replace(/[^a-z0-9]/g, "");
      const iso = (t: number) => new Date(t * 1000).toISOString().slice(0, 16).replace("T", " ");
      const flagged = new Set<string>();
      for (const s of sessions) {
        const cmd = String(s.cmd || ""), a = Number(s.start), b = Number(s.end) || now;
        if (b - a < 120 || now - b < 600 || now - a > 14 * 86400) continue;
        const st = cmd.match(/\/Games\/([A-Za-z0-9]+)\/run\.sh/);
        const arcade = /DuoArena\/run\.sh|duo-arena\/launch\.sh/.test(cmd);
        if (!arcade && !st) continue;
        let since = ARCADE_PUSH, ins: number[] = [], what = "the arcade";
        const m = metas[s.device] || {};
        if (arcade) ins = [...(m.checkins || []), m.last_checkin || 0, m.last_new || 0];
        else {
          // only once this device has a build with PlayReport (game-deploy-deck marks the first such deploy)
          const mk = await stat(join(HOME, ".cache/game-deployed", `${st![1]}.${s.device}.play-report`)).catch(() => null);
          if (!mk) continue;
          since = mk.mtimeMs / 1000; what = st![1];
          const ap = Object.entries(m.apps || {}).find(([k]) => norm(k) === norm(st![1]))?.[1] as any || {};
          ins = [...(ap.checkins || []), ap.last_checkin || 0, ap.last_new || 0];
        }
        if (a < since || ins.some(t => t >= a - 120 && t <= b + 600)) continue;
        const key = `${s.device}|${what}`;
        if (flagged.has(key)) continue;
        flagged.add(key);
        issues.push({ kind: "telemetry-device-silent", what: `${s.device} played ${what} for ${Math.round((b - a) / 60)} min from ${iso(a)} (Steam) but never checked in with duo-telemetry-recv: its play is invisible to the play record`,
          fix: arcade ? `while ${s.device} is idle: tools/telemetry-lan-test ${s.device}; on the device grep 'TELEMETRY PUSH' ~/DuoArena/game/.dev/game.log (is the build current? DUO_TELEMETRY_PUSH=0 in its launcher?)`
            : `on ${s.device}: grep 'PLAY REPORT' ~/Games/${what}/game/.dev/game.log; is addons/play_report there and its autoload on (play-report-install --check)? redeploy with game-deploy-deck` });
      }
      // Every standalone Godot game carries the current shared PlayReport (one source: duo-arena/tools/play_report.gd).
      for (const d of await readdir(join(HOME, "GodotProjects")).catch(() => [] as string[])) {
        if (/^(duo-arena|wt-|smoke-test|play-record|\.)|-backup$|-build$/.test(d)) continue;
        const P = join(HOME, "GodotProjects", d);
        if (!(await stat(join(P, "project.godot")).catch(() => null)) || !(await stat(join(P, ".git")).catch(() => null))) continue;
        const r = await sh(`${HOME}/.local/bin/play-report-install --check ${JSON.stringify(P)}`);
        if (r.code !== 0) issues.push({ kind: "play-report-missing", what: `${d} has no (or an old) PlayReport: its play never reaches the Steam Machine`,
          fix: `play-report-install ${P} && commit (game-deploy-deck also does it on the next deploy)` });
      }
    }
    const seen = checkins.length ? `; machines that started the arcade and reached the Steam Machine this week: ${checkins.join(", ")} (so they can send; no rounds finished)` : "; no machine has started the arcade and checked in this week either";
    // The send path proven this week (tools/telemetry-lan-test PASS) + receiver up = a quiet week means nobody played
    // the arcade (dev.favourites() says what they played instead), not debt. Devices that DID play but never checked in
    // are still caught above (telemetry-device-silent).
    const lanOk = await stat(join(HOME, ".cache/duo-arena/telemetry-lan-test.ok")).then(s => Date.now() - s.mtimeMs < 7 * 86400_000, () => false);
    const recvUp = (await sh("systemctl --user is-active duo-telemetry-recv")).out === "active";
    if (days > 7 && !(lanOk && recvUp)) issues.push({ kind: "telemetry-gap", what: (newest ? `no real RUN lines from any machine for ${days} days (newest ${new Date(newest * 1000).toISOString().slice(0, 10)})` : "no real RUN lines have ever reached ~/.cache/duo-arena/telemetry") + seen,
      fix: "check duo-telemetry-recv (systemctl --user status duo-telemetry-recv; journalctl --user -u duo-telemetry-recv); prove a Deck's path with tools/telemetry-lan-test DECK (test receiver, refuses while Godot runs there; a PASS silences this for 7 days); then check dev.favourites() for whether the family played the arcade at all" });
    for (const f of await readdir(TELEMETRY_STORE).catch(() => [] as string[])) {
      if (!f.endsWith(".meta.json")) continue;
      const m = JSON.parse(await readFile(join(TELEMETRY_STORE, f), "utf8").catch(() => "{}"));
      const recent = (m.drops || []).filter((x: any) => Date.now() / 1000 - x.t < 7 * 86400).reduce((s: number, x: any) => s + x.n, 0);
      if (recent) issues.push({ kind: "telemetry-drops", what: `${f.slice(0, -10)} dropped ${recent} unsent RUN lines this week (outbox full)`, fix: "the device couldn't reach the Steam Machine for a long time: check its Wi-Fi (family-link status)" });
    }
  }
  // Services and timers that keep things healthy (duo-catch-up delivers deploys to devices that were off).
  for (const s of ["voice-bridge", "claude-watchdog.timer", "duo-catch-up.timer", "test-throttle", "claude-history-index.timer", "duo-telemetry-recv"]) {
    const st = (await sh(`systemctl --user is-active ${s}`)).out;
    if (st !== "active") issues.push({ kind: "service", what: `${s} is ${st}`, fix: `systemctl --user status ${s}` });
  }
  const oom = (await sh("journalctl --since today 2>/dev/null | grep -i earlyoom | grep -i -c -E 'sending SIG(TERM|KILL) to'")).out;
  if (+oom > 0) issues.push({ kind: "oom", what: `earlyoom killed ${oom} processes today`, fix: "journalctl | grep earlyoom" });
  // Devices that missed deploys for days (marker mtime = the FIRST missed deploy; duo-catch-up retries every 2 min,
  // so an old marker means the device has been off or unreachable that long: it needs a person to switch it on).
  const now = Date.now(), DAY = 86400_000;
  // An ONLINE device's old marker isn't "device offline": the job itself keeps failing or waits on purpose (e.g. a
  // Steam shortcut rename that only runs while Steam is closed). family-link knows which tunnels are up.
  const linkUp = JSON.parse(await readFile(join(HOME, ".cache/family-link/link-state.json"), "utf8").catch(() => "{}"));
  const aliasOf = (f: string) => Object.keys(linkUp).filter(a => f === a || f.startsWith(a + "-")).sort((a, b) => b.length - a.length)[0];
  for (const dir of [join(HOME, ".cache/duo-deploy-pending"), join(HOME, ".cache/duo-pending-cmds")])
    for (const f of await readdir(dir).catch(() => [] as string[])) {
      const st = await stat(join(dir, f)).catch(() => null);
      if (!st) continue;
      // A one-off job that duo-catch-up had to kill (its timeout) ran while the device WAS online: not "device offline"
      // (2026-11-28: family-link installs on david/abigail/simon-deck were killed at 120 s every try for weeks).
      const tout = dir.endsWith("cmds") ? await readFile(join(HOME, ".cache/duo-pending-status", f + ".timedout"), "utf8").catch(() => "") : "";
      if (tout) { issues.push({ kind: "job-timeout", what: `one-off job ${f}: ${tout.split("\n")[0]} (the device was online; ${Math.floor((now - st.mtimeMs) / DAY)} days queued)`,
        fix: `read ~/.cache/duo-pending-status/${f}.timedout; give the job a longer '# catch-up-timeout: SECONDS' line (or make it faster), delete the .timedout file, then let duo-catch-up retry` }); continue; }
      if (now - st.mtimeMs < 3 * DAY) continue;
      const up = linkUp[aliasOf(f) ?? ""]?.up === true;
      issues.push({ kind: "device-behind", what: `${dir.endsWith("cmds") ? "one-off job" : "deploy"} ${f} waiting ${Math.floor((now - st.mtimeMs) / DAY)} days (${up ? "device ONLINE: the job keeps failing or waits for its moment" : "device offline"})`,
        fix: up ? `read the job/marker and run it by hand to see why it fails (one-off jobs may wait on purpose, e.g. for Steam to close); journalctl --user -u duo-catch-up` : "switch the device on with Developer Mode (duo-catch-up delivers it within 2 min); delete the marker if the device is gone" });
    }
  // A Deck renamed on the Deck itself (nathanael-deck -> "dino", 2026-11-29) looked "offline" for two weeks. deck-addr
  // (every Deck's ssh ProxyCommand) still finds it by MAC / ssh host key; this flags the stale name in ~/.ssh/config.
  {
    let dl: any[] = [];
    try { dl = JSON.parse((await sh(`${HOME}/.local/bin/deck-addr --check --json 2>/dev/null`)).out || "[]"); }
    catch (e) { dl = [{ kind: "deck-name-drift", what: `deck-addr --check failed: ${e}`, fix: "run deck-addr --check by hand" }]; }
    for (const i of dl) issues.push({ kind: i.kind, what: i.what, fix: i.fix });
  }
  // Test leftovers in /tmp (multibot prunes its own runs after 2 days; this catches anything else that piles up).
  const tmpOld = (await sh("find /tmp -maxdepth 1 \\( -name 'multibot-*' -o -name 'leak-*.log' -o -name 'godot-test-*' \\) -mmin +4320 | wc -l")).out;
  if (+tmpOld > 0) issues.push({ kind: "tmp-pileup", what: `${tmpOld} test leftovers older than 3 days in /tmp`, fix: "find /tmp -maxdepth 1 \\( -name 'multibot-*' -o -name 'leak-*.log' \\) -mmin +4320 -exec rm -rf {} +" });
  // Minecraft test server (~/MinecraftMods/bds-test) left running: it should be stopped after each test (./cmd.sh stop).
  const bds = (await sh("ps -o etimes= -p $(pgrep -x bedrock_server | head -1) 2>/dev/null")).out.trim();
  if (+bds > 3600) issues.push({ kind: "bds-running", what: `Minecraft test server running for ${Math.round(+bds / 60)} min`, fix: "cd ~/MinecraftMods/bds-test && ./cmd.sh stop" });
  // Memory notes: every file needs a line in MEMORY.md (the index is all a new session sees).
  const MEM = join(HOME, ".claude/projects/-home-deck/memory");
  const idx = await readFile(join(MEM, "MEMORY.md"), "utf8").catch(() => "");
  for (const f of await readdir(MEM).catch(() => [] as string[]))
    if (f.endsWith(".md") && f !== "MEMORY.md" && !idx.includes(`(${f})`)) issues.push({ kind: "memory-index", what: `memory/${f} has no line in MEMORY.md`, fix: "add a one-line entry to MEMORY.md" });
  for (const m of idx.matchAll(/\]\(([\w.-]+\.md)\)/g))
    if (!(await stat(join(MEM, m[1])).catch(() => null))) issues.push({ kind: "memory-index", what: `MEMORY.md points to missing ${m[1]}`, fix: "fix or drop the line" });
  const leftovers = (await sh("pgrep -f '^gamescope --[b]ackend headless' | wc -l")).out;
  const ours = ((globalThis as any).godot?.list ? (globalThis as any).godot : await import(`${HOME}/.local/share/gdev/godot.ts`)).list().length;  // the preloaded one (reload() makes a new module)
  if (+leftovers > ours) issues.push({ kind: "orphan", what: `${+leftovers - ours} offscreen game(s) not owned by this brepl`, fix: "pkill -f '[b]ackend headless'" });
  return { clean: issues.length === 0, issues };
}


/** Quit every Godot running from inside `dir` (its cwd or --path): a worktree removed under a running Godot leaves
 *  it logging "Couldn't open directory at path res://" (2026-10-29). TERM, then KILL after 3 s. Returns the pids. */
export async function quitGodotsIn(dir: string) {
  return (await sh(`godot-quit-in ${JSON.stringify(dir)}`)).out.split("\n").filter(Boolean);  // ~/.local/bin/godot-quit-in (tools/)
}

/** Remove a worktree (and its branch, if given) only after quitting the Godots running from it. Use this, never a
 *  bare `git worktree remove`. */
export async function removeWorktree(path: string, branch?: string) {
  // Never throw work away: commits made after a landing merged the branch, or uncommitted edits, keep the worktree
  // (2026-11-19: dev.land deleted tv-share with two commits made while its tests ran; recovered from the reflog).
  const unmerged = branch ? (await sh(`git rev-list --count main..${JSON.stringify(branch)} 2>/dev/null || echo 0`, LIVE)).out.trim() : "0";
  const dirty = (await sh(`git -C ${JSON.stringify(path)} status --porcelain --untracked-files=no 2>/dev/null | head -5`)).out.trim();
  if ((+unmerged || 0) > 0 || dirty) {
    const why = `KEPT ${path}: ${+unmerged ? `${unmerged} commit(s) on ${branch} not in main (land them)` : ""}${dirty ? ` uncommitted edits: ${dirty.split("\n").join(", ")}` : ""}`;
    (globalThis as any).send?.("removeWorktree", why);
    return { quit: [], out: why, code: 1 };
  }
  const quit = await quitGodotsIn(path);
  const r = await sh(`git worktree remove --force ${JSON.stringify(path)}${branch ? ` && git branch -D ${branch}` : ""}`, LIVE);
  return { quit, out: r.out, code: r.code };
}

/** Install every TOOL_COPIES file (and tools/ file named like a ~/.local/bin command) that changed in live since
 *  `since`: brepl modules through writeModule (build-checked), the rest copied (keeping the mode). */
export async function installTools(since: string) {
  const changed = (await sh(`git diff --name-only ${since} HEAD -- tools addons/gdev`  /* every TOOL_COPIES source, not just tools/ (the gdev addon's gdev_main.gd is one) */, LIVE)).out.split("\n").filter(Boolean);
  const done: string[] = [];
  for (const rel of changed) {
    let dest = Object.entries(TOOL_COPIES).find(([, r]) => r === rel)?.[0];
    if (!dest && rel.split("/").length === 2 && (await stat(join(BIN, rel.slice(6))).catch(() => null))) dest = join(BIN, rel.slice(6));
    if (!dest) continue;
    let src = join(LIVE, rel);
    // The installed copy may carry live edits the repo never got (2026-10-30: a landing reinstalled tools/brepl-dev.ts
    // from a branch and wiped two dev.ts fixes made after that branch started). Never overwrite them: 3-way merge
    // (the old repo copy is the base); on a conflict leave the installed file alone and say so.
    const cur = await readFile(dest, "utf8").catch(() => null);
    const base = (await sh(`git show ${since}:${rel}`, LIVE)).out;
    const neu = await readFile(src, "utf8");
    if (cur === neu) { done.push(`${rel}: installed copy already up to date`); continue; }  // nothing to install or restart
    if (cur !== null && cur !== neu && cur.trimEnd() !== base.trimEnd()) {
      const tmp = `/tmp/install-${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}-${rel.replace(/\//g, "_")}`;
      await writeFile(tmp + ".cur", cur); await writeFile(tmp + ".base", base + "\n"); await writeFile(tmp + ".new", neu);
      const m = await sh(`git merge-file -p ${tmp}.cur ${tmp}.base ${tmp}.new > ${tmp}.out`);
      if (m.code !== 0) { done.push(`${rel}: NOT installed: the installed copy has edits the repo lacks and they conflict (merge by hand, then commit the copy)`); continue; }
      src = tmp + ".out";
      done.push(`${rel}: merged with live edits the repo lacked (commit ${rel} from the installed copy)`);
    }
    if (/\/\.local\/share\/brepl\/[^/]+\.ts$|\/gdev\/godot\.ts$/.test(dest)) {
      try { await (globalThis as any).writeModule(dest, await readFile(src, "utf8")); } catch (e) { done.push(`${rel}: NOT installed (${String(e).slice(0, 200)})`); continue; }
    // atomic (copy beside it, then rename): a bash script reads its file as it runs, and an in-place overwrite made a
    // running duo-catch-up (every 2 min, ~2 min long) carry on in the middle of the new text (2026-12-02)
    } else await sh(`cp --preserve=mode ${JSON.stringify(src)} ${JSON.stringify(dest + ".installing")} && mv -f ${JSON.stringify(dest + ".installing")} ${JSON.stringify(dest)}`);
    done.push(`${rel} -> ${dest.replace(HOME, "~")}`);
    // A new or changed systemd unit does nothing until systemd reloads it, and a new timer until it is enabled
    // (2026-11-12: duo-nightly-tests.timer had to be enabled by hand after its landing).
    if (dest.includes("/.config/systemd/user/")) {
      const unit = dest.split("/").pop()!;
      const r = await sh(`systemctl --user daemon-reload${unit.endsWith(".timer") ? ` && systemctl --user enable --now ${unit} 2>&1 | tail -1; systemctl --user is-active ${unit}` : ""}`);
      done.push(`systemd reloaded${unit.endsWith(".timer") ? `, ${unit}: ${r.out.split("\n").pop()}` : ""}`);
    }
    // A running user service still executes the OLD copy (2026-11-11: duo-telemetry-recv): restart every active
    // service whose unit runs this file.
    if (dest.startsWith(BIN)) {
      const name = dest.slice(BIN.length + 1);
      const units = (await sh(`grep -l -E "(%h|\\$HOME|${HOME})/\\.local/bin/${name}( |$)" ~/.config/systemd/user/*.service 2>/dev/null`)).out.split("\n").filter(Boolean);
      for (const u of units) {
        const unit = u.split("/").pop()!;
        if ((await sh(`systemctl --user is-active ${unit}`)).out !== "active") continue;
        // Never restart the brepl we're running in (2026-11-13: a landing of tools/brepl restarted brepl.service and
        // killed its own dev.land job, so the result never reached the channel). Say so; restart it by hand.
        if (Number((await sh(`systemctl --user show -p MainPID --value ${unit}`)).out) === process.pid) {
          const msg = `${unit} runs the new ${name} only after a restart: NOT restarting it from inside itself (it would kill every running job, this landing too). When nothing important is running: brepl --restart`;
          done.push(msg); (globalThis as any).send?.("⚠ brepl", msg);
          continue;
        }
        const r = await sh(`systemctl --user restart ${unit} && systemctl --user is-active ${unit}`);
        done.push(`restarted ${unit}: ${r.out}`);
      }
    }
  }
  return done;
}

// --- Landing a finished game branch (the deploy steward's loop) ----------------------------------------------------

const rport = () => 20000 + Math.floor(Math.random() * 10000);

/** Long guard bots (2026-11-11): the regular bots end before relics + crowded rooms meet, so a THORN ARMOR script
 *  error lived on main for days. dev.land runs these when a branch touches the game (or lands it as botId);
 *  dev.guard(game) runs them by hand. Each must end with BOT RESULT: PASS, no SCRIPT ERROR, no res:// engine ERROR. */
/** Shared-code checks dev.land runs when the branch changes a matching path (run in staging). */
export const PATH_CHECKS: { name: string; paths: RegExp; cmd: string; pass: string }[] = [
  { name: "telemetry-push", paths: /core\/telemetry|tools\/duo-telemetry-recv|tools\/telemetry-push-test|core\/services\.gd/, cmd: "tools/telemetry-push-test .", pass: "PASS telemetry-push-test" },
  // LAN updates between machines: a plain update (a) and a machine leaving mid-transfer (j); the whole suite runs nightly.
  { name: "lan-update", paths: /core\/lan_update|core\/lobby_send\.gd|tools\/lan-update-test|tests\/lan_update_bot/, cmd: "tools/lan-update-test a j", pass: "BOT RESULT: PASS" },
];

export const LAND_GUARDS: Record<string, { name: string; scene: string; env: Record<string, string>; quitAfter: number; timeout: number }[]> = {
  dungeon_delve: [{ name: "deep-relics", scene: "res://tests/dungeon_delve_bot.tscn", quitAfter: 108000, timeout: 1500,
    env: { DD_MODE: "brave", DD_FLOOR: "8", BOT_GOAL: "guard", DD_RELICS: "all", BOT_PLAYERS: "4", DD_SEED: "111", BOT_END: "1700" } }],
};

/** Networked guard runs (2026-12-01): bugs that only show with a host and a joining machine (Dungeon Delve seed 432278:
 *  a TV machine's stale hero spot woke the next floor's room 2 behind a puzzle door, so the party was stranded with a
 *  blank guide; a VR host's knight got 0 hits and a BOT_GOAL host left before its joiner). dev.land runs them (in
 *  staging, tools/multibot.ts) when a branch touches the game; dev.netGuard(game) runs them by hand. */
export const NET_GUARDS: Record<string, { name: string; scene: string; joiners: number; seconds: number; env?: Record<string, string>;
  hostEnv?: Record<string, string>; joinEnv?: Record<string, string> }[]> = {
  dungeon_delve: [
    { name: "net-vr-432278", scene: "res://tests/dungeon_delve_bot.tscn", joiners: 1, seconds: 300, env: { DD_SEED: "432278" },
      hostEnv: { DD_MODE: "brave", BOT_VR: "1", BOT_END: "260" }, joinEnv: { BOT_END: "235" } },
    { name: "net-vr-floor", scene: "res://tests/dungeon_delve_bot.tscn", joiners: 1, seconds: 240,
      hostEnv: { DD_MODE: "brave", BOT_VR: "1", BOT_GOAL: "floor" } },
  ],
};

export async function netGuardRun(ng: (typeof NET_GUARDS)[string][number], project = STAGE) {
  const t0 = Date.now();
  const g = await runGroup({ scene: ng.scene, project, joiners: ng.joiners, seconds: ng.seconds, env: ng.env, hostEnv: ng.hostEnv, joinEnv: ng.joinEnv, quiet: true });
  const bad = g.machines.filter((m: any) => !m.pass).map((m: any) => `${m.machine}: ${m.result} ${[...m.failed, ...m.errors].slice(0, 3).join("; ")}`);
  for (const [k, a] of Object.entries(g.agree) as [string, any][]) if (!a.ok) bad.push(`agree ${k}: ${a.values.join(" / ")}`);
  const pass = g.pass && bad.length === 0;
  return { pass, summary: `${pass ? "ok" : "FAIL"} ${g.machines.map((m: any) => `${m.machine} ${m.result}`).join(", ")} (${Math.round((Date.now() - t0) / 1000)} s, /tmp/multibot-${g.port})${bad.map(b => "\n  " + b).join("")}` };
}

/** Run a game's networked guard runs now (in staging, or project). */
export async function netGuard(game: string, project = STAGE) {
  const out: Record<string, string> = {};
  for (const ng of NET_GUARDS[game] ?? []) out[ng.name] = (await netGuardRun(ng, project)).summary;
  return out;
}

export async function guardRun(gb: (typeof LAND_GUARDS)[string][number], project = STAGE) {
  const env = Object.entries(gb.env).map(([k, v]) => `${k}=${v}`).join(" ");
  const t0 = Date.now();
  const o = (await sh(`${env} DUO_PORT=${rport()} timeout ${gb.timeout} godot-test --headless --path . --fixed-fps 60 --quit-after ${gb.quitAfter} ${gb.scene} 2>&1`, project)).out;
  const errs = [...o.split("\n").filter(l => /SCRIPT ERROR/.test(l)), ...engineErrors(o)];
  const result = o.split("\n").filter(l => /BOT RESULT/.test(l)).pop() ?? "no BOT RESULT";
  const pass = /BOT RESULT: PASS/.test(result) && !/stopped at the --quit-after/.test(result) && errs.length === 0;
  return { pass, summary: `${pass ? "ok" : "FAIL"} ${result.trim()} (${Math.round((Date.now() - t0) / 1000)} s)${errs.slice(0, 3).map(e => "\n  " + e).join("")}` };
}

/** Run a game's long guard bots now (in staging, or project). */
export async function guard(game: string, project = STAGE) {
  const out: Record<string, string> = {};
  for (const gb of LAND_GUARDS[game] ?? []) out[gb.name] = (await guardRun(gb, project)).summary;
  return out;
}

/** Land a finished branch: merge it into the permanent merge worktree (~/GodotProjects/wt-merge, branch merge-arcade),
 *  check live == staging, copy into staging, run its gen tests + bot_end_test + core_math, the Deck bot
 *  (DECK_BOT_ONLY=botId), the arcade bot, botId networked (180 s) and otherBots; then duo-deploy + duo-deploy-deck,
 *  merge merge-arcade into live main, fast-forward wt-merge, remove the branch's worktree (~/GodotProjects/wt-<branch>)
 *  and branch. Stops (nothing deployed) with {stop, ...} on a conflict, live/staging drift, or any failing test
 *  (story_pictures_test always runs: pictures belong in games/<game>/story_pictures.gd). */
/** Repo-wide guard tests every landing runs (2026-11-11: gen_budget_test failed on main unnoticed because no landing
 *  ran it; each of these took < 45 s on all of main then). lan_update_test stays out: it compiles a deliberately broken
 *  script, whose expected "Parse Error" would read as a SCRIPT ERROR here. */
export const REPO_GUARDS = ["vr_watch_test", "gen_budget_test", "who_test", "who_net_test", "classic_seats_test", "menu_test", "party_stale_press_test", "bg_gen_test", "engine_sys_test", "engine_ui_test", "pause_banner_test", "contrast_test", "vr_wrist_menu_test", "bot_phase_watch_test", "season_override_test", "vertex_color_srgb_test", "net_mode_sync_test", "forced_mode_test", "thread_quit_test", "telemetry_coverage_test", "see_through_prio_test", "shared_scripts_test", "story_queue_test", "arcade_frame_time_test", "pick_pull_test", "first_goal_test", "gdev_reload_test", "lobby_send_test", "open_game_test", "warp_hold_test"];

/** Lone flat player (2026-11-11, cove-deep2: a lone Deck gunner ran out of cannonballs, a solo VR host stayed in
 *  practice forever): ONE Deck player, no VR, nobody else (DUO_SOLO=1 DUO_MACHINE_KIND=deck BOT_PLAYERS=1), the
 *  game's own bot for 120 s game time. Fails on a failed check, a SCRIPT / res:// engine error, no BOT RESULT, or a
 *  FROZEN game: the bot's last 8 status lines (timestamps stripped) all the same, i.e. ~30 s with nothing changing
 *  (stuck on a results screen, waiting forever for a second player, sandbox with an idle bot). A bot must keep
 *  playing to its end, so a frozen tail is a game softlock or a bot that stopped acting: fix whichever it is.
 *  rounds = RUN lines before the BOT RESULT (rounds that really finished). */
export async function loneRun(id: string, project = STAGE) {
  const lr = await sh(`DUO_SOLO=1 DUO_MACHINE_KIND=deck BOT_PLAYERS=1 DUO_PORT=${rport()} timeout 300 godot-test --headless --path . --fixed-fps 60 --quit-after 7200 res://tests/${id}_bot.tscn 2>&1`, project);
  const o = lr.out;
  const lines = o.split("\n");
  const end = lines.findIndex(l => /BOT RESULT/.test(l));
  const before = lines.slice(0, end < 0 ? lines.length : end);
  const status = before.filter(l => /^(\[\s*[\d.]+s\]\s*)?(BOT\b|t=\d)/.test(l) && !/BOT (RESULT|ASSERT|CUES)|SCRIPT/.test(l))
    .map(l => l.replace(/^\[\s*[\d.]+s\]\s*/, "").replace(/\bt=[\d.]+\s*/, "").trim());
  const tail = status.slice(-8);
  const frozen = tail.length >= 8 && tail.every(x => x === tail[0]);
  const rounds = before.filter(l => l.startsWith("RUN: ")).length;
  const errs = [...lines.filter(l => /SCRIPT ERROR/.test(l)), ...engineErrors(o), ...(lr.code !== 0 ? [`exit ${lr.code} (crashed at quit?)`] : [])];
  const result = lines.filter(l => /BOT RESULT/.test(l)).pop() ?? "no BOT RESULT";
  const pass = /BOT RESULT: PASS/.test(result) && errs.length === 0 && !frozen && (rounds > 0 || status.length >= 3);
  return { id, pass, rounds, frozen, summary: `${pass ? "ok" : "FAIL"} ${result.trim()} rounds=${rounds}${frozen ? " FROZEN: " + tail[0].slice(0, 100) : ""}${status.length < 3 && !rounds ? " (no status lines and no finished round: can't tell it plays)" : ""}${errs.slice(0, 3).map(e => "\n  " + e).join("")}` };
}

/** Sweep the lone-flat check over games (default every game with a bot), 2 at a time. */
export async function lone(ids?: string[], project = STAGE) {
  const all: string[] = ids ?? [];
  if (!ids) for (const id of await bots.list()) if (await stat(join(project, "games", id)).then(() => true, () => false)) all.push(id);
  const out: any[] = []; let next = 0;
  await Promise.all([0, 1].map(async () => { while (next < all.length) out.push(await loneRun(all[next++], project)); }));
  out.sort((a, b) => a.id.localeCompare(b.id));
  return { fail: out.filter(r => !r.pass).map(r => `${r.id}: ${r.summary}`), table: out.map(r => `${r.id.padEnd(18)} ${r.summary.split("\n")[0]}`).join("\n") };
}

/** Landing tests must stay quick (2026-11-12: kart_trackgen_test ~220 s and dungeon_delve_floors_test ~130 s made every
 *  landing that ran them long). dev.land records any test over SLOW_TEST_S in ~/.cache/duo-arena/slow-tests.json and
 *  dev.debt reports it until the test file changes: give it a quick mode (Seeded.test_count / Seeded.sampled, GEN_QUICK=1);
 *  the nightly full sweep (dev.nightly, duo-nightly-tests.timer) keeps the full coverage. */
export const SLOW_TEST_S = 60;
const SLOW_FILE = join(HOME, ".cache/duo-arena/slow-tests.json");
const NIGHTLY = join(HOME, ".cache/duo-arena/nightly/latest.json");
async function noteSlowTest(test: string, secs: number, branch: string) {
  const all = JSON.parse(await readFile(SLOW_FILE, "utf8").catch(() => "{}"));
  all[test] = { secs, branch, at: new Date().toISOString().slice(0, 16) };
  await writeFile(SLOW_FILE, JSON.stringify(all, null, 1));
}

/** The full test sweep now (what duo-nightly-tests.timer runs at 03:30): every tests/*_test.gd (or `tests`) on a
 *  snapshot of live main, every seed and date. Long (~15-30 min): run it in bg(). Returns the summary line. */
export async function nightly(tests: string[] = []) {
  return (await sh(`duo-nightly-tests ${tests.join(" ")} 2>&1 | tail -1`)).out;
}

/** The worktree that has `branch` checked out (git worktree list), else ~/GodotProjects/wt-<branch>. Agents name their
 *  worktrees freely (2026-11-12: deep-kart2 lived in wt-deep-kart and dev.land stopped with "not a git repository"). */
export async function branchDir(branch: string): Promise<string> {
  const wl = (await sh("git worktree list --porcelain", LIVE)).out;
  for (const blk of wl.split("\n\n")) {
    const p = blk.match(/^worktree (.+)$/m)?.[1];
    if (p && blk.split("\n").some(l => l.trim() === `branch refs/heads/${branch}`)) return p;
  }
  return join(GP, `wt-${branch}`);
}

/** Pre-land step: every tracked .gd on the branch gets its .uid committed ON THE BRANCH (agents kept forgetting new
 *  .uid files: marble-deep2, paint-deep2, 2026-11-11/12). Runs the import in the branch's worktree when a .uid is
 *  missing on disk, then commits exactly those .uid paths (never the agent's other work) with a visible log line.
 *  Returns {stop} (land keeps refusing) if the import fails or a .uid is still missing afterwards. */
export async function commitMissingUids(bdir: string, branch: string): Promise<{ stop?: string, out?: string, note?: string }> {
  const say = (t: string) => { console.log(t); (globalThis as any).send?.(`land ${branch}`, t); };
  // sh() runs a missing cwd in HOME (removed worktrees): never import or commit there.
  if (!(await stat(join(bdir, ".git")).then(() => true, () => false))) return { stop: "missing-uid", out: `${bdir}: not a git worktree, so its .uid files can't be checked (is the branch checked out somewhere else?)` };
  const listMissing = async () => (await sh(`git ls-files '*.gd' | while read f; do [ -n "$(git ls-files "$f.uid")" ] || echo "$f"; done`, bdir)).out.split("\n").filter(Boolean);
  let missing = await listMissing();
  if (!missing.length) return {};
  const onDisk = async (f: string) => stat(join(bdir, f + ".uid")).then(() => true, () => false);
  let imported = "";
  if ((await Promise.all(missing.map(onDisk))).some(x => !x)) {
    say(`${branch}: ${missing.length} script(s) have no .uid in git; importing in ${bdir.replace(HOME, "~")} to make them`);
    const imp = await sh(`DUO_PORT=${rport()} timeout 600 godot-test --headless --path . --import 2>&1 | tail -3; echo exit=\${PIPESTATUS[0]}`, bdir);
    imported = imp.out;
    if (!/exit=0/.test(imp.out)) return { stop: "missing-uid", out: `${bdir}: import to make missing .uid files failed:\n${imp.out}\nmissing: ${missing.slice(0, 10).join(", ")}` };
  }
  const have: string[] = [];
  for (const f of missing) if (await onDisk(f)) have.push(f + ".uid");
  if (have.length) {
    const c = await sh(`git add -- ${have.map(x => `'${x}'`).join(" ")} && git commit -q -m "Add missing .uid files (dev.land pre-land import)" -- ${have.map(x => `'${x}'`).join(" ")} 2>&1; echo exit=$?`, bdir);
    if (!/exit=0/.test(c.out)) return { stop: "missing-uid", out: `${bdir}: committing the missing .uid files failed:\n${c.out}` };
  }
  missing = await listMissing();
  if (missing.length) return { stop: "missing-uid", out: `${bdir}: still no .uid after import (${imported.trim().split("\n").pop()}):\n${missing.slice(0, 10).join("\n")}` };
  const note = `committed ${have.length} missing .uid file(s) on ${branch}: ${have.slice(0, 6).join(", ")}${have.length > 6 ? " ..." : ""}`;
  say(`${branch}: ${note}`);
  return { note };
}

export async function land(branch: string, genTests: string[], botId: string, otherBots: string[], msg: string) {
  // Wrong arguments fail loudly before anything is merged (2026-11-26: dev.land('x', [], null, ...) merged, then
  // crashed in join(STAGE, "games", null) mid-landing). Tools / core landings pass botId 'arcade_lobby'.
  if (typeof branch !== "string" || !branch) return { stop: "args", out: "dev.land: branch must be a branch name" };
  if (typeof botId !== "string" || !botId) return { stop: "args", out: "dev.land: botId must be a game id, or 'arcade_lobby' for a tools / core landing" };
  genTests ??= []; otherBots ??= []; msg ??= branch;
  if (!Array.isArray(genTests) || !Array.isArray(otherBots)) return { stop: "args", out: "dev.land: genTests and otherBots must be arrays of test / bot ids" };
  // A landing that stopped leaves its merge in wt-merge (and its files in staging) for a retry. Landing a DIFFERENT
  // branch next must not carry it along (2026-10-31: a tools-only landing nearly deployed saga-deep, whose tests had
  // failed): start again from main, staging included.
  // (addons/gdev too: staging kept an old gdev control.gd, 2026-11-12.)
  // Staging = the repo as the TV runs it: addons/boot (services: QuitAfter, VrViewWatch, SafeApply...) and project.godot
  // (its Boot autoload) too, not just the deployed dirs (2026-10-31: staging had no Boot, so no bot ran with services).
  const stale = (await sh("git log --merges --first-parent --format=%s main..merge-arcade", join(GP, "wt-merge"))).out.split("\n").filter(Boolean);
  if (stale.some(s => !s.includes(`'${branch}'`))) {
    await sh("git merge --abort 2>/dev/null; git reset -q --hard main", join(GP, "wt-merge"));
    await sh(`for d in ${DEPLOYED.join(" ")} tools addons/boot addons/gdev; do rsync -a --delete --exclude '*.import' --exclude '__pycache__' wt-merge/$d/ .duo-arena-stage/$d/; done; cp wt-merge/arcade.tscn .duo-arena-stage/; rsync -a --delete wt-merge/docs/ .duo-arena-stage/docs/; for f in ${STAGE_ROOT_FILES.join(" ")}; do [ -e wt-merge/$f ] && cp wt-merge/$f .duo-arena-stage/; done; sed 's|^config/name="Duo Arena"$|config/name="Duo Arena Stage"|' wt-merge/project.godot > .duo-arena-stage/project.godot`, GP);
  }
  // The branch's worktree must be fully committed: land merges the BRANCH, so anything uncommitted (an edit, or an
  // untracked .uid / .gd a re-import made) would silently stay behind (2026-11-11: marble-deep2's
  // marble_maze_deep_test.gd.uid; land used to print tracked changes only and carry on).
  const bdir = await branchDir(branch);
  // Missing .uid files are made and committed on the branch first (visible log line); refusal kept if that fails.
  const uidFix = await commitMissingUids(bdir, branch);
  if (uidFix.stop) return { stop: uidFix.stop, out: uidFix.out };
  const dirty = (await sh(`git status --porcelain | head -5`, bdir)).out.trim();
  if (dirty) return { stop: "uncommitted", out: `${bdir} has uncommitted files (commit them on the branch, or ask its agent):\n${dirty}` };
  // Every script carries its .uid in git: a missing one is made by each machine's next import, so live and the
  // devices get untracked files and different uids (2026-11-12: paint-deep2's tests/paint_and_guess_deep_test.gd.uid).
  const m = await sh(`cd ${GP}/wt-merge && git merge --no-edit ${branch} 2>&1 | tail -1; git diff --name-only --diff-filter=U`);
  // (tail -1 of a conflicted merge is "Automatic merge failed...", not CONFLICT: party-deep's whats_new conflict
  // once went on to the tests with its markers in, 2026-10-31. The unmerged-files list after it is the sure sign.)
  if (/CONFLICT|fatal|Automatic merge failed|error:/.test(m.out) || (await sh("git diff --name-only --diff-filter=U", join(GP, "wt-merge"))).out.trim())
    return { stop: "merge", out: m.out + "\n(resolve in ~/GodotProjects/wt-merge and commit, or git merge --abort there)" };
  // (checked on the merge: a branch made before main got a missing .uid shouldn't be blamed for it)
  const noUid = (await sh(`git ls-files '*.gd' | while read f; do [ -n "$(git ls-files "$f.uid")" ] || echo "$f"; done | head -5`, join(GP, "wt-merge"))).out.trim();
  if (noUid) { await sh("git reset -q --hard main", join(GP, "wt-merge")); return { stop: "missing-uid", out: `${bdir}: scripts with no .uid in git (run godot-test --headless --path . --import there, then commit the .uid files):\n${noUid}` }; }
  const drift = await sh(`for d in ${DEPLOYED.join(" ")}; do diff -rq --exclude='*.uid' --exclude='*.import' duo-arena/$d .duo-arena-stage/$d; done`, GP);
  // A retry after a stopped landing (a flaky bot, a fix committed in wt-merge): live is clean and every file where
  // staging differs from live is one merge-arcade changes (so it came from the earlier copy), not someone's edit.
  let retry = false;
  if (drift.out.trim() && !(await sh(`git status --porcelain -- ${DEPLOYED.join(" ")} | grep -v '\\.uid$'`, LIVE)).out) {
    const ours = new Set((await sh("git diff --name-only main merge-arcade", join(GP, "wt-merge"))).out.split("\n").filter(Boolean));
    const differing = [...drift.out.matchAll(/^Files duo-arena\/(\S+) and|^Only in \.duo-arena-stage\/(\S+): (\S+)|^Only in duo-arena\/(\S+): (\S+)/gm)]
      .map(m => m[1] ?? (m[2] ? `${m[2]}/${m[3]}` : `${m[4]}/${m[5]}`));
    retry = differing.length > 0 && differing.every(f => ours.has(f) || [...ours].some(o => o.startsWith(f + "/")));
  }
  if (drift.out.trim() && !retry) return { stop: "live!=stage", out: drift.out };
  await sh(`for d in ${DEPLOYED.join(" ")} tools addons/boot addons/gdev; do rsync -a --delete --exclude '*.import' --exclude '__pycache__' wt-merge/$d/ .duo-arena-stage/$d/; done; cp wt-merge/arcade.tscn .duo-arena-stage/; rsync -a --delete wt-merge/docs/ .duo-arena-stage/docs/; for f in ${STAGE_ROOT_FILES.join(" ")}; do [ -e wt-merge/$f ] && cp wt-merge/$f .duo-arena-stage/; done; sed 's|^config/name="Duo Arena"$|config/name="Duo Arena Stage"|' wt-merge/project.godot > .duo-arena-stage/project.godot`, GP);
  const out: Record<string, string> = {};
  if (uidFix.note) out["uid-autocommit"] = uidFix.note;
  let ok = true;
  // story_pictures_test always: it pins core/story_card.gd SHARED_PICTURES (a game's pictures belong in its own
  // games/<game>/story_pictures.gd) and catches one name drawn by two games. progress_test always: a deepened game
  // without games/<game>/progress.gd would be missing from the arcade's Family Trophy Hall. whats_new_test always: a
  // game with a fresh feature commit needs an entry on the lobby's What's New board (arcade/whats_new.gd).
  // shared_picks_test always (once it exists): a game must build picks with core/pick_orbs.gd, attack tells with
  // core/warn_rings.gd and show modes as PickOrbs.mode() (one GENTLE / BRAVE / HARD look everywhere).
  const sharedPicks = await stat(join(STAGE, "tests/shared_picks_test.gd")).then(() => ["shared_picks_test"], () => [] as string[]);
  // Every test of the game being landed runs, not just the ones named (2026-11-12: dodge-deep2 named its deep test only
  // and dodge_ball_gen_test was skipped): tests/<botId>_*test.gd.
  const own = (await readdir(join(STAGE, "tests")).catch(() => [] as string[])).filter(f => f.startsWith(`${botId}_`) && f.endsWith("_test.gd")).map(f => f.slice(0, -3));
  for (const t of [...new Set([...genTests, ...own, "story_pictures_test", "progress_test", "whats_new_test", "layout_check_test", "vr_view_check_test", "bot_end_test", "core_math_test", ...REPO_GUARDS, ...sharedPicks])].filter(Boolean)) {
    // A REPO_GUARDS test whose branch hasn't landed yet (an agent adds its guard to the live dev.ts first, 2026-11-11:
    // contrast_test / vr_wrist_menu_test) can't run here: say so in the results instead of failing every landing.
    // Only REPO_GUARDS may be missing; a missing gen test or core guard still fails below.
    if (REPO_GUARDS.includes(t) && !genTests.includes(t) && !(await stat(join(STAGE, `tests/${t}.gd`)).then(() => true, () => false))) { out[t] = "not in this tree yet (its branch hasn't landed): not run"; continue; }
    // A test with a scene (extends Node, e.g. engine_ui_test) runs as that scene; a SceneTree script runs with -s.
    const scene = await stat(join(STAGE, `tests/${t}.tscn`)).then(() => true, () => false);
    const how = scene ? `--fixed-fps 60 res://tests/${t}.tscn`  /* ends itself (exit code = failures); timeout 600 caps it */ : `-s res://tests/${t}.gd`;
    // GEN_QUICK=1: generator tests check today's sample of seeds/dates (core/seeded.gd Seeded.quick()); the nightly
    // full sweep (tools/duo-nightly-tests) checks them all. A landing test over SLOW_TEST_S is flagged (dev.debt).
    const t0 = Date.now();
    out[t] = (await sh(`GEN_QUICK=1 DUO_PORT=${rport()} timeout 600 godot-test --headless --path . ${how} 2>&1 | grep -v OpenXR | grep -E "PASS|FAIL|SCRIPT ERROR" | awk '/SCRIPT ERROR/ && !e {f=$0; e=1} {l[NR]=$0} END {if (e) print f; for (i=NR-2; i<=NR; i++) if (i>0) print l[i]}'; echo exit=\${PIPESTATUS[0]}`, STAGE)).out;  // (the FIRST SCRIPT ERROR always shows: a compile error early in a test that then prints several PASS lines slipped past tail -3, deep3-marble 2026-11-19)
    const secs = Math.round((Date.now() - t0) / 1000);
    out[t] += ` (${secs} s)`;
    if (secs > SLOW_TEST_S) { out[t] += ` SLOW: over ${SLOW_TEST_S} s in a landing`; await noteSlowTest(t, secs, branch); }
    // Every test prints an explicit verdict, -s scripts too (paper_planes_sky_test exited 0 with only a count line,
    // 2026-11-11; tests/bot_end_test.gd fails a tests/*_test.gd with no PASS line in its code).
    if (!/PASS/.test(out[t])) out[t] += " (no PASS line)";
    ok &&= /exit=0/.test(out[t]) && !/FAIL|SCRIPT ERROR|no PASS line/.test(out[t]);
  }
  // The Deck bot checks games only: for a non-game botId (arcade_lobby: a tools / core landing) DECK_BOT_ONLY matches
  // nothing, and since BotEnd counts checks (0 checks = FAIL, 2026-11-12) that failed every tools-only landing.
  const isGame = await stat(join(STAGE, "games", botId)).then(() => true, () => false);
  if (isGame) {
    const deckRun = await sh(`DECK_BOT_ONLY=${botId} DUO_PORT=${rport()} timeout 300 godot-test --headless --path . --fixed-fps 60 --quit-after 6000 res://tests/deck_bot.tscn 2>&1`, STAGE);
    const deckOut = deckRun.out;
    out.deck = deckOut.split("\n").filter(l => /BOT RESULT|SCRIPT ERROR/.test(l)).slice(-3).join("\n") + engineErrors(deckOut).slice(0, 3).map(e => `\nSCRIPT ERROR (engine): ${e}`).join("");
    if (/\(0 checks/.test(out.deck)) out.deck += " (no Deck checks ran for this game)";
    // A run that says PASS but exits non-zero crashed at quit (2026-11-14: Penalty Shootout's heap corruption): FAIL.
    if (deckRun.code !== 0) out.deck += `\nSCRIPT ERROR (exit): exit ${deckRun.code} (crashed at quit?)`;
    ok &&= /BOT RESULT: PASS/.test(out.deck) && !/SCRIPT ERROR|no Deck checks/.test(out.deck);
  } else out.deck = `not run: ${botId} is not a game (the Deck bot checks games)`;
  // Solo VR: the Frame hosting with no TV machine is a real way the family plays, and new bot checks kept assuming TV
  // players there (2026-11-11: 8 games, then treasure-deep2's "map pieces were dug up"). Run the game's bot that way.
  if (isGame && await stat(join(STAGE, `tests/${botId}_bot.tscn`)).then(() => true, () => false)) {
    const soRun = await sh(`DUO_HOST=1 BOT_VR=1 BOT_END=62 DUO_PORT=${rport()} timeout 200 godot-test --headless --path . --fixed-fps 60 --quit-after 3600 res://tests/${botId}_bot.tscn 2>&1`, STAGE);
    const so = soRun.out;
    const soErr = [...so.split("\n").filter(l => /SCRIPT ERROR/.test(l)), ...engineErrors(so), ...(soRun.code !== 0 ? [`exit ${soRun.code} (crashed at quit?)`] : [])];
    out.solo_vr = (so.split("\n").filter(l => /BOT RESULT/.test(l)).pop() ?? "no BOT RESULT") + soErr.slice(0, 3).map(e => "\n" + e).join("");
    ok &&= /BOT RESULT: PASS/.test(out.solo_vr) && soErr.length === 0;
    // Seated / short VR player (eyes 1.15 m: the little ones): a pick row sinking into a drum kit and a fake head 0.4 m
    // too low only showed seated (2026-11-12: Rhythm Band, Dodge Ball, Paint and Guess).
    const seRun = await sh(`DUO_HOST=1 BOT_VR=1 BOT_VR_SEATED=1 BOT_END=62 DUO_PORT=${rport()} timeout 200 godot-test --headless --path . --fixed-fps 60 --quit-after 3600 res://tests/${botId}_bot.tscn 2>&1`, STAGE);
    const se = seRun.out;
    const seErr = [...se.split("\n").filter(l => /SCRIPT ERROR/.test(l)), ...engineErrors(se), ...(seRun.code !== 0 ? [`exit ${seRun.code} (crashed at quit?)`] : [])];
    out.seated_vr = (se.split("\n").filter(l => /BOT RESULT/.test(l)).pop() ?? "no BOT RESULT") + seErr.slice(0, 3).map(e => "\n" + e).join("");
    ok &&= /BOT RESULT: PASS/.test(out.seated_vr) && seErr.length === 0;
    // Lone flat player: one Deck player, no VR, nobody else, must reach real play and keep going (loneRun above).
    const lr = await loneRun(botId);
    out.lone_flat = lr.summary;
    ok &&= lr.pass;
  }
  const res: string[] = [];
  for (const [id, o] of [["arcade", {}], [botId, { net: true, joiners: 1, seconds: 180 }], ...otherBots.map(x => [x, {}])] as [string, any][]) {
    process.env.DUO_PORT = String(rport());
    try {
      const r = await bots.run(id, o);
      ok &&= r.pass;
      res.push(`${id}: ` + r.runs.map((x: any) => `${x.mode}:${x.pass ? "ok" : "FAIL"} ${x.result} ${(x.failed || []).join(";")} ${(x.errors || []).join(";")}`).join(" | "));
    } finally { delete process.env.DUO_PORT; }
  }
  // Checks for shared code a landing touches (PATH_CHECKS): e.g. the telemetry push end to end.
  for (const pc of PATH_CHECKS) {
    if (!pc.paths.test((await sh("git diff --name-only main merge-arcade", join(GP, "wt-merge"))).out)) continue;
    const r = await sh(`timeout 300 ${pc.cmd} 2>&1 | tail -3`, STAGE);
    out[`check:${pc.name}`] = r.out;
    ok &&= r.code === 0 && new RegExp(pc.pass).test(r.out);
  }
  // Long guard bots for games whose deep errors only show far into a run (LAND_GUARDS): run when the branch touches
  // the game or lands it as botId.
  const touched = (await sh("git diff --name-only main merge-arcade", join(GP, "wt-merge"))).out;
  for (const [game, guards] of Object.entries(LAND_GUARDS)) {
    if (botId !== game && !touched.includes(`games/${game}/`)) continue;
    for (const gb of guards) {
      const r = await guardRun(gb);
      out[`guard:${gb.name}`] = r.summary;
      ok &&= r.pass;
    }
  }
  for (const [game, nguards] of Object.entries(NET_GUARDS)) {
    if (botId !== game && !touched.includes(`games/${game}/`)) continue;
    for (const ng of nguards) {
      const r = await netGuardRun(ng);
      out[`netguard:${ng.name}`] = r.summary;
      ok &&= r.pass;
    }
  }
  if (!ok) return { stop: "tests", out, res };
  // The message goes through a file: JSON.stringify'd "\n" stays a literal backslash-n inside bash quotes
  // (2026-10-29: a merge subject read "...tests)\n\nCo-Authored-By...").
  // msg = one subject line: duo-deploy adds the trailers (a multi-line msg once landed as one subject with literal \n).
  const msgFile = join(GP, "wt-merge/.git-land-msg");
  await writeFile(msgFile, `Merge branch 'merge-arcade' (${branch}: uids, tests)\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\nClaude-Session: https://claude.ai/code/session_01UPzLapMn8qMpWGwygUaPCg\n`);
  const d = await sh(`duo-deploy ${JSON.stringify(String(msg).split("\n")[0].trim())} 2>&1 | grep -v offline | tail -4; [ \${PIPESTATUS[0]} -eq 0 ] || { echo "DEPLOY REFUSED by duo-deploy: live main not merged"; exit 1; }; duo-deploy-deck 2>&1 | grep -v offline | tail -4; cd ${LIVE} && git merge -q --no-edit merge-arcade -F ${msgFile} && rm -f ${msgFile} && cd ../wt-merge && git merge -q --ff-only main && echo MERGED; cd ${LIVE} && git log --oneline -2 | cut -c1-60; ( git push -q origin main >/dev/null 2>&1 || echo "⚠ github: push after land failed" | brepl --pipe github >/dev/null 2>&1 & )`);
  // The branch's worktree goes only after its Godots quit (an agent's offscreen run may still be up).
  const rm = /MERGED/.test(d.out) ? await removeWorktree(bdir, branch) : { quit: [], out: "not removed: the merge into main didn't finish" };
  // Tools the branch changed in the repo (tools/multibot.ts, tools/brepl-dev.ts, ...) get installed where they run,
  // so the repo copy and the installed one never drift (2026-10-30: late-join's multibot.ts --late sat uninstalled).
  const installed = /MERGED/.test(d.out) ? await installTools(`${(await sh("git rev-parse HEAD^1", LIVE)).out}`) : [];
  return { deployed: /MERGED/.test(d.out), ...(/DEPLOY REFUSED/.test(d.out) ? { stop: "deploy" } : {}), out, res, deploy: d.out, removed: rm, installed };
}

export function help() {
  return `dev — Claude's dev loop (brepl). Image paths returned/shown come back as pictures via the brepl MCP tool.
  dev.land(branch, genTests, botId, otherBots, msg)  (botId 'arcade_lobby' for tools/core) merge a finished branch via wt-merge, test in staging, deploy TV+Decks, merge live main
  dev.playstats({since?, game?})     how the family really played: RUN lines every machine pushed to the Steam Machine
  dev.playRuns({since?, game?})      those RUN lines as objects ({device, recv, ...run})
  dev.favourites({full?})            who plays what: MEASURED play first (30 days), per person + TV, arcade est vs measured; chatter = talk, not play (play-record)
  dev.lone(ids?) / dev.loneRun(id, project?)  lone flat player check (one Deck player, no VR, nobody else): rounds advance, never frozen (dev.land runs it)
  dev.guard(game)                    a game's long guard bots (LAND_GUARDS; dev.land runs them when a branch touches the game)
  dev.netGuard(game)                 a game's networked guard runs (NET_GUARDS, tools/multibot.ts; dev.land runs them too)
  dev.nightly(tests?)                full sweep of every test (every seed/date; landings run GEN_QUICK samples); nightly at 03:30
  dev.debt()                         tech-debt scan: {clean, issues:[{kind, what, fix}]} (fix them straight away)
  dev.bots.list() / .run(id, {net, joiners}) / .all({only, net, concurrency})   headless bot tests in staging (net: host + joiners, tools/multibot.ts)
  dev.stage.diff() / .pull() / .deploy(msg)                            staging <-> live game
  dev.live.status() / start(proj) / stop() / restart(hard) / log(n, errorsOnly) / shot() / at("-30s", {span})   game on the TV (gdev)
  dev.screen.at("-10s") / .range(a, b)     TV screen recorder     dev.frame.at(t) / .online()   Steam Frame
  dev.voice.tail(n) / .since("14:30") / .say(text, audio) / .health()
  dev.pace()  dev.backlog.open() / .done(match, note) / .add(text)  dev.history(query)  dev.sh(cmd, cwd)
  dev.sweep({only, seconds, vr, concurrency, project})   play games offscreen with monkey input: problems + sheets
  dev.sweep({net: true, clients: 2, only})   host + N TV-machine clients per game over the network: joins, remote seats,
                                     fallbacks to local, errors/frozen per machine -> ~/.cache/sweep/<id>-net.json
  godot.launch(project) -> g: offscreen run (see godot.ts header): g.uiText() g.joy() g.eval() g.at() g.span() g.video()
  godot.launchGroup({project, scene, clients, vr}) -> {host, clients, all, port, status(), quit()}   networked machines
  show(...paths)                     hand images back with the result`;
}

// --- Sweep: play every game offscreen and collect what's wrong (Simon, 2026-10-24: "use this to reliably
// debug the full set of games") ----------------------------------------------------------------------
const SWEEP = join(HOME, ".cache/sweep");
const MONKEY: [string, Record<string, number>?][] = [  // a scripted "kid with a controller": every input, in turn
  ["a"], ["lx", { value: 1, frames: 40 }], ["a"], ["ly", { value: -1, frames: 40 }], ["x"], ["lx", { value: -1, frames: 40 }],
  ["b"], ["rt", { value: 1, frames: 20 }], ["ly", { value: 1, frames: 40 }], ["y"], ["rx", { value: 1, frames: 30 }],
  ["lt", { value: 1, frames: 20 }], ["a"], ["rb"], ["lb"], ["ry", { value: -1, frames: 30 }], ["a", { frames: 30 }],
];
/** Offscreen runs of the games (default: all) from the staging copy, many in parallel (Simon: "headlessly test
 *  many of the games in parallel"): monkey inputs for `seconds` while recording at 30 fps, then per game
 *  {id, ok, problems[], errors[], fps, sound, frozen, sheets[]}, also written to ~/.cache/sweep/<id>.json and
 *  posted to the channel as each finishes. Long: run it in bg(). project: another copy of the game (default staging).
 *  net: true plays each game as a NETWORK group instead (godot.launchGroup): one host + `clients` (default 2) TV
 *  machines on one port, the clients press A then mash; per game {id, ok, problems[], machines: [{machine: "host" |
 *  "client1".., port, net: {start, afterJoin, end}, errors, fps, sound, frozen, sheets}], sheets[]} in
 *  ~/.cache/sweep/<id>-net.json. Problems name the machine ("client 2 not connected (fell back to local)",
 *  "client1's P3 is not seated on the host", "host: 1 distinct error(s): ..."). One group at a time by default. */
/** deck: true = test as a Steam Deck would run it: 1280x800 (16:10) and DUO_MACHINE_KIND=deck. Or set width/height/env. */
export async function sweep(o: { only?: string[]; seconds?: number; concurrency?: number; vr?: boolean; net?: boolean; clients?: number; project?: string; deck?: boolean; width?: number; height?: number; env?: Record<string, string> } = {}) {
  if (o.deck) o = { ...o, width: o.width ?? 1280, height: o.height ?? 800, env: { DUO_MACHINE_KIND: "deck", ...(o.env ?? {}) } };
  sweepScreen = { w: o.width ?? 1920, h: o.height ?? 1080, env: o.env ?? {} };
  const proj = o.project ?? STAGE;
  const ids = o.only ?? (await readdir(join(proj, "games"))).filter(d => d !== "engine_template").sort();
  await mkdir(SWEEP, { recursive: true });
  const results: any[] = [];
  let next = 0;
  // net: a group is 1 + clients games, so one group at a time unless asked.
  const n = o.concurrency ?? (o.net ? 1 : await parallelGames());
  const tag = (o.net ? "-net" : "") + (o.vr ? "-vr" : "");
  (globalThis as any).send?.(o.net ? "sweep net" : "sweep", `${ids.length} games, ${n} ${o.net ? `group(s) of host + ${o.clients ?? 2} clients` : "games"} at a time`);
  await Promise.all(Array.from({ length: n }, async () => {
    while (next < ids.length) {
      const id = ids[next++];
      const r = o.net ? await sweepNetOne(id, o.seconds ?? 20, o.clients ?? 2, !!o.vr, proj) : await sweepOne(id, o.seconds ?? 20, !!o.vr, proj);
      results.push(r);
      await Bun.write(join(SWEEP, `${r.id}${tag}.json`), JSON.stringify(r, null, 1));
      const sheets = o.net ? r.machines.map((m: any) => `${m.machine}: ${m.sheets.join(" ")}`).join("\n") : `sheets: ${r.sheets.join(" ")}`;
      (globalThis as any).send?.(`sweep${o.net ? " net" : ""} ${r.id}`, (r.ok ? "ok" : r.problems.join("\n")) + (r.warnings?.length ? `\nwarnings: ${r.warnings.join("; ")}` : "") + `\n${sheets}`);  // text only: show() the sheets when reviewing
    }
  }));
  results.sort((a, b) => a.id.localeCompare(b.id));
  return { ok: results.filter(r => r.ok).map(r => r.id), bad: results.filter(r => !r.ok).map(r => `${r.id}: ${r.problems.join("; ")}`) };
}

/** How many offscreen games fit at once: ~1 GB of free memory each (keeping 2 GB spare), at most one per 2 CPU
 *  threads, max 6; at most 2 while someone is playing a game on the TV so theirs stays smooth. */
export async function parallelGames() {
  const mem = Object.fromEntries((await readFile("/proc/meminfo", "utf8")).split("\n").map(l => l.split(/:\s+/)).map(([k, v]) => [k, parseInt(v) / 1048576]));
  let n = Math.max(1, Math.min(6, Math.floor(mem.MemAvailable - 2), Math.floor(navigator.hardwareConcurrency / 2)));
  // Someone playing on the TV (a game in Steam/Proton, or a Godot game not run by us): keep to 2.
  const tv = (await sh("pgrep -af 'godot|\\.exe|steamapps/common' | grep -v -e headless -e gamescope -e pgrep -e steamwebhelper")).out;
  if (tv) n = Math.min(n, 2);
  return n;
}

// vr: the game's VR player in fake VR too (BOT_VR=1): it looks around, swings both hands and pulls the trigger
// while the TV pad mashes, and the sheets include the headset view (span-vr-*).
// The screen the current sweep runs at (checks use it; never assume 1920x1080).
let sweepScreen = { w: 1920, h: 1080, env: {} as Record<string, string> };

async function sweepOne(id: string, seconds: number, vr = false, project = STAGE) {
  const godot = (globalThis as any).godot;
  const r: any = { id, ok: false, problems: [] as string[], errors: [] as string[], fps: 0, sound: false, frozen: false, sheets: [] as string[] };
  let g: any;
  try {
    g = await godot.launch({ project, scene: `res://games/${id}/main.tscn`, vr, width: sweepScreen.w, height: sweepScreen.h, env: sweepScreen.env });
    const head = vr ? (await g.vr().catch(() => null))?.head : null;
    if (vr && !head) r.problems.push("no VR player in fake VR (BOT_VR=1)");
    await Bun.sleep(3000);
    const t0 = Date.now();
    for (let i = 0; Date.now() - t0 < seconds * 1000; i++) {
      const [name, opts] = MONKEY[i % MONKEY.length];
      if (g.child.exitCode !== null) break;
      await g.joy(name, opts ?? {}).catch(() => {});
      if (head && i % 2 === 0) await vrMash(g, head, i / 2);
      await Bun.sleep(400);
    }
    await inspect(g, r, head);
  } catch (e: any) {
    r.problems.push(`launch failed: ${String(e?.message ?? e).slice(0, 400)}`);
  } finally {
    await g?.quit().catch(() => {});
  }
  r.ok = !r.problems.length;
  return r;
}

// net: one host + `clients` TV machines of the game over one shared DUO_PORT (godot.launchGroup). Each client presses
// A (drop-in join) and then mashes like the monkey, all clients at once; the host only moves in fake VR (vr: true).
// Checks, on top of every machine's normal sweep checks (prefixed "host:" / "client2:"): each client really is a
// connected client (not fallen back to local play), it stayed connected, each of its seated players shows up on the
// host as a remote seat in the same slot, no two clients own the same slot, and the host sees one peer per client.
const LOCAL_KINDS = ["pad", "keyboard", "virtual", "local"];
async function sweepNetOne(id: string, seconds: number, clients: number, vr = false, project = STAGE) {
  const godot = (globalThis as any).godot;
  const r: any = { id, net: true, clients, ok: false, problems: [] as string[], warnings: [] as string[], machines: [] as any[], sheets: [] as string[], port: 0 };
  let grp: any;
  try {
    grp = await godot.launchGroup({ project, scene: `res://games/${id}/main.tscn`, clients, vr });
    r.port = grp.port;
    const names = ["host", ...grp.clients.map((_: any, i: number) => `client${i + 1}`)];
    const atStart = await grp.status();
    const head = vr ? (await grp.host.vr().catch(() => null))?.head : null;
    if (vr && !head) r.problems.push("host: no VR player in fake VR (BOT_VR=1)");
    await Bun.sleep(1500);
    for (const c of grp.clients) await c.joy("a").catch(() => {});  // drop in
    await Bun.sleep(2000);
    const afterJoin = await grp.status();
    const t0 = Date.now();
    for (let i = 0; Date.now() - t0 < seconds * 1000; i++) {
      const [name, opts] = MONKEY[i % MONKEY.length];
      await Promise.all([
        ...grp.clients.map((c: any) => c.child.exitCode === null ? c.joy(name, opts ?? {}).catch(() => {}) : null),
        head && i % 2 === 0 ? vrMash(grp.host, head, i / 2) : null,
      ]);
      await Bun.sleep(400);
    }
    const atEnd = await grp.status();
    // Network checks.
    const H = atEnd[0];
    if (!H.has_net) r.problems.push("not networked: no core/net.gd node found");
    else {
      if (H.mode !== "host") r.problems.push(`host is not hosting (mode ${H.mode})`);
      const owner: Record<number, string> = {};
      let connectedClients = 0;
      grp.clients.forEach((_: any, i: number) => {
        const name = `client ${i + 1}`, s0 = atStart[i + 1], s1 = atEnd[i + 1];
        if (s1.error) { r.problems.push(`${name}: no status (${s1.error})`); return; }
        const ok = s1.mode === "client" && s1.connected;
        if (!ok) {
          const was = s0.mode === "client" && s0.connected;
          r.problems.push(s0.mode === "local" || s1.mode === "local" && !was ? `${name} not connected (fell back to local)`
            : was ? `${name} dropped: connected at start, now mode ${s1.mode}${s1.connected ? "" : ", not connected"}`
            : `${name} not connected (mode ${s1.mode}, still trying to join)`);
          return;
        }
        connectedClients++;
        const mine = s1.seats.filter((x: any) => x.active && LOCAL_KINDS.includes(x.kind));
        if (!mine.length) r.problems.push(`${name}: connected but pressing A seated nobody${afterJoin[i + 1].pending?.length ? ` (still pending: slots ${afterJoin[i + 1].pending})` : ""}`);
        for (const seat of mine) {
          const P = `P${seat.slot + 1}`;
          if (owner[seat.slot]) r.problems.push(`${name} and ${owner[seat.slot]} both think they own ${P} (slot ${seat.slot})`);
          owner[seat.slot] = name;
          const onHost = H.seats.find((x: any) => x.slot === seat.slot);
          if (!onHost) r.problems.push(`${name}'s ${P} is not seated on the host`);
          else if (onHost.kind !== "remote" || !onHost.active) r.problems.push(`${name}'s ${P} is on the host as ${onHost.kind}${onHost.active ? "" : " (inactive)"}, not a remote seat`);
        }
      });
      if (H.mode === "host" && H.peers.length !== connectedClients) r.problems.push(`host sees ${H.peers.length} peer(s) but ${connectedClients} client(s) are connected`);
    }
    // Every machine's normal checks (errors, crash, fps, sound, text, frozen) + its sheets.
    for (const [i, g] of grp.all.entries()) {
      const m: any = { machine: names[i], port: g.port, problems: [] as string[], errors: [] as string[], fps: 0, sound: false, frozen: false, sheets: [] as string[],
        net: { start: pick(atStart[i]), afterJoin: pick(afterJoin[i]), end: pick(atEnd[i]) } };
      await inspect(g, m, i === 0 ? head : null).catch((e: any) => m.problems.push(`inspect failed: ${e}`));
      r.machines.push(m);
      r.sheets.push(...m.sheets);
      // Slow fps is a warning here, not a problem: 1 + clients games share this machine's CPU/GPU, so it measures the rig.
      r.warnings.push(...m.problems.filter((p: string) => p.startsWith("slow:")).map((p: string) => `${names[i]}: ${p}`));
      r.problems.push(...m.problems.filter((p: string) => !p.startsWith("slow:")).map((p: string) => `${names[i]}: ${p}`));
    }
  } catch (e: any) {
    r.problems.push(`launch failed: ${String(e?.message ?? e).slice(0, 400)}`);
  } finally {
    await grp?.quit().catch(() => {});
  }
  r.ok = !r.problems.length;
  return r;
}
const pick = (s: any) => s && ({ mode: s.mode, connected: s.connected, peers: s.peers?.length ?? 0, seats: (s.seats ?? []).map((x: any) => `P${x.slot + 1}:${x.kind}${x.active ? "" : "(off)"}`).join(" "), ...(s.error ? { error: s.error } : {}) });

/** One step of the fake-VR monkey: look around, swing a hand, pull the trigger / press A, nudge the stick. */
async function vrMash(g: any, head: number[], k: number) {
  await g.vr({ look: [head[0] + Math.sin(k) * 3, head[1] + Math.cos(k * 1.3) * 0.5, head[2] - 3] }).catch(() => {});
  await g.vrSwing(k % 2 ? "left" : "right", [0, 0.2, -0.6], 0.15).catch(() => {});
  await g.vr({ trigger: k % 3 === 0 ? 1 : 0, a: k % 4 === 1, stick_l: [Math.sin(k), 0] }).catch(() => {});
  await g.vrSwing(k % 2 ? "left" : "right", [0, -0.2, 0.6], 0.15).catch(() => {});
}

/** The checks every sweep runs on one finished offscreen game, into r (problems, errors, fps, sound, frozen, sheets):
 *  crashed, errors in the log, slow, silent, text off screen / overlapping, frozen screen, plus its contact sheets. */
async function inspect(g: any, r: any, head: any = null) {
  const alive = g.child.exitCode === null;
  if (!alive) r.problems.push(`crashed (exit ${g.child.exitCode})`);
  const log = await Bun.file(g.logPath).text().catch(() => "");
  r.errors = [...new Set([...log.matchAll(/^(SCRIPT ERROR|ERROR|USER ERROR|Parse Error)[^\n]*(\n\s+at:[^\n]*)?/gm)].map(m => m[0].replace(/\s+/g, " ").slice(0, 240)))].slice(0, 12);
  if (r.errors.length) r.problems.push(`${r.errors.length} distinct error(s): ${r.errors[0]}`);
  const fpsLines = [...log.matchAll(/fps (\d+)/g)].map(m => +m[1]);
  r.fps = fpsLines.length ? Math.min(...fpsLines.slice(1)) || fpsLines[0] : 0;
  if (r.fps && r.fps < 45) r.problems.push(`slow: ${r.fps} fps`);
  // Sound: RMS of the Master bus recording after the first 2 s.
  const audio = new Float32Array(await Bun.file(join(g.recDir, "audio.f32")).arrayBuffer().catch(() => new ArrayBuffer(0)));
  const rateTxt = await Bun.file(join(g.recDir, "audio.rate")).text().catch(() => "44100");
  const a = audio.subarray(Math.min(audio.length, 2 * +rateTxt));
  let sum = 0; for (let i = 0; i < a.length; i += 16) sum += a[i] * a[i];
  r.sound = a.length > 0 && Math.sqrt(sum / (a.length / 16)) > 0.002;
  if (!r.sound) r.problems.push("silent (no sound on the Master bus)");
  if (alive) {
    // Text cut off by the screen edge (a classic: set_anchors_preset without resetting the offsets).
    const ui = await g.ui().catch(() => ({ items: [] }));
    const cut = (ui.items ?? []).filter((i: any) => i.text && String(i.text).trim() && i.rect && !String(i.path).includes("/GDev/")
      && (i.rect[0] < -4 || i.rect[1] < -4 || i.rect[0] + i.rect[2] > sweepScreen.w + 4 || i.rect[1] + i.rect[3] > sweepScreen.h + 4))
      .map((i: any) => `"${String(i.text).slice(0, 30)}" @${i.rect.map((v: number) => Math.round(v)).join(",")}`);
    if (cut.length) r.problems.push(`text off screen: ${[...new Set(cut)].slice(0, 4).join("; ")}`);
    // Text drawn over other text (e.g. a timer pill on top of a score card).
    // (Labels stretched over most of the screen just centre their text, so their box says nothing: skip them.)
    const labels = (ui.items ?? []).filter((i: any) => i.text && String(i.text).trim() && i.rect && i.rect[2] > 2 && i.rect[3] > 2
      && i.rect[2] * i.rect[3] < 0.25 * sweepScreen.w * sweepScreen.h && !String(i.path).includes("/GDev/"));
    const over: string[] = [];
    for (let x = 0; x < labels.length; x++) for (let y = x + 1; y < labels.length; y++) {
      const [a, b] = [labels[x], labels[y]];
      if (String(a.path).startsWith(b.path) || String(b.path).startsWith(a.path)) continue;
      const vp = (i: any) => String(i.path).match(/.*SubViewport[^/]*/)?.[0] ?? "";  // split views: own coordinates
      if (vp(a) !== vp(b)) continue;
      const w = Math.min(a.rect[0] + a.rect[2], b.rect[0] + b.rect[2]) - Math.max(a.rect[0], b.rect[0]);
      const h = Math.min(a.rect[1] + a.rect[3], b.rect[1] + b.rect[3]) - Math.max(a.rect[1], b.rect[1]);
      if (w > 0 && h > 0 && w * h > 0.3 * Math.min(a.rect[2] * a.rect[3], b.rect[2] * b.rect[3]))
        over.push(`"${String(a.text).slice(0, 20)}" / "${String(b.text).slice(0, 20)}"`);
    }
    if (over.length) r.problems.push(`overlapping text: ${[...new Set(over)].slice(0, 4).join("; ")}`);
    const fr = await g.frames();
    const end = fr.length ? fr[fr.length - 1].t : 0;
    r.sheets = await g.span(1, end, 12 / Math.max(1, end - 1)).catch((e: any) => { r.problems.push(`span failed: ${e}`); return []; });
    if (head) r.sheets.push(...await g.span(1, end, 12 / Math.max(1, end - 1), { vr: true }).catch(() => []));
    // Frozen: byte-identical JPEGs across the last 5 s mean nothing on screen moved at all.
    const tail = fr.filter((f: any) => f.t > end - 5);
    if (tail.length > 2) {
      const sizes = await Promise.all(tail.map(async (f: any) => (await stat(f.path)).size));
      r.frozen = new Set(sizes).size === 1;
      if (r.frozen) r.problems.push("frozen: nothing changed on screen for 5 s of input");
    }
  }
}

/** Arcade card pictures: screenshot each game (default: all in arcade.gd GAMES) offscreen from the staging copy
 *  after a few seconds of play, saved as arcade/thumbs/<id>.jpg (480x270), which the lobby cards load. Run after
 *  adding a game or changing how one looks; deploy with duo-deploy. Long: run it in bg(). */
export async function thumbs(o: { only?: string[] } = {}) {
  const godot = (globalThis as any).godot;
  const src = await readFile(join(STAGE, "arcade/arcade.gd"), "utf8");
  const games = [...src.matchAll(/"id": "(\w+)".*?"scene": "(res:\/\/[^"]+)"/g)].map(m => ({ id: m[1], scene: m[2] }))
    .filter(g => !o.only || o.only.includes(g.id));
  const out = join(STAGE, "arcade/thumbs");
  await mkdir(out, { recursive: true });
  const done: string[] = [], failed: string[] = [];
  let next = 0;
  await Promise.all(Array.from({ length: await parallelGames() }, async () => {
    while (next < games.length) {
      const { id, scene } = games[next++];
      let g: any;
      try {
        g = await godot.launch({ project: STAGE, scene, record: false });
        await Bun.sleep(4000);
        for (const [b, opt] of [["a"], ["lx", { value: 0.7, frames: 30 }], ["a"], ["ly", { value: -0.7, frames: 30 }]] as [string, any?][]) { await g.joy(b, opt ?? {}); await Bun.sleep(600); }
        await Bun.sleep(2500);
        const png = await g.shot(join(out, `${id}.png`), 640);
        await sh(`uv run --quiet --with pillow python -c "from PIL import Image; import sys; Image.open(sys.argv[1]).convert('RGB').resize((480,270)).save(sys.argv[2], quality=82)" '${png}' '${join(out, id + ".jpg")}' && rm -f '${png}'`);
        done.push(id);
      } catch (e) { failed.push(`${id}: ${String(e).slice(0, 160)}`); }
      finally { await g?.quit().catch(() => {}); }
    }
  }));
  return { done: done.length, failed, dir: out };
}

// --- Steam Decks (and other devkit-paired SteamOS machines) ------------------------------------------
// Simon, 2026-10-24: "can you do all this through your brepl?" One place to drive paired handhelds over SSH.
// Machines: ssh aliases in ~/.ssh/config (simon-deck = Simon's Deck). Long-lived terminal programs run in a
// tmux session under `systemd-run --user` (SteamOS kills an SSH session's children when it ends).
export const deck = {
  host: "simon-deck",
  /** Run a shell command on the Deck: {code, out}. */
  sh(cmd: string, host = deck.host) { return sh(`ssh -o BatchMode=yes -o ConnectTimeout=5 ${host} ${shq(cmd)}`); },
  /** Is it reachable (on, awake, Developer Mode on)? */
  async up(host = deck.host) { return (await deck.sh("true", host)).code === 0; },
  /** Start a program in a detached tmux session that outlives SSH (e.g. "claude"). */
  async start(name: string, cmd: string, host = deck.host) {
    await deck.sh(`systemctl --user stop ${name} 2>/dev/null; tmux kill-session -t ${name} 2>/dev/null; true`, host);
    return deck.sh(`systemd-run --user --unit=${name} --property=Type=forking --setenv=TERM=xterm-256color --setenv=BROWSER=true --working-directory=$HOME tmux new-session -d -s ${name} -x 220 -y 50 ${shq(cmd + "; echo EXITED; sleep 900")}`, host);
  },
  /** The session's screen (last `lines` non-empty lines). */
  async screen(name: string, lines = 30, host = deck.host) {
    const r = await deck.sh(`tmux capture-pane -p -t ${name} -S -200`, host);
    return r.out.split("\n").filter(l => l.trim()).slice(-lines).join("\n");
  },
  /** Type into the session: text then Enter (enter=false to leave it), or tmux key names via keys([...]). */
  type(name: string, text: string, enter = true, host = deck.host) { return deck.sh(`tmux send-keys -t ${name} -l ${shq(text)}${enter ? `; tmux send-keys -t ${name} Enter` : ""}`, host); },
  keys(name: string, keys: string[], host = deck.host) { return deck.sh(`tmux send-keys -t ${name} ${keys.join(" ")}`, host); },
  stop(name: string, host = deck.host) { return deck.sh(`systemctl --user stop ${name}; tmux kill-session -t ${name}; true`, host); },
  /** Claude Code login without the Deck's browser: starts `claude`, walks the first-run screens, returns the
   *  sign-in URL to open on any device; then deck.claudeCode(code) types the code it shows. */
  async claudeLogin(host = deck.host) {
    await deck.start("claude-login", "$HOME/.local/bin/claude", host);
    for (let i = 0; i < 12; i++) {
      await Bun.sleep(2000);
      const s = await deck.screen("claude-login", 60, host);
      const m = s.replace(/\n/g, "").match(/https:\/\/claude\.com\/cai\/oauth\S+?(?=Paste code|$)/);
      if (m) return { url: m[0].replace(/\s+/g, ""), next: 'deck.claudeCode("<code from the page>")' };
      if (/Choose the text style|Select login method|Press Enter|Security notes|trust/i.test(s)) await deck.keys("claude-login", ["Enter"], host);
    }
    return { error: "no sign-in URL appeared", screen: await deck.screen("claude-login", 20, host) };
  },
  async claudeCode(code: string, host = deck.host) {
    await deck.type("claude-login", code.trim(), true, host);
    await Bun.sleep(4000);
    const ok = (await deck.sh("test -s ~/.claude/.credentials.json && echo yes", host)).out === "yes";
    return { loggedIn: ok, screen: await deck.screen("claude-login", 12, host) };
  },
  /** Push the arcade to the Deck (same as duo-deploy-deck). */
  deploy() { return sh("duo-deploy-deck"); },
};
const shq = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;

/** Which games can be played by ONE player (Simon, 2026-10-24: a "playable as single player" filter): run each game
 *  locally offscreen with a single pad mashing for `seconds`, then report what's on screen: words that mean it's
 *  stuck waiting for more players, whether the picture keeps changing, and a sheet to look at. One game at a time. */
export async function soloCheck(o: { only?: string[]; seconds?: number } = {}) {
  const godot = (globalThis as any).godot;
  const ids = o.only ?? (await readdir(join(STAGE, "games"))).filter(d => d !== "engine_template").sort();
  const out: any[] = [];
  for (const id of ids) {
    let g: any;
    const r: any = { id, waiting: [] as string[], moving: false, sheet: "" };
    try {
      g = await godot.launch({ project: STAGE, scene: `res://games/${id}/main.tscn`, env: { DUO_MACHINE_KIND: "deck" } });
      await Bun.sleep(3000);
      const t0 = Date.now();
      for (let i = 0; Date.now() - t0 < (o.seconds ?? 18) * 1000; i++) {
        const [name, opts] = MONKEY[i % MONKEY.length];
        await g.joy(name, { ...(opts ?? {}), device: 0 }).catch(() => {});
        await Bun.sleep(350);
      }
      const ui = await g.uiText().catch(() => "");
      r.waiting = [...new Set((ui.match(/(waiting|wait for|needs? (at least )?\d|player 2|2 players|join to start|press a to join|connecting)[^"\n]{0,40}/gi) ?? []).map((s: string) => s.trim()))].slice(0, 4);
      const fr = await g.frames();
      const tail = fr.filter((f: any) => f.t > fr[fr.length - 1].t - 6);
      const sizes = await Promise.all(tail.map(async (f: any) => (await stat(f.path)).size));
      r.moving = new Set(sizes).size > 2;
      const end = fr.length ? fr[fr.length - 1].t : 0;
      r.sheet = (await g.span(end - 8, end, 1).catch(() => []))[0] ?? "";
    } catch (e: any) { r.error = String(e?.message ?? e).slice(0, 200); }
    finally { await g?.quit().catch(() => {}); }
    out.push(r);
    (globalThis as any).send?.(`solo ${id}`, `${r.waiting.length ? "WAITING: " + r.waiting.join(" | ") : "no waiting text"}; picture ${r.moving ? "moving" : "still"}${r.error ? "; " + r.error : ""}`, r.sheet ? [r.sheet] : []);
  }
  await Bun.write(join(HOME, ".cache/sweep/solo.json"), JSON.stringify(out, null, 1));
  return out.map(r => `${r.waiting.length || !r.moving || r.error ? "??" : "ok"} ${r.id}${r.waiting.length ? ": " + r.waiting.join(" | ") : ""}`).join("\n");
}

// fs as a brepl global (agents' snippets and the briefs use fs.promises.*): it used to exist only because an early
// session set it by hand, so a brepl restart lost it (2026-10-31).
import * as nodeFs from "node:fs";
// SHARED-GLOBALS GUARD (2026-11-11): brepl is ONE process for every agent, so globals are shared. One agent's bare
// `WT = ...` overwrote another agent's WT mid-run and that agent's tests ran in the wrong worktree. The core compiles
// each call with an indirect (0, eval)(...), so wrapping globalThis.eval lets brepl refuse a call that sets a GENERIC
// global (1-3 letters like g/W/SP/WT, or WORKTREE/PROJ/ROOT/DIR/BRANCH/STAGE/LIVE/PORT) before any of it runs.
// Use a local const inside the call, or a global prefixed with your branch (fishing_WT, fishing_g).
// "//@shared-ok" anywhere in a call skips the check (for a deliberate, shared name).
const GENERIC_GLOBAL = /^(?:[A-Za-z_$][\w$]{0,2}|WORKTREE|PROJ|PROJECT|ROOT|DIR|BRANCH|STAGE|LIVE|PORT)$/;
export function genericGlobals(code: string): string[] {
  if (code.includes("//@shared-ok")) return [];
  code = stripLiterals(code);
  const declared = declaredNames(code);
  for (const m of code.matchAll(/\bfunction\s*\*?\s*([A-Za-z_$][\w$]*)/g)) declared.add(m[1]);
  // parameters: (a, b) => / async (r) => / x => / function f(a, b = 2)
  for (const m of code.matchAll(/\(([^()]*)\)\s*=>|\bfunction\b[^(]*\(([^()]*)\)|\b([A-Za-z_$][\w$]*)\s*=>/g))
    for (const p of (m[1] ?? m[2] ?? m[3] ?? "").split(/[,{}\[\]\s=]+/)) if (p) declared.add(p);
  const hit = new Set<string>();
  for (const m of code.matchAll(/globalThis\.([A-Za-z_$][\w$]*)\s*(?:\?\?|\|\||&&)?=(?![=>])/g)) if (GENERIC_GLOBAL.test(m[1])) hit.add(m[1]);
  for (const m of code.matchAll(/(?:^|\n|;|\{|\(|,)[ \t]*([A-Za-z_$][\w$]*)[ \t]*(?:\?\?|\|\||&&)?=(?![=>])/g))
    if (GENERIC_GLOBAL.test(m[1]) && !declared.has(m[1])) hit.add(m[1]);
  return [...hit];
}
// Every name a const / let / var statement declares: ALL of `const a = 1, gg = 2` (only the first used to count, so
// gg was refused as a shared global and agents had to add //@shared-ok, 2026-11-12), destructured names, and names
// over several lines. Walks each statement's declarators at bracket depth 0 (code already has its literals blanked).
function declaredNames(code: string): Set<string> {
  const out = new Set<string>();
  for (const m of code.matchAll(/\b(?:const|let|var)\b/g)) {
    let i = m.index! + m[0].length, depth = 0, naming = true;
    while (i < code.length) {
      const c = code[i];
      if ("([{".includes(c)) depth++;
      else if (")]}".includes(c)) { if (--depth < 0) break; }
      else if (depth === 0 && c === ";") break;
      else if (depth === 0 && c === ",") naming = true;
      else if (depth === 0 && c === "=" && code[i + 1] !== "=" && code[i + 1] !== ">" && !"=!<>".includes(code[i - 1])) naming = false;
      else if (depth === 0 && c === "\n" && !naming) {
        const next = code.slice(i + 1).match(/^\s*(\S)/)?.[1] ?? "";
        if (!",.?:+-*/|&".includes(next) || !next) break;  // a new statement (no semicolons)
      }
      if (naming && /[A-Za-z_$]/.test(c) && !/[\w$]/.test(code[i - 1] ?? "")) {
        const id = code.slice(i).match(/^[A-Za-z_$][\w$]*/)![0];
        if (depth === 0 && (id === "of" || id === "in")) break;  // for (const k of xs): xs isn't declared
        out.add(id);
        i += id.length;
        continue;
      }
      i++;
    }
  }
  return out;
}
// The guard's own test cases: [code, the generic globals it must refuse]. dev.debt() runs them (brepl-guard).
export const GLOBALS_GUARD_CASES: [string, string[]][] = [
  ["(async () => (WT = 1\n))", ["WT"]],
  ["const a = 1, gg = 2; gg = 3", []],
  ["bg(\"x\", async () => { const a = await f(), gg = a.x,\n    WT = \"/p\"; gg = 1 })", []],
  ["const f = (a, b) => a + b, gg = 1\nWT = 2", ["WT"]],
  ["const a = f(\n  1, 2),\n  gg = 3\ngg = 4", []],
  ["const a = 1\n  , gg = 2\ngg = 5", []],
  ["const {a, b: c = 2} = o, [d, ...ee] = xs; ee = 1; c = 2", []],
  ["for (const k of xs) { WT = k }", ["WT"]],
  ["let x = 1\nWT = 2", ["WT"]],
  ["const s = \"WT = 1\"", []],
  ["globalThis.g = 1", ["g"]],
  ["const o = { WT: 1 }, p = 2\nSP = p", ["SP"]],
  ["const a = b == 1, gg = 2\ngg = 3", []],
];
export function globalsGuardFailures(): string[] {
  const bad: string[] = [];
  for (const [code, want] of GLOBALS_GUARD_CASES) {
    const got = genericGlobals(code).sort();
    if (got.join(",") !== [...want].sort().join(",")) bad.push(`${JSON.stringify(code)}: refused [${got}], want [${want}]`);
  }
  return bad;
}
// Strings, template literals, regex-free comments -> blanks, so text like "WT = 1" inside a string or a shell command
// (`DUO_PORT=1 godot-test ...`) never counts as an assignment.
function stripLiterals(s: string): string {
  let out = "", i = 0;
  while (i < s.length) {
    const c = s[i];
    if (c === "/" && s[i + 1] === "/") { while (i < s.length && s[i] !== "\n") i++; continue; }
    if (c === "/" && s[i + 1] === "*") { const e = s.indexOf("*/", i + 2); i = e < 0 ? s.length : e + 2; out += " "; continue; }
    if (c === "'" || c === '"' || c === "`") {
      let depth = 0; i++;
      while (i < s.length) {
        if (s[i] === "\\") { i += 2; continue; }
        if (c === "`" && s[i] === "$" && s[i + 1] === "{") { depth++; i += 2; continue; }
        if (c === "`" && depth && s[i] === "}") { depth--; i++; continue; }
        if (s[i] === c && !depth) { i++; break; }
        if (c !== "`" && s[i] === "\n") break;
        i++;
      }
      out += '""'; continue;
    }
    out += c; i++;
  }
  return out;
}
function installGlobalsGuard() {
  const g: any = globalThis;
  g.__breplLint = (src: string) => {
    if (typeof src !== "string" || !src.startsWith("(async () =>")) return;
    const names = genericGlobals(src);
    if (names.length) throw new Error(`refused: this call sets the shared global${names.length > 1 ? "s" : ""} ${names.join(", ")}. brepl is ONE process for every agent, so another agent's call can overwrite a generic global (2026-11-11: a WT was overwritten and tests ran in the wrong worktree). Use a local const inside the call, or prefix the global with your branch (e.g. fishing_${names[0]}). Nothing ran.`);
  };
  if (!g.__evalGuard) {
    const orig = g.eval;
    const guarded = function (src: any) { g.__breplLint?.(src); return orig(src); };
    g.eval = guarded;
    g.__evalGuard = true;
  }
}
// BUN.$ RUNS BASH (2026-11-26): Bun.$ is Bun's own small shell, not bash. Bun 1.2.21's parser throws on things bash
// runs fine: TWO redirects in one command (`cmd >/dev/null 2>&1`, `cat ~/x 2>/dev/null > ~/y`) -> 'expected a command
// or assignment but got: "Redirect"', `case ... esac` -> "Unexpected ')'", `$((1+2))`, `f() { ...; }`. Agents read
// the first as "brepl can't do ~ with a redirect" and fell back to the Bash tool. Worse, it SILENTLY runs some bash
// differently: a `for` loop prints nothing (exit 1), `$?` and `${HOME:0:5}` stay literal, `1>&2` is ignored, and its
// builtin ls doesn't sort. So Bun.$`...` now runs the command with real bash (`bash -c`; interpolated values
// single-quoted, arrays spread as Bun does, {raw: s} kept raw) and returns the same ShellPromise (.text() .nothrow()
// .quiet() .cwd() .env() .lines() work; a non-zero exit throws ShellError like before). Only a value bash can't take
// (Bun.file / Response / Buffer / Blob redirects, a ShellPromise) uses Bun's own shell, which is the only one that
// can; if Bun can't parse that either, its error says so. `import { $ } from "bun"` keeps Bun's own shell (the module
// binding can't be patched): use Bun.$ or dev.sh(). dev.debt() runs SHELL_CASES (kind brepl-shell).
const shQuote = (s: string) => (/^[\w@%+=:,./-]+$/.test(s) ? s : `'${s.replace(/'/g, `'\\''`)}'`);
function bashArg(v: any): string {
  if (typeof v === "string") return shQuote(v);
  if (typeof v === "number" || typeof v === "bigint" || typeof v === "boolean") return String(v);
  if (Array.isArray(v)) return v.map(bashArg).join(" ");
  if (v && typeof v === "object" && Object.getPrototypeOf(v) === Object.prototype && typeof v.raw === "string" && Object.keys(v).length === 1) return v.raw;
  throw new Error(`a ${v?.constructor?.name ?? typeof v} can't be passed to bash`);
}
/** The bash script a Bun.$ template means: literal parts as written, values quoted. Throws for values only Bun's shell takes. */
export function bashScript(strings: TemplateStringsArray | string[], values: any[]): string {
  let s = strings[0];
  for (let i = 0; i < values.length; i++) s += bashArg(values[i]) + strings[i + 1];
  return s;
}
function installShellFix() {
  const g: any = globalThis;
  const orig = (g.__bunShellOrig ??= Bun.$);  // the real Bun.$, kept across reloads so wrappers never nest
  Bun.$ = new Proxy(orig, {
    apply(target, self, args) {
      const [strings, ...values] = args;
      if (!Array.isArray(strings) || !Array.isArray((strings as any).raw)) return Reflect.apply(target, self, args);  // not a template call
      let script: string | null = null;
      try { script = bashScript(strings as any, values); } catch {}
      if (script !== null) return target`bash -c ${script}`;
      try { return Reflect.apply(target, self, args); }  // Bun-only values (Bun.file, Response...): Bun's shell
      catch (e: any) { e.message += " (brepl: Bun's own shell runs this call because it passes a Bun.file/Response/Buffer value, and it can't parse the command: use a file path string instead so it runs in bash, or dev.sh(\"...\"))"; throw e; }
    },
  });
  g.__shellFix = 2;
}
/** Bash that Bun's own shell refuses or runs wrong; Bun.$ must run it like bash: [template parts, values, expected stdout]. */
export const SHELL_CASES: [string[], any[] | (() => any[]), string][] = [
  [["echo ok >/dev/null 2>&1; echo done"], [], "done"],
  [["cat ~/.cache/brepl-shell-test.in 2>/dev/null > ~/.cache/brepl-shell-test.out; cat ~/.cache/brepl-shell-test.out"], [], "shell-test"],
  [["case ", " in a*) echo A;; *) echo other;; esac"], ["ab"], "A"],
  [["printf '%s|' ", " ", " 2>/dev/null > ~/.cache/brepl-shell-test.out; cat ~/.cache/brepl-shell-test.out"], ["it's; echo $HOME `id` ~", ["x y", "z"]], "it's; echo $HOME `id` ~|x y|z|"],
  [["echo ", " 2>&1 >/dev/null; echo ", ""], ["a", { raw: "$((1+2))" }], "3"],
  [["for i in 1 2; do echo -n $i; done"], [], "12"],
  [["true; echo $? ${HOME:0:1}"], [], "0 /"],
  [["echo hidden 1>&2; f() { echo fn; }; f"], [], "fn"],
  [["cat < ", ""], () => [new Response("from-bun-shell")], "from-bun-shell"],  // a Bun-only value still works (Bun's shell)
];
/** Installed tools that follow the brepl channel with `tail -f/-F` (code lines, not comments): each one replays the
 *  whole channel when brepl rewrites the file (dev.debt kind channel-replay, 2026-11-26). One-shot `tail -n N` reads are fine. */
export const CHANNEL_TAIL_RE = /tail\b.{0,40}?["'\s]-[a-zA-Z0-9]*[fF]\b.{0,80}?(channel\.jsonl|CHANNEL\b)/;
export async function channelTailFollowers(): Promise<string[]> {
  const dirs = [BIN, join(HOME, ".local/share/brepl")];
  const out: string[] = [];
  for (const d of dirs) {
    for (const name of await readdir(d).catch(() => [] as string[])) {
      if (/\.bak|~$|\.pyc$/.test(name)) continue;
      const p = join(d, name);
      let text = "";
      try { if ((await stat(p)).size > 2_000_000) continue; text = await readFile(p, "utf8"); } catch { continue; }
      if (text.includes("\u0000")) continue;  // binaries
      if (text.split("\n").some((l) => !/^\s*(#|\/\/|\*)/.test(l) && CHANNEL_TAIL_RE.test(l))) out.push(p);
    }
  }
  return out;
}

/** brepl's save-to-reload watcher must reload on EVERY save (2026-11-29: Bun's fs.watch on the module folder went
 *  deaf after the first atomic-rename save of alerts.ts, so later saves never reloaded). Saves a scratch module twice
 *  by atomic rename (as writeModule and editors do), then once in place, through the core's watchModule and checks
 *  every save reloaded.
 *  Returns what failed ([] = fine). dev.debt() runs it (kind brepl-watch). */
let watchCheckSeq = 0;
export async function moduleWatchFailures(): Promise<string[]> {
  const g = globalThis as any;
  if (typeof g.watchModule !== "function") return ["the running brepl core has the old save-to-reload watcher (only the first atomic-rename save of a module reloads): brepl --restart"];
  const { mkdtemp, rename, rm } = await import("node:fs/promises");
  const { tmpdir } = await import("node:os");
  const dir = await mkdtemp(join(tmpdir(), "brepl-watch-check-"));
  // A name of its own per check: watchModule(name) replaces any watch of that name, so two checks at once with one
  // name (two dev.debt() scans, 2026-11-30) unwatched each other's scratch module and reported missed reloads.
  const name = `__watchcheck${process.pid}_${++watchCheckSeq}_${Math.random().toString(36).slice(2, 8)}`, path = join(dir, "scratch.ts"), key = `__breplWatchCheck_${name}`;
  const body = (v: number) => `export function start() { (globalThis as any)[${JSON.stringify(key)}] = ${v}; }\n`;
  // Saves 1 and 2 by atomic rename; save 3 in place (after a rename Bun's folder watch also misses in-place writes).
  const save = async (v: number) => { if (v === 3) return await writeFile(path, body(v)); const tmp = join(dir, `scratch.check-${v}.ts`); await writeFile(tmp, body(v)); await rename(tmp, path); };
  const out: string[] = [];
  try {
    await save(0);
    await g.watchModule(name, path);
    for (const v of [1, 2, 3]) {
      await Bun.sleep(1100);  // a new mtime and past the reload debounce
      await save(v);
      let ok = false;
      for (let i = 0; i < 40 && !ok; i++) { await Bun.sleep(100); ok = g[key] === v; }
      if (!ok) { out.push(`${v === 3 ? "in-place" : "atomic-rename"} save #${v} of a scratch module did not reload within 4 s (saw ${g[key] ?? "nothing"})`); break; }
    }
  } finally {
    g.unwatchModule?.(name);
    delete g[name]; delete g[key];
    await rm(dir, { recursive: true, force: true });
  }
  return out;
}

export async function shellFixFailures(): Promise<string[]> {
  const bad: string[] = [];
  if ((globalThis as any).__shellFix !== 2) bad.push("Bun.$ -> bash is not installed (loadModule('dev'))");
  await Bun.write(join(HOME, ".cache/brepl-shell-test.in"), "shell-test\n");
  for (const [parts, values, want] of SHELL_CASES) {
    const strings: any = Object.assign([...parts], { raw: [...parts] });
    try {
      const got = (await (Bun.$ as any)(strings, ...(typeof values === "function" ? values() : values)).nothrow().quiet().text()).trim();
      if (got !== want) bad.push(`${JSON.stringify(parts.join("${}"))}: printed ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
    } catch (e: any) { bad.push(`${JSON.stringify(parts.join("${}"))}: threw ${String(e?.message ?? e).split("\n")[0]}`); }
  }
  return bad;
}export function start() { (globalThis as any).fs ??= nodeFs; installGlobalsGuard(); installShellFix(); }


/** Test runners (~/GodotProjects/<game>/tests/run.sh, merge-game, duo-nightly-tests) must start every Godot under
 *  `timeout`: a run that never quits (a SCRIPT ERROR before quit(), a stuck import) would hold the runner forever. */
export async function runnerTimeoutFailures(): Promise<string[]> {
  const gp = join(HOME, "GodotProjects");
  const files: string[] = [join(HOME, ".local/bin/merge-game"), join(HOME, ".local/bin/duo-nightly-tests")];
  for (const d of await readdir(gp).catch(() => [] as string[])) {
    if (d.startsWith(".") || d.startsWith("wt-")) continue;
    const f = join(gp, d, "tests/run.sh");
    if (await stat(f).then(() => true, () => false)) files.push(f);
  }
  const out: string[] = [];
  for (const f of files) {
    const lines = (await readFile(f, "utf8").catch(() => "")).split("\n");
    lines.forEach((l, i) => {
      if (/^\s*#/.test(l) || /^\s*GODOT=/.test(l)) return;
      if (/("\$GODOT"|\bgodot-test\b|\bgodot\b\s+--)/.test(l.replace(/#.*$/, "")) && !/\btimeout\b/.test(l)) out.push(`${f.replace(HOME, "~")}:${i + 1}: ${l.trim().slice(0, 120)}`);
    });
  }
  return out;
}
