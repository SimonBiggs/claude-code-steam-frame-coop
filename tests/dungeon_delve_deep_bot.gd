extends Node
## The deep-dungeon brain for tests/dungeon_delve_bot.gd (BRAVE / HEROIC). Each local TV hero:
##  - drinks a potion when low; steps out of glowing floor warnings; helps knocked-out friends up;
##  - fights: healers first, else the nearest monster; goes round the back of shield bearers (and the
##    Bone Lord's shield phase); uses its ability (bow / dash / bash) and bombs on bosses;
##  - between fights: picks up loot, opens chests, stands on puzzle plates / bonks levers (bot k takes
##    switch k), breaks cracked walls, opens gates with Cinder's tools, takes keys to locked doors, explores unseen rooms, then stairs;
##  - in the shop: first CINDER'S SPARKS (sparks.gd: runs to the nearest landing ring, waits while more are coming),
##    then SOOT'S GRABBER (grabber.gd: onto the pad, steers the claw; even slots aim over the top thing, odd slots go
##    for the best thing anywhere), then the relic altar, buys what it can afford, then the stairs.
## The fake VR knight walks to monsters and swings the sword, holds the blade up to swat orbs, and
## follows the heroes otherwise. Navigation: room routes through open doors (floorgen.route), door
## waypoints, and a side-step when a pillar is in the way.

const FloorGen := preload("res://games/dungeon_delve/floorgen.gd")
const Foes := preload("res://games/dungeon_delve/foes.gd")
const WarnRings := preload("res://core/warn_rings.gd")
const Loot := preload("res://games/dungeon_delve/loot.gd")
const Relics := preload("res://games/dungeon_delve/relics.gd")
const Sparks := preload("res://games/dungeon_delve/sparks.gd")
const Grabber := preload("res://games/dungeon_delve/grabber.gd")
const VrRig := preload("res://core/vr_rig.gd")

var kit: Node
var main: Node
var cd := {}  ## slot -> {action: seconds}
var stuck := {}  ## slot -> {"p", "t", "side", "dodge"}
var bought := {}
var swing_side := 1.0
var _wp_cache := {}
var stall := {}
var ignore := {}
var relic_start := {}  ## "floor/slot" -> relics held on arriving at a camp
## The fake VR knight's share of each fight: the TV bots leave the monster he is walking to alone for KNIGHT_SHARE s
## (he walks at 2 m/s, they run at 3.4+, so before this they finished every fight first: seed 432278 got 1 sword hit
## in 170 s, 2026-11-29). Bosses are everyone's.
const KNIGHT_SHARE := 8.0
var knight_foe := -1
var knight_foe_t := 0.0


func deep() -> Node:
	return main.deep


func _cd(slot: int, k: String) -> float:
	return float((cd.get(slot, {}) as Dictionary).get(k, 0.0))


func _set_cd(slot: int, k: String, v: float) -> void:
	if not cd.has(slot):
		cd[slot] = {}
	(cd[slot] as Dictionary)[k] = v


func tick(delta: float) -> void:
	if Engine.get_process_frames() % 20 == 0:
		_wp_cache.clear()  # traps change (spikes, holes): plan again
	for s in cd:
		var d: Dictionary = cd[s]
		for k in d.keys():
			d[k] = float(d[k]) - delta


func _stats(slot: int) -> Dictionary:
	return (main.net.state_get("d_stats", {}) as Dictionary).get(slot, {})


func _press(slot: int, action: String, k: String, again: float) -> void:
	if _cd(slot, k) <= 0.0:
		_set_cd(slot, k, again)
		kit.slot_press(main.party, slot, action)


func _stick(slot: int, v: Vector2) -> void:
	kit.slot_stick(main.party, slot, "left", v.limit_length(1.0))


## SOOT'S GRABBER: this bot is at the claw. Even slots aim right over the top thing (a sure grab), odd slots go for
## the best thing in the pile wherever it lies (misses and slips happen: Cinder's puff gets tested). True = busy.
func _claw_bot(slot: int) -> bool:
	var gs: Dictionary = main.net.state_get("d_grab", {})
	if gs.is_empty() or int(gs.get("who", -1)) != slot:
		return false
	if String(gs.get("st", "")) != "aim":
		_stick(slot, Vector2.ZERO)
		return true
	var pk: PackedFloat32Array = gs.get("pile", PackedFloat32Array())
	var items: Array = []
	var i := 0
	while i + 4 < pk.size():
		var t := int(pk[i + 1])
		items.append({"id": int(pk[i]), "t": t, "p": Vector3(pk[i + 2], pk[i + 3], pk[i + 4]), "r": float(Grabber.info(t).get("r", 0.12))})
		i += 5
	if items.is_empty():
		return true
	var target: Dictionary = items[Grabber.top_index(items)]
	if slot % 2 == 1:
		for it in items:
			if int(Grabber.info(int(it["t"]))["value"]) > int(Grabber.info(int(target["t"]))["value"]):
				target = it
	var cl: Variant = main.net.state_get("d_claw", Vector3.ZERO)
	var cv: Vector3 = cl if cl is Vector3 else Vector3.ZERO
	var tp: Vector3 = target["p"]
	var to := Vector2(tp.x - cv.x, tp.z - cv.z)
	if to.length() < 0.02:
		_stick(slot, Vector2.ZERO)
		_press(slot, "accept", "claw", 0.6)
	else:
		_stick(slot, to.normalized() * clampf(to.length() / 0.25, 0.6, 1.0))  # (past party's stick deadzone)
	return true


