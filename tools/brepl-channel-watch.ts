#!/usr/bin/env bun
// channel-watch: one short line per new brepl channel entry, for a Claude Code Monitor (which can only carry
// text). Pull the full output and pictures with the brepl_poll tool. Run: bun ~/.local/share/brepl/channel-watch.ts
//
// NEVER REPLAYS (2026-11-26): this used `tail -n0 -F channel.jsonl`, and brepl rewrites that file when it starts
// (trimming it to the last entries). tail -F treats a truncated/replaced file as new and prints ALL of it, so every
// brepl restart (01:21 and 11:04 that day) flooded the main session with weeks-old "⚠ watchdog" / "⚠ brepl frozen"
// lines. Now followChannel() keeps a seq cursor: only entries with a seq above the newest one at start (or seen
// since) are new; a rewritten file is re-read but its old seqs are skipped. On top of that, staleReason() drops any
// entry whose ts (ms, written by brepl's send() since 2026-11-26) or leading ISO date is over STALE_MS old.
// dev.debt() runs CHANNEL_CASES (kind channel-replay). family-link watch uses the same rules (follow_channel).
import { open, stat } from "node:fs/promises";

export const STALE_MS = 10 * 60 * 1000;
const ISO = /^\s*(\d{4}-\d\d-\d\d[T ]\d\d:\d\d(?::\d\d(?:\.\d+)?)?(?:Z|[+-]\d\d:?\d\d)?)/;

/** Why an entry must not be shown as new (null = fresh): its ts, or a date at the start of its text, is too old. */
export function staleReason(e: any, now = Date.now()): string | null {
  if (typeof e?.ts === "number" && now - e.ts > STALE_MS) return `written ${new Date(e.ts).toISOString()}`;
  const first = String(e?.text ?? "").split("\n").find((l) => l.trim()) ?? "";
  const m = first.match(ISO);
  if (m) {
    const d = Date.parse(m[1].replace(" ", "T"));
    if (!Number.isNaN(d) && now - d > STALE_MS) return `dated ${m[1]}`;
  }
  return null;
}

export function formatEntry(e: any): string {
  const lines = String(e.text ?? "").split("\n");
  const first = lines.find((l: string) => l.trim()) ?? "";
  const more = lines.length > 1 ? ` (+${lines.length - 1} lines)` : "";
  const n = e.images?.length ?? 0;
  return `${e.t} ${e.source}: ${first.slice(0, 90)}${more}${n ? ` [${n} image${n > 1 ? "s" : ""}]` : ""}`;
}

/** Calls onEntry for each NEW channel entry, forever (or until signal aborts). Survives the file being rewritten,
 *  truncated, replaced or deleted without replaying what was already there when it started. */
export async function followChannel(path: string, onEntry: (e: any) => void, o: { pollMs?: number; signal?: AbortSignal; onSkip?: (e: any, why: string) => void } = {}) {
  const pollMs = o.pollMs ?? 250;
  const startMs = Date.now();
  let cursor = 0, lastTs = 0, offset = 0, ino = -1, buf = "";
  const take = (text: string, initial: boolean) => {
    buf += text;
    let i;
    while ((i = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, i);
      buf = buf.slice(i + 1);
      let e: any;
      try { e = JSON.parse(line.replace(/^\0+/, "")); } catch { continue; }  // NUL padding a power cut left in front of an entry
      const seq = Number(e?.seq) || 0, ts = typeof e?.ts === "number" ? e.ts : 0;
      if (initial) { cursor = Math.max(cursor, seq); lastTs = Math.max(lastTs, ts); continue; }
      // A lower seq is old (replayed by a rewrite), unless the channel restarted its numbering: then only an
      // entry stamped after everything seen (and after we started) counts as new.
      const isNew = seq > cursor || (ts > lastTs && ts >= startMs);
      if (!isNew) { o.onSkip?.(e, `seq ${seq} <= cursor ${cursor}`); continue; }
      cursor = seq;
      lastTs = Math.max(lastTs, ts);
      const why = staleReason(e);
      if (why) { o.onSkip?.(e, why); continue; }
      onEntry(e);
    }
  };
  const readFrom = async (from: number, to: number) => {
    const fh = await open(path, "r");
    try {
      const b = Buffer.alloc(to - from);
      await fh.read(b, 0, b.length, from);
      return b.toString("utf8");
    } finally { await fh.close(); }
  };
  // Start: note the newest seq/ts already there; nothing in the file now is new.
  try {
    const s = await stat(path);
    ino = s.ino; offset = s.size;
    take(await readFrom(0, s.size), true);
    buf = "";
  } catch {}
  while (!o.signal?.aborted) {
    await Bun.sleep(pollMs);
    let s;
    try { s = await stat(path); } catch { continue; }  // deleted: wait for it to come back
    if (s.ino !== ino || s.size < offset) { ino = s.ino; offset = 0; buf = ""; }  // rewritten/replaced: re-read, seq-filtered
    if (s.size === offset) continue;
    try { take(await readFrom(offset, s.size), false); offset = s.size; } catch {}
  }
}

