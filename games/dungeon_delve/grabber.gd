extends RefCounted
## DUNGEON DELVE: SOOT'S GRABBER (the treasure crane at every camp: grab loot, then fight with what you grabbed).
## Soot keeps some of Cinder's treasure in a glass grabber machine by the camp's back wall. When Cinder's sparks are
## all caught the gold pad in front of it lights up: a hero stands on it, steers the claw over the pile with the stick
## and presses A. The claw drops, closes and lifts whatever it caught (up to HOLD things); something it only just
## touched can slip out on the way up. What comes out is the grabber's at once and shapes the next floor:
##   GOLD / BIG GOLD (the shop), POTION, BOMBS, a SPARK of any colour (MIGHTY, SWIFT, HEARTY, LUCKY: the same stacking
##   build as Cinder's sparks), SOOT'S SOCK (1 gold and a laugh), and sometimes ONE rare thing: a STAR RELIC (a relic
##   for whoever grabs it) or a HEART PIECE.
## Grabs per camp: GRABS_EACH (3 alone, 2 each for two heroes, 1 each for more). Fair by design and proven by
## tests/dungeon_delve_grabber_test.gd:
##  - the pile is seeded (run seed, biome, floor, party size): the same on every machine and every retry;
##  - it really settles (every thing rests on the floor, a wall, or two things under it; nothing overlaps);
##  - aiming right over the TOP thing always gets it (so a careful grab never comes up empty);
##  - never more than MAX_EMPTY empty grabs in a row: after that Cinder puffs the nearest treasure into the claw;
##  - random aiming gets something less often than careful aiming (skill matters).
## Pure data + rules; deep.gd runs it (host) and draws it (every machine); floorgen.gd makes its box solid.

const MeshKit := preload("res://core/mesh_kit.gd")
const ResCache := preload("res://core/res_cache.gd")
const Loot := preload("res://games/dungeon_delve/loot.gd")
const Sparks := preload("res://games/dungeon_delve/sparks.gd")

## Where it stands in the camp (room-local, like sparks.gd): north-east, between the shop stands and the TOP TIP sign,
## its pad on the west side (the hero stands beside the box, so the TV camera sees both).
const AT := Vector2(3.2, -2.1)  ## the box's middle
const BOX := Vector2(0.95, 0.65)  ## half size of the glass box (the solid part: floorgen.obstacle_rects)
const INNER := Vector2(0.82, 0.52)  ## half size of the floor inside, where the treasure lies
const BASE_Y := 0.35  ## the treasure floor's height above the camp floor (the box stands on a base)
const GLASS_H := 1.35  ## glass walls above the treasure floor
const TOP_Y := 1.15  ## the claw's lowest point when it is up (above the treasure floor)
const MAX_PILE_Y := 0.85  ## no treasure higher than this (under the claw when it's up)
const PAD := Vector2(1.75, -2.0)  ## the gold pad beside it: stand on it to play
const PAD_R := 0.45

## The claw.
const CLAW_R := 0.2  ## how far from its middle the claw's prongs reach
const SURE_R := 0.1  ## a thing this near the middle never slips
const DEPTH := 0.16  ## things whose top is this near below where the claw stopped are in reach
const HOLD := 2  ## the claw holds at most this many
const SLIP_MAX := 0.6  ## chance to slip for a thing right at the prongs' tips
const MAX_EMPTY := 1  ## never more empty grabs than this in a row: the next one Cinder helps (a puff of wind)
const AIM_SPEED := 1.1  ## m/s, the claw over the pile
const AIM_TIME := 12.0  ## seconds to aim before it drops by itself
const DROP_SPEED := 1.6
const LIFT_SPEED := 1.3
const CLOSE_T := 0.35

