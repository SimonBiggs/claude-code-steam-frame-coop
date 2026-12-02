extends RefCounted
## WIND ISLES generator + validator + glide route planner (pure data: no nodes). One seed = one archipelago:
## a HOME island with the Kite Tower in the middle, 5-7 more islands each with a LANDMARK (lighthouse, windmill,
## bell tower ...), 2-4 little ISLETS, an UPDRAFT on every island, a meadow LANDING SPOT on every island and six
## folded-paper NOTES hidden around (high in an updraft, low over the sea, beside a roof, on an islet).
## Seeded per day (Seeded.daily_seed("paper_planes_isles")) or the family's kept island (save "isles_kept").
##
## The glide model (games/paper_planes/isles.gd flies it; the validator and the bot plan with it):
##   a plane flying level goes SPEED m/s and sinks SINK m/s (glide ratio ~7.7). Planning uses GLIDE_SAFE (6):
##   what a kid surely gets with wind, turns and wobbles. Inside an updraft (radius r) it rises, up to `top`.
##   reach(from, alt, to, need): alt - dist / GLIDE_SAFE >= need + MARGIN, and the straight glide clears the
##   ground and the buildings on the way.
## check() (tests/paper_planes_isles_test.gd runs it over many seeds and a year of days): every island has an
## updraft and a landing spot; every updraft and every landmark and note can be glided to from the start through
## some updraft chain; you can take off again from every roof and landing spot; nothing overlaps; all in bounds.

const Seeded := preload("res://core/seeded.gd")

const SPEED := 10.0  ## m/s, level flight
const SINK := 1.3  ## m/s, level flight
const GLIDE_SAFE := 6.0  ## the glide ratio routes count on (the real one is ~7.7)
const MARGIN := 2.5  ## metres to spare on arrival
const LAUNCH_UP := 5.0  ## a take-off hop gains at least this much (isles.gd TAKEOFF_VY)
const LIFT := 5.0  ## m/s up in the middle of an updraft
const WORLD_R := 330.0  ## every island inside this
const ALT_CAP := 95.0  ## planes never climb above this
const NOTE_R := 3.5  ## fly within this of a note to pick it up
## Landmarks: kind -> [name, height above the ground, roof radius (land within this)].
const LANDMARKS := {
	"kite_tower": ["KITE TOWER", 12.0, 3.2],
	"lighthouse": ["LIGHTHOUSE", 16.0, 2.8],
	"windmill": ["WINDMILL", 11.0, 3.0],
	"bell_tower": ["BELL TOWER", 14.0, 2.8],
	"tea_house": ["TEA HOUSE", 6.5, 4.5],
	"star_tower": ["STAR TOWER", 13.0, 3.2],
	"old_tree": ["OLD TREE", 10.0, 4.0],
	"stone_arch": ["STONE ARCH", 8.0, 3.4],
}
const AWAY_KINDS := ["lighthouse", "windmill", "bell_tower", "tea_house", "star_tower", "old_tree", "stone_arch"]
const ISLE_A := ["Willow", "Puffin", "Clover", "Pebble", "Hush", "Lantern", "Thimble", "Bramble", "Mossy", "Fern",
	"Honey", "Feather", "Button", "Breezy", "Seashell", "Sorrel"]
const ISLE_B := ["Isle", "Rock", "Key", "Holm", "Island", "Cay"]


## A whole archipelago for `seed_v` (deterministic): drawn, then checked; one that fails check() (about 1 in 100: an
## island just out of glide range) is drawn again from the next derived seed, so every seed gives a good one.
static func make(seed_v: int) -> Dictionary:
	var w := {}
	for attempt in 40:
		w = _draw(seed_v if attempt == 0 else Seeded.derive(seed_v, attempt))
		w["seed"] = seed_v
		w["attempt"] = attempt
		if check(w).is_empty():
			break
	return w


