extends Node
## Headless bot for games/dungeon_delve. TV bots (BOT_PLAYERS, default 2) walk to the practice pot,
## then to the nearest monster (bats once they swoop low) and bonk with A; when the gate opens they
## walk through it; in the treasure room they bonk the big chest. The fake VR knight (BOT_VR=1)
## waits while the ghost hand shows the swing, slices the dummy, walks to monsters with the left stick
## and swings the sword through them, grabs a pot with the left hand and flicks it, pokes the torch,
## chest and skeleton of each cleared room, and opens the treasure (then touches it again: AGAIN).
## Design check: every room gets entered, the treasure gets opened and the results show; the practice
## targets got done; knight and heroes bopped monsters; props reacted; the TV machine mirrors it all;
## everything stays inside the walls.
## Local:     godot-test --headless --path . --fixed-fps 60 --quit-after 12000 res://tests/dungeon_delve_bot.tscn
## Networked: DUO_PORT=83xx DUO_HOST=1 BOT_VR=1 ... & DUO_PORT=83xx DUO_JOIN=127.0.0.1 ... (real time)
## DD_ROOM=n starts in room n (0..4).
## DEEP (BRAVE / HEROIC): DD_MODE=brave|heroic starts the deep dungeon; tests/dungeon_delve_deep_bot.gd
## plays it (fights, loot, keys, puzzles, secrets, revives, shop, stairs). BOT_GOAL=zone ends the test
## as soon as the first boss is beaten and the next zone is reached (floors 1-4 + shops + the Slime
## King); BOT_GOAL=floor after the first floor; DD_FLOOR=3 starts on the first boss floor. BOT_GOAL=guard (with
## DD_RELICS=all, BOT_END): plays until BOT_END and checks a long, crowded fight with every relic held (dev.LAND_GUARDS).
## BOT_GOAL=retry: wipes the party on floor 2 and checks BRAVE tries floor 2 again (not floor 1).
## DD_MODE=quick BOT_GOAL=quick: plays a whole QUICK DIVE (one biome, sparks at each camp) to its results.
## DD_MODE=brave DD_CAMP_FIRST=1 BOT_GOAL=camp: the family's first go at SOOT'S GRABBER (fresh test save): the run opens
## at a camp with the NEW! tag (core/new_badge.gd), the bots grab, the tag goes, floor 1 follows; the RUN line has
## features.grabber and first ["grabber"] (play-record).
## Checks: the floors went by in order, monsters died, keys opened doors, the boss fell (zone goal),
## knocked-out heroes got back up (or none were), heroes stayed on walkable ground, the TV machine
## built the same kind of floor and mirrored monsters and hearts. Flat host: DUO_FLAT_HOST=1 on the host.

const BotKit := preload("res://tests/bot_kit.gd")
const VrRig := preload("res://core/vr_rig.gd")
const Dungeon := preload("res://games/dungeon_delve/dungeon.gd")
const DeepBot := preload("res://tests/dungeon_delve_deep_bot.gd")
const FloorGen := preload("res://games/dungeon_delve/floorgen.gd")
const Sparks := preload("res://games/dungeon_delve/sparks.gd")
const Rumble := preload("res://games/dungeon_delve/rumble.gd")

var kit: BotKit
var main: Node
var want := 2
var saw_results := false
var results_t := -1.0
var results_shown_t := -1.0
var dummy_seen := false
var dummy_practice_t := -1.0  # the practice room's time when the knight first hit the dummy  # when the results screen showing now came up
var again_t := -100.0
var again_sent := false
var max_mons := 0
var bonk_cd := {}
var vr_step := "wait"
var vr_t := 0.0
var swing_side := 1.0
var poke_list: Array[int] = []
var thrown := false
var outside := 0
var brain: DeepBot
var pad := OS.get_environment("BOT_PAD") if OS.has_environment("BOT_PAD") else ""  ## walk onto this lobby pad
## The deep run: DD_MODE on the host (a TV machine learns it from the host's net state), else the lobby pad walked onto.
var deep_mode: String:
	get:
		return BotKit.forced_mode(main.net, "DD_MODE") if main != null and BotKit.mode_forced(main.net, "DD_MODE") else pad
var goal := OS.get_environment("BOT_GOAL") if OS.has_environment("BOT_GOAL") else ""
var off_floor := 0
var max_foes := 0
var floors_seen := {}
var goal_done := false
var goal_left_t := -1.0  ## host: s since it reached its goal and waits for the TV machines to leave first
var rumble_fight := 0.0  ## seconds spent fighting in a RUMBLY room (rumble.gd)
var cage_seen := 0  ## floors this machine built with a caged friend
var retry_gold := -1  ## BOT_GOAL=retry: gold when the bot wiped the party
var camps_seen := {}  ## camps this machine built (Cinder's sparks fly in each)
var goal_texts := {}  ## every "what now?" line the guide showed (deep.floor_goal)
var goal_some := 0.0  ## hero-seconds (sampled) on a quiet floor with a goal to follow
var goal_none := 0.0  ## ... and with none
var new_tag_seen := false  ## SOOT'S GRABBER's NEW! tag (core/new_badge.gd) stood at a camp on this machine
var short := false  ## the run ends before the bot's whole run (solo VR host BOT_END=62, a 60 s local run)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	kit = BotKit.new()
	add_child(kit)
	main = load("res://games/dungeon_delve/main.tscn").instantiate()
	add_child(main)
	kit.main = main
	kit.watch_state(main.net)  # phases counted as they happen (kit.seen): a 0.25 s poll misses quick ones under load
	want = BotKit.bot_players(2, 6)
	var client := OS.has_environment("DUO_JOIN")
	var host := OS.has_environment("DUO_HOST")
	brain = DeepBot.new()
	brain.kit = kit
	brain.main = main
	add_child(brain)
	kit.at(3.0 if client else 1.0, "%d TV players press A" % want, func() -> void:
		if main.net.mode != "host":
			for i in want:
				kit.join_bot(main.party)
		elif not main.net.has_vr:
			kit.join_bot(main.party))  # a flat host: one pad player here, in slot 0
	kit.every(4.0, _report)
	if not client and deep_mode == "":
		kit.at(2.0, "old save + hot-reloaded pads", func() -> void:
			# An old save from before the deep dungeon had most keys (and a pad the lobby didn't build yet).
			main.save.data["deep"] = {"best": {"brave": 2}}
			var pd: Dictionary = main.deep.progress()
			kit.assert_true(pd.has("bosses") and pd.has("hat") and pd.has("runs") and pd.has("wins"), "an old save gets every deep key")
			kit.assert_eq(main.deep.unlocked_hats()[0], "none", "hats work with an old save")
			main.deep.perks()
			main.deep.pad_rings.erase("daily")
			main.deep.process(0.016)
			kit.assert_true(main.deep.pad_rings.has("daily"), "a pad added by a hot reload gets built"))
	kit.every(0.25, _watch)
	var full := 150.0 if host else (140.0 if client else 170.0)
	var end: float = preload("res://tests/bot_end.gd").end_at(full)  # (BOT_END, --quit-after, the runner's deadline)
	short = end < full - 1.0
	kit.at(end, "finish", func() -> void:
		_checks()
		kit.finish())