const RARE_CHANCE := 0.5  ## a pile has a rare thing (one at most)
const TYPES: Array[Dictionary] = [
	{"id": "coins", "name": "GOLD", "r": 0.12, "w": 28, "value": 5, "color": Color(1.0, 0.82, 0.25)},
	{"id": "bag", "name": "BIG GOLD", "r": 0.16, "w": 9, "value": 10, "color": Color(0.75, 0.55, 0.3)},
	{"id": "potion", "name": "POTION", "r": 0.13, "w": 9, "value": 8, "color": Color(1.0, 0.4, 0.6)},
	{"id": "bombs", "name": "BOMBS", "r": 0.14, "w": 7, "value": 6, "color": Color(0.3, 0.3, 0.38)},
	{"id": "might", "name": "MIGHTY SPARK", "r": 0.13, "w": 7, "value": 8, "spark": true},
	{"id": "swift", "name": "SWIFT SPARK", "r": 0.13, "w": 7, "value": 8, "spark": true},
	{"id": "hearty", "name": "HEARTY SPARK", "r": 0.13, "w": 7, "value": 8, "spark": true},
	{"id": "lucky", "name": "LUCKY SPARK", "r": 0.13, "w": 7, "value": 8, "spark": true},
	{"id": "sock", "name": "SOOT'S SOCK", "r": 0.12, "w": 7, "value": 1, "color": Color(0.7, 0.5, 1.0)},
	{"id": "relic", "name": "STAR RELIC", "r": 0.18, "w": 0, "value": 30, "rare": true, "color": Color(0.8, 0.55, 1.0)},
	{"id": "piece", "name": "HEART PIECE", "r": 0.15, "w": 0, "value": 25, "rare": true, "color": Color(1.0, 0.45, 0.6)},
]
const SUP_TOL := 0.012  ## a thing this near another one under it rests on it (the generator and the validator)
const VALUE_MIN := 45  ## a pile is worth at least / at most this (tests)
const VALUE_MAX := 180

## Story: a line when the grabber opens at a camp (Soot is grumpy until THE ENDING, then he shares).
const LINES_GRUMPY: Array[String] = ["My grabber! You'll never get my treasure out!", "That claw is slippery. Hee hee!",
	"Go on then. Try my grabber!", "I hid the best bit at the bottom!", "Grab all you like. I'll get more!"]
const LINES_FRIEND: Array[String] = ["Have a go on my grabber!", "I filled it up just for you!", "Grab the shiny one!"]
const FIRST_LINE := "Soot's grabber! Grab my treasure back!"  ## Cinder, at the very first one (ever)


static func type_index(id: String) -> int:
	for i in TYPES.size():
		if String(TYPES[i]["id"]) == id:
			return i
	return -1


static func info(t: int) -> Dictionary:
	return TYPES[t] if t >= 0 and t < TYPES.size() else {}


static func pile_size(players: int) -> int:
	return clampi(12 + players, 13, 16)


## Grabs each hero gets at one camp.
static func grabs_each(players: int) -> int:
	if players <= 1:
		return 3
	if players == 2:
		return 2
	return 1


