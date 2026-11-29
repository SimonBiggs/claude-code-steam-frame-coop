extends RefCounted
## SKY BOTS STAR JOBS: a reason to hop back to an island you've already cleared. Every trip to an island brings one
## STAR JOB from Granny Gizmo, picked for that very island (levelgen.gd builds a new layout every visit):
##   bolts   grab every bolt                  bots    let every little bot out of its box
##   pops    pop every grumble (the MEGA too)  pound   ground-pound 3 times (B in the air: nobody used it yet)
##   quick   reach the spark before the clock runs out (the par is worked out from this island's own layout)
## Do it and reach the spark: a STAR for that island (each job once per island, three stars an island, 18 in all).
## Stars light up round the Sky Lamp in Gizmo Town (hub.gd set_stars) and Granny Gizmo cheers at 1, 6, 12 and 18.
## TODAY'S ISLAND has a star job too ("today's star", the same one for everyone, counted on its own).
## 2026-11-29 measured (telemetry, 7 family islands): every island cleared, 0-1 falls on most, 35-48 s a clean
## island, nearly every bolt taken, never a dash or a pound - so: easy stars first (bolts, bots), new moves (pound),
## the clock last. Pure functions: the game, tests/sky_bots_gen_test.gd (problems() on every island / mode / heat)
## and the bot (the clock is really beaten) all use them.

const G := preload("res://games/sky_bots/levelgen.gd")
const Seeded := preload("res://core/seeded.gd")

const KINDS: Array[String] = ["bolts", "bots", "pops", "pound", "quick"]
const PER_ISLAND := 3
const TOTAL := 18  ## G.ISLANDS * PER_ISLAND
const POUNDS := 3
const CHEERS: Array[int] = [1, 6, 12, 18]  ## total stars that get a story card
## The clock: PAR_K x this island's estimate + PAR_ADD seconds, rounded up to 5 (x the mode's share).
## Calibrated on the family's real clean islands (2026-11-15: 35-48 s) against est(): a rush beats it, a stroll doesn't.
const PAR_K := 1.8
const PAR_ADD := 8.0
const PAR_MODE := {"gentle": 1.25, "brave": 1.0, "hard": 1.0}  ## (hard islands are trickier already: a solo bot missed at 0.9x)
const PAR_MIN_K := 1.5  ## problems(): the par is always at least this many times the estimate (fair)
const PAR_MAX := 180.0
const BOSS_HIT := 2.0  ## seconds a boss's hit costs (walk, tell, stomp, dizzy: boss.gd)
const HOP_COST := 0.2  ## seconds each hop on the way costs (lining up)
const LINES := {
	"bolts": "Grab every bolt!",
	"bots": "Free every little bot!",
	"pops": "Pop every grumble!",
	"pound": "Ground-pound 3 times!",
	"quick": "Beat the clock: %d s!",
}
const PICS := {"bolts": "boltnut", "bots": "botbox", "pops": "grumble", "pound": "skybot", "quick": "star"}
const SHORT := {"bolts": "BOLTS", "bots": "BOTS", "pops": "GRUMBLES", "pound": "POUNDS", "quick": "CLOCK"}


## Is job `kind` possible on this island? (bolts / boxes / grumbles must be there; quick needs a spark to reach)
static func valid(lv: Dictionary, kind: String) -> bool:
	match kind:
		"bolts":
			return (lv.get("bolts", []) as Array).size() > 0
		"bots":
			return (lv.get("boxes", []) as Array).size() > 0
		"pops":
			return (lv.get("grumbles", []) as Array).size() > 0
		"pound":
			return true
		"quick":
			return lv.get("goal", Vector3.INF) != Vector3.INF
	return false


## Seconds a quick team needs, roughly: running start to spark, waiting for lifts / movers, a giant job's button, a
## boss's hits, a little for every hop.
static func est(lv: Dictionary) -> float:
	var start: Vector3 = lv.get("start", Vector3.ZERO)
	var goal: Vector3 = lv.get("goal", start)
	var t := absf(goal.x - start.x) / G.RUN
	for p in lv.get("plats", []):
		if (p as Dictionary).has("b"):
			t += float(p.per) * 0.5
	t += float((lv.get("jobs", []) as Array).size()) * (1.0 / G.BUTTON_RATE + 2.0)
	var boss: Dictionary = lv.get("boss", {})
	if not boss.is_empty():
		t += float(boss.get("hp", 4)) * BOSS_HIT
	t += float((lv.get("chain", []) as Array).size()) * HOP_COST
	return t


## The clock for job "quick" (whole seconds, a multiple of 5).
static func par(lv: Dictionary) -> int:
	var m := String((lv.get("desc", {}) as Dictionary).get("m", lv.get("mode", "brave")))
	var s := (est(lv) * PAR_K + PAR_ADD) * float(PAR_MODE.get(m, 1.0))
	return int(minf(PAR_MAX, ceilf(s / 5.0) * 5.0))