func _watch() -> String:
	if goal_left_t >= 0.0:  # host: goal reached, waiting for the TV machines to end first
		goal_left_t += 0.25
		if int(main.net.peer_count()) == 0 or goal_left_t > 20.0:
			kit.info("the TV machines %s: checking and ending" % ("left" if int(main.net.peer_count()) == 0 else "are still here after 20 s"))
			goal_left_t = -1.0
			_checks()
			kit.finish()
		return ""
	if main.net.mode == "client" and String(main.net.state_get("bot_goal_done", "")) != "" and not goal_done:
		goal_done = true
		kit.info("the host reached its goal (%s): ending here with the checks" % String(main.net.state_get("bot_goal_done", "")))
		_checks()
		kit.finish()
		return ""
	if main.monsters == null:
		return ""
	if main.deep != null and main.deep.active:
		var dp = main.deep
		if not dp.f.is_empty():
			if not floors_seen.has(dp.built_key) and not dp.friend_node.is_empty():
				cage_seen += 1
			floors_seen[dp.built_key] = true
			if String(dp.f.get("kind", "")) == "shop":
				camps_seen[dp.built_key] = true
				if not dp.grab_nodes.is_empty() and is_instance_valid(dp.grab_nodes["root"]):
					var nb: Node3D = (dp.grab_nodes["root"] as Node3D).get_node_or_null(preload("res://core/new_badge.gd").NAME_3D)
					new_tag_seen = new_tag_seen or (nb != null and nb.visible)
			if main.net.mode != "client" and Rumble.in_room(dp.f, dp.lock_room):
				rumble_fight += 0.25
			max_foes = maxi(max_foes, dp.foes.mons.size())
			# WHAT NOW? (deep.floor_goal): while nobody fights on a floor, every hero in a room has a way on to follow.
			if String(dp.f.get("kind", "")) == "floor" and String(main.net.state_get("d_phase", "")) == "play" and int(main.net.state_get("d_lock", -1)) < 0:
				for s in main.heroes:
					var hp: Vector3 = (main.heroes[s] as Node3D).position
					if FloorGen.room_at(dp.f, hp) < 0:
						continue
					var gg: Dictionary = dp.floor_goal(hp)
					if gg.is_empty():
						goal_none += 0.25
						if OS.has_environment("DD_GUIDE_DEBUG") and int(goal_none * 4) % 20 == 1:
							print("GUIDE EMPTY at %s room %d open %d cleared %d seen %d keys %d tools %s pass %d stairs %s portal %s picks %s rooms %d exit %d" % [str(hp.snappedf(0.1)), FloorGen.room_at(dp.f, hp), int(main.net.state_get("d_open", 0)), int(main.net.state_get("d_cleared", 0)), int(main.net.state_get("d_seen", 0)), int(main.net.state_get("d_keys", 0)), str(main.net.state_get("d_tools", [])), dp.view.pass_bits, str(dp.view.stairs_at), str(main.net.state_get("d_portal", null)), str(dp.pickups.values().map(func(x: Dictionary) -> int: return int(x["kind"]))), (dp.f["rooms"] as Array).size(), int(dp.f["exit"])])
					else:
						goal_texts[String(gg["text"])] = true
						goal_some += 0.25
		if main.net.mode != "client" and not goal_done:
			var t: Dictionary = dp.tally
			var reached := false
			if goal == "zone":
				var fl0: Array = t["floors"]
				var zg := int(fl0[0]) / FloorGen.FLOORS_PER_ZONE if not fl0.is_empty() else 0
				reached = int(t["bosses"]) >= 1 and (fl0.has((zg + 1) * FloorGen.FLOORS_PER_ZONE) or zg >= FloorGen.ZONE_COUNT - 1)
			elif goal.begins_with("depth"):
				reached = (t["floors"] as Array).has(int(goal.substr(5)))  # e.g. depth8: reached the Lava Forge
			elif goal == "boss":
				reached = int(t["bosses"]) >= 1
			elif goal == "floor":
				reached = (t["floors"] as Array).size() >= 2
			elif goal == "camp":  # the opening camp: grabbed there, then floor 1 began and a monster fell
				reached = int((dp.runrec.get("grabs", [0]) as Array)[0]) >= 1 and (t["floors"] as Array).size() >= 1 and int(t["kills"]) >= 1
			elif goal == "quick":  # DD_MODE=quick: the QUICK DIVE's boss fell and the dive's results showed
				reached = dp.quick and String(main.net.state_get("d_phase", "")) == "won"
			elif goal == "retry":  # BRAVE Slime Caves: a wipe on floor 2 tries floor 2 again (deep.FLOOR_CHECKPOINT_ZONES)
				var fl1: Array = t["floors"]
				if fl1.size() >= 2 and int(t["wipes"]) == 0 and String(main.net.state_get("d_phase", "")) == "play":
					retry_gold = int(main.net.state_get("d_gold", 0))
					dp._wipe()
				reached = int(t["wipes"]) >= 1 and fl1.size() >= 3 and String(main.net.state_get("d_phase", "")) == "play"
			if reached:
				goal_done = true
				kit.info("GOAL reached: %s" % goal)
				if int(main.net.peer_count()) == 0:
					_checks()
					kit.finish()
				else:
					# Networked: tell the TV machines (they check and end while the run is still live: the host's
					# checks end the run) and check + leave after them, never first (the joiner of a BOT_GOAL=floor
					# run failed "host left first", 2026-12-01).
					main.net.state_set("bot_goal_done", goal)
					goal_left_t = 0.0
		return ""
	max_mons = maxi(max_mons, main.monsters.count())
	for h in main.heroes.values():
		var p: Vector3 = h.position
		if absf(p.x) > Dungeon.HALF or p.z > Dungeon.HALF or p.z < -(Dungeon.ROOMS - 1) * Dungeon.ROOM - Dungeon.HALF:
			outside += 1
	if main.vr_rig != null and main.dungeon != null and not dummy_seen and main.dungeon.is_used(main.dungeon.dummy_id):
		dummy_seen = true
		dummy_practice_t = main.phase_t if _phase() == "practice" else -1.0
		print("BOT: the knight's dummy was hit (practice time %.1f s, ghost hand %s)" % [dummy_practice_t, "shown" if main.ghost.shown else "not shown yet"])
	if main.results_showing() and not saw_results:
		saw_results = true
		results_t = kit.t
		kit.assert_true(main.split == null or main.results_ui != null, "the results screen shows on the TV")
	if main.results_showing() and results_shown_t < 0.0:
		results_shown_t = kit.t
	elif not main.results_showing():
		results_shown_t = -1.0
	# Every results screen (not just the first): press again, so the bot keeps playing to its end (lone check).
	if saw_results and main.results_showing() and kit.t - results_shown_t > 6.0 and main.vr_rig == null and kit.t - again_t > 8.0:
		var slots: Array[int] = main.party.local_slots()
		if not slots.is_empty() and main.net.mode == "local":
			again_sent = true
			again_t = kit.t
			kit.slot_press(main.party, slots[0], "accept")
	return ""