## A camp's pile: [{"id", "t" (TYPES index), "r", "p" (Vector3 inside the box: x/z from its middle, y above its
## floor)}], dropped one by one so it settles like a real heap. The same for every machine and retry.
static func pile(seed_value: int, zone: int, floor_i: int, players: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed_value, zone, floor_i, players, "grabber"])
	var n := pile_size(players)
	var types: Array = []
	if rng.randf() < RARE_CHANCE:
		types.append(type_index("relic") if rng.randf() < 0.6 else type_index("piece"))
	types.append(type_index("coins"))
	types.append(type_index(String(Sparks.LIST[rng.randi_range(0, Sparks.LIST.size() - 1)]["id"])))
	var total_w := 0
	for t in TYPES:
		total_w += int(t["w"])
	while types.size() < n:
		var x := rng.randi_range(0, total_w - 1)
		for i in TYPES.size():
			x -= int(TYPES[i]["w"])
			if x < 0:
				types.append(i)
				break
	# Shuffle, but the rare thing goes in early (so it's under things: dig for it).
	for i in range(types.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: int = types[i]
		types[i] = types[j]
		types[j] = tmp
	for i in types.size():
		if bool(info(int(types[i])).get("rare", false)) and i > 3:
			var k := rng.randi_range(0, 3)
			var tmp2: int = types[k]
			types[k] = types[i]
			types[i] = tmp2
	var items: Array = []
	for i in types.size():
		var r := float(info(int(types[i]))["r"])
		var tries: Array = []
		for k in 4:
			tries.append(Vector2(rng.randfn(0.0, 0.42) * INNER.x, rng.randfn(0.0, 0.42) * INNER.y))
		items.append(_drop_low({"id": i, "t": int(types[i]), "r": r}, tries, items))
	return items


## Drop at the first of these spots where it stays under MAX_PILE_Y (a heap, not a tower), else spread out wider
## until one does, else the lowest.
static func _drop_low(it: Dictionary, tries: Array, others: Array) -> Dictionary:
	var best := {}
	var all := tries.duplicate()
	for k in 24:  # the fallbacks: a ring of spots round the box, the same every time
		var a := TAU * k / 24.0 + float(it["id"])
		all.append(Vector2(cos(a) * INNER.x * (0.3 + 0.6 * float(k % 3) / 2.0), sin(a) * INNER.y * (0.3 + 0.6 * float(k % 3) / 2.0)))
	for xz in all:
		var c := _drop(it, xz, others)
		var top := (c["p"] as Vector3).y + float(it["r"])
		if top <= MAX_PILE_Y - 0.03:
			return c
		if best.is_empty() or top < (best["p"] as Vector3).y + float(it["r"]):
			best = c
	return best


## Drop one thing at xz onto the others: it falls to the highest point under it, then rolls off anything it only
## balances on (one thing under it, away from the walls) until it rests on the floor, a wall or two things.
static func _drop(it: Dictionary, xz: Vector2, others: Array) -> Dictionary:
	var r := float(it["r"])
	var at := _clamp_in(xz, r)
	var y := r
	var step_len := 0.04
	for step in 200:
		var res := _rest(at, r, others)
		y = float(res[0])
		var sup: Array = res[1]
		if y <= r + 0.0001 or sup.size() >= 2 or (sup.size() == 1 and _at_wall(at, r)):
			break
		# Roll downhill: the lowest of 8 spots a step away (never up: it can't climb or slip under an overhang).
		var best_at := at
		var best_y := y - 0.0005
		for k in 8:
			var nxt := _clamp_in(at + Vector2.RIGHT.rotated(TAU * k / 8.0 + float(it["id"])) * step_len, r)
			var ny := float(_rest(nxt, r, others)[0])
			if ny < best_y:
				best_y = ny
				best_at = nxt
		if best_at == at:
			step_len *= 0.5  # nowhere lower this far away: look nearer
			if step_len < 0.002:
				break  # in a dip, or wedged
			continue
		at = best_at
	var res2 := _rest(at, r, others)
	var out := it.duplicate()
	out["p"] = Vector3(at.x, float(res2[0]), at.y)
	return out


## [height a ball of radius r comes to rest at over xz, the things under it it rests on, the thing that holds it
## highest ({} on the floor)].
static func _rest(at: Vector2, r: float, others: Array) -> Array:
	var y := r
	var sup: Array = []
	var top_o := {}
	for o in others:
		var op: Vector3 = (o as Dictionary)["p"]
		var s := r + float((o as Dictionary)["r"])
		var d := at.distance_to(Vector2(op.x, op.z))
		if d >= s:
			continue
		var h := op.y + sqrt(s * s - d * d)
		if h > y:
			y = h
			top_o = o
	var side := 0
	for o in others:  # everything it (nearly) touches under it holds it up; one beside or over it wedges it
		var op2: Vector3 = (o as Dictionary)["p"]
		var s2 := r + float((o as Dictionary)["r"]) + SUP_TOL
		if op2.y < y - 0.01:
			if Vector3(at.x, y, at.y).distance_to(op2) <= s2:
				sup.append(o)
		elif at.distance_to(Vector2(op2.x, op2.z)) <= s2:
			side += 1
	if sup.size() == 1 and side > 0:
		sup.append(sup[0])  # (wedged: as good as two under it)
	return [y, sup, top_o]


static func _clamp_in(p: Vector2, r: float) -> Vector2:
	return Vector2(clampf(p.x, -INNER.x + r, INNER.x - r), clampf(p.y, -INNER.y + r, INNER.y - r))


static func _at_wall(p: Vector2, r: float) -> bool:
	return absf(p.x) >= INNER.x - r - 0.001 or absf(p.y) >= INNER.y - r - 0.001


## Everything left settles again (lowest first, each dropped where it is): what was on a grabbed thing falls down.
static func settle(items: Array) -> Array:
	var order := items.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return (a["p"] as Vector3).y < (b["p"] as Vector3).y)
	var out: Array = []
	for it in order:
		var p: Vector3 = (it as Dictionary)["p"]
		out.append(_drop(it, Vector2(p.x, p.z), out))
	return out


## The thing with the highest top (aim right over it: a sure grab). -1 when the pile is empty.
static func top_index(items: Array) -> int:
	var best := -1
	var by := -INF
	for i in items.size():
		var it: Dictionary = items[i]
		var top := (it["p"] as Vector3).y + float(it["r"])
		if top > by:
			by = top
			best = i
	return best