## A TV hero.
func hero(slot: int, delta: float, index: int) -> void:
	var dp := deep()
	if not main.heroes.has(slot) or dp.f.is_empty():
		return
	var h: Node3D = main.heroes[slot]
	var pos := h.position
	var st := _stats(slot)
	if st.is_empty() or bool(st.get("down", false)) or String(main.net.state_get("d_phase", "")) != "play":
		_stick(slot, Vector2.ZERO)
		return
	if _claw_bot(slot):
		return
	var f: Dictionary = dp.f
	var my_room := FloorGen.room_at(f, pos)
	# Stalled for a while (cornered, a pillar, a stand-off)? wander a bit.
	var sv: Dictionary = stall.get(slot, {"p": pos, "t": 0.0, "go": 0.0, "dir": Vector2.ZERO})
	stall[slot] = sv
	if float(sv["go"]) > 0.0:
		sv["go"] = float(sv["go"]) - delta
		_stick(slot, sv["dir"])
		return
	sv["t"] = float(sv["t"]) + delta
	if float(sv["t"]) > 5.0:
		if (sv["p"] as Vector3).distance_to(pos) < 0.5 and dp.foes.count_in(my_room) > 0:
			sv["go"] = 1.2
			sv["dir"] = Vector2.from_angle(randf() * TAU)
		sv["t"] = 0.0
		sv["p"] = pos
	# Potions.
	if int(st.get("hp", 5)) <= 2 and int(st.get("pot", 0)) > 0:
		_press(slot, "y", "y", 1.0)
	# Danger on the floor: step out.
	var away := _danger_escape(pos)
	if away != Vector3.ZERO:
		_stick(slot, Vector2(away.x, away.z).normalized())
		return
	if OS.has_environment("BOT_DEBUG") and Engine.get_process_frames() % 120 == 0:
		print("HERO %d pos %s room %d escape %s foe %d" % [slot, pos.snappedf(0.1), my_room, _danger_escape(pos), _pick_foe(pos, my_room)])
	if _incoming(slot, h):
		return
	# Most friends are out: help one up when no monster is right on them.
	var downs := 0
	for s3 in main.heroes:
		if bool(_stats(int(s3)).get("down", false)):
			downs += 1
	if downs * 2 >= main.heroes.size() and downs > 0:
		for s4 in main.heroes:
			if int(s4) == slot or not bool(_stats(int(s4)).get("down", false)):
				continue
			var fp2: Vector3 = (main.heroes[s4] as Node3D).position
			var safe := true
			for id in dp.foes.mons:
				if Vector3(dp.foes.mons[id]["p"]).distance_to(fp2) < 4.0 and int(dp.foes.mons[id]["st"]) != Foes.SLEEP:
					safe = false
			if safe:
				_go(slot, h, fp2, 0.6, delta)
				return
	# Monsters in my room (leaving the knight his).
	var foe := _pick_foe(pos, my_room, knight_foe if _knights_foe(knight_foe) else -1)
	if foe >= 0 and _knights_foe(foe):  # his is the last one: keep him company while he gets there
		_go(slot, h, knight_feet(), 1.6, delta)
		return
	if foe >= 0:
		_fight(slot, h, foe, st, delta)
		return
	# A friend knocked out nearby.
	for s2 in main.heroes:
		var sd: Dictionary = _stats(int(s2))
		if int(s2) != slot and bool(sd.get("down", false)):
			var fp: Vector3 = (main.heroes[s2] as Node3D).position
			if FloorGen.room_at(f, fp) == my_room or my_room < 0:
				_go(slot, h, fp, 0.6, delta)
				return
	var kd: Dictionary = _stats(0)
	if main.vr_rig != null and bool(kd.get("down", false)):
		var kp: Vector3 = dp._feet_of(0)
		_go(slot, h, kp, 0.6, delta)
		return
	var goal := _goal(slot, pos, my_room, index)
	if goal.is_empty():
		_stick(slot, Vector2.ZERO)
		return
	var gp: Vector3 = goal["p"]
	var near: float = goal.get("near", 0.35)
	if _go(slot, h, gp, near, delta) and bool(goal.get("bonk", false)):
		_face_press(slot, h, goal.get("at", gp))