## How many of an island's jobs are done (bits: one per KINDS), never more than PER_ISLAND.
static func count(bits: int) -> int:
	var n := 0
	for k in KINDS.size():
		n += (bits >> k) & 1
	return mini(n, PER_ISLAND)


## Stars over every island (stars: the save's list, index = island, 0 = TODAY'S ISLAND: not counted).
static func total(stars: Array) -> int:
	var n := 0
	for i in range(1, mini(stars.size(), G.ISLANDS + 1)):
		n += count(int(stars[i]))
	return n


## This trip's job: {"k": kind, "n": how many (bolts, bots, pops, pounds) or the clock's seconds (quick), "new": a star
## still to win}. bits: the island's jobs done already. A first trip never gets the clock; an island with all its stars
## gets a job for fun ("new": false). seed: the island description's seed (every machine picks the same).
static func pick(lv: Dictionary, bits: int, seed_value: int) -> Dictionary:
	var r := Seeded.rng(seed_value, "star job")
	var open: Array = []
	for k in KINDS:
		if valid(lv, k):
			open.append(k)
	if open.is_empty():
		return {}
	var fresh: Array = open.filter(func(k: String) -> bool: return not bits & (1 << KINDS.find(k)))
	var new := count(bits) < PER_ISLAND and not fresh.is_empty()
	var from: Array = fresh if new else open
	if bits == 0 and from.size() > 1:
		from = from.filter(func(k: String) -> bool: return k != "quick")
	var k := String(Seeded.pick(r, from))
	return {"k": k, "n": need(lv, k), "new": new}


static func need(lv: Dictionary, kind: String) -> int:
	match kind:
		"bolts":
			return (lv.bolts as Array).size()
		"bots":
			return (lv.boxes as Array).size()
		"pops":
			return (lv.grumbles as Array).size()
		"pound":
			return POUNDS
		"quick":
			return par(lv)
	return 0


## How far along: [have, done]. got: {"bolts", "bots", "pops", "pounds"} counts so far; secs: the clock's seconds
## (quick: done = still inside the par; it's won when the spark is reached).
static func progress(job: Dictionary, got: Dictionary, secs: float) -> Array:
	var k := String(job.get("k", ""))
	var n := int(job.get("n", 0))
	if k == "quick":
		var left := ceili(float(n) - secs)
		return [maxi(0, left), left > 0]
	var key := {"bolts": "bolts", "bots": "bots", "pops": "pops", "pound": "pounds"}.get(k, k) as String
	var have := int(got.get(key, 0))
	return [mini(have, n), n > 0 and have >= n]


## The HUD's few words: "BOLTS 12/33", "CLOCK 41".
static func hud_text(job: Dictionary, prog: Array) -> String:
	var k := String(job.get("k", ""))
	if k == "quick":
		return "%s %d" % [SHORT.get(k, "STAR"), int(prog[0])]
	return "%s %d/%d" % [SHORT.get(k, "STAR"), int(prog[0]), int(job.get("n", 0))]


## Granny Gizmo's card line for the job.
static func line(job: Dictionary) -> String:
	var k := String(job.get("k", ""))
	return LINES.get(k, "Star job!") % int(job.get("n", 0)) if k == "quick" else String(LINES.get(k, "Star job!"))


## The story card when the star total reaches n (CHEERS), else "".
static func cheer(n: int) -> String:
	match n:
		1:
			return "A star! Win three on every island!"
		6:
			return "Six stars! The sky twinkles!"
		12:
			return "Twelve stars! Nearly there!"
		18:
			return "Every star! The sky is full!"
	return ""


## What's unfair about job on island lv (empty = fine). tests/sky_bots_gen_test.gd runs it on every island, mode and
## heat. The island itself must pass levelgen.gd check() (every bolt within a jump, every bot box and grumble on a floor
## the robots reach): so "every bolt" / "every bot" / "every grumble" can always be done.
static func problems(lv: Dictionary, job: Dictionary) -> Array:
	var out: Array = []
	var k := String(job.get("k", ""))
	if not KINDS.has(k):
		return ["no star job"]
	if not valid(lv, k):
		out.append("%s job on an island without any" % k)
	if int(job.get("n", 0)) != need(lv, k) or int(job.get("n", 0)) <= 0:
		out.append("%s job wants %d" % [k, int(job.get("n", 0))])
	if k == "quick":
		var p := float(job.n)
		if p < est(lv) * PAR_MIN_K:
			out.append("clock %d s is under %.1fx the island's %.1f s" % [int(p), PAR_MIN_K, est(lv)])
		if p > PAR_MAX:
			out.append("clock %d s too long" % int(p))
	if k == "pops":
		for gr in lv.grumbles:
			if int((gr as Dictionary).get("p", -1)) < 0:
				out.append("a grumble on no floor")
	if line(job).length() > 28:
		out.append("line too long for a card: %s" % line(job))
	return out