## Where the claw stops coming down over aim (its bottom, above the treasure floor).
static func contact(items: Array, aim: Vector2) -> float:
	var c := 0.0
	for it in items:
		var p: Vector3 = (it as Dictionary)["p"]
		var r := float((it as Dictionary)["r"])
		if aim.distance_to(Vector2(p.x, p.z)) < CLAW_R * 0.6 + r:
			c = maxf(c, p.y + r)
	return c


## One grab: the claw comes down over aim, closes, lifts. empty_streak = empty grabs right before this one;
## roll = this grab's own seed (the slips). {"contact", "lift": ids it closed on, "keep": ids that come out,
## "slip": ids that fall back, "pity": Cinder helped}.
static func grab(items: Array, aim: Vector2, empty_streak: int, roll: int) -> Dictionary:
	aim = _clamp_in(aim, 0.0)
	var c := contact(items, aim)
	var cands: Array = []
	for it in items:
		var p: Vector3 = (it as Dictionary)["p"]
		var r := float((it as Dictionary)["r"])
		var d := aim.distance_to(Vector2(p.x, p.z))
		if d < CLAW_R + r * 0.5 and p.y + r >= c - DEPTH:
			cands.append([d, it])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]) or (float(a[0]) == float(b[0]) and int((a[1] as Dictionary)["id"]) < int((b[1] as Dictionary)["id"])))
	var rng := RandomNumberGenerator.new()
	rng.seed = roll
	var lift: Array = []
	var keep: Array = []
	var slip: Array = []
	for k in mini(HOLD, cands.size()):
		var d2 := float((cands[k] as Array)[0])
		var it2: Dictionary = (cands[k] as Array)[1]
		lift.append(int(it2["id"]))
		var reach := CLAW_R + float(it2["r"]) * 0.5
		var chance := 0.0 if d2 <= SURE_R else SLIP_MAX * (d2 - SURE_R) / maxf(0.01, reach - SURE_R)
		if rng.randf() < chance:
			slip.append(int(it2["id"]))
		else:
			keep.append(int(it2["id"]))
	var pity := false
	if keep.is_empty() and empty_streak >= MAX_EMPTY and not items.is_empty():
		# Cinder puffs the nearest treasure on top into the claw.
		var best := -1
		var score := -INF
		for i in items.size():
			var it3: Dictionary = items[i]
			if int(it3["id"]) in slip:
				continue
			var p3: Vector3 = it3["p"]
			var s3 := p3.y + float(it3["r"]) - 0.5 * aim.distance_to(Vector2(p3.x, p3.z))
			if s3 > score:
				score = s3
				best = i
		if best < 0:  # (everything slipped: one of those comes back)
			best = items.find(_by_id(items, int(slip[0])))
			slip.remove_at(0)
		keep.append(int((items[best] as Dictionary)["id"]))
		if not int((items[best] as Dictionary)["id"]) in lift:
			lift.append(int((items[best] as Dictionary)["id"]))
		pity = true
	return {"contact": c, "lift": lift, "keep": keep, "slip": slip, "pity": pity}


static func _by_id(items: Array, id: int) -> Dictionary:
	for it in items:
		if int((it as Dictionary)["id"]) == id:
			return it
	return {}


## The pile after a grab: the kept things are gone, slipped ones fall back near where the claw was, all settle.
static func after(items: Array, g: Dictionary, aim: Vector2) -> Array:
	var rest: Array = []
	var keep: Array = g.get("keep", [])
	var slip: Array = g.get("slip", [])
	var n := 0
	for it in items:
		var id := int((it as Dictionary)["id"])
		if id in keep:
			continue
		var c := (it as Dictionary).duplicate()
		if id in slip:
			continue
		rest.append(c)
	var out := settle(rest)
	for id2 in slip:  # what slipped falls back where the claw was (or rolls off down the heap)
		var it2 := _by_id(items, int(id2))
		var off := Vector2.RIGHT.rotated(float(id2) * 2.4 + float(n)) * 0.12
		n += 1
		out.append(_drop_low(it2, [aim + off], out))
	return out