## Walk towards p through doors; true once within `near`.
func _go(slot: int, h: Node3D, p: Vector3, near: float, delta: float) -> bool:
	var dp := deep()
	var f: Dictionary = dp.f
	var pos := h.position
	var a := FloorGen.room_at(f, pos)
	var b := FloorGen.room_at(f, p)
	var wp := p
	if a >= 0 and b >= 0 and a != b:
		var r: Array = FloorGen.route(f, a, b, dp.view.pass_bits)
		if not r.is_empty():
			var di: int = r[0]
			var inside := FloorGen.door_inside(f, di, a, 1.0)
			var d := FloorGen.door_world(f, di)
			var lateral := Vector2(pos.x - d.x, pos.z - d.z)
			var dd: Dictionary = (f["doors"] as Array)[di]
			var across := absf(lateral.x) if int(dd["dir"]) % 2 == 0 else absf(lateral.y)
			if pos.distance_to(inside) > 0.5 and across > 0.45:
				wp = inside
			else:
				var o: int = FloorGen.other_side(dd, a)
				wp = FloorGen.door_inside(f, di, o, 1.4)
	var to := Vector3(wp.x - pos.x, 0.0, wp.z - pos.z)
	if wp == p and to.length() < near:
		_stick(slot, Vector2.ZERO)
		return true
	var step := steer(pos, wp)
	to = Vector3(step.x - pos.x, 0.0, step.z - pos.z)
	if OS.has_environment("BOT_DEBUG") and Engine.get_process_frames() % 120 == 0:
		print("GO slot %d pos %s p %s wp %s step %s clear %s" % [slot, pos.snappedf(0.1), p.snappedf(0.1), wp.snappedf(0.1), step.snappedf(0.1), _clear(pos, wp)])
	var dir := Vector2(to.x, to.z).normalized()
	# Stuck on a pillar? side-step for a moment.
	var sk: Dictionary = stuck.get(slot, {"p": pos, "t": 0.0, "side": 0.0, "dodge": 0.0})
	stuck[slot] = sk
	if float(sk["dodge"]) > 0.0:
		sk["dodge"] = float(sk["dodge"]) - delta
		dir = (dir + Vector2(-dir.y, dir.x) * float(sk["side"]) * 1.5).normalized()
	else:
		sk["t"] = float(sk["t"]) + delta
		if float(sk["t"]) > 0.6:
			if (sk["p"] as Vector3).distance_to(pos) < 0.25:
				sk["dodge"] = 0.7
				sk["side"] = 1.0 if randf() < 0.5 else -1.0
			sk["t"] = 0.0
			sk["p"] = pos
	_stick(slot, dir)
	return false


## Round pillars: straight at `to` when the way is clear, else the next cell of a grid search.
func steer(from: Vector3, to: Vector3) -> Vector3:
	var dp := deep()
	if _clear(from, to):
		return to
	var cell := 0.5
	var key := "%d,%d>%d,%d" % [int(round(from.x / cell)), int(round(from.z / cell)), int(round(to.x / cell)), int(round(to.z / cell))]
	if _wp_cache.has(key):
		return _wp_cache[key]
	var start := Vector2i(int(round(from.x / cell)), int(round(from.z / cell)))
	var goal := Vector2i(int(round(to.x / cell)), int(round(to.z / cell)))
	var prev := {start: start}
	var q: Array[Vector2i] = [start]
	var found := false
	var guard := 0
	var nearest := start
	while not q.is_empty() and guard < 3000:
		guard += 1
		var c: Vector2i = q.pop_front()
		if c.distance_squared_to(goal) < nearest.distance_squared_to(goal):
			nearest = c
		if c.distance_squared_to(goal) <= 1:
			goal = c
			found = true
			break
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
			var n: Vector2i = c + d
			if prev.has(n):
				continue
			var wp := Vector3(n.x * cell, 0.0, n.y * cell)
			if not _ok(wp, 0.36):
				continue
			prev[n] = c
			q.append(n)
	if not found and nearest != start:
		goal = nearest  # the goal itself is in a pillar's shadow: get as close as we can
		found = true
	var out := to
	if found:
		# Walk back to the furthest cell we can see straight from here.
		var path: Array[Vector2i] = []
		var cur := goal
		while cur != start:
			path.push_front(cur)
			cur = prev[cur]
		for c2 in path:
			var w := Vector3(c2.x * cell, 0.0, c2.y * cell)
			if _clear(from, w):
				out = w
			else:
				break
		if out == to and not path.is_empty():
			out = Vector3(path[0].x * cell, 0.0, path[0].y * cell)
	if _wp_cache.size() > 2000:
		_wp_cache.clear()
	_wp_cache[key] = out
	return out


## Walkable, and not a hole / raised spikes / a boulder lane about to roll.
func _ok(p: Vector3, rad: float) -> bool:
	var dp := deep()
	if not FloorGen.walkable(dp.view.rects, dp.view.obst, p, rad):
		return false
	for t in dp.view.traps:
		var td: Dictionary = t
		match String(td["kind"]):
			"collapse":
				var bad := int(td["s"]) | int(td["v"])
				var tiles: Array = td["tiles"]
				for k in tiles.size():
					if bad & (1 << k) != 0:
						var tp: Vector3 = tiles[k]["p"]
						if absf(p.x - tp.x) < FloorGen.TILE * 0.5 + 0.2 and absf(p.z - tp.z) < FloorGen.TILE * 0.5 + 0.2:
							return false
			"spikes":
				if float(td["s"]) >= 0.5:
					for w in td["tiles"]:
						var wp: Vector3 = w
						if absf(p.x - wp.x) < FloorGen.TILE * 0.5 + 0.2 and absf(p.z - wp.z) < FloorGen.TILE * 0.5 + 0.2:
							return false
	return true


func _clear(a: Vector3, b: Vector3) -> bool:
	var dp := deep()
	var d := Vector2(b.x - a.x, b.z - a.z).length()
	var n := int(d / 0.25) + 1
	for i in range(1, n + 1):
		var p := a.lerp(b, float(i) / n)
		if not _ok(Vector3(p.x, 0.0, p.z), 0.33):
			return false
	return true


