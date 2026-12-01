extends SceneTree
## DUNGEON DELVE: SOOT'S GRABBER (no game, no window).
##   godot-test --headless --path . -s res://tests/dungeon_delve_grabber_test.gd   (GEN_QUICK=1 = the landing sample)
## The validator (Grabber.problem) on every camp of a run (biome x floor) x 1-6 heroes x many seeds and TODAY'S
## dungeon for 400 days: the pile settles (nothing floats or overlaps, all inside the glass), has a spark, at most one
## rare thing, a fair worth, and digs out completely by aiming over the top thing (every such grab gets it). Also:
##  - EMPTY STREAKS: thousands of grab sequences with careless aims (anywhere in the box, even the corners) never
##    come up empty more than Grabber.MAX_EMPTY times in a row (Cinder's puff), on every machine the same;
##  - skill pays: careful aims (over the top thing) get something every time, random aims less often (but often
##    enough to be fun);
##  - the same seed gives the same pile, other seeds others; every type of thing turns up; rare things turn up in
##    about RARE_CHANCE of piles; every type gives something deep.gd knows (a pickup kind, or the relic);
##  - the box and its pad are in the camp's open space: clear of the shop stands, counter, stairs, sign, friends and
##    the altar; floorgen makes the box solid; Cinder's sparks never land in it or on the pad;
##  - deep.gd wires it (pile at each camp, the claw requests, the camera, the guide), and the bot plays it.
## Prints "SCRIPT ERROR: GRABBER ..." for each failure.

const Grabber := preload("res://games/dungeon_delve/grabber.gd")
const Sparks := preload("res://games/dungeon_delve/sparks.gd")
const FloorGen := preload("res://games/dungeon_delve/floorgen.gd")
const Friends := preload("res://games/dungeon_delve/friends.gd")
const Relics := preload("res://games/dungeon_delve/relics.gd")
const Deep := preload("res://games/dungeon_delve/deep.gd")
const Seeded := preload("res://core/seeded.gd")

var fails := 0
var checks := 0
var types_seen := {}
var rare_n := 0


func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	var seeds := Seeded.test_count(40, 8)
	for sd in seeds:
		var seed_v := 1000 + sd * 7919
		for z in FloorGen.ZONE_COUNT + 1:
			for fl in FloorGen.FLOORS_PER_ZONE:
				for players in range(1, 7):
					_check(Grabber.pile(seed_v, z, fl, players), players, "seed %d camp %d-%d x%d" % [seed_v, z + 1, fl + 1, players])
	var r := Seeded.validate_days(func(date: String) -> Variant:
			var camps: Array = []
			for fl in FloorGen.FLOORS_PER_ZONE:
				for players in [1, 2]:
					camps.append([fl, players, Grabber.pile(Deep.daily_seed(date), 0, fl, players)])
			return camps,
		func(camps: Variant) -> Array:
			var out: Array = []
			for c in camps:
				var why := Grabber.problem(c[2], int(c[1]))
				if why != "":
					out.append("camp 1-%d x%d: %s" % [int(c[0]) + 1, int(c[1]), why])
			return out, 400, "GRABBER DAILY")
	fails += (r.get("failures", []) as Array).size()
	if var_to_str(Grabber.pile(4242, 1, 2, 2)) != var_to_str(Grabber.pile(4242, 1, 2, 2)):
		_fail("the same seed gives a different pile")
	if var_to_str(Grabber.pile(4242, 1, 2, 2)) == var_to_str(Grabber.pile(4243, 1, 2, 2)):
		_fail("two seeds give the same pile")
	for i in Grabber.TYPES.size():
		if not types_seen.has(i):
			_fail("%s never turns up" % String(Grabber.TYPES[i]["name"]))
		if String(Grabber.TYPES[i]["id"]) != "relic" and Grabber.reward_kinds(i).is_empty():
			_fail("%s gives nothing deep.gd knows" % String(Grabber.TYPES[i]["name"]))
	var rare_share := float(rare_n) / maxf(1.0, checks)
	if absf(rare_share - Grabber.RARE_CHANCE) > 0.12:
		_fail("rare things in %.0f %% of piles (want about %.0f %%)" % [rare_share * 100.0, Grabber.RARE_CHANCE * 100.0])
	print("GRABBER: rare things in %.0f %% of piles" % (rare_share * 100.0))
	_check_streaks(seeds)
	_check_place()
	_check_sources()
	print("GRABBER: %s - %d piles checked, %d failures (%d ms)" % ["PASS" if fails == 0 else "FAIL", checks, fails, Time.get_ticks_msec() - t0])
	quit(1 if fails > 0 else 0)