static func _draw(seed_v: int) -> Dictionary:
	var r := Seeded.rng(seed_v, "isles")
	var w := {"seed": seed_v, "islands": [], "updrafts": [], "landmarks": [], "notes": []}
	var wa := r.randf() * TAU
	w["wind"] = Vector3(cos(wa), 0.0, sin(wa)) * r.randf_range(0.6, 1.2)
	var islands: Array = w.islands
	var names := Seeded.shuffled(r, ISLE_A)
	# HOME: the middle, the Kite Tower.
	islands.append({"c": Vector2.ZERO, "r": 36.0, "h": 6.0, "tint": 0, "name": "HOME ISLE", "big": true})
	var n_big := 6 + r.randi() % 3
	var n_small := 2 + r.randi() % 3
	var tries := 0
	while islands.size() < n_big + n_small and tries < 600:
		tries += 1
		var big := islands.size() < n_big
		var rad := r.randf_range(24.0, 38.0) if big else r.randf_range(12.0, 15.0)
		var from: Dictionary = islands[r.randi() % islands.size()]
		var a := r.randf() * TAU
		var dist := float(from.r) + rad + r.randf_range(40.0, 105.0)
		var c: Vector2 = (from.c as Vector2) + Vector2(cos(a), sin(a)) * dist
		if c.length() > WORLD_R - rad:
			continue
		var ok := true
		for o in islands:
			if c.distance_to(o.c) < float(o.r) + rad + 26.0:
				ok = false
				break
		if not ok:
			continue
		var nm := "%s %s" % [String(names[(islands.size() - 1) % names.size()]).to_upper(), String(Seeded.pick(r, ISLE_B)).to_upper()]
		islands.append({"c": c, "r": rad, "h": r.randf_range(4.0, 8.0) if big else r.randf_range(2.5, 4.0),
			"tint": 1 + r.randi() % 4, "name": nm, "big": big})
	# Landmarks, updrafts and landing spots, island by island.
	var kinds := Seeded.shuffled(r, AWAY_KINDS)
	var ki := 0
	for i in islands.size():
		var isl: Dictionary = islands[i]
		var c: Vector2 = isl.c
		var rad := float(isl.r)
		var a_up := r.randf() * TAU
		var up_c := c + Vector2(cos(a_up), sin(a_up)) * (rad * r.randf_range(0.3, 0.45) if isl.big else rad * 0.45)
		var up_r := r.randf_range(9.0, 12.0) if isl.big else 7.0
		var top := r.randf_range(36.0, 54.0) if isl.big else r.randf_range(26.0, 34.0)
		(w.updrafts as Array).append({"c": up_c, "r": up_r, "top": top, "island": i})
		isl["landmark"] = -1
		var a_pad := a_up + PI + (1.0 if r.randf() < 0.5 else -1.0) * r.randf_range(1.2, 1.5)  # beside the updraft, round towards the middle
		if not isl.big:
			a_pad = a_up + PI  # an islet: its flat top, across from the updraft
		if isl.big:
			var kind := "kite_tower" if i == 0 else String(kinds[ki % kinds.size()])
			if i > 0:
				ki += 1
			var a_lm := a_up + PI + r.randf_range(-0.5, 0.5)
			var lm_c := c + Vector2(cos(a_lm), sin(a_lm)) * rad * r.randf_range(0.12, 0.28)
			var info: Array = LANDMARKS[kind]
			var lm := {"kind": kind, "name": String(info[0]), "island": i, "c": lm_c, "foot": float(info[2])}
			lm["base"] = _island_h(isl, lm_c)
			lm["roof"] = snappedf(float(lm.base) + float(info[1]), 0.01)
			isl["landmark"] = (w.landmarks as Array).size()
			(w.landmarks as Array).append(lm)
		var pad_c := up_c + Vector2(cos(a_pad), sin(a_pad)) * (up_r + 3.5)  # the meadow beside the island's updraft
		isl["pad"] = Vector3(pad_c.x, _island_h(isl, pad_c), pad_c.y)
	# Notes: six from the hiding places this archipelago has.
	var spots: Array = []
	for u in w.updrafts:
		if bool(islands[int(u.island)].big):
			spots.append({"p": Vector3((u.c as Vector2).x, float(u.top) - 3.0, (u.c as Vector2).y), "where": "high"})
	for lm in w.landmarks:
		var a := r.randf() * TAU
		var lc: Vector2 = (lm.c as Vector2) + Vector2(cos(a), sin(a)) * (float(lm.foot) + 2.5)
		spots.append({"p": Vector3(lc.x, float(lm.roof) + 1.5, lc.y), "where": "roof"})
	for isl in islands:
		if not isl.big:
			spots.append({"p": (isl.pad as Vector3) + Vector3(0.0, 1.3, 0.0), "where": "islet"})
	for i in range(1, islands.size()):
		var other: Dictionary = islands[r.randi() % i]
		var mid: Vector2 = ((islands[i].c as Vector2) + (other.c as Vector2)) * 0.5
		if ground(w, mid) <= 0.0:
			spots.append({"p": Vector3(mid.x, r.randf_range(4.0, 7.0), mid.y), "where": "sea"})
	var good: Array = []
	for s in Seeded.shuffled(r, spots):
		if good.size() >= 6:
			break
		var near := false
		for g in good:
			if (g.p as Vector3).distance_to(s.p) < 25.0:
				near = true
		if not near and _reach_from_start(w, s.p, float((s.p as Vector3).y)) and _clear_of_buildings(w, s.p):
			good.append(s)
	w["notes"] = good
	# The start: high in the home updraft, facing the nearest other island.
	var hu: Dictionary = w.updrafts[0]
	w["spawn"] = Vector3((hu.c as Vector2).x, float(hu.top) - 4.0, (hu.c as Vector2).y)
	var near_i := 1
	for i in range(1, islands.size()):
		if (islands[i].c as Vector2).length() < (islands[near_i].c as Vector2).length():
			near_i = i
	var to: Vector2 = (islands[near_i].c as Vector2) - (hu.c as Vector2)
	w["spawn_yaw"] = atan2(-to.x, -to.y)
	return w


