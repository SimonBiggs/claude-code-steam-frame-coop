extends SceneTree
## DUNGEON DELVE: CINDER'S SPARKS and the QUICK DIVE (no game, no window).
##   godot-test --headless --path . -s res://tests/dungeon_delve_sparks_test.gd   (GEN_QUICK=1 = the landing sample)
## The validator (Sparks.problem) on every camp of a run (zone x floor) x 1-6 heroes x many seeds and TODAY'S
## dungeon for 400 days: every spark lands on open camp floor, apart, and ONE hero at 80 % of the slowest hero's speed
## can catch every spark in order from where the camp puts the party. Also:
##  - the camp's real props (deep.gd SHOP_SPOTS, ALTAR_SPOTS, TIP_SPOT, the fire, the stairs, the spawn) are where
##    sparks.gd keeps out of (so a moved prop can't get a spark landing in it);
##  - deep.gd's pickup physics (gravity, 60 fps steps) really lands each spark on its ring, after its flight time;
##  - sparks of every colour show up, never all one colour; most showers make you move;
##  - the build: damage / speed grow per spark and stop at MAX_EACH, RAINBOW needs all four;
##  - the same seed gives the same shower; deep.gd throws, catches and draws them on every machine;
##  - the VR knight is only ever moved through deep._blink_knight (his old spot must not wake a room of a new floor);
##  - the QUICK DIVE goes to the open biomes in turn (a biome opens when the one before's boss falls), and every dive
##    (each biome x seeds, a party that grabs each tool and one that misses them) is solvable floor by floor: it skips a
##    floor, so its tools differ from a full run's (FloorGen.gate_problem + FloorGen.solve reach the stairs / boss).
## Prints "SCRIPT ERROR: SPARKS ..." for each failure.

const Sparks := preload("res://games/dungeon_delve/sparks.gd")
const FloorGen := preload("res://games/dungeon_delve/floorgen.gd")
const Deep := preload("res://games/dungeon_delve/deep.gd")
const Seeded := preload("res://core/seeded.gd")

var fails := 0
var checks := 0
var move_dist := 0.0
var move_n := 0
var kinds_seen := {}


func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	_check_props()
	_check_physics()
	var seeds := Seeded.test_count(60, 12)
	for sd in seeds:
		var seed_v := 1000 + sd * 7919
		for z in FloorGen.ZONE_COUNT + 1:
			for fl in FloorGen.FLOORS_PER_ZONE:
				for players in range(1, 7):
					_check(Sparks.shower(seed_v, z, fl, players), players, "seed %d camp %d-%d x%d" % [seed_v, z + 1, fl + 1, players])
	# TODAY'S DUNGEON: the seed everyone plays all day, for 400 days (quick runs: today's sample + the next 14 days).
	var r := Seeded.validate_days(func(date: String) -> Variant:
			var camps: Array = []
			for fl in FloorGen.FLOORS_PER_ZONE:
				for players in [1, 2, 4]:
					camps.append([fl, players, Sparks.shower(Deep.daily_seed(date), 0, fl, players)])
			return camps,
		func(camps: Variant) -> Array:
			var out: Array = []
			for c in camps:
				var why := Sparks.problem(c[2], int(c[1]))
				if why != "":
					out.append("camp 1-%d x%d: %s" % [int(c[0]) + 1, int(c[1]), why])
			return out, 400, "SPARKS DAILY")
	fails += (r.get("failures", []) as Array).size()
	var a := Sparks.shower(4242, 1, 2, 3)
	if var_to_str(a) != var_to_str(Sparks.shower(4242, 1, 2, 3)):
		_fail("the same seed gives a different shower")
	if var_to_str(a) == var_to_str(Sparks.shower(4243, 1, 2, 3)):
		_fail("two seeds give the same shower")
	for i in Sparks.count():
		if not kinds_seen.has(Sparks.BASE + i):
			_fail("%s sparks never fly" % String(Sparks.LIST[i]["name"]))
	if move_n > 0 and move_dist / move_n < 1.6:
		_fail("sparks land too near: %.1f m to walk on average (no skill in it)" % (move_dist / move_n))
	print("SPARKS: average walk to the next spark %.1f m" % (move_dist / maxf(1.0, move_n)))
	_check_build()
	_check_quick()
	_check_quick_runs(seeds)
	_check_sources()
	print("SPARKS: %s - %d showers checked, %d failures (%d ms)" % ["PASS" if fails == 0 else "FAIL", checks, fails, Time.get_ticks_msec() - t0])
	quit(1 if fails > 0 else 0)


