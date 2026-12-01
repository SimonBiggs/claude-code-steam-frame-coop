extends RefCounted
## DUNGEON DELVE: CINDER'S SPARKS (the catch between floors, and the build that grows every run).
## When the party reaches a camp, Cinder puffs on the campfire and a shower of coloured SPARKS flies out, one after
## another. Each one shows a glowing ring where it will land: get there and catch it as it comes down (still in the
## air = CATCH! +2 gold), or grab it in the GROUND seconds it glows on the floor before it fizzles out.
## A spark is the catcher's for the rest of the run, and sparks stack (MAX_EACH of a colour):
##   MIGHTY (red)   hit harder (+25 % a spark)          SWIFT (blue)  run faster (+8 % a spark)
##   HEARTY (green) +1 heart for good (and one back)    LUCKY (gold)  gold pops out of every room you clear
## One of every colour = RAINBOW: a potion. A colour that is full already turns into gold.
## So: skill (reading the rings, racing your friends), luck (which colours fly) and a build that is different every run.
## Pure data + a seeded generator, so tests/dungeon_delve_sparks_test.gd can prove every shower is fair: every
## spark lands on open camp floor (clear of the shop, stairs, fire, altar, signs and each other) and ONE hero
## walking at the slowest hero speed can catch EVERY spark in order, starting from where the camp puts them.
## In the run a spark is a pickup of kind BASE + index (deep.gd _sparks_step throws them, _collect gives them).

const MeshKit := preload("res://core/mesh_kit.gd")
const ResCache := preload("res://core/res_cache.gd")

const BASE := 60  ## pickup kind of spark 0 (Loot kinds are < 20, relics 100+)
const LIST: Array[Dictionary] = [
	{"id": "might", "name": "MIGHTY", "color": Color(1.0, 0.36, 0.25), "icon": "sword", "what": "HIT HARDER"},
	{"id": "swift", "name": "SWIFT", "color": Color(0.35, 0.78, 1.0), "icon": "bolt", "what": "RUN FASTER"},
	{"id": "hearty", "name": "HEARTY", "color": Color(0.42, 0.95, 0.45), "icon": "heart", "what": "+1 HEART"},
	{"id": "lucky", "name": "LUCKY", "color": Color(1.0, 0.84, 0.28), "icon": "coin", "what": "GOLD FROM ROOMS"},
]
const MAX_EACH := 3  ## sparks of one colour that count; more turn into FULL_GOLD
const FULL_GOLD := 3
const CATCH_GOLD := 2  ## caught before it touched the floor
const MIGHT_STEP := 0.25
const SWIFT_STEP := 0.08

## The camp (room-local, floorgen.gd shop room; deep.gd builds the props there).
const FIRE := Vector2(-3.2, 2.8)  ## the campfire the sparks fly out of
const FIRE_Y := 0.9
const SPAWN := Vector2(0.0, 3.2)  ## where load_floor puts the heroes in a camp
const AREA := 4.4  ## spark spots stay within +-AREA (the room is +-5.5 inside)
const LAND_Y := 0.3  ## a pickup's resting height (deep.gd _pickups_step)
const GRAVITY := 12.0  ## deep.gd _pickups_step
## [spot, radius] the sparks never land in: the fire, the shop's five stands, the counter and keeper, the stairs, the
## relic altar's stones, the TOP TIP sign, Cinder and her helper at the back, SOOT'S GRABBER and its pad.
const KEEP_OUT: Array = [
	[Vector2(-3.2, 2.8), 1.5], [Vector2(-3.0, 0.2), 0.95], [Vector2(-1.0, 0.2), 0.95], [Vector2(1.0, 0.2), 0.95],
	[Vector2(3.0, 0.2), 0.95], [Vector2(1.8, 2.5), 0.95], [Vector2(0.0, -2.1), 1.2], [Vector2(0.0, -3.6), 1.8],
	[Vector2(2.3, 4.2), 0.8], [Vector2(3.6, 3.3), 0.8], [Vector2(4.3, 1.9), 0.8], [Vector2(3.6, -3.6), 0.9],
	[Vector2(-3.4, -4.2), 0.9], [Vector2(-2.2, -4.4), 0.9],
	[Vector2(2.65, -2.1), 0.95], [Vector2(3.75, -2.1), 0.95], [Vector2(1.75, -2.0), 0.75]]  # SOOT'S GRABBER box + pad (grabber.gd)