// Regression cases (dev.debt, kind channel-replay): a fake channel is followed while it is appended to, rewritten
// in place (what brepl's startup did), replaced by rename, and renumbered; only the genuinely new entries may show.
export async function channelCaseFailures(): Promise<string[]> {
  const { mkdtemp, writeFile, appendFile, rename, rm } = await import("node:fs/promises");
  const dir = await mkdtemp(`${process.env.TMPDIR ?? "/tmp"}/chwatch-`);
  const p = `${dir}/channel.jsonl`;
  const now = Date.now();
  const L = (seq: number, text: string, ts?: number) => JSON.stringify({ seq, t: "00:00:00", source: "test", text, images: [], ...(ts ? { ts } : {}) }) + "\n";
  const old = [L(1, "2026-11-02T10:00:00+00:00 restarted the main Claude session"), L(2, "brepl frozen old"), L(3, "old job")].join("");
  const got: string[] = [];
  const fails: string[] = [];
  try {
    await writeFile(p, old);
    const ac = new AbortController();
    const run = followChannel(p, (e) => got.push(e.text), { pollMs: 20, signal: ac.signal });
    const tick = () => Bun.sleep(120);
    await tick();
    await appendFile(p, L(4, "new A", now)); await tick();
    await writeFile(p, L(2, "brepl frozen old") + L(3, "old job") + L(4, "new A", now)); await tick();  // shrinking in-place rewrite (brepl's startup trim: what made tail -F replay)
    await appendFile(p, L(5, "new B")); await tick();                          // legacy entry without ts, new seq
    await writeFile(`${p}.tmp`, L(3, "old job") + L(4, "new A", now) + L(5, "new B")); await rename(`${p}.tmp`, p); await tick();  // atomic replace
    await appendFile(p, L(6, `${new Date(now - 3600e3).toISOString()} restarted (an hour-old line)`)); await tick();  // stale dated text
    await appendFile(p, L(7, "stale ts", now - 3600e3)); await tick();         // stale ts
    await writeFile(p, L(1, "renumbered new C", Date.now() + 5)); await tick(); // channel lost its file: seq restarts at 1
    ac.abort();
    await run;
    const want = ["new A", "new B", "renumbered new C"];
    if (JSON.stringify(got) !== JSON.stringify(want)) fails.push(`followChannel showed ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
  } catch (e: any) {
    fails.push(`channel cases crashed: ${e?.message ?? e}`);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
  return fails;
}

if (import.meta.main) {
  if (process.env.MC_CHAT_SESSION) {  // the Minecraft chat session must not take the main session's channel (2026-11-01)
    console.log("channel-watch: this is the Minecraft chat session (MC_CHAT_SESSION): the brepl channel belongs to the main session");
    process.exit(1);
  }
  await followChannel(`${process.env.HOME}/.cache/brepl/channel.jsonl`, (e) => console.log(formatEntry(e)));
}