## Every frame: no hero this machine moves stands off the walkable floor (in a pillar, a shut doorway, past a wall).
## The game keeps them on it at once (main.spawn_spot for every pop, deep._settle_heroes when doors shut), so
## there is no allowance: the old 0.25 s sample with "fewer than 8" flaked at 10 when warps landed in pillars and
## doors shut on doorways (2026-11-29). Mirrored heroes (another machine's) only draw, so they aren't counted.
func _check_floor() -> void:
	var dp = main.deep
	if dp.f.is_empty():
		return
	for h in main.heroes.values():
		if h.owned and not FloorGen.walkable(dp.view.rects, dp.view.obst, h.position, 0.05) and FloorGen.room_at(dp.f, h.position) >= 0:
			off_floor += 1
			if off_floor <= 5 or OS.has_environment("DD_OFF_DEBUG"):
				print("OFF FLOOR %s room %d local %s lock %d pass %d floor %s" % [str(h.position.snappedf(0.01)), FloorGen.room_at(dp.f, h.position), str((h.position - FloorGen.room_center(dp.f, FloorGen.room_at(dp.f, h.position))).snappedf(0.01)), int(main.net.state_get("d_lock", -1)), dp.view.pass_bits, dp.built_key])


func _process(delta: float) -> void:
	if main == null or not main.ready_to_play or main.dungeon == null:
		return
	if main.deep != null and main.deep.active:
		_check_floor()
		brain.tick(delta)
		var idx := 0
		for slot in main.party.local_slots():
			brain.hero(slot, delta, idx)
			idx += 1
		if main.vr_rig != null:
			brain.knight(delta)
		else:
			brain.watch_knight(delta)  # a TV machine joined to a VR host leaves the knight his monster too
		return
	for slot in main.party.local_slots():
		_tv_bot(slot, delta)
	if main.vr_rig != null:
		_vr_bot(delta)


func _phase() -> String:
	return String(main.net.state_get("phase", ""))


func _room() -> int:
	return int(main.net.state_get("room", 0))


## Through doorways: head for the middle of the gate first.
func _waypoint(from: Vector3, to: Vector3) -> Vector3:
	var a := Dungeon.room_of(from)
	var b := Dungeon.room_of(to)
	if a == b:
		return to
	var wz := Dungeon.wall_z(mini(a, b))
	var side := 1.0 if from.z > wz else -1.0
	if absf(from.x) > 0.5 and absf(from.z - wz) > 0.3:
		return Vector3(0.0, 0.0, wz + side * 1.0)
	return Vector3(0.0, 0.0, wz - side * 1.5)