const SPACING := 1.4  ## sparks land at least this far apart
const RING_R := 0.55  ## the landing ring's size
const START := 2.4  ## seconds after the camp starts (the SHOP banner first)
const GAP := 1.0  ## between two sparks leaving the fire
const FLIGHT_MIN := 1.2
const FLIGHT_MAX := 1.7
const GROUND := 2.6  ## seconds a landed spark glows before it fizzles
const CATCH_Y := 1.6  ## low enough to grab (a hero standing on the ring catches it as it comes down)
const PICK_R := 0.7  ## deep.gd _pickups_step: how near a hero must be
const HERO_SPEED := 3.4  ## hero.gd SPEED x the slowest class (1.0)
const FAIR_SPEED := HERO_SPEED * 0.8  ## the validator's hero is a bit slower than a real one (turns, friends in the way)


static func count() -> int:
	return LIST.size()


static func is_kind(kind: int) -> bool:
	return kind >= BASE and kind < BASE + LIST.size()


static func kind_of(id: String) -> int:
	for i in LIST.size():
		if String(LIST[i]["id"]) == id:
			return BASE + i
	return -1


static func id_of_kind(kind: int) -> String:
	return String(LIST[kind - BASE]["id"]) if is_kind(kind) else ""


static func info(id: String) -> Dictionary:
	for s in LIST:
		if String(s["id"]) == id:
			return s
	return {}


## How many sparks fly at a camp for this many heroes.
static func shower_size(players: int) -> int:
	return clampi(3 + players, 4, 7)


## Is this room-local spot open camp floor (inside the area, clear of every prop)?
static func spot_ok(p: Vector2) -> bool:
	if absf(p.x) > AREA or absf(p.y) > AREA:
		return false
	for ko in KEEP_OUT:
		if p.distance_to(ko[0]) < float(ko[1]):
			return false
	return true


## The open spots on a 0.25 m grid (cached: every shower picks from these).
static var _spots_cache: Array = []
static func open_spots() -> Array:
	if _spots_cache.is_empty():
		var n := int(AREA / 0.25)
		for ix in range(-n, n + 1):
			for iz in range(-n, n + 1):
				var p := Vector2(ix * 0.25, iz * 0.25)
				if spot_ok(p):
					_spots_cache.append(p)
	return _spots_cache


## A camp's shower: [{"kind", "land" (room-local Vector2), "go" (s after the camp starts), "flight" (s)}], in
## landing order. The same for every machine and every retry (seeded by the run, the floor and the party size).
static func shower(seed_value: int, zone: int, floor_i: int, players: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed_value, zone, floor_i, players, "sparks"])
	var n := shower_size(players)
	var kinds: Array = []
	for i in n:
		kinds.append(BASE + rng.randi_range(0, LIST.size() - 1))
	if kinds.count(kinds[0]) == n:  # never all one colour
		kinds[n - 1] = BASE + (int(kinds[0]) - BASE + 1) % LIST.size()
	var spots := open_spots()
	var out: Array = []
	var at := SPAWN
	var free_t := 0.0  # when the fair hero is at `at` and free to walk on
	for i in n:
		var go := START + GAP * i
		var flight := rng.randf_range(FLIGHT_MIN, FLIGHT_MAX)
		var land_t := go + flight
		var good: Array = []
		var near_ok: Array = []
		for p in spots:
			var spaced := true
			for o in out:
				if (p as Vector2).distance_to(o["land"]) < SPACING:
					spaced = false
					break
			if not spaced:
				continue
			var arrive := free_t + maxf(0.0, (p as Vector2).distance_to(at) - PICK_R) / FAIR_SPEED
			if arrive <= land_t + GROUND * 0.6:  # catchable with time to spare
				near_ok.append(p)
				if (p as Vector2).distance_to(at) > 1.6:  # ... and not right where you stand: you have to move
					good.append(p)
		var pool: Array = good if not good.is_empty() else near_ok
		var land: Vector2 = pool[rng.randi_range(0, pool.size() - 1)] if not pool.is_empty() else at
		out.append({"kind": kinds[i], "land": land, "go": go, "flight": flight})
		var arrive2 := free_t + maxf(0.0, land.distance_to(at) - PICK_R) / FAIR_SPEED
		free_t = maxf(arrive2, land_t - flight * 0.25)  # (it is low enough to grab a little before it lands)
		at = land
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["go"]) + float(a["flight"]) < float(b["go"]) + float(b["flight"]))
	return out