func _fail(msg: String) -> void:
	fails += 1
	if fails <= 40:
		print("SCRIPT ERROR: GRABBER %s" % msg)


func _check(items: Array, players: int, tag: String) -> void:
	checks += 1
	var why := Grabber.problem(items, players)
	if why != "":
		_fail("%s: %s" % [tag, why])
		return
	for it in items:
		types_seen[int(it["t"])] = true
		if bool(Grabber.info(int(it["t"])).get("rare", false)):
			rare_n += 1


## Careless and careful grab sequences: the empty streak never passes MAX_EMPTY; careful aims always get something.
func _check_streaks(seeds: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var random_got := 0
	var random_n := 0
	var longest := 0
	var pity_n := 0
	for sd in seeds * 4:
		var players := 1 + sd % 2
		var items := Grabber.pile(5000 + sd * 31, sd % 5, sd % 4, players)
		var streak := 0
		var grabs := 0
		# A whole run's worth of camps on one pile (more grabs than a camp gives), half careless, all random.
		while not items.is_empty() and grabs < 12:
			var aim := Vector2(rng.randf_range(-Grabber.INNER.x, Grabber.INNER.x), rng.randf_range(-Grabber.INNER.y, Grabber.INNER.y))
			var g := Grabber.grab(items, aim, streak, hash([sd, grabs]))
			if var_to_str(g) != var_to_str(Grabber.grab(items, aim, streak, hash([sd, grabs]))):
				_fail("the same grab came out two ways")
			var got := (g["keep"] as Array).size()
			random_n += 1
			if bool(g["pity"]):
				pity_n += 1
			else:
				random_got += 1 if got > 0 else 0
			streak = 0 if got > 0 else streak + 1
			longest = maxi(longest, streak)
			if streak > Grabber.MAX_EMPTY:
				_fail("pile %d: %d empty grabs in a row (max %d)" % [sd, streak, Grabber.MAX_EMPTY])
				break
			items = Grabber.after(items, g, aim)
			grabs += 1
		# Careful: over the top thing, every time (the slips can't touch it: it's in the middle).
		var items2 := Grabber.pile(5000 + sd * 31, sd % 5, sd % 4, players)
		for k in 6:
			var ti := Grabber.top_index(items2)
			if ti < 0:
				break
			var tp: Vector3 = (items2[ti] as Dictionary)["p"]
			var g2 := Grabber.grab(items2, Vector2(tp.x, tp.z), 0, k)
			if (g2["keep"] as Array).is_empty() or bool(g2["pity"]):
				_fail("pile %d: a careful grab came up empty" % sd)
				break
			items2 = Grabber.after(items2, g2, Vector2(tp.x, tp.z))
	var rate := float(random_got) / maxf(1.0, random_n)
	print("GRABBER: random aims get something %.0f %% of the time by themselves, Cinder helped %d of %d grabs, longest empty streak %d" % [rate * 100.0, pity_n, random_n, longest])
	if rate < 0.25:
		_fail("random aims get something only %.0f %% of the time: too hard" % (rate * 100.0))
	if rate > 0.9:
		_fail("random aims get something %.0f %% of the time: aiming doesn't matter" % (rate * 100.0))
	# The puff really fires: an aim in an empty corner after an empty grab.
	var items3 := Grabber.pile(77, 0, 0, 1)
	var g3 := Grabber.grab(items3, Vector2(-Grabber.INNER.x, -Grabber.INNER.y), Grabber.MAX_EMPTY, 1)
	if (g3["keep"] as Array).is_empty():
		_fail("an empty grab after %d empty ones gave nothing (Cinder's puff)" % Grabber.MAX_EMPTY)


## The box and pad sit in the camp's open space, the box is solid, sparks keep out of both.
func _check_place() -> void:
	var box_min := Grabber.AT - Grabber.BOX
	var box_max := Grabber.AT + Grabber.BOX
	var near := func(p: Vector2, r: float) -> bool:
		var q := Vector2(clampf(p.x, box_min.x, box_max.x), clampf(p.y, box_min.y, box_max.y))
		return q.distance_to(p) < r
	for sp in Deep.SHOP_SPOTS:
		if near.call(sp, 0.6) or sp.distance_to(Grabber.PAD) < Grabber.PAD_R + 0.45:
			_fail("the grabber is on a shop stand (%s)" % str(sp))
	for sp2 in Deep.ALTAR_SPOTS:
		if near.call(sp2, 0.6) or sp2.distance_to(Grabber.PAD) < Grabber.PAD_R + 0.5:
			_fail("the grabber is on a relic stone (%s)" % str(sp2))
	if near.call(Deep.TIP_SPOT, 0.5):
		_fail("the grabber is on the TOP TIP sign")
	for fs in Friends.CAMP_SPOTS:
		if near.call(fs, 0.45) or fs.distance_to(Grabber.PAD) < Grabber.PAD_R + 0.4:
			_fail("the grabber is on a friend's seat (%s)" % str(fs))
	var camp := FloorGen.generate(1, 0, 0, false, "shop")
	var stairs: Vector2 = ((camp["rooms"] as Array)[0] as Dictionary)["stairs"]
	if near.call(stairs, 1.6):
		_fail("the grabber is on the stairs")
	if box_min.x < Deep.COUNTER_HALF + 0.15 and box_min.y < -1.35:
		_fail("the grabber is in the shop counter (counter to x %.2f, box from %.2f)" % [Deep.COUNTER_HALF, box_min.x])
	if absf(box_max.x) > 5.5 - 0.5 or absf(box_min.y) > 5.5 - 0.3:
		_fail("the grabber is in a wall")
	if near.call(Sparks.SPAWN, 1.0):
		_fail("the grabber is where the heroes arrive")
	# Solid: a hero can't walk into the glass, but can stand on the pad.
	var rects := FloorGen.walk_rects(camp, 0)
	var obst := FloorGen.obstacle_rects(camp)
	var mid := FloorGen.to_world(camp, 0, Grabber.AT)
	if FloorGen.walkable(rects, obst, mid, 0.3):
		_fail("heroes can walk into the grabber's box")
	if not FloorGen.walkable(rects, obst, FloorGen.to_world(camp, 0, Grabber.PAD), 0.3):
		_fail("heroes can't stand on the grabber's pad")
	if not FloorGen.walkable(rects, obst, FloorGen.to_world(camp, 0, Sparks.SPAWN), 0.3):
		_fail("heroes can't stand where they arrive at camp")
	# Sparks keep out of it.
	for k in 24:
		var a := TAU * k / 24.0
		for rr in [0.0, 0.4, 0.8]:
			var p := Grabber.AT + Vector2(cos(a) * Grabber.BOX.x, sin(a) * Grabber.BOX.y) * float(rr) / 0.8
			if Sparks.spot_ok(p):
				_fail("a spark could land in the grabber at %s" % str(p))
				return
		var pp := Grabber.PAD + Vector2.from_angle(a) * Grabber.PAD_R * 0.8
		if Sparks.spot_ok(pp):
			_fail("a spark could land on the grabber's pad at %s" % str(pp))
			return


func _check_sources() -> void:
	var src := FileAccess.get_file_as_string("res://games/dungeon_delve/deep.gd")
	for want in ["Grabber.pile(", "\"claw\":", "\"claw_drop\":", "_grab_step(delta)", "Grabber.grab(", "func _grab_view(", "Grabber.MAX_EMPTY"]:
		if not src.contains(want):
			_fail("deep.gd lost %s" % want)
	var fg := FileAccess.get_file_as_string("res://games/dungeon_delve/floorgen.gd")
	if not fg.contains("Grabber.AT"):
		_fail("floorgen.gd doesn't make the grabber solid")
	var bot := FileAccess.get_file_as_string("res://tests/dungeon_delve_deep_bot.gd")
	if not bot.contains("Grabber."):
		_fail("the deep bot never plays the grabber")