## The ground height at xz (the sea is 0 and below).
static func ground(w: Dictionary, xz: Vector2) -> float:
	var h := -1.0
	for isl in w.islands:
		if xz.distance_squared_to(isl.c) < float(isl.r) * float(isl.r):
			h = maxf(h, _island_h(isl, xz))
	return h


static func _island_h(isl: Dictionary, xz: Vector2) -> float:
	var d := xz.distance_to(isl.c) / float(isl.r)
	if d >= 1.0:
		return -1.0
	var k := 1.0 - d * d
	return float(isl.h) * k * (1.4 - 0.4 * k) - 0.6 * (1.0 - k)  # a flat-ish top, a sandy slope into the sea


## The landmark whose roof is over xz (-1 none). pad: extra radius.
static func building_at(w: Dictionary, xz: Vector2, pad: float = 0.0) -> int:
	for i in (w.landmarks as Array).size():
		var lm: Dictionary = w.landmarks[i]
		if xz.distance_to(lm.c) < float(lm.foot) + pad:
			return i
	return -1


## A straight glide from a (altitude a.y) to b (altitude b.y) clears the ground and every building but `skip`.
static func glide_clear(w: Dictionary, a: Vector3, b: Vector3, skip: int = -1) -> bool:
	var flat := Vector2(b.x - a.x, b.z - a.z).length()
	var steps := maxi(2, int(flat / 6.0))
	for s in range(1, steps):
		var t := float(s) / float(steps)
		var p := a.lerp(b, t)
		var xz := Vector2(p.x, p.z)
		if p.y < ground(w, xz) + 1.0:
			return false
		var bi := building_at(w, xz, 1.0)
		if bi >= 0 and bi != skip and p.y < float(w.landmarks[bi].roof) + 0.5:
			return false
	return true


## Can a plane at `from` (altitude from.y) glide to xz `to` arriving at least `need` + MARGIN high?
static func reach(w: Dictionary, from: Vector3, to: Vector2, need: float, skip: int = -1) -> bool:
	var d := Vector2(from.x, from.z).distance_to(to)
	var arrive := minf(from.y, ALT_CAP) - d / GLIDE_SAFE
	if arrive < need + MARGIN:
		return false
	return glide_clear(w, from, Vector3(to.x, arrive, to.y), skip)