func _face_press(slot: int, h: Node3D, at: Vector3) -> void:
	var to := Vector3(at.x - h.position.x, 0.0, at.z - h.position.z)
	if to.length() > 0.05:
		_stick(slot, Vector2(to.x, to.z).normalized() * 0.45)
	var fwd := Vector3(sin(h.rotation.y), 0.0, cos(h.rotation.y))
	if to.length() < 1.7 or fwd.dot(to.normalized()) > 0.6:
		_press(slot, "accept", "a", 0.42)  # (the game's soft aim turns us to a monster in reach)


func _danger_escape(pos: Vector3) -> Vector3:
	var dp := deep()
	for d in dp.tele.tells():
		if float(d["t"]) > float(d["secs"]):
			continue
		if WarnRings.inside(String(d["kind"]), d["pos"], d["dir"], d["size"], pos, 0.5):
			var c: Vector3 = d["pos"]
			var out := Vector3(pos.x - c.x, 0.0, pos.z - c.z)
			if String(d["kind"]) == "line":
				var fwd: Vector3 = (d["dir"] as Vector3).normalized()
				out = out - fwd * out.dot(fwd)
				if out.length() < 0.1:
					out = Vector3(-fwd.z, 0.0, fwd.x)
			if out.length() < 0.1:
				out = Vector3(1, 0, 0)
			return out.normalized()
	# Spikes about to come up under me: off the band.
	for t in dp.view.traps:
		var td: Dictionary = t
		if String(td["kind"]) == "spikes" and float(td["s"]) >= 0.5:
			for w in td["tiles"]:
				var wp: Vector3 = w
				if absf(pos.x - wp.x) < FloorGen.TILE * 0.6 and absf(pos.z - wp.z) < FloorGen.TILE * 0.6:
					var c2 := FloorGen.room_center(dp.f, int(td["room"]))
					var first: Vector3 = td["tiles"][0]
					var last: Vector3 = td["tiles"][td["tiles"].size() - 1]
					var along := (last - first).normalized()
					var off := Vector3(pos.x - c2.x, 0.0, pos.z - c2.z)
					var side := off - along * off.dot(along)
					return side.normalized() if side.length() > 0.2 else Vector3(-along.z, 0.0, along.x)
	return Vector3.ZERO


## A goo ball coming at me: swat it when close, else step aside.
func _incoming(slot: int, h: Node3D) -> bool:
	if main.net.mode == "client":
		return false
	var pos := h.position
	for sid in deep().foes.shots:
		var s: Dictionary = deep().foes.shots[sid]
		if int(s.get("owner", 0)) == -2 or not s.has("v") or String(s["kind"]) == "bomb":
			continue
		var sp: Vector3 = s["p"]
		var v: Vector3 = s["v"]
		var to := Vector3(pos.x - sp.x, 0.0, pos.z - sp.z)
		var d := to.length()
		if d > 3.0 or Vector3(v.x, 0, v.z).normalized().dot(to.normalized()) < 0.85:
			continue
		if d < 1.4:
			_face_press(slot, h, sp)
		else:
			var side := Vector3(-v.z, 0.0, v.x).normalized()
			_stick(slot, Vector2(side.x, side.z))
		return true
	return false


## The monster to fight in `room`: healers first, else the nearest. `skip` (the knight's) only when it is the last one.
func _pick_foe(pos: Vector3, room: int, skip: int = -1) -> int:
	var foes: Node = deep().foes
	var best := -1
	var bd := INF
	var skipped := false
	for id in foes.mons:
		var m: Dictionary = foes.mons[id]
		if int(m["room"]) != room or int(m["st"]) == Foes.SLEEP:
			continue
		if int(id) == skip:
			skipped = true
			continue
		var p: Vector3 = m["p"]
		var d := Vector2(p.x - pos.x, p.z - pos.z).length()
		if int(m["kind"]) == FloorGen.F_HEALER:
			d -= 3.0
		if d < bd:
			bd = d
			best = int(id)
	return skip if best < 0 and skipped else best


## Where the VR knight stands, on any machine: the host's own rig, or (a TV machine joined to a VR host) the host's
## avatar. INF = no VR knight in this game. (A TV machine used to think there was none, so its bots took every
## monster and the knight of a VR host + TV joiner run got 0 hits: multibot BOT_GOAL=floor, 2026-12-01.)
func knight_feet() -> Vector3:
	if main.vr_rig != null:
		return deep()._feet_of(0)
	var av: Node3D = main.get("avatar")
	if av != null and av.visible and bool(av.get("_has_pose")):
		var hp: Vector3 = (av.get("head") as Node3D).global_position
		return Vector3(hp.x, 0.0, hp.z)
	return Vector3.INF


## The knight is up (every machine: the shared d_stats).
func _knight_up() -> bool:
	var st := _stats(0)
	return not st.is_empty() and not bool(st.get("down", false))


## A TV machine joined to a VR host: follow which monster the host's knight bot is walking to (the same choice,
## _pick_foe from his feet, over the mirrored monsters), so this machine's bots leave it to him too (KNIGHT_SHARE).
func watch_knight(delta: float) -> void:
	var dp := deep()
	var feet := knight_feet()
	if main.vr_rig != null or feet == Vector3.INF or dp.f.is_empty() or not _knight_up():
		knight_foe = -1
		return
	knight_foe_t += delta
	var foe := _pick_foe(feet, FloorGen.room_at(dp.f, feet))
	if foe != knight_foe:
		knight_foe_t = 0.0
	knight_foe = foe


