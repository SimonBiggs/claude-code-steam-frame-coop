extends SceneTree
## TINY TOWN TYCOON flat mayor cursor (mayor_flat.gd step_cursor): the cursor stays on the island.
##   godot-test --headless --path . -s res://tests/tiny_town_tycoon_cursor_test.gd      (SEEDS=300 for more)
## Real play 11-15: a lone TV player (the flat mayor) quit after 12 s; offscreen the same seat's cursor
## sailed off the island into the lake and under the mist, where nothing can be built. Over seeded islands
## (and the old meadow town) with the mist at every stage it checks: every open land cell can hold the
## cursor and is reachable from the start (4-way, the way a stick slides it); a long random stick walk never
## leaves open cells or the island's box; holding a stick to each side for 10 s stops at the coast (on or
## beside open land), never at the board's edge; a cursor left on a misted / sea cell (a new island)
## comes home to land. Prints "SCRIPT ERROR: ..." for each failure.

const IslandGen := preload("res://games/tiny_town_tycoon/islandgen.gd")
const Town := preload("res://games/tiny_town_tycoon/town.gd")
const Defs := preload("res://games/tiny_town_tycoon/defs.gd")
const MayorFlat := preload("res://games/tiny_town_tycoon/mayor_flat.gd")
const Seeded := preload("res://core/seeded.gd")

var fails := 0
var checked := 0


func _initialize() -> void:
	var seeds := Seeded.test_count(int(OS.get_environment("SEEDS")) if OS.has_environment("SEEDS") else 120)
	var t0 := Time.get_ticks_msec()
	var flat := MayorFlat.new()
	for i in seeds:
		var s := 1 + i * 7919
		var town := Town.new()
		town.apply_island(IslandGen.generate(s))
		town.starter_town()
		for mask in [1, 3, 7, 15]:
			town.open_mask = mask
			_check(flat, town, "seed %d mask %d" % [s, mask], s)
	# The old meadow town (made before seeded islands): everything open.
	var old := Town.new()
	old.generate(0)
	old.starter_town()
	_check(flat, old, "old town", 7)
	# Hand-broken: the cursor parked out at sea / under the mist comes home to land.
	var town2 := Town.new()
	town2.apply_island(IslandGen.generate(4242))
	town2.open_mask = 1
	flat.town = town2
	var home := flat.step_cursor(Vector2(0.5, 0.5), Vector2.ZERO)
	_expect(town2.is_open(floori(home.x), floori(home.y)) and town2.is_land(floori(home.x), floori(home.y)),
		"a cursor left out at sea comes home to open land (got %s)" % str(home))
	flat.free()
	print("tiny town cursor: %d towns checked in %d ms, %d failures" % [checked, Time.get_ticks_msec() - t0, fails])
	print("BOT RESULT: %s" % ("PASS" if fails == 0 else "FAIL"))
	quit(0 if fails == 0 else 1)


func _check(flat: Node, town: Town, tag: String, s: int) -> void:
	checked += 1
	flat.town = town
	var box: Rect2 = flat.play_box()
	if box.size.x <= 0.0:
		_fail("%s: no open land box" % tag)
		return
	var start: Vector2 = flat.home_spot()
	_expect(flat.can_stand(start, box), "%s: the start spot %s is allowed" % [tag, str(start)])
	# Every open land cell can hold the cursor and is reachable (4-way flood over allowed cells).
	var seen := {}
	var todo: Array[Vector2i] = [Vector2i(floori(start.x), floori(start.y))]
	seen[todo[0]] = true
	while not todo.is_empty():
		var c: Vector2i = todo.pop_back()
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if not seen.has(n) and flat.can_stand(Vector2(n.x + 0.5, n.y + 0.5), box):
				seen[n] = true
				todo.append(n)
	for z in Defs.GRID:
		for x in Defs.GRID:
			if town.is_open(x, z) and town.is_land(x, z) and not seen.has(Vector2i(x, z)):
				_fail("%s: open land cell %d,%d can't be reached by the cursor" % [tag, x, z])
				return
	# A long random stick walk (60 fps, CURSOR_SPEED) stays on open cells inside the box.
	var rng := RandomNumberGenerator.new()
	rng.seed = s
	var cur := start
	var dir := Vector2.RIGHT
	for k in 900:
		if k % 40 == 0:
			dir = Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.3, 1.0)
		cur = flat.step_cursor(cur, dir * MayorFlat.CURSOR_SPEED / 60.0)
		if not flat.can_stand(cur, box):
			_fail("%s: the random walk left the island at %s (step %d)" % [tag, str(cur), k])
			return
	# Holding the stick to each side for 10 s stops at the coast, not out at sea.
	for d2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		var p := start
		for k in 600:
			p = flat.step_cursor(p, d2 * MayorFlat.CURSOR_SPEED / 60.0)
		var c := Vector2i(floori(p.x), floori(p.y))
		var coast := false
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var n := c + Vector2i(dx, dz)
				if town.inside(n.x, n.y) and town.is_open(n.x, n.y) and (town.terrain(n.x, n.y) != Defs.T_WATER or town.has_road(n.x, n.y)):
					coast = true
		_expect(coast, "%s: holding %s ends out at sea (cell %s, not beside open land)" % [tag, str(d2), str(c)])


func _expect(ok: bool, what: String) -> void:
	if not ok:
		_fail(what)


func _fail(what: String) -> void:
	fails += 1
	print("SCRIPT ERROR: tiny town cursor: " + what)