## The validator: "" when the shower is fair, else what's wrong. One hero at FAIR_SPEED, starting at SPAWN when the
## camp starts, must reach every spark in landing order before it fizzles, and every spot must be open floor.
static func problem(sh: Array, players: int) -> String:
	if sh.size() != shower_size(players):
		return "%d sparks for %d heroes (want %d)" % [sh.size(), players, shower_size(players)]
	var kinds := {}
	var at := SPAWN
	var free_t := 0.0
	var last_land := -1.0
	for i in sh.size():
		var s: Dictionary = sh[i]
		var land: Vector2 = s["land"]
		if not is_kind(int(s["kind"])):
			return "spark %d: kind %d is not a spark" % [i, int(s["kind"])]
		kinds[int(s["kind"])] = true
		if not spot_ok(land):
			return "spark %d lands on a prop or outside the camp at %s" % [i, str(land)]
		for j in i:
			if land.distance_to((sh[j] as Dictionary)["land"]) < SPACING - 0.01:
				return "sparks %d and %d land on top of each other" % [j, i]
		var flight := float(s["flight"])
		if flight < FLIGHT_MIN - 0.001 or flight > FLIGHT_MAX + 0.001:
			return "spark %d flies %.2f s" % [i, flight]
		var land_t := float(s["go"]) + flight
		if land_t < last_land:
			return "sparks not in landing order"
		last_land = land_t
		if float(s["go"]) < START - 0.001:
			return "spark %d flies before the camp banner is gone" % i
		var arrive := free_t + maxf(0.0, land.distance_to(at) - PICK_R) / FAIR_SPEED
		if arrive > land_t + GROUND:
			return "spark %d can't be reached in time (%.1f s > %.1f s)" % [i, arrive, land_t + GROUND]
		free_t = maxf(arrive, land_t - flight * 0.25)
		at = land
		# The arc stays inside the room (it starts in the fire and lands on open floor: a straight line between).
		var apex := FIRE_Y + launch_velocity(land, flight).y ** 2 / (2.0 * GRAVITY)
		if apex > 6.0:
			return "spark %d flies through the ceiling (%.1f m)" % [i, apex]
	if kinds.size() < 2:
		return "every spark is one colour"
	return ""


## The launch velocity (room-local x/z; world the same, rooms are axis aligned) that lands a spark from the fire on
## `land` after `flight` seconds under deep.gd's pickup gravity.
static func launch_velocity(land: Vector2, flight: float) -> Vector3:
	var d := land - FIRE
	var vy := (LAND_Y - FIRE_Y) / flight + 0.5 * GRAVITY * flight
	return Vector3(d.x / flight, vy, d.y / flight)


## A hero's sparks: {id: n} (the d_stats "sparks" entry) -> the damage and speed they give.
static func might_mul(sp: Dictionary) -> float:
	return 1.0 + MIGHT_STEP * mini(MAX_EACH, int(sp.get("might", 0)))


static func swift_mul(sp: Dictionary) -> float:
	return 1.0 + SWIFT_STEP * mini(MAX_EACH, int(sp.get("swift", 0)))


static func rainbow(sp: Dictionary) -> bool:
	for s in LIST:
		if int(sp.get(String(s["id"]), 0)) < 1:
			return false
	return true


## The look of a spark: a little glowing flame with a bright heart (cached).
static func mesh(kind: int) -> ArrayMesh:
	return ResCache.get_or_make("dd_spark_%d_v2" % kind, func() -> Resource: return _build(kind)) as ArrayMesh


static func _build(kind: int) -> ArrayMesh:
	var col: Color = LIST[kind - BASE]["color"]
	var b := MeshKit.Builder.new()
	var k0 := 1.35  # (big enough to follow from the TV camera across the camp)
	b.sphere(0.17 * k0, MeshKit.at(Vector3(0, 0.0, 0)), col, 12, true)
	b.cone(0.15 * k0, 0.34 * k0, MeshKit.at(Vector3(0, 0.22 * k0, 0)), col, 10, true)
	b.sphere(0.08 * k0, MeshKit.at(Vector3(0, 0.02, 0.1 * k0)), col.lightened(0.6), 8, true)
	for k in 4:
		var a := TAU * k / 4.0 + 0.4
		b.sphere(0.04 * k0, MeshKit.at(Vector3(cos(a) * 0.26, 0.1 + 0.08 * (k % 2), sin(a) * 0.26) * k0), col.lightened(0.4), 6, true)
	return b.build()