## Is `id` the monster the fake VR knight is on his way to, still his to hit (KNIGHT_SHARE)?
func _knights_foe(id: int) -> bool:
	var dp := deep()
	if id < 0 or id != knight_foe or knight_feet() == Vector3.INF or not _knight_up() or knight_foe_t > KNIGHT_SHARE:
		return false
	return dp.foes.mons.has(id) and not Foes.is_boss(int(dp.foes.mons[id]["kind"]))


func _fight(slot: int, h: Node3D, id: int, st: Dictionary, delta: float) -> void:
	var foes: Node = deep().foes
	var m: Dictionary = foes.mons[id]
	var p: Vector3 = m["p"]
	var kind: int = m["kind"]
	var yaw: float = m["yaw"]
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var pos := h.position
	var abil := String(st.get("abil", ""))
	var reach: float = 0.85 + foes.radius_of(id) * 0.8
	var shielded := kind == FloorGen.F_SHIELD or (kind == FloorGen.B_BONE and int(m["phase"]) >= 2)
	var goal := p
	if shielded and int(Time.get_ticks_msec() / 6000 + slot) % 3 == 2:
		shielded = false  # now and then just go at it: enough hits crack a shield anyway
	if shielded and int(m["st"]) != Foes.STUN:
		goal = p - fwd * (reach * 0.9)
		var to_me := Vector3(pos.x - p.x, 0.0, pos.z - p.z)
		if to_me.normalized().dot(fwd) > -0.3:
			# Circle round instead of walking into the shield.
			var side := Vector3(-fwd.z, 0.0, fwd.x)
			var order: int = main.party.local_slots().find(slot)
			if order % 2 == 1:
				side = -side  # friends split up: one each side, so someone gets behind
			goal = p + side * (reach + 0.6) - fwd * 0.5
	var cls := String(st.get("cls", "knight"))
	if cls in ["archer", "wizard"] and not Foes.is_boss(kind) or cls in ["archer", "wizard"] and Foes.is_boss(kind) and int(m["st"]) != Foes.WIND:
		# Shooters keep a little way off and fire (A) when facing the monster.
		var d0 := Vector2(p.x - pos.x, p.z - pos.z).length()
		var to0 := Vector3(p.x - pos.x, 0.0, p.z - pos.z).normalized()
		if d0 < 2.4:
			_stick(slot, Vector2(-to0.x, -to0.z))
			_press(slot, "accept", "a", 0.45)
			return
		if d0 < 6.5 and (not shielded or cls == "wizard"):
			_stick(slot, Vector2(to0.x, to0.z) * 0.15)
			_press(slot, "accept", "a", 0.45)  # (A soft-aims at the nearest monster)
			return
	if abil == "bow" and not shielded:
		var d := Vector2(p.x - pos.x, p.z - pos.z).length()
		if d < 7.0 and d > 2.0:
			var to2 := Vector3(p.x - pos.x, 0.0, p.z - pos.z).normalized()
			var hf := Vector3(sin(h.rotation.y), 0.0, cos(h.rotation.y))
			_stick(slot, Vector2(to2.x, to2.z) * 0.45)
			if hf.dot(to2) > 0.8:
				_press(slot, "x", "x", 0.5)
			return
	if Foes.is_boss(kind) and int(st.get("bomb", 0)) > 0 and Vector2(p.x - pos.x, p.z - pos.z).length() < 3.2:
		_press(slot, "back", "b", 2.5)
	if Vector2(p.x - pos.x, p.z - pos.z).length() < reach and (int(m["st"]) == Foes.RECOVER or shielded):
		_face_press(slot, h, p)  # its shield is down after a shove; and enough hits on a shield crack it
		return
	if int(m["st"]) == Foes.RECOVER and Vector2(p.x - pos.x, p.z - pos.z).length() < reach + 0.2:
		_face_press(slot, h, p)  # its shield is down while it gets its breath back
		return
	var dist := Vector2(goal.x - pos.x, goal.z - pos.z).length()
	if dist > 0.4 and not (not shielded and Vector2(p.x - pos.x, p.z - pos.z).length() < reach):
		_go(slot, h, goal, 0.35, delta)
		if abil == "bash" and Vector2(p.x - pos.x, p.z - pos.z).length() < 2.0:
			_press(slot, "x", "x", 1.5)
		return
	_face_press(slot, h, p)