func _fail(msg: String) -> void:
	fails += 1
	if fails <= 40:
		print("SCRIPT ERROR: SPARKS %s" % msg)


func _check(sh: Array, players: int, tag: String) -> void:
	checks += 1
	var why := Sparks.problem(sh, players)
	if why != "":
		_fail("%s: %s" % [tag, why])
		return
	var at := Sparks.SPAWN
	for s in sh:
		kinds_seen[int(s["kind"])] = true
		move_dist += (s["land"] as Vector2).distance_to(at)
		move_n += 1
		at = s["land"]


## The props deep.gd really builds in a camp are inside sparks.gd's keep-out circles.
func _check_props() -> void:
	var must: Array = []
	for p in Deep.SHOP_SPOTS:
		must.append([p, "a shop stand", 0.8])
	for p in Deep.ALTAR_SPOTS:
		must.append([p, "a relic stone", 0.7])
	must.append([Deep.TIP_SPOT, "the TOP TIP sign", 0.7])
	var camp := FloorGen.generate(1, 0, 0, false, "shop")
	must.append([((camp["rooms"] as Array)[0] as Dictionary)["stairs"], "the stairs", 1.5])
	must.append([Sparks.FIRE, "the campfire", 1.2])
	for m in must:
		for k in 8:  # the prop's whole footprint, not just its middle
			var p: Vector2 = (m[0] as Vector2) + Vector2.from_angle(TAU * k / 8.0) * float(m[2])
			if Sparks.spot_ok(p):
				_fail("a spark could land on %s (%s)" % [String(m[1]), str(p)])
				break
	var src := FileAccess.get_file_as_string("res://games/dungeon_delve/deep.gd")
	if not src.contains("Vector3(-3.2, 0.0, 2.8)"):
		_fail("deep.gd's campfire moved: update Sparks.FIRE and KEEP_OUT")
	if not src.contains("2.6 if k != \"shop\" else %.1f)" % Sparks.SPAWN.y):
		_fail("deep.gd's camp spawn moved: update Sparks.SPAWN")
	if Sparks.open_spots().size() < 200:
		_fail("only %d open spots in the camp" % Sparks.open_spots().size())


## deep.gd _pickups_step's flight (Euler steps at 60 fps, gravity, stops on the floor) lands on the ring in time.
func _check_physics() -> void:
	var dt := 1.0 / 60.0
	for sh in [Sparks.shower(7, 0, 1, 4), Sparks.shower(99, 2, 3, 6), Sparks.shower(1234, 4, 0, 1)]:
		for s in sh:
			var land: Vector2 = s["land"]
			var v := Sparks.launch_velocity(land, float(s["flight"]))
			var p := Vector3(Sparks.FIRE.x, Sparks.FIRE_Y, Sparks.FIRE.y)
			var t := 0.0
			var low_t := -1.0
			while t < 5.0:
				v.y -= Sparks.GRAVITY * dt
				p += v * dt
				t += dt
				if low_t < 0.0 and p.y < Sparks.CATCH_Y and v.y < 0.0:
					low_t = t
				if p.y <= Sparks.LAND_Y:
					break
			var miss := Vector2(p.x, p.z).distance_to(land)
			if miss > Sparks.RING_R * 0.5:
				_fail("a spark lands %.2f m off its ring" % miss)
			if absf(t - float(s["flight"])) > 0.1:
				_fail("a spark flies %.2f s, not %.2f s" % [t, float(s["flight"])])
			if low_t < 0.0 or t - low_t < 0.1:
				_fail("a spark is never low enough to catch before it lands")