## A TV hero.
func _tv_bot(slot: int, delta: float) -> void:
	if not main.heroes.has(slot):
		return
	var h = main.heroes[slot]
	var pos: Vector3 = h.position
	bonk_cd[slot] = float(bonk_cd.get(slot, 0.0)) - delta
	var target := Vector3.INF
	var phase := _phase()
	var room := _room()
	var dg = main.dungeon
	match phase:
		_ when pad != "" and phase in ["practice", "cleared"] and room == 0:
			target = main.deep.PADS[pad] + Vector3(0.3 * (slot % 3 - 1), 0.0, 0.0)
		"practice":
			if not dg.is_used(0):
				target = dg.prop_center(0)
		"fight":
			var best := INF
			for id in main.monsters.mons:
				var c: Vector3 = main.monsters.center_of(id)
				var d := pos.distance_to(Vector3(c.x, 0.0, c.z))
				if Dungeon.room_of(c) == room and d < best:
					best = d
					target = c
		"cleared":
			if int(main.net.state_get("open", 0)) > room:
				target = Dungeon.center(room + 1) + Vector3(-1.5 + slot * 0.5, 0.0, 1.0)
		"treasure":
			target = dg.prop_center(dg.big_id) + Vector3(0.0, 0.0, 1.6)
	if target == Vector3.INF:
		kit.slot_stick(main.party, slot, "left", Vector2.ZERO)
		return
	var wp := _waypoint(pos, target)
	var to := Vector3(wp.x - pos.x, 0.0, wp.z - pos.z)
	var reach := 0.75 if phase in ["fight", "practice"] else 0.3
	if wp == target and to.length() < reach:
		# face it: past core/party.gd's 0.2 deadzone and hero.gd's 0.2 turn threshold (a 0.2 push did nothing)
		kit.slot_stick(main.party, slot, "left", Vector2(to.x, to.z).normalized() * 0.5)
		var low: bool = target.y < 1.4
		if (low or phase != "fight") and float(bonk_cd[slot]) <= 0.0:
			bonk_cd[slot] = 0.45
			kit.slot_press(main.party, slot, "accept")
		return
	if phase == "treasure" and to.length() < 0.6 and float(bonk_cd[slot]) <= 0.0:
		bonk_cd[slot] = 0.45
		kit.slot_press(main.party, slot, "accept")
	var v := Vector2(to.x, to.z).normalized()
	kit.slot_stick(main.party, slot, "left", v)


## The fake VR knight.
func _vr_bot(delta: float) -> void:
	var rig = main.vr_rig
	var dg = main.dungeon
	kit.vr_head_home(rig)  # the standard fake player (VrRig.fake_pose)
	vr_t += delta
	var head: Vector3 = rig.head_position()
	var feet := Vector3(head.x, 0.0, head.z)
	var phase := _phase()
	var room := _room()
	kit.vr_stick(rig, Vector2.ZERO)
	var rest_r := head + Vector3(0.25, -0.5, -0.25)
	var rest_l := head + Vector3(-0.25, -0.5, -0.25)
	match phase:
		"practice":
			if vr_t > 3.5 and not dg.is_used(dg.dummy_id):
				_swing(rig, dg.prop_center(dg.dummy_id), delta)
			else:
				kit.vr_reach(rig, VrRig.RIGHT, rest_r, 2.0, delta)
		"fight":
			# First fight: grab a pot with the left hand and flick it at a slime.
			if room == 1 and not thrown and main.hands.held_pot < 0:
				var pid := _pot_in(room)
				if pid >= 0:
					kit.vr_reach(rig, VrRig.LEFT, dg.prop_center(pid), 6.0, delta)
			elif main.hands.held_pot >= 0:
				kit.vr_reach(rig, VrRig.LEFT, head + Vector3(-0.3, 0.0, -2.0), 8.0, delta)
				if vr_t > 1.0:
					vr_t = 0.0
			else:
				if main.log_throws > 0:
					thrown = true
				kit.vr_reach(rig, VrRig.LEFT, rest_l, 3.0, delta)
			var best := INF
			var target := Vector3.INF
			for id in main.monsters.mons:
				var c: Vector3 = main.monsters.center_of(id)
				var d := feet.distance_to(Vector3(c.x, 0.0, c.z))
				if d < best:
					best = d
					target = c
			if target != Vector3.INF:
				var want_at := target + Vector3(0.0, 0.0, 0.75)
				var to := Vector3(want_at.x - feet.x, 0.0, want_at.z - feet.z)
				if to.length() > 0.5:
					kit.vr_stick(rig, Vector2(to.x, -to.z).normalized())
				_swing(rig, target, delta)
		"cleared":
			if poke_list.is_empty() and int(main.net.state_get("open", 0)) <= room:
				for id in dg.props.size():
					var k: int = dg.props[id]["kind"]
					if int(dg.props[id]["room"]) == room and k in [Dungeon.TORCH, Dungeon.CHEST, Dungeon.SKEL]:
						poke_list.append(id)
			if not poke_list.is_empty():
				var pid2: int = poke_list[0]
				if kit.vr_reach(rig, VrRig.LEFT, dg.prop_center(pid2), 8.0, delta) or vr_t > 1.5:
					poke_list.pop_front()
					vr_t = 0.0
					kit.vr_reach(rig, VrRig.LEFT, rest_l, 1000.0, 1.0)
			elif int(main.net.state_get("open", 0)) > room:
				kit.vr_reach(rig, VrRig.LEFT, rest_l, 3.0, delta)
				var goal := Dungeon.center(room + 1) + Vector3(0.6, 0.0, 1.5)
				var wp := _waypoint(feet, goal)
				var to2 := Vector3(wp.x - feet.x, 0.0, wp.z - feet.z)
				if to2.length() > 0.2:
					kit.vr_stick(rig, Vector2(to2.x, -to2.z).normalized())
		"treasure", "results":
			var bc: Vector3 = dg.prop_center(dg.big_id)
			var stand := bc + Vector3(0.6, 0.0, 1.4)
			var to3 := Vector3(stand.x - feet.x, 0.0, stand.z - feet.z)
			if to3.length() > 0.3:
				kit.vr_stick(rig, Vector2(to3.x, -to3.z).normalized())
			elif phase == "treasure" or (saw_results and kit.t - results_t > 6.0 and not again_sent):
				if kit.vr_reach(rig, VrRig.LEFT, bc, 3.0, delta) and phase == "results":
					again_sent = true
			else:
				kit.vr_reach(rig, VrRig.LEFT, rest_l, 3.0, delta)


func _pot_in(room: int) -> int:
	var dg = main.dungeon
	for id in dg.props.size():
		if int(dg.props[id]["kind"]) == Dungeon.POT and int(dg.props[id]["room"]) == room and not dg.is_used(id):
			return id
	return -1