## What to do when the room is quiet.
func _goal(slot: int, pos: Vector3, room: int, index: int) -> Dictionary:
	var dp := deep()
	var f: Dictionary = dp.f
	var walk: int = dp.view.pass_bits
	var reach_rooms := _reachable(room, walk)
	# Shop (first Cinder's sparks, then the relic altar: each bot takes a different stone).
	if String(f["kind"]) == "shop":
		var sp_picks: Dictionary = dp.pickups if main.net.mode != "client" else dp._mirror_picks
		var sbest := Vector3.INF
		for id1 in sp_picks:
			var pk1: Dictionary = sp_picks[id1]
			if Sparks.is_kind(int(pk1["kind"])):
				var lp: Vector3 = pk1.get("land", pk1["p"])
				if sbest == Vector3.INF or pos.distance_to(Vector3(lp.x, 0, lp.z)) < pos.distance_to(sbest):
					sbest = Vector3(lp.x, 0, lp.z)
		if sbest != Vector3.INF:
			return {"p": sbest, "near": 0.2}
		if main.net.mode != "client" and not (dp.shower as Array).is_empty():
			return {"p": FloorGen.to_world(f, 0, Sparks.SPAWN), "near": 0.5}  # more sparks coming: wait in the open
		# Then SOOT'S GRABBER (grabber.gd): onto the pad while I have grabs (a friend grabbing: wait beside it).
		var gs: Dictionary = main.net.state_get("d_grab", {})
		if not gs.is_empty() and bool(gs.get("open", false)) and int((gs.get("left", {}) as Dictionary).get(slot, 0)) > 0:
			var padw := FloorGen.to_world(f, 0, Grabber.PAD)
			if int(gs.get("who", -1)) < 0 or int(gs["who"]) == slot:
				return {"p": padw, "near": 0.15}
			return {"p": padw + Vector3(-1.3, 0.0, 0.4), "near": 0.4}
		var mine: Array = _stats(slot).get("relics", [])
		var ak := "%s/%d" % [dp.built_key, slot]
		if not relic_start.has(ak):
			relic_start[ak] = mine.size()
		if mine.size() == int(relic_start[ak]):
			var picks0: Dictionary = dp.pickups if main.net.mode != "client" else dp._mirror_picks
			var ids: Array = picks0.keys()
			ids.sort()
			var cands: Array = []
			for id0 in ids:
				var k0 := int((picks0[id0] as Dictionary)["kind"])
				if Relics.is_relic_kind(k0) and Relics.usable(Relics.id_of_kind(k0), {"knight": dp._is_knight(slot), "relics": mine}):
					cands.append(Vector3((picks0[id0] as Dictionary)["p"]))
			if not cands.is_empty():
				var rp: Vector3 = cands[index % cands.size()]
				return {"p": Vector3(rp.x, 0.0, rp.z), "near": 0.25}
		var shop: Array = main.net.state_get("d_shop", [])
		var gold := int(main.net.state_get("d_gold", 0))
		for i in shop.size():
			var it: Array = shop[i]
			var tries_key := "%s/%d/%d" % [dp.built_key, slot, i]
			var knight_cant: bool = dp._is_knight(slot) and int(it[0]) in [Loot.BOMBS, Loot.DASH, Loot.BASH, Loot.BOW]
			if int(it[2]) == 0 and int(it[1]) <= gold and int(bought.get(tries_key, 0)) < 150 and not knight_cant:
				var sp := FloorGen.to_world(f, 0, dp.SHOP_SPOTS[i]) + Vector3(0, 0, 0.9)
				if Vector2(sp.x - pos.x, sp.z - pos.z).length() < 1.0:
					bought[tries_key] = int(bought.get(tries_key, 0)) + 1  # can't use it? give up after a while
				return {"p": sp, "near": 0.3, "bonk": true, "at": sp - Vector3(0, 0, 0.9)}
		return {"p": dp.view.stairs_at, "near": 0.4}
	# Loot nearby (same room).
	var picks: Dictionary = dp.pickups if main.net.mode != "client" else dp._mirror_picks
	var best := {}
	var bd := INF
	for id in picks:
		var pk: Dictionary = picks[id]
		var pp: Vector3 = pk["p"]
		if FloorGen.room_at(f, pp) != room:
			continue
		var d := pos.distance_to(Vector3(pp.x, 0, pp.z))
		var nope_key := "%s/%d/%d" % [dp.built_key, slot, int(id)]
		if d < 0.45:
			ignore[nope_key] = float(ignore.get(nope_key, 0.0)) + 0.016
		if float(ignore.get(nope_key, 0.0)) > 2.0:
			continue  # standing on it and it won't come: not for me
		if d < bd and (_useful(slot, int(pk["kind"])) or pk.has("relic")):
			bd = d
			best = {"p": Vector3(pp.x, 0, pp.z), "near": 0.3}
	if not best.is_empty():
		return best
	# Cinder's lost friend: bonk its cage once its room is clear (friends.gd).
	if not dp.friend.is_empty() and not dp.friend_node.is_empty() and int(main.net.state_get("d_friend", 0)) == 0:
		var fr_room := int(dp.friend["room"])
		if fr_room in reach_rooms and int(main.net.state_get("d_cleared", 1)) & (1 << fr_room) != 0:
			var fcp: Vector3 = dp.friend_node["at"]
			var side := Vector3(0.0, 0.0, 0.85 if fcp.z < FloorGen.room_center(f, fr_room).z else -0.85)
			return {"p": fcp + side, "near": 0.3, "bonk": true, "at": fcp}
	for cid in dp.view.chests.size():
		if not dp.view.chest_open(cid) and int(dp.view.chests[cid]["room"]) in reach_rooms:
			var cp: Vector3 = dp.view.chests[cid]["p"]
			return {"p": cp, "near": 0.85, "bonk": true, "at": cp}
	for pid in dp.view.pots.size():
		if not dp.view.pot_broken(pid) and int(dp.view.pots[pid]["room"]) == room:
			return {"p": dp.view.pots[pid]["p"], "near": 0.7, "bonk": true, "at": dp.view.pots[pid]["p"]}
	# Puzzle doors.
	var doors: Array = f["doors"]
	var ob := int(main.net.state_get("d_open", 0))
	for di in doors.size():
		var dd: Dictionary = doors[di]
		if int(dd["type"]) != FloorGen.PUZZLE or ob & (1 << di) != 0:
			continue
		var sws: Array = dd["switches"]
		if sws.is_empty() or not int(((f["switches"] as Array)[sws[0]] as Dictionary)["room"]) in reach_rooms:
			continue
		var n := maxi(1, main.party.local_slots().size())
		var mine: int = sws[index % sws.size()]
		if n == 1 or main.party.local_slots().size() < 2:
			# Alone: do them in turn (each stays on for a while).
			mine = sws[0]
			var sw_state: Array = dp.view.switches
			for sid in sws:
				if float(sw_state[int(sid)]["on"]) <= 0.15:
					mine = int(sid)
					break
		var s: Dictionary = (f["switches"] as Array)[mine]
		var wp := FloorGen.to_world(f, int(s["room"]), s["p"])
		if String(s["kind"]) == "lever":
			var into := FloorGen.room_center(f, int(s["room"])) - wp
			into.y = 0.0
			return {"p": wp + into.normalized() * 0.7, "near": 0.35, "bonk": true, "at": wp}
		return {"p": wp, "near": 0.25}
	# Cracked walls.
	for di in doors.size():
		var dd2: Dictionary = doors[di]
		if int(dd2["type"]) == FloorGen.SECRET and ob & (1 << di) == 0 and int(dd2["a"]) in reach_rooms:
			var inside := FloorGen.door_inside(f, di, int(dd2["a"]), 0.75)
			return {"p": inside, "near": 0.3, "bonk": true, "at": FloorGen.door_world(f, di)}
	# Gates (Cinder's tools): bonk the ones we hold the tool for (a heart piece waits behind each).
	var tl: Array = main.net.state_get("d_tools", [0, 0])
	var held := int(tl[0]) if tl.size() > 0 else 0
	for di in doors.size():
		var dg: Dictionary = doors[di]
		if int(dg["type"]) == FloorGen.GATE and ob & (1 << di) == 0 and held & (1 << int(dg.get("tool", 0))) != 0 and int(dg["a"]) in reach_rooms:
			return {"p": FloorGen.door_inside(f, di, int(dg["a"]), 0.75), "near": 0.3, "bonk": true, "at": FloorGen.door_world(f, di)}
	# Keys to locked doors.
	if int(main.net.state_get("d_keys", 0)) > 0:
		for di in doors.size():
			var dd3: Dictionary = doors[di]
			if int(dd3["type"]) in [FloorGen.LOCKED, FloorGen.BOSS] and ob & (1 << di) == 0:
				for side in [int(dd3["a"]), int(dd3["b"])]:
					if side in reach_rooms:
						return {"p": FloorGen.door_inside(f, di, side, 0.6), "near": 0.4}
	# Keys lying somewhere reachable.
	for id in picks:
		var pk2: Dictionary = picks[id]
		if int(pk2["kind"]) == Loot.KEY and FloorGen.room_at(f, pk2["p"]) in reach_rooms:
			var kp: Vector3 = pk2["p"]
			return {"p": Vector3(kp.x, 0, kp.z), "near": 0.3}
	# Unexplored rooms.
	var seen := int(main.net.state_get("d_seen", 1))
	var cleared := int(main.net.state_get("d_cleared", 1))
	var bestr := -1
	var bestd := INF
	for r in reach_rooms:
		if seen & (1 << int(r)) == 0 or cleared & (1 << int(r)) == 0:
			var d2 := pos.distance_to(FloorGen.room_center(f, int(r)))
			if d2 < bestd:
				bestd = d2
				bestr = int(r)
	if bestr >= 0:
		return {"p": FloorGen.room_center(f, bestr) + Vector3(0.5 * (index % 3 - 1), 0, 0.5), "near": 0.8}
	# Stairs / the portal.
	var portal: Variant = main.net.state_get("d_portal", null)
	if portal is Vector3:
		return {"p": portal, "near": 0.4}
	if dp.view.stairs_at != Vector3.INF:
		return {"p": dp.view.stairs_at + Vector3(0.4 * (index % 3 - 1), 0, 0.3 * (index % 2)), "near": 0.3}
	return {}