## The validator: "" when the pile is fair, else what's wrong.
static func problem(items: Array, players: int) -> String:
	if items.size() != pile_size(players):
		return "%d things for %d heroes (want %d)" % [items.size(), players, pile_size(players)]
	var why := shape_problem(items)
	if why != "":
		return why
	var rare := 0
	var value := 0
	var sparks := 0
	for it in items:
		var ti: Dictionary = info(int((it as Dictionary)["t"]))
		if ti.is_empty():
			return "thing %d has no type" % int((it as Dictionary)["id"])
		rare += 1 if bool(ti.get("rare", false)) else 0
		sparks += 1 if bool(ti.get("spark", false)) else 0
		value += int(ti["value"])
	if rare > 1:
		return "%d rare things in one pile" % rare
	if sparks < 1:
		return "no spark in the pile"
	if value < VALUE_MIN or value > VALUE_MAX:
		return "the pile is worth %d (want %d-%d)" % [value, VALUE_MIN, VALUE_MAX]
	# Dig it all out by always aiming over the top thing: every one of those grabs must get it.
	var left := items.duplicate(true)
	var grabs := 0
	while not left.is_empty():
		var ti2 := top_index(left)
		var top: Dictionary = left[ti2]
		var tp: Vector3 = top["p"]
		var g := grab(left, Vector2(tp.x, tp.z), 0, grabs)
		if not int(top["id"]) in (g["keep"] as Array):
			return "aiming right over the top thing (%d) didn't get it (grab %d)" % [int(top["id"]), grabs + 1]
		left = after(left, g, Vector2(tp.x, tp.z))
		why = shape_problem(left)
		if why != "":
			return "after grab %d: %s" % [grabs + 1, why]
		grabs += 1
		if grabs > items.size():
			return "the pile never empties"
	return ""


## Inside the box, nothing overlapping, everything resting: on the floor, on two things, or on one and wedged
## against another or a wall.
static func shape_problem(items: Array) -> String:
	for i in items.size():
		var a: Dictionary = items[i]
		var p: Vector3 = a["p"]
		var r := float(a["r"])
		if absf(p.x) > INNER.x - r + 0.002 or absf(p.z) > INNER.y - r + 0.002:
			return "thing %d pokes out of the box (%s)" % [int(a["id"]), str(p)]
		if p.y + r > MAX_PILE_Y + 0.002:
			return "thing %d is piled up too high (%.2f m)" % [int(a["id"]), p.y + r]
		if p.y < r - 0.002:
			return "thing %d is in the floor" % int(a["id"])
		var under := 0
		var beside := 0
		for j in items.size():
			if j == i:
				continue
			var b: Dictionary = items[j]
			var q: Vector3 = b["p"]
			var dist := p.distance_to(q)
			var s := r + float(b["r"])
			if dist < s - 0.006:
				return "things %d and %d are inside each other" % [int(a["id"]), int(b["id"])]
			if q.y < p.y - 0.01:
				if dist <= s + SUP_TOL:
					under += 1
			elif Vector2(p.x, p.z).distance_to(Vector2(q.x, q.z)) <= s + SUP_TOL:
				beside += 1
		var on_floor := p.y <= r + 0.002
		if not on_floor and under < 2 and not (under >= 1 and (beside >= 1 or _at_wall(Vector2(p.x, p.z), r))):
			return "thing %d floats or balances on one thing (%d under it)" % [int(a["id"]), under]
	return ""


## What a pile thing gives: the pickup kinds deep._collect knows ("relic" is picked for the grabber by deep.gd).
static func reward_kinds(t: int) -> Array:
	var ti := info(t)
	match String(ti.get("id", "")):
		"coins":
			return [Loot.COIN5]
		"bag":
			return [Loot.COIN5, Loot.COIN5]
		"potion":
			return [Loot.POTION]
		"bombs":
			return [Loot.BOMBS]
		"piece":
			return [Loot.PIECE]
		"sock":
			return [Loot.COIN]
	if bool(ti.get("spark", false)):
		return [Sparks.kind_of(String(ti["id"]))]
	return []


## The camp's story line (seeded per camp).
static func line(seed_value: int, zone: int, floor_i: int, friends: bool) -> String:
	var l: Array[String] = LINES_FRIEND if friends else LINES_GRUMPY
	return l[absi(hash([seed_value, zone, floor_i, "grab_line"])) % l.size()]


## The look of a pile thing (cached), about 2r across.
static func mesh(t: int) -> ArrayMesh:
	return ResCache.get_or_make("dd_grab_item_%d_v1" % t, func() -> Resource: return _build(t)) as ArrayMesh