## Sweep the right hand side to side so the sword blade (pointing -Z) passes through the target.
func _swing(rig: Node, target: Vector3, delta: float) -> void:
	var p := target + Vector3(swing_side * 0.45, 0.0, 0.6)
	if kit.vr_reach(rig, VrRig.RIGHT, p, 5.0, delta):
		swing_side = -swing_side


func _report() -> String:
	if main.dungeon == null:
		return "waiting"
	if main.deep != null and main.deep.active:
		var dp = main.deep
		var hp := []
		var st: Dictionary = main.net.state_get("d_stats", {})
		for s in st:
			hp.append("%s:%d%s" % [s, int(st[s]["hp"]), "x" if bool(st[s]["down"]) else ""])
		var few := ""
		if dp.foes.mons.size() <= (8 if OS.has_environment("BOT_DEBUG") else 2):
			for id in dp.foes.mons:
				var m: Dictionary = dp.foes.mons[id]
				few += " [k%d st%d %s hp%d]" % [int(m["kind"]), int(m["st"]), str(Vector3(m["p"]).snappedf(0.1)), int(m["hp"])]
			for h in main.heroes.values():
				few += " hero %s" % str(h.position.snappedf(0.1))
			if main.vr_rig != null:
				few += " knight %s swings %d" % [str(main.vr_rig.head_position().snappedf(0.1)), main.hands.swings]
		return few + " BOT %s DEEP %s room %d lock %d foes %d gold %d keys %d hp %s %s" % [main.net.mode, dp.built_key,
			dp._focus_room(), int(main.net.state_get("d_lock", -1)), dp.foes.mons.size(), int(main.net.state_get("d_gold", 0)),
			int(main.net.state_get("d_keys", 0)), str(hp), str(dp.tally) if main.net.mode != "client" else ""]
	return "BOT %s: room %d phase %s open %d monsters %d heroes %d bops %s pokes %s dizzy %d throws %d" % [
		main.net.mode, _room(), _phase(), int(main.net.state_get("open", 0)), main.monsters.count(),
		main.heroes.size(), str(main.log_bops), str(main.log_pokes), main.log_dizzy, main.log_throws]


func _checks() -> void:
	var mode: String = main.net.mode
	kit.assert_true(main.ready_to_play, "the game started (%s)" % mode)
	# The difficulty lives in net state "mode" (deep.gd heroic() / diff() read it on the TV; 2026-11-12 check).
	kit.check_host_mode(main.net, main.deep.mode if main.deep.mode != "" else String(main.net.state_get("mode", "")))
	if kit.t > 6.0 and mode != "client":  # Cinder says hello ~2 s in (a TV machine may join after it)
		kit.assert_true(main.story_count > 0, "%s: Cinder's story card showed" % mode)
	if deep_mode != "":
		_deep_checks(mode)
		return
	kit.assert_eq(outside, 0, "%s: heroes stayed inside the dungeon" % mode)
	if mode == "local":
		kit.assert_eq(kit.seated(), kit.seated_want(want), "%s: all %d TV players are seated" % [mode, want])
	elif mode == "client":  # (a flat host seats its own player too: count only this machine's)
		kit.assert_eq(main.party.local_slots().size(), want, "client: all %d TV players here are seated" % want)
	if mode == "client":
		kit.assert_true(max_mons >= 2, "client mirrors the monsters (%d)" % max_mons)
		kit.assert_true(int(main.net.state_get("open", 0)) >= 2 or kit.seen("phase", "results") > 0, "client saw gates open")
		return
	var first := int(OS.get_environment("DD_ROOM")) if OS.has_environment("DD_ROOM") else 0
	if short:  # cut short (solo VR host BOT_END=62, a 60 s local run): real progress through the rooms
		kit.assert_true(main.log_rooms.has(first) and main.log_rooms.has(first + 1), "%s: the party moved on from room %d (short run, %s)" % [mode, first, str(main.log_rooms)])
	else:
		for r in range(first, Dungeon.ROOMS):
			kit.assert_true(main.log_rooms.has(r), "%s: room %d was entered" % [mode, r])
		kit.assert_true(kit.seen("phase", "results") > 0, "%s: the treasure was found and the results showed" % mode)
	if not OS.has_environment("DD_ROOM"):
		if main.vr_rig != null:
			kit.assert_true(main.dungeon.is_used(main.dungeon.dummy_id) or main.log_rooms.size() > 1, "the knight did the practice")
			# The demo comes after 1 s of practice; a knight whose sword touched the dummy before that (the fake hands
			# rest with the blade on it at 0.2 s) never needed it. A VR host alone has no "again" run to show it later.
			kit.assert_true(main.ghost.shown or (dummy_practice_t >= 0.0 and dummy_practice_t <= 1.0),
				"the ghost hand showed the swing (or the knight hit the dummy at %.1f s, before it was due)" % dummy_practice_t)
	if main.vr_rig != null:
		kit.assert_true(main.hands.swings > 0, "the knight bopped monsters (%d)" % main.hands.swings)
		kit.assert_true(main.log_throws > 0, "the knight threw a pot (%d)" % main.log_throws)
		kit.assert_true(main.log_pokes.size() >= 3, "props reacted (%s)" % str(main.log_pokes))
	if mode == "local":
		var tv := 0
		for s in main.log_bops:
			if int(s) > 0 or main.vr_rig == null:
				tv += int(main.log_bops[s])
		kit.assert_true(tv > 0, "the TV heroes bopped monsters (%d)" % tv)


## A TV machine left a camp (a floor after it was built): its sparks had their time to fly.
func fl_seen_after_camp() -> bool:
	var keys: Array = floors_seen.keys()
	var camp_i := -1
	for i in keys.size():
		if camps_seen.has(keys[i]) and camp_i < 0:
			camp_i = i
	return camp_i >= 0 and camp_i < keys.size() - 1