## Can a plane at `from` get into updraft `i`? Inside it already (above the ground), or a glide to the near side of
## its column (0.8 of its radius in) arriving above the ground there: once inside, it lifts.
static func reach_up(w: Dictionary, from: Vector3, i: int) -> bool:
	var u: Dictionary = w.updrafts[i]
	var c: Vector2 = u.c
	var fxz := Vector2(from.x, from.z)
	var d := fxz.distance_to(c)
	if d < float(u.r) * 0.8:
		return from.y > ground(w, fxz) + 0.5 and from.y < float(u.top)
	var edge := c + (fxz - c) / d * float(u.r) * 0.8
	return reach(w, from, edge, maxf(ground(w, edge), 0.0))


## The updraft chain from `from` to a target at xz `to` (arrive above `need`): an Array of updraft indices (empty:
## glide straight there), or null when it can't be reached. Fewest metres flown (Dijkstra over the updrafts).
static func route(w: Dictionary, from: Vector3, to: Vector2, need: float, skip: int = -1) -> Variant:
	if reach(w, from, to, need, skip):
		return []
	var ups: Array = w.updrafts
	var n := ups.size()
	var dist := PackedFloat32Array()
	var prev := PackedInt32Array()
	var done := PackedByteArray()
	dist.resize(n)
	prev.resize(n)
	done.resize(n)
	for i in n:
		dist[i] = INF
		prev[i] = -1
		if reach_up(w, from, i):
			dist[i] = Vector2(from.x, from.z).distance_to(ups[i].c)
	while true:
		var best := -1
		for i in n:
			if done[i] == 0 and dist[i] < INF and (best < 0 or dist[i] < dist[best]):
				best = i
		if best < 0:
			return null
		done[best] = 1
		var ub: Dictionary = ups[best]
		var top3 := Vector3((ub.c as Vector2).x, float(ub.top), (ub.c as Vector2).y)
		if reach(w, top3, to, need, skip):
			var path: Array = []
			var k := best
			while k >= 0:
				path.push_front(k)
				k = prev[k]
			return path
		for j in n:
			if done[j] == 0:
				var uj: Dictionary = ups[j]
				var dj := dist[best] + (ub.c as Vector2).distance_to(uj.c)
				if dj < dist[j] and reach_up(w, top3, j):
					dist[j] = dj
					prev[j] = best
	return null


static func _reach_from_start(w: Dictionary, p: Vector3, need: float) -> bool:
	var start: Vector3 = w.get("spawn", Vector3((w.updrafts[0].c as Vector2).x, float(w.updrafts[0].top) - 4.0, (w.updrafts[0].c as Vector2).y))
	return route(w, start, Vector2(p.x, p.z), need - MARGIN) != null


static func _clear_of_buildings(w: Dictionary, p: Vector3) -> bool:
	var bi := building_at(w, Vector2(p.x, p.z), 1.5)
	return bi < 0 or p.y > float(w.landmarks[bi].roof) + 1.0


## Where a plane landed on roof `i` takes off from (the hop included).
static func roof_launch(w: Dictionary, i: int) -> Vector3:
	var lm: Dictionary = w.landmarks[i]
	return Vector3((lm.c as Vector2).x, float(lm.roof) + LAUNCH_UP, (lm.c as Vector2).y)


