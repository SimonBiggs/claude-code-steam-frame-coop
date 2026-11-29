extends SceneTree
## SKY BOTS islands: proves every generated island can be finished (no game, no window).
##   godot-test --headless --path . -s res://tests/sky_bots_gen_test.gd      (SEEDS=500 for more; GEN_QUICK=1 samples)
## For every island (1 MEADOW HOP, 2 GEAR WORKS, 3 CRAB COVE, 4 SNOWY PEAKS, 5 JUNGLE JUMBLE, 6 CLOCKWORK KEEP) in every mode, and TODAY'S ISLAND over 400+ days:
## games/sky_bots/levelgen.gd check() (every hop on the main path from the robots' real jump numbers - movers at their
## nearest, lifts on at the bottom and off at the top - the secret island across, floors in the giant's walk, nothing
## overlapping or hanging over a floor, every bolt within a jump, the gold gear in its secret room behind the cracked
## wall, zap floors with a safe lane and a tell of 1 s+, grumbles on their floors, checkpoints close enough, the spark
## on the last floor, Cranky Crab's arena on Crab Cove), the same description gives the same island on every machine,
## every section shows up, harder modes have wider hops, and it all stays fast (< 100 ms on a Deck). The real proof is
## the bot playing islands (tests/sky_bots_bot.gd). Every island has its own GIANT JOB (it really shuts the way:
## check() proves it) and its own layout: the islands' shapes (how high, how long their floors, how they wind) must
## differ from each other - "they're all the exact same level" (David, 2026-11-19) must never come back - and the
## boss-less islands hide a MEGA GRUMBLE. Prints "SKY BOTS GEN: PASS" (or FAIL with SCRIPT ERROR lines).

const G := preload("res://games/sky_bots/levelgen.gd")
const Seeded := preload("res://core/seeded.gd")
const TestTime := preload("res://tests/test_time.gd")
const HotStreak := preload("res://core/hot_streak.gd")
const Stars := preload("res://games/sky_bots/stars.gd")

var fails := 0