func _useful(slot: int, k: int) -> bool:
	var st := _stats(slot)
	match k:
		Loot.HEART:
			return int(st.get("hp", 0)) < int(st.get("max", 0))
		Loot.POTION:
			return int(st.get("pot", 0)) < 5
		Loot.BOMBS:
			return int(st.get("bomb", 0)) < 9
		Loot.DASH, Loot.BASH, Loot.BOW:
			return String(st.get("abil", "")) == ""
		Loot.MAXHEART:
			return int(st.get("max", 0)) < 8
		Loot.CHARM:
			return int(st.get("charm", 0)) == 0
		Loot.SWORD:
			return int(st.get("dmg", 1)) < 3
	return true


func _reachable(room: int, walk: int) -> Array:
	var f: Dictionary = deep().f
	var out: Array = []
	if room < 0:
		return out
	var seen := {room: true}
	var q: Array = [room]
	while not q.is_empty():
		var r: int = q.pop_front()
		out.append(r)
		var ds: Dictionary = ((f["rooms"] as Array)[r] as Dictionary)["doors"]
		for d in ds:
			var di: int = ds[d]
			if walk & (1 << di) == 0:
				continue
			var o: int = FloorGen.other_side((f["doors"] as Array)[di], r)
			if not seen.has(o):
				seen[o] = true
				q.append(o)
	return out