## The validator: an Array of reasons (empty = a good archipelago).
static func check(w: Dictionary) -> Array:
	var why: Array = []
	var islands: Array = w.islands
	var ups: Array = w.updrafts
	if islands.size() < 7:
		why.append("only %d islands" % islands.size())
	if (w.landmarks as Array).size() < 6:
		why.append("only %d landmarks" % (w.landmarks as Array).size())
	if (w.notes as Array).size() < 5:
		why.append("only %d notes" % (w.notes as Array).size())
	var kinds := {}
	for lm in w.landmarks:
		if kinds.has(lm.kind):
			why.append("two %s landmarks" % lm.kind)
		kinds[lm.kind] = true
	var start: Vector3 = w.spawn
	if not ups.is_empty() and Vector2(start.x, start.z).distance_to(ups[0].c) > float(ups[0].r):
		why.append("the start is not in the home updraft")
	for i in islands.size():
		var isl: Dictionary = islands[i]
		if (isl.c as Vector2).length() > WORLD_R - float(isl.r) + 0.01:
			why.append("island %d is out of bounds" % i)
		for j in range(i + 1, islands.size()):
			if (isl.c as Vector2).distance_to(islands[j].c) < float(isl.r) + float(islands[j].r) + 20.0:
				why.append("islands %d and %d overlap" % [i, j])
		var has_up := false
		for u in ups:
			if int(u.island) == i:
				has_up = true
				if ground(w, u.c) <= 0.0:
					why.append("island %d's updraft stands in the sea" % i)
		if not has_up:
			why.append("island %d has no updraft" % i)
		# Its landing spot: on dry, gently sloping ground, not under a building.
		if not isl.has("pad"):
			why.append("island %d has no landing spot" % i)
			continue
		var pad: Vector3 = isl.pad
		var pxz := Vector2(pad.x, pad.z)
		if ground(w, pxz) < 0.3:
			why.append("island %d's landing spot is in the water" % i)
		for k in 4:
			var a := k * TAU / 4.0
			if absf(ground(w, pxz + Vector2(cos(a), sin(a)) * 2.0) - pad.y) > 1.2:
				why.append("island %d's landing spot is too steep" % i)
				break
		if building_at(w, pxz, 2.0) >= 0:
			why.append("island %d's landing spot is under a building" % i)
		if _any_updraft(w, pad + Vector3.UP * LAUNCH_UP) < 0:
			why.append("no updraft can be reached after taking off from island %d's landing spot" % i)
	# Every updraft, landmark and note from the start.
	for i in ups.size():
		var u: Dictionary = ups[i]
		if route(w, start, u.c, ground(w, u.c)) == null:
			why.append("updraft %d can't be reached" % i)
		if float(u.top) > ALT_CAP:
			why.append("updraft %d tops out above the ceiling" % i)
		for lm in w.landmarks:
			if (u.c as Vector2).distance_to(lm.c) < float(lm.foot) + 2.0:
				why.append("updraft %d blows through the %s" % [i, lm.name])
	for i in (w.landmarks as Array).size():
		var lm: Dictionary = w.landmarks[i]
		if route(w, start, lm.c, float(lm.roof), i) == null:
			why.append("the %s can't be glided to" % lm.name)
		if _any_updraft(w, roof_launch(w, i)) < 0:
			why.append("no updraft after taking off from the %s" % lm.name)
		if ground(w, lm.c) <= 0.0:
			why.append("the %s stands in the sea" % lm.name)
	for i in (w.notes as Array).size():
		var nt: Dictionary = w.notes[i]
		var p: Vector3 = nt.p
		if p.y < ground(w, Vector2(p.x, p.z)) + 0.8:
			why.append("note %d is in the ground" % i)
		if not _clear_of_buildings(w, p):
			why.append("note %d is inside a building" % i)
		if route(w, start, Vector2(p.x, p.z), p.y - MARGIN) == null:
			why.append("note %d (%s) can't be reached" % [i, nt.where])
	return why


## The nearest updraft reachable from `from` (-1 none).
static func _any_updraft(w: Dictionary, from: Vector3) -> int:
	var best := -1
	var best_d := INF
	for i in (w.updrafts as Array).size():
		var d := Vector2(from.x, from.z).distance_to(w.updrafts[i].c)
		if reach_up(w, from, i) and d < best_d:
			best = i
			best_d = d
	return best


## Where a plane that fell in the sea floats back up to: the top of the nearest updraft (a little under it).
static func rescue_spot(w: Dictionary, at: Vector3) -> Vector3:
	var best: Dictionary = w.updrafts[0]
	for u in w.updrafts:
		if Vector2(at.x, at.z).distance_to(u.c) < Vector2(at.x, at.z).distance_to(best.c):
			best = u
	return Vector3((best.c as Vector2).x, float(best.top) - 6.0, (best.c as Vector2).y)


## The daily seed and its date key.
static func daily_seed(date: String = "") -> int:
	return Seeded.daily_seed("paper_planes_isles", date)