static func _build(t: int) -> ArrayMesh:
	var ti := info(t)
	var r := float(ti["r"])
	var b := MeshKit.Builder.new()
	var col: Color = ti.get("color", Color.WHITE)
	match String(ti["id"]):
		"coins":  # a little stack of coins
			for k in 3:
				b.cylinder(r * 0.8, r * 0.8, r * 0.28, MeshKit.at(Vector3(0.03 * (k - 1), -r * 0.5 + r * 0.3 * k, 0.0)), col, 14, k == 2)
		"bag":  # a sack of gold with a knot and coins peeking out
			b.sphere(r * 0.95, MeshKit.at(Vector3(0, -r * 0.05, 0)), col, 12)
			b.cone(r * 0.4, r * 0.5, MeshKit.at(Vector3(0, r * 0.85, 0)), col.darkened(0.2), 8)
			b.cylinder(r * 0.35, r * 0.35, r * 0.12, MeshKit.at(Vector3(r * 0.2, r * 0.6, r * 0.4)), Color(1.0, 0.85, 0.3), 10, true)
		"potion":
			b.sphere(r * 0.8, MeshKit.at(Vector3(0, -r * 0.15, 0)), col, 12, true)
			b.cylinder(r * 0.25, r * 0.25, r * 0.45, MeshKit.at(Vector3(0, r * 0.7, 0)), Color(0.85, 0.9, 1.0), 8)
			b.cylinder(r * 0.28, r * 0.28, r * 0.15, MeshKit.at(Vector3(0, r * 0.95, 0)), Color(0.6, 0.4, 0.25), 8)
		"bombs":
			b.sphere(r * 0.85, MeshKit.at(Vector3(0, -r * 0.1, 0)), col, 12)
			b.cylinder(r * 0.08, r * 0.08, r * 0.4, MeshKit.at(Vector3(0, r * 0.85, 0)), Color(0.8, 0.7, 0.5), 6)
			b.sphere(r * 0.14, MeshKit.at(Vector3(0, r * 1.05, 0)), Color(1.0, 0.7, 0.2), 6, true)
		"sock":  # Soot's purple sock (with a stripe)
			b.rounded_box(Vector3(r * 0.9, r * 1.4, r * 0.9), r * 0.3, MeshKit.at(Vector3(0, r * 0.2, 0)), col)
			b.rounded_box(Vector3(r * 1.5, r * 0.8, r * 0.9), r * 0.3, MeshKit.at(Vector3(r * 0.35, -r * 0.45, 0)), col)
			b.box(Vector3(r * 0.95, r * 0.22, r * 0.95), MeshKit.at(Vector3(0, r * 0.65, 0)), Color(1.0, 0.9, 0.4))
		"relic":  # a purple box with a gold star
			b.rounded_box(Vector3(r * 1.4, r * 1.2, r * 1.4), r * 0.2, MeshKit.at(Vector3(0, -r * 0.1, 0)), col)
			b.box(Vector3(r * 1.45, r * 0.22, r * 1.45), MeshKit.at(Vector3(0, r * 0.2, 0)), Color(1.0, 0.85, 0.3), true)
			b.sphere(r * 0.42, MeshKit.at(Vector3(0, r * 0.75, 0)), Color(1.0, 0.95, 0.5), 8, true)
		"piece":  # a quarter heart
			b.sphere(r * 0.6, MeshKit.at(Vector3(-r * 0.3, r * 0.15, 0)), col, 10, true)
			b.sphere(r * 0.6, MeshKit.at(Vector3(r * 0.3, r * 0.15, 0)), col, 10, true)
			b.cone(r * 0.85, r * 0.9, MeshKit.at(Vector3(0, -r * 0.35, 0), Vector3.ONE, Vector3(PI, 0, 0)), col, 10, true)
		_:
			if bool(ti.get("spark", false)):  # a spark in a little glass ball
				var sc: Color = Sparks.info(String(ti["id"])).get("color", Color.WHITE)
				b.sphere(r * 0.95, MeshKit.at(Vector3.ZERO), Color(sc.r, sc.g, sc.b).lightened(0.3), 12, true)
				b.sphere(r * 0.5, MeshKit.at(Vector3(0, -r * 0.05, 0)), sc, 8, true)
				b.cone(r * 0.35, r * 0.5, MeshKit.at(Vector3(0, r * 0.35, 0)), Color(1.0, 0.95, 0.7), 8, true)
			else:
				b.sphere(r, MeshKit.at(Vector3.ZERO), col, 10)
	return b.build()