func _deep_checks(mode: String) -> void:
	var dp = main.deep
	kit.assert_eq(off_floor, 0, "%s: heroes stayed on walkable ground (frames off it)" % mode)
	# The "what now?" guide: points at the key, the gold door and the stairs, and is (almost) never empty between fights.
	if not main.heroes.is_empty() and goal_some + goal_none > 0.0:
		kit.info("%s: guide lines %s (%.1f s with a goal, %.1f s without)" % [mode, str(goal_texts.keys()), goal_some, goal_none])
		if goal in ["zone", "floor"]:
			kit.assert_true(goal_texts.has("Down the stairs!") and (goal_texts.has("Grab the key!") or goal_texts.has("Find the key!")), "%s: the guide pointed to the key and the stairs (%s)" % [mode, str(goal_texts.keys())])
		kit.assert_true(goal_none <= 0.1 * (goal_some + goal_none) + 2.0, "%s: the guide had a way on between fights (%.1f s of %.1f without)" % [mode, goal_none, goal_some + goal_none])
	if mode != "host":
		kit.assert_eq(main.party.local_slots().size(), want, "%s: all %d TV players here are seated" % [mode, want])
	if mode == "client":
		kit.assert_true(floors_seen.size() >= 1, "client built the deep floors (%d)" % floors_seen.size())
		kit.assert_true(max_foes >= 1, "client mirrors the monsters (%d)" % max_foes)
		kit.assert_true(not (main.net.state_get("d_stats", {}) as Dictionary).is_empty(), "client sees everyone's hearts")
		var ctl: Array = main.net.state_get("d_tools", [0, 0])
		if not main.deep.f.is_empty() and ctl.size() >= 1:
			kit.assert_eq(int(main.deep.f.get("tools_in", 0)) & ~int(ctl[0]), 0, "client built the floor with the tools the party held")
		if kit.seen("d_friend", 1) > 0:
			kit.assert_true(cage_seen >= 1, "client built the friend's cage it saw freed (%d)" % cage_seen)
		if camps_seen.size() >= 1 and fl_seen_after_camp():
			kit.assert_true(dp.spark_rings >= 1, "client drew Cinder's spark rings at the camp (%d)" % dp.spark_rings)
		return
	var t: Dictionary = dp.tally
	var fl: Array = t["floors"]
	kit.assert_true(fl.size() >= 1, "%s: a deep floor started (%s)" % [mode, str(fl)])
	for i in range(1, fl.size()):
		var want_next := int(fl[i - 1]) + 1
		if dp.quick and dp.QUICK_FLOORS.find(int(fl[i - 1]) % FloorGen.FLOORS_PER_ZONE) >= 0 and dp.QUICK_FLOORS.find(int(fl[i - 1]) % FloorGen.FLOORS_PER_ZONE) + 1 < dp.QUICK_FLOORS.size():
			want_next = int(fl[i - 1]) - int(fl[i - 1]) % FloorGen.FLOORS_PER_ZONE + dp.QUICK_FLOORS[dp.QUICK_FLOORS.find(int(fl[i - 1]) % FloorGen.FLOORS_PER_ZONE) + 1]
		kit.assert_true(int(fl[i]) == want_next or int(t["wipes"]) > 0, "%s: floors went down in order (%s)" % [mode, str(fl)])
	kit.assert_true(int(t["kills"]) > 0, "%s: monsters were beaten (%d)" % [mode, int(t["kills"])])
	if goal == "boss":
		kit.assert_true(goal_done, "%s: the boss was beaten: %s" % [mode, str(t)])
	if goal == "guard":  # the long relic guard (dev.LAND_GUARDS): lots of crowded fights with every relic, no errors
		kit.info("guard: %s" % str(t))
		kit.assert_true(int(t["kills"]) >= 100 and int(t["rooms"]) >= 20, "%s: a long fight (%d kills, %d rooms)" % [mode, int(t["kills"]), int(t["rooms"])])
		kit.assert_true(max_foes >= 6, "%s: crowded rooms (%d monsters at once)" % [mode, max_foes])
		kit.assert_true(int(t["bosses"]) >= 1, "%s: a boss fell with every relic in play (%d)" % [mode, int(t["bosses"])])
		for s1 in dp.stats:
			if not dp._is_knight(int(s1)):
				kit.assert_true(((dp.stats[s1] as Dictionary).get("relics", []) as Array).size() >= 6, "%s: hero %d holds the relics (%s)" % [mode, int(s1), str((dp.stats[s1] as Dictionary).get("relics", []))])
	if goal == "retry":
		var fl2: Array = t["floors"]
		kit.assert_true(goal_done and fl2.size() >= 3 and int(fl2[fl2.size() - 1]) == int(fl2[fl2.size() - 2]) and int(fl2.back()) >= 1, "%s: a wipe on a Slime Caves floor tries THAT floor again (%s)" % [mode, str(fl2)])
		kit.assert_true(int(main.net.state_get("d_gold", 0)) <= retry_gold, "%s: the retry starts with the gold from when the floor began (%d <= %d)" % [mode, int(main.net.state_get("d_gold", 0)), retry_gold])
	if goal.begins_with("depth"):
		kit.assert_true(goal_done, "%s: got down to depth %s: %s" % [mode, goal.substr(5), str(t)])
	if goal in ["zone", "floor"]:
		kit.assert_true(goal_done, "%s: the goal (%s) was reached: %s" % [mode, goal, str(t)])
		kit.assert_true(int(t["keys"]) >= 1 and int(t["doors"]) >= 1, "%s: a key opened a door (%d keys, %d doors)" % [mode, int(t["keys"]), int(t["doors"])])
	var pd: Dictionary = dp.progress()
	kit.assert_true(int(pd["runs"]) >= 1, "%s: the run was saved (%s)" % [mode, str(pd)])
	# CINDER'S SPARKS (sparks.gd): every camp throws them; the bots run for the rings and catch some.
	var rs: Array = dp.runrec.get("sparks", [0, 0, 0])
	if camps_seen.size() >= 1 and (fl.size() >= 2 or dp.shower.is_empty()):
		kit.info("%s: sparks caught %d of %d (%d in the air), builds %s" % [mode, int(rs[0]), int(rs[1]), int(rs[2]), str(dp.stats.values().map(func(sd: Dictionary) -> Dictionary: return sd.get("sparks", {})))])
		kit.assert_true(int(rs[1]) >= Sparks.shower_size(1), "%s: Cinder threw her sparks at the camp (%s)" % [mode, str(rs)])
		if not main.heroes.is_empty():
			kit.assert_true(int(rs[0]) >= 1, "%s: the heroes caught sparks (%s)" % [mode, str(rs)])
			var held := 0
			for sd0 in dp.stats.values():
				for n0 in ((sd0 as Dictionary).get("sparks", {}) as Dictionary).values():
					held += int(n0)
			kit.assert_true(held >= 1, "%s: caught sparks are in the heroes' builds" % mode)
	# SOOT'S GRABBER (grabber.gd): after the sparks the bots work the claw; things come out; never more than
	# Grabber.MAX_EMPTY empty grabs in a row (Cinder's puff), counted by the game itself.
	var rg: Array = dp.runrec.get("grabs", [])
	if main.net.mode != "client" and camps_seen.size() >= 1 and fl.size() >= 2 and not main.heroes.is_empty():
		kit.info("%s: grabber %s (grabs, things, puffs, rare, longest empty streak)" % [mode, str(rg)])
		kit.assert_true(rg.size() >= 5 and int(rg[0]) >= 1 and int(rg[1]) >= 1, "%s: the heroes used Soot's grabber and got things (%s)" % [mode, str(rg)])
		kit.assert_true(rg.size() >= 5 and int(rg[4]) <= preload("res://games/dungeon_delve/grabber.gd").MAX_EMPTY, "%s: never too many empty grabs in a row (%s)" % [mode, str(rg)])
		kit.assert_true(int(dp._grab_progress()["grabs"]) >= int(rg[0]), "%s: grabs were saved (%s)" % [mode, str(dp._grab_progress())])
	if goal == "camp":
		var keys0: Array = floors_seen.keys()
		kit.assert_true(goal_done, "%s: grabbed at the opening camp, then floor 1 (%s)" % [mode, str(dp.runrec.get("grabs", []))])
		kit.assert_true(not keys0.is_empty() and camps_seen.has(keys0[0]) and bool(dp.runrec.get("opening_camp", false)), "%s: the family's first BRAVE run opened at Soot's grabber's camp (%s)" % [mode, str(keys0)])
		kit.assert_true(kit.seen("d_grab_new", true) > 0 and not bool(main.net.state_get("d_grab_new", true)), "%s: NEW! showed until the first grab, then went (%d)" % [mode, kit.seen("d_grab_new", true)])
		kit.assert_true(new_tag_seen, "%s: the NEW! tag and arrow stood at the grabber on this machine" % mode)
	if goal == "quick":
		kit.assert_true(goal_done, "%s: the QUICK DIVE was finished: %s" % [mode, str(t)])
		kit.assert_eq((fl as Array).size(), dp.QUICK_FLOORS.size(), "%s: a dive is %d of one biome's floors (%s)" % [mode, dp.QUICK_FLOORS.size(), str(fl)])
		kit.assert_true(int(fl[0]) % FloorGen.FLOORS_PER_ZONE == 0 and int(fl.back()) == int(fl[0]) + FloorGen.FLOORS_PER_ZONE - 1, "%s: the dive went from its biome's first floor to its boss (%s)" % [mode, str(fl)])
		kit.assert_true(int(rs[1]) >= (dp.QUICK_FLOORS.size() - 1) * Sparks.shower_size(1), "%s: a camp of sparks between every two floors (%s)" % [mode, str(rs)])
		kit.assert_true(((pd["quick"] as Dictionary)["best"] as Dictionary).has(str(dp.quick_zone_v)), "%s: the dive time was saved (%s)" % [mode, str(pd["quick"])])
		kit.info("%s: QUICK DIVE took %.0f s game time (%s)" % [mode, float(dp.runrec.get("clock", 0.0)), str(dp.runrec.get("floor_times", []))])
	if goal == "zone":
		kit.assert_true(int(t["bosses"]) >= 1, "%s: the boss was beaten" % mode)
		kit.assert_true(int(t.get("relics", 0)) >= mini(1, main.heroes.size()), "%s: heroes each picked one boss treasure (%d)" % [mode, int(t.get("relics", 0))])
		kit.assert_true(int((pd["bosses"] as Dictionary).get(dp.mode, 0)) & 1 != 0, "%s: the boss win was saved (perk + hat unlocked)" % mode)
		kit.assert_true(dp.unlocked_hats().has("wizard") and int(dp.perks()["potion"]) == 1, "%s: the Slime King unlocks the wizard hat and a starting potion" % mode)
		kit.assert_true(int(t["bought"]) >= 1 or main.heroes.is_empty(), "%s: something was bought in a shop (%d)" % [mode, int(t["bought"])])
		kit.assert_true(int(t.get("wishes", 0)) >= 1 and int(pd.get("wishes", 0)) >= 1, "%s: Cinder's wish came true at least once and was saved (%d kept, %s)" % [mode, int(t.get("wishes", 0)), str(dp.runrec.get("wishes", []))])
		# The relic altar after floor 2: every TV hero took a relic, and it's in their stats; the hoard grew.
		for s0 in dp.stats:
			if not dp._is_knight(int(s0)):
				kit.assert_true(((dp.stats[s0] as Dictionary).get("relics", []) as Array).size() >= 1, "%s: hero %d took a relic at the altar (%s)" % [mode, int(s0), str(dp.stats[s0])])
		kit.assert_true(dp.hoard() > 0 and int(main.net.state_get("d_hoard", 0)) == dp.hoard(), "%s: coins went into Cinder's hoard (%d)" % [mode, dp.hoard()])
		kit.assert_true((dp.runrec.get("offers", []) as Array).size() >= 1, "%s: an altar offered relics (%s)" % [mode, str(dp.runrec.get("offers", []))])
	# Cinder's lost friends (friends.gd): a full biome always passes a cage (its 2nd floor), and the bots free it.
	if goal == "zone":
		kit.assert_true(int(t["friend_floors"]) >= 1 and int(t["friends"]) >= 1, "%s: a lost friend was freed from a cage (%d of %d floors with one)" % [mode, int(t["friends"]), int(t["friend_floors"])])
		kit.assert_true((pd.get("friends", []) as Array).size() >= 1 and (main.net.state_get("d_friends", []) as Array).size() >= 1, "%s: the freed friend was saved and moved to the camp (%s)" % [mode, str(pd.get("friends", []))])
	if int(t["friends"]) > 0:
		kit.info("friends freed %d (saved %s)" % [int(t["friends"]), str(pd.get("friends", []))])
	# Cinder's tools (floorgen.gd TOOLS): a full biome passes the HOOK ROPE (floor 2) and the MIGHTY MITT (floor 3);
	# the bots pick them up, open the gates they hold the tool for and grab the heart pieces behind them.
	if goal == "zone":
		kit.assert_true(int(t.get("tools", 0)) >= 2 and dp.tools & 3 == 3, "%s: the bots found the hook rope and the mitt (%d tools, bits %d)" % [mode, int(t.get("tools", 0)), dp.tools])
		kit.assert_true(int(t.get("gates", 0)) >= 1 and int(t.get("pieces", 0)) >= 1, "%s: a gate opened and its heart piece was taken (%d gates, %d pieces)" % [mode, int(t.get("gates", 0)), int(t.get("pieces", 0))])
	if int(t.get("gates", 0)) > 0:
		kit.info("tools %d, gates opened %d, heart pieces %d, mimics %d" % [dp.tools, int(t.get("gates", 0)), int(t.get("pieces", 0)), int(t.get("mimics", 0))])
	# Rumbly floors (rumble.gd): fights there got falls, and every fall was told on the floor first.
	if rumble_fight > 2.0 * Rumble.PERIOD.y:
		kit.assert_true(int(t["falls"]) >= 1, "%s: a rumbly fight dropped things (%.0f s fighting, %d falls)" % [mode, rumble_fight, int(t["falls"])])
	kit.assert_eq(int(t["fall_tells"]), int(t["falls"]), "%s: every fall was told by a warning circle first" % mode)
	if int(t["downs"]) > 0:
		kit.assert_true(int(t["revives"]) > 0 or int(t["wipes"]) > 0, "%s: knocked-out heroes got back up (%d downs, %d revives)" % [mode, int(t["downs"]), int(t["revives"])])
	if main.vr_rig != null:
		# The TV bots on this machine leave the knight his monster for a while (DeepBot.KNIGHT_SHARE), so a whole local
		# run gives him real fights, not one lucky hit (seed 432278: 1 hit before the share, 12 after; 2026-11-29).
		# (A TV machine's bots can't see whom he is after, and a short run may be over before his first fight.)
		var want_hits := 3 if not short and mode == "local" and not main.party.local_slots().is_empty() else 1
		kit.assert_true(main.hands.swings >= want_hits, "the knight hit monsters (%d, want %d)" % [main.hands.swings, want_hits])
	# The run ends and "Again!" goes back to the gentle practice room (crashed on the TV, 25 Oct).
	var want_end := "win" if goal == "quick" else "wipe"  # (a finished QUICK DIVE already wrote its line and shows its results)
	if goal != "quick":
		dp.finish(false)
	# Only THIS run's line (its run id): other bots and runs share the test telemetry file.
	var run_id := String(dp.runrec.get("run", ""))
	var runs: Array = preload("res://core/telemetry.gd").read("dungeon_delve").filter(func(r: Dictionary) -> bool: return String(r.get("run", "")) == run_id)
	# New features (core/telemetry.gd feature): a run that used SOOT'S GRABBER says how long ("features": {"grabber": s})
	# and, on a fresh test save (never grabbed before), that it was the family's first go ("first": ["grabber"]).
	if runs.size() == 1 and int((dp.runrec.get("grabs", [0]) as Array)[0]) >= 1:
		var r0: Dictionary = runs[0]
		kit.info("%s: grabber telemetry features %s first %s" % [mode, str(r0.get("features")), str(r0.get("first"))])
		kit.assert_true(r0.get("features") is Dictionary and float((r0["features"] as Dictionary).get("grabber", 0.0)) > 0.0, "%s: the RUN line has features.grabber (%s)" % [mode, str(r0.get("features"))])
		if bool(dp.runrec.get("grabber_first", false)):
			kit.assert_true(r0.get("first") is Array and (r0["first"] as Array).has("grabber"), "%s: the RUN line says it was the first grab (%s)" % [mode, str(r0.get("first"))])
	kit.assert_true(run_id != "" and runs.size() == 1 and String((runs[0] as Dictionary).get("end", "")) == want_end and (runs[0] as Dictionary).has("dmg_by") and (runs[0] as Dictionary).has("floor_times") and (runs[0] as Dictionary).has("falls") and (runs[0] as Dictionary).has("friends"), "%s: this run wrote one telemetry line (%s)" % [mode, str(runs).left(200)])
	kit.assert_eq(String(main.net.state_get("phase", "")), "results", "%s: a finished run shows the results" % mode)
	main.on_request(0, "again", [])
	kit.assert_true(not dp.active and String(main.net.state_get("phase", "")) == "practice" and main.dungeon.visible, "%s: Again goes back to the gentle practice room" % mode)