func _check_build() -> void:
	if not is_equal_approx(Sparks.might_mul({}), 1.0) or not is_equal_approx(Sparks.swift_mul({"might": 2}), 1.0):
		_fail("no sparks must change nothing")
	if Sparks.might_mul({"might": 2}) <= Sparks.might_mul({"might": 1}):
		_fail("a second MIGHTY spark doesn't hit harder")
	if not is_equal_approx(Sparks.might_mul({"might": 9}), Sparks.might_mul({"might": Sparks.MAX_EACH})):
		_fail("MIGHTY doesn't stop at %d" % Sparks.MAX_EACH)
	if Sparks.swift_mul({"swift": 9}) > 1.3:
		_fail("SWIFT makes heroes too fast (%.2f)" % Sparks.swift_mul({"swift": 9}))
	if Sparks.rainbow({"might": 1, "swift": 1, "hearty": 1}) or not Sparks.rainbow({"might": 1, "swift": 2, "hearty": 1, "lucky": 3}):
		_fail("RAINBOW is wrong")
	for s in Sparks.LIST:
		if String(s["name"]).length() + String(s["what"]).length() > 22:
			_fail("%s's popup is too long" % String(s["name"]))
		if Sparks.kind_of(String(s["id"])) < Sparks.BASE or Sparks.id_of_kind(Sparks.kind_of(String(s["id"]))) != String(s["id"]):
			_fail("%s kind round trip" % String(s["id"]))
	if Sparks.BASE + Sparks.count() > 100:
		_fail("spark kinds run into the relic kinds (100+)")


func _check_quick() -> void:
	for runs in 12:
		if Deep.quick_zone_for(runs, 0) != 0:
			_fail("a dive with no boss beaten leaves the Slime Caves")
	var seen := {}
	for runs in 8:
		seen[Deep.quick_zone_for(runs, 1)] = true
	if seen.keys().size() != 2:
		_fail("Slime King beaten: dives should take turns between 2 biomes (%s)" % str(seen.keys()))
	seen.clear()
	for runs in 12:
		var z := Deep.quick_zone_for(runs, 0b1111)
		seen[z] = true
		if z < 0 or z >= FloorGen.ZONE_COUNT:
			_fail("a dive into biome %d" % z)
	if seen.keys().size() != FloorGen.ZONE_COUNT:
		_fail("every boss beaten: dives should visit every biome")
	if Deep.quick_zone_for(3, 0b0100) != 0:
		_fail("biomes open in order (only the Slime King opens the Bone Crypt)")


func _check_quick_runs(seeds: int) -> void:
	var qf: Array = Deep.QUICK_FLOORS
	if qf.is_empty() or int(qf[0]) != 0 or not FloorGen.is_boss_floor(int(qf.back())):
		_fail("a QUICK DIVE must start on a biome's first floor and end on its boss floor (%s)" % str(qf))
	for sd in seeds:
		var seed_v := 5000 + sd * 104729
		for z in FloorGen.ZONE_COUNT:
			for style in ["grab", "miss"]:
				var tools := FloorGen.tools_by(FloorGen.global_floor(z, 0))
				for fl in qf:
					var f := FloorGen.generate(seed_v, z, int(fl), false, "floor", tools)
					checks += 1
					var why := FloorGen.gate_problem(f)
					if why != "":
						_fail("dive seed %d %d-%d (%s, tools %d): %s" % [seed_v, z + 1, int(fl) + 1, style, tools, why])
					var sol: Dictionary = FloorGen.solve(f, tools)
					if sol.size() != (f["rooms"] as Array).size():
						_fail("dive seed %d %d-%d (%s): only %d of %d rooms can be reached" % [seed_v, z + 1, int(fl) + 1, style, sol.size(), (f["rooms"] as Array).size()])
					if style == "grab" and int(f["tool"]) >= 0:
						tools |= 1 << int(f["tool"])


func _check_sources() -> void:
	var src := FileAccess.get_file_as_string("res://games/dungeon_delve/deep.gd")
	for needle in ["_sparks_step(delta)", "\"d_spark\":", "Sparks.might_mul(", "Sparks.swift_mul(", "_collect_spark(slot, st, k, p)",
			"Sparks.shower(seed_v", "_finish_quick(won)", "\"quick\": Vector3("]:
		if not src.contains(needle):
			_fail("deep.gd is missing %s" % needle)
	# The VR knight's blink: one helper that counts him at his new spot at once (a stale spot woke the wrong room).
	if src.count("main.blink(") != 1 or not src.contains("func _blink_knight("):
		_fail("deep.gd: move the VR knight only with _blink_knight (found %d main.blink calls)" % src.count("main.blink("))
	if not FileAccess.get_file_as_string("res://games/dungeon_delve/loot.gd").contains("Sparks.mesh(kind)"):
		_fail("loot.gd doesn't draw sparks")
	if not FileAccess.get_file_as_string("res://games/dungeon_delve/main.gd").contains("\"quick\"]"):
		_fail("main.gd can't start a QUICK DIVE from the arcade (DD_TRY=quick)")