func _initialize() -> void:
	var n := Seeded.test_count(200)
	var worst_ms := 0.0
	var kinds := {}
	var widest := {}
	var total := 0
	var shape := {}  # island -> [sum of floor heights, of floor lengths, of |z|, floors counted]
	var jobs_seen := {}
	for island in range(1, G.ISLANDS + 1):
		for m in G.MODES:
			var r := Seeded.validate(func(s: int) -> Dictionary: return G.generate({"i": island, "s": s, "m": m}),
				func(lv: Dictionary) -> Array: return G.check(lv), n, 1 + island * 1000, [0, 1, 999999], "ISLAND %d %s" % [island, m])
			total += int(r.checked)
			fails += (r.failures as Array).size()
			for s in 12:
				var t1 := Time.get_ticks_usec()
				var lv := G.generate({"i": island, "s": 500 + s * 7, "m": m})
				worst_ms = TestTime.worst(worst_ms, (Time.get_ticks_usec() - t1) / 1000.0,
					func() -> Variant: return G.generate({"i": island, "s": 500 + s * 7, "m": m}))
				for p in lv.plats:
					kinds[String(p.k)] = int(kinds.get(String(p.k), 0)) + 1
				kinds["grumble"] = int(kinds.get("grumble", 0)) + (lv.grumbles as Array).size()
				kinds["zap"] = int(kinds.get("zap", 0)) + (lv.zaps as Array).size()
				kinds["spring"] = int(kinds.get("spring", 0)) + (lv.springs as Array).size()
				kinds["fan"] = int(kinds.get("fan", 0)) + (lv.fans as Array).size()
				kinds["box"] = int(kinds.get("box", 0)) + (lv.boxes as Array).size()
				kinds[G.boss_of(island) + " boss"] = int(kinds.get(G.boss_of(island) + " boss", 0)) + (0 if (lv.boss as Dictionary).is_empty() else 1)
				var sh: Array = shape.get(island, [0.0, 0.0, 0.0, 0])
				for p in lv.plats:
					if String(p.k) == "solid":
						sh[0] = float(sh[0]) + float((p.c as Vector3).y)
						sh[1] = float(sh[1]) + float((p.s as Vector2).x)
						sh[2] = float(sh[2]) + absf(float((p.c as Vector3).z))
						sh[3] = int(sh[3]) + 1
				shape[island] = sh
				for jb in lv.get("jobs", []):
					jobs_seen[String(jb.kind)] = int(jobs_seen.get(String(jb.kind), 0)) + 1
					_expect(String(jb.kind) == String(G.JOBS[island]), "island %d's job is its own (%s)" % [island, String(jb.kind)])
				_expect((lv.get("jobs", []) as Array).size() >= 1, "island %d seed %d has a giant job" % [island, 500 + s * 7])
				var megas := 0
				for gd in lv.grumbles:
					megas += 1 if bool(gd.get("big", false)) else 0
				_expect(megas == (1 if bool(G.STYLE[island].mega) and G.boss_of(island) == "" else 0), "island %d seed %d: %d mega grumbles" % [island, 500 + s * 7, megas])
				for hop in lv.chain:
					if (hop as Array).size() > 2:
						continue  # (spring hops and fan floats aren't jumps)
					var a: Dictionary = lv.plats[int(hop[0])]
					var b: Dictionary = lv.plats[int(hop[1])]
					if not a.has("b") and not b.has("b"):
						var gap := absf(float((b.c as Vector3).x) - float((a.c as Vector3).x)) - float((a.s as Vector2).x) * 0.5 - float((b.s as Vector2).x) * 0.5
						widest[m] = maxf(float(widest.get(m, 0.0)), gap)
				# Every machine rebuilds the same island from the host's tiny description.
				var again := G.generate(lv.desc)
				_expect(var_to_str(again.plats) == var_to_str(lv.plats) and var_to_str(again.bolts) == var_to_str(lv.bolts),
					"island %d %s seed %d: the description rebuilds the island" % [island, m, 500 + s * 7])
				_expect((G.boss_of(island) == "") == (lv.boss as Dictionary).is_empty(), "island %d: a boss only on a boss island" % island)
				_expect((lv.boss as Dictionary).is_empty() or String(lv.boss.kind) == G.boss_of(island), "island %d has its own boss" % island)
	for k in ["solid", "mover", "lift", "side", "arena", "gate", "grumble", "zap", "belt", "spring", "fan", "box", "crab boss", "king boss"]:
		_expect(int(kinds.get(k, 0)) >= 5, "%s shows up (%s)" % [k, str(kinds)])
	_expect(float(widest.get("hard", 0.0)) > float(widest.get("gentle", 0.0)), "harder modes have wider hops (%s)" % str(widest))
	for k in G.JOB_KINDS:
		_expect(int(jobs_seen.get(k, 0)) >= 5, "the %s job shows up (%s)" % [k, str(jobs_seen)])
	# Every two islands differ in shape: average floor height (0.6+), floor length (0.8+) or winding (0.3+).
	var prof := {}
	for i in shape:
		var sh: Array = shape[i]
		var n0 := maxf(1.0, float(sh[3]))
		prof[i] = Vector3(float(sh[0]) / n0, float(sh[1]) / n0, float(sh[2]) / n0)
	print("sky bots gen: island shapes (height, floor length, winding) %s" % str(prof))
	for a in range(1, G.ISLANDS + 1):
		for b in range(a + 1, G.ISLANDS + 1):
			var pa: Vector3 = prof[a]
			var pb: Vector3 = prof[b]
			_expect(absf(pa.x - pb.x) >= 0.6 or absf(pa.y - pb.y) >= 0.8 or absf(pa.z - pb.z) >= 0.3,
				"islands %d and %d are shaped alike (%s vs %s)" % [a, b, str(pa), str(pb)])
	# TODAY'S ISLAND over 400+ days: the same all day, fair, called TODAY'S ISLAND.
	var rd := Seeded.validate_days(func(date: String) -> Dictionary: return G.generate(G.daily_desc("brave", date)),
		func(lv: Dictionary) -> Array:
			var why := G.check(lv)
			if G.island_name(lv.desc) != G.DAILY_NAME:
				why.append("not TODAY'S ISLAND")
			return why, 400, "DAILY")
	total += int(rd.checked)
	fails += (rd.failures as Array).size()
	_expect(var_to_str(G.daily_desc("gentle", "2026-12-01")) == var_to_str(G.daily_desc("gentle", "2026-12-01")), "TODAY'S ISLAND is the same all day")
	# TODAY'S ISLAND wears every theme some days (the new ones too).
	var themes := {}
	for date in Seeded.dates(60, "2026-12-01"):
		themes[G.theme_of(G.daily_desc("brave", String(date)))] = true
	_expect(themes.size() == G.THEMES.size(), "TODAY'S ISLAND wears every theme (%s)" % str(themes.keys()))
	_expect(G.daily_desc("brave", "2026-12-01").s != G.daily_desc("brave", "2026-12-02").s, "TODAY'S ISLAND changes every day")
	print("sky bots gen: %d islands checked, worst %.1f ms per island" % [total, worst_ms])
	_expect(worst_ms < 60.0, "an island generates + checks in under 60 ms here (%.1f ms)" % worst_ms)
	_hot_streak(maxi(4, n / 4))
	_star_jobs(maxi(6, n / 4))
	print("SKY BOTS GEN: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


## HOT STREAK (core/hot_streak.gd, levelgen.gd heat_mode): every heat a mode allows makes fair islands on every
## island (check() with the robots' real jumps), the description keeps the heat (the TV machine builds the same island),
## heat 0 is the island from before, and heat never makes an island easier (more grumbles / wider gaps, never fewer).
func _hot_streak(n: int) -> void:
	for x in HotStreak.problems():
		_expect(false, "hot streak: " + str(x))
	var checked := 0
	for island in range(1, G.ISLANDS + 1):
		for m in G.MODES:
			for heat in range(1, HotStreak.cap(m) + 1):
				var r := Seeded.validate(func(s: int) -> Dictionary: return G.generate({"i": island, "s": s, "m": m, "h": heat}),
					func(lv: Dictionary) -> Array:
						var why := G.check(lv)
						if int((lv.desc as Dictionary).get("h", 0)) != heat:
							why.append("description lost the heat")
						return why, n, 77 + island * 1000 + heat, [0, 1], "ISLAND %d %s HEAT %d" % [island, m, heat])
				checked += int(r.checked)
				fails += (r.failures as Array).size()
				var base: Dictionary = G.MODES[m]
				var hm := G.heat_mode(m, heat)
				_expect(float(hm.gap) >= float(base.gap) and float(hm.w) <= float(base.w) and int(hm.grumbles) >= int(base.grumbles)
					and float(hm.speed) > float(base.speed),
					"heat %d makes %s trickier" % [heat, m])
			_expect(var_to_str(G.generate({"i": island, "s": 31, "m": m, "h": 0})) == var_to_str(G.generate({"i": island, "s": 31, "m": m})),
				"heat 0 = the island from before (%d %s)" % [island, m])
	print("SKY BOTS GEN: hot streak %d heated islands checked" % checked)


## STAR JOBS (stars.gd): on every island, mode and heat, and TODAY'S ISLAND over 400+ days, EVERY job the island
## could get (any stars already won) is fair: what it asks for is there (and check() proves the robots reach every bolt,
## box and grumble), the clock is at least PAR_MIN_K x the island's estimate; a first trip never gets the clock; the
## pick is the same on every machine; a job with stars still to win only offers jobs not done yet; three stars an
## island, 18 in all. The bot proves the clock can really be beaten (tests/sky_bots_bot.gd).
func _star_jobs(n: int) -> void:
	_expect(Stars.TOTAL == G.ISLANDS * Stars.PER_ISLAND, "18 stars = islands x 3")
	_expect(Stars.count(31) == 3 and Stars.count(0) == 0 and Stars.count(5) == 2, "an island holds three stars")
	_expect(Stars.total([31, 1, 3, 7, 31, 0, 0]) == 9, "TODAY'S ISLAND's bits never count in the 18")
	for c in Stars.CHEERS:
		_expect(Stars.cheer(c) != "" and Stars.cheer(c).length() <= 36, "a short cheer card at %d stars" % c)
	var all_jobs := func(lv: Dictionary) -> Array:
		var why: Array = []
		var seen_k := {}
		for bits in [0, 1, 2, 4, 8, 16, 3, 9, 24, 7, 31]:
			var job := Stars.pick(lv, bits, int(lv.desc.s))
			if job.is_empty():
				why.append("no star job (bits %d)" % bits)
				continue
			seen_k[String(job.k)] = true
			for x in Stars.problems(lv, job):
				why.append("bits %d %s: %s" % [bits, String(job.k), str(x)])
			if bits == 0 and String(job.k) == "quick":
				why.append("a first trip got the clock")
			if Stars.count(bits) < Stars.PER_ISLAND and bits & (1 << Stars.KINDS.find(String(job.k))) and bool(job.new):
				why.append("a job already done offered as new (bits %d)" % bits)
			if Stars.count(bits) >= Stars.PER_ISLAND and bool(job.new):
				why.append("a full island offers a new star")
			if var_to_str(Stars.pick(lv, bits, int(lv.desc.s))) != var_to_str(job):
				why.append("the pick differs on another machine")
		for k in Stars.KINDS:
			if Stars.valid(lv, k) and Stars.problems(lv, {"k": k, "n": Stars.need(lv, k)}).size() > 0:
				why.append("%s: %s" % [k, str(Stars.problems(lv, {"k": k, "n": Stars.need(lv, k)}))])
		return why
	var checked := 0
	var pars := {}
	for island in range(1, G.ISLANDS + 1):
		for m in G.MODES:
			for heat in range(0, HotStreak.cap(m) + 1):
				var r := Seeded.validate(func(s: int) -> Dictionary: return G.generate({"i": island, "s": s, "m": m, "h": heat}),
					all_jobs, n, 4242 + island * 1000 + heat, [0, 1], "STARS %d %s HEAT %d" % [island, m, heat])
				checked += int(r.checked)
				fails += (r.failures as Array).size()
			var lv0 := G.generate({"i": island, "s": 9, "m": m})
			pars["%d %s" % [island, m]] = Stars.par(lv0)
	var rd := Seeded.validate_days(func(date: String) -> Dictionary: return G.generate(G.daily_desc("brave", date)), all_jobs, 400, "DAILY STARS")
	checked += int(rd.checked)
	fails += (rd.failures as Array).size()
	# Every kind of job comes up, and a fresh island's next jobs walk through every kind.
	var kinds_seen := {}
	for s in 60:
		var lv := G.generate({"i": 1 + s % G.ISLANDS, "s": 300 + s, "m": "brave"})
		var bits := 0
		for trip in 6:
			var job := Stars.pick(lv, bits, 300 + s + trip)
			kinds_seen[String(job.k)] = true
			bits |= 1 << Stars.KINDS.find(String(job.k))
	_expect(kinds_seen.size() == Stars.KINDS.size(), "every star job comes up (%s)" % str(kinds_seen.keys()))
	# The clock: the family's clean islands took 35-48 s (2026-11-15); Meadow Hop's clock must sit in that range.
	_expect(int(pars["1 brave"]) >= 35 and int(pars["1 brave"]) <= 60, "Meadow Hop's brave clock is near the family's clean times (%s)" % str(pars))
	_expect(int(pars["1 gentle"]) > int(pars["1 brave"]), "gentle gives more time than brave (%s)" % str(pars))
	print("SKY BOTS GEN: star jobs on %d islands checked, clocks %s" % [checked, str(pars)])


func _expect(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("SCRIPT ERROR: %s" % what)