## The fake VR knight in the deep dungeon.
func knight(delta: float) -> void:
	var rig: Node = main.vr_rig
	var dp := deep()
	kit.vr_head_home(rig)  # the standard fake player (VrRig.fake_pose)
	var head: Vector3 = rig.head_position()
	var feet := Vector3(head.x, 0.0, head.z)
	kit.vr_stick(rig, Vector2.ZERO)
	var rest_r: Vector3 = head + Vector3(0.25, -0.5, -0.25)
	if dp.f.is_empty() or not dp._alive(0):
		knight_foe = -1
		kit.vr_reach(rig, VrRig.RIGHT, rest_r, 2.0, delta)
		return
	knight_foe_t += delta  # (also while he swats orbs: the TV bots never wait on him for more than KNIGHT_SHARE)
	var f: Dictionary = dp.f
	var room := FloorGen.room_at(f, feet)
	# Swat orbs and goo balls coming close.
	for sid in dp.foes.shots:
		var s: Dictionary = dp.foes.shots[sid]
		if String(s["kind"]) in ["orb", "ball"] and int(s.get("owner", 0)) != -2:
			var sp: Vector3 = s["p"]
			if sp.distance_to(head) < 2.6:
				kit.vr_reach(rig, VrRig.RIGHT, sp + Vector3(swing_side * 0.3, 0.0, 0.0), 7.0, delta)
				if rig.hand_point(VrRig.RIGHT).distance_to(sp + Vector3(swing_side * 0.3, 0, 0)) < 0.05:
					swing_side = -swing_side
				return
	var foe := _pick_foe(feet, room)
	if foe != knight_foe:
		knight_foe_t = 0.0
	knight_foe = foe
	var goal := Vector3.INF
	if foe >= 0:
		var c: Vector3 = dp.foes.center_of(foe)
		var r: float = dp.foes.radius_of(foe)
		goal = c + (feet - Vector3(c.x, 0, c.z)).normalized() * (0.55 + r)
		if feet.distance_to(Vector3(goal.x, 0, goal.z)) < 1.2:
			var p := c + Vector3(swing_side * 0.5, 0.0, 0.0)
			if kit.vr_reach(rig, VrRig.RIGHT, p, 6.0, delta):
				swing_side = -swing_side
	else:
		kit.vr_reach(rig, VrRig.RIGHT, rest_r, 2.0, delta)
		# Follow the first hero.
		for s2 in main.heroes:
			var hp: Vector3 = (main.heroes[s2] as Node3D).position
			if feet.distance_to(hp) > 2.0:
				goal = hp
			break
		if main.heroes.is_empty():
			var g := _goal(0, feet, room, 0)
			if OS.has_environment("BOT_DEBUG") and Engine.get_process_frames() % 120 == 0:
				print("KNIGHT feet %s room %d goal %s" % [feet.snappedf(0.1), room, str(g)])
			if not g.is_empty():
				goal = g["p"]
				if bool(g.get("bonk", false)) and feet.distance_to(Vector3(goal.x, 0, goal.z)) < 1.3:
					var aim: Vector3 = (g.get("at", goal) as Vector3) + Vector3(swing_side * 0.2, 0.3, 0.0)
					if String(f["kind"]) == "shop":
						aim = (g.get("at", goal) as Vector3) + Vector3(swing_side * 0.1, 1.25, 0.0)  # touch the item on the pedestal
					kit.vr_reach(rig, VrRig.RIGHT, aim, 6.0, delta)
					if rig.hand_point(VrRig.RIGHT).distance_to(aim) < 0.08:
						swing_side = -swing_side
					if feet.distance_to(Vector3(goal.x, 0, goal.z)) < 0.9:
						goal = Vector3.INF
	if goal == Vector3.INF:
		return
	var b := FloorGen.room_at(f, goal)
	var wp := goal
	if room >= 0 and b >= 0 and room != b:
		var rt: Array = FloorGen.route(f, room, b, dp.view.pass_bits)
		if not rt.is_empty():
			var di: int = rt[0]
			var inside := FloorGen.door_inside(f, di, room, 1.0)
			var dd: Dictionary = (f["doors"] as Array)[di]
			var dw := FloorGen.door_world(f, di)
			var across := absf(feet.x - dw.x) if int(dd["dir"]) % 2 == 0 else absf(feet.z - dw.z)
			wp = inside if feet.distance_to(inside) > 0.5 and across > 0.4 else FloorGen.door_inside(f, di, FloorGen.other_side(dd, room), 1.4)
	var stp := steer(feet, wp)
	var to := Vector3(stp.x - feet.x, 0.0, stp.z - feet.z)
	if OS.has_environment("BOT_DEBUG") and Engine.get_process_frames() % 120 == 0:
		print("KSTEER wp %s stp %s walk %s loco %s" % [wp.snappedf(0.1), stp.snappedf(0.1), FloorGen.walkable(dp.view.rects, dp.view.obst, feet, 0.25), rig.locomotion])
	if to.length() > (0.3 if stp == wp else 0.05):
		kit.vr_stick(rig, Vector2(to.x, -to.z).normalized())
