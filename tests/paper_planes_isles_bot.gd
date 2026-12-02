extends Node
## Headless bot for Paper Planes' WIND ISLES (games/paper_planes/isles.gd): the bots' planes glide (autopilot, the same
## stick the players have) to EVERY landmark of today's archipelago through the updraft chains, land on each roof for
## its stamp, then hunt the notes. Also: a plane dropped into the sea floats back up (no failing), X / Y change the
## paper, B keeps the island, the valley and its HUD step aside, every machine builds the same isles.
## Local:      godot-test --headless --path . --fixed-fps 60 --quit-after 40000 res://tests/paper_planes_isles_bot.tscn
## Networked:  tools/multibot.ts -n 1 --seconds 200 res://tests/paper_planes_isles_bot.tscn
## BOT_VR=1 (local / host): a fake VR player stands on the Kite Tower roof. ISLES_SEED=N flies that archipelago.

const BotKit := preload("res://tests/bot_kit.gd")
const IslesGen := preload("res://games/paper_planes/isles_gen.gd")

var kit: BotKit
var main: Node
var want := 2
var networked := false
var all_t := -1.0  # kit time every landmark was stamped
var splash_slot := -1
var splash_seen := false
var splash_back := false
var look_pressed := false
var kept_pressed := false
var max_notes := 0
var story_cards := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	kit = BotKit.new()
	add_child(kit)
	networked = OS.has_environment("DUO_JOIN") or OS.has_environment("DUO_HOST")
	if not OS.has_environment("DUO_JOIN"):
		OS.set_environment("PP_ISLES", "kept" if OS.has_environment("ISLES_SEED") else "1")  # the host starts in WIND ISLES (the What's New "try")
	main = load("res://games/paper_planes/main.tscn").instantiate()
	main.set("isles_autopilot", true)
	add_child(main)
	kit.main = main
	kit.watch_state(main.net)
	if OS.has_environment("ISLES_SEED") and main.net.mode != "client":
		main.save.data["isles_kept"] = int(OS.get_environment("ISLES_SEED"))
		main.call("_start_isles", "kept")
	if not networked:
		Engine.time_scale = 3.0  # (a calm mode: game time runs 3x so the bot sees the whole archipelago)
	want = BotKit.bot_players(2, 6)
	var client := OS.has_environment("DUO_JOIN")
	var t0 := 3.0 if client else 1.0
	kit.at(t0, "%d TV players press A" % want, _join)
	kit.at(t0 + 6.0, "the isles are up", _first_checks)
	kit.at(t0 + 14.0, "a plane falls in the sea", _splash)
	kit.at(t0 + 24.0, "X and Y: new paper", func() -> void:
		var s := _slot()
		if s >= 0:
			look_pressed = true
			kit.slot_press(main.party, s, "x"))
	kit.at(t0 + 26.0, "B: keep this island", func() -> void:
		var s := _slot()
		if s >= 0:
			kept_pressed = true
			kit.slot_press(main.party, s, "back"))
	kit.every(5.0, _report)
	if networked:
		kit.finish_at(150.0 if not client else 140.0, _checks)
	else:
		kit.every(1.0, _maybe_done)
		kit.at(1500.0, "time is up", func() -> void:
			_checks()
			kit.finish())


func _slot() -> int:
	var slots: Array[int] = main.party.local_slots()
	return slots[0] if not slots.is_empty() else -1


func _join() -> void:
	if main.net.mode == "host" and not main.flat_host:
		return
	if main.net.mode == "host":
		kit.join_bot(main.party)
		return
	for i in want:
		kit.join_bot(main.party)


func _first_checks() -> void:
	var mode: String = main.net.mode
	kit.assert_true(kit.seen("phase", "isles") > 0, "%s: WIND ISLES started" % mode)
	kit.assert_true(main.isles != null and not (main.isles.world as Dictionary).is_empty(), "%s: the archipelago was built" % mode)
	if main.isles == null:
		return
	var st: Dictionary = main.net.state_get("isles", {})
	kit.assert_eq(int(main.isles.seed_v), int(st.get("seed", -1)), "%s: built from the host's seed" % mode)
	print("BOT AGREE isles_seed=%d" % int(main.isles.seed_v))
	if mode != "client" and not OS.has_environment("ISLES_SEED"):
		kit.assert_eq(int(main.isles.seed_v), IslesGen.daily_seed(), "today's archipelago")
	kit.assert_true(IslesGen.check(main.isles.world).is_empty(), "%s: the archipelago passes the validator" % mode)
	kit.assert_true(not main.ground.visible and not main.sign_score.visible, "%s: the valley stepped aside" % mode)
	for s in main.party.local_slots():
		kit.assert_true(main.isles.cards.has(s), "%s: P%d has the WIND ISLES card" % [mode, s])
		var cam: Camera3D = main.split.camera(s)
		kit.assert_true(cam != null and cam.current and cam.global_position.distance_to(main.flyers[s].node.position) < 20.0, "%s: P%d's camera follows the plane" % [mode, s])
	if main.vr_rig != null:
		var lm: Dictionary = main.isles.world.landmarks[0]
		var roof := Vector3((lm.c as Vector2).x, float(lm.roof), (lm.c as Vector2).y)
		kit.assert_true(main.vr_rig.global_position.distance_to(roof) < 3.0, "VR: standing on the Kite Tower roof (%s vs %s)" % [str(main.vr_rig.global_position), str(roof)])


## Drop the last local plane into the sea far from land: it must float back up into an updraft.
func _splash() -> void:
	var slots: Array[int] = main.party.local_slots()
	if slots.is_empty() or main.isles == null:
		return
	splash_slot = slots[slots.size() - 1]
	var f = main.flyers[splash_slot]
	var p := Vector3(IslesGen.WORLD_R + 30.0, 1.0, 0.0)
	f.node.position = p
	var fs = main.isles.flies.get(splash_slot)
	if fs != null:
		fs.vy = -4.0
		fs.state = 0


func _physics_process(_delta: float) -> void:
	if main == null or main.isles == null:
		return
	if splash_slot >= 0 and main.isles.flies.has(splash_slot):
		var fs = main.isles.flies[splash_slot]
		if fs.state == 2:
			splash_seen = true
		elif splash_seen and fs.state == 0 and float(main.flyers[splash_slot].node.position.y) > 15.0:
			splash_back = true
	var st: Dictionary = main.net.state_get("isles", {})
	max_notes = maxi(max_notes, (st.get("found_n", []) as Array).size())
	if main.pip_talk > 3.0:
		story_cards += 1


func _found_l() -> int:
	return ((main.net.state_get("isles", {}) as Dictionary).get("found_l", []) as Array).size()


func _maybe_done() -> String:
	if main.isles == null:
		return ""
	var n := (main.isles.world.landmarks as Array).size()
	if all_t < 0.0 and _found_l() >= n:
		all_t = kit.t
		print("BOT: every landmark stamped at %.0f s (game time)" % kit.t)
	if all_t >= 0.0 and (kit.t - all_t > 300.0 or max_notes >= (main.isles.world.notes as Array).size()):
		_checks()
		kit.finish()
	return ""


func _report() -> String:
	if main.isles == null:
		return "BOT %s: phase %s, no isles yet" % [main.net.mode, String(main.net.state_get("phase", ""))]
	var parts: Array = []
	for s in main.isles.flies:
		var fs = main.isles.flies[s]
		var p: Vector3 = main.flyers[s].node.position
		parts.append("P%d %s st%d goal %s path %s" % [s, str(p.snapped(Vector3.ONE)), fs.state, fs.ap_goal, str(fs.ap_path)])
	return "BOT %s t%.0f: stamps %d/%d notes %d/%d hour %.1f | %s" % [main.net.mode, kit.t, _found_l(), (main.isles.world.landmarks as Array).size(),
		max_notes, (main.isles.world.notes as Array).size(), main.isles.hour, ", ".join(PackedStringArray(parts))]


func _checks() -> void:
	var mode: String = main.net.mode
	kit.assert_true(main.isles != null, "%s: WIND ISLES is on" % mode)
	if main.isles == null:
		return
	var st: Dictionary = main.net.state_get("isles", {})
	var n := (main.isles.world.landmarks as Array).size()
	if not networked:
		kit.assert_eq(_found_l(), n, "%s: the bots glided to every landmark and stamped it" % mode)
		kit.assert_true(max_notes >= 3, "%s: notes were found (%d of %d)" % [mode, max_notes, (main.isles.world.notes as Array).size()])
		kit.assert_true(int(main.save.data.get("isles_notes", 0)) >= max_notes, "the notes read count is saved")
		kit.assert_true(story_cards > 0, "a note's story card was shown")
	else:
		kit.assert_true(_found_l() >= 1, "%s: a landmark was stamped on the network (%d)" % [mode, _found_l()])
	if splash_slot >= 0:
		kit.assert_true(splash_seen and splash_back, "%s: a plane in the sea floated back up (%s / %s)" % [mode, splash_seen, splash_back])
	if look_pressed and main.net.mode != "client":
		var looks: Dictionary = st.get("looks", {})
		kit.assert_true(looks.size() > 0, "%s: X changed a plane's paper (%s)" % [mode, str(looks)])
	if kept_pressed:
		kit.assert_eq(int(st.get("kept", 0)), int(main.isles.seed_v), "%s: B kept this island" % mode)
		if mode != "client":
			kit.assert_eq(int(main.save.data["isles_kept"]), int(main.isles.seed_v), "the kept island is saved")
	if mode != "client":
		# Telemetry (core/telemetry.gd feature; play-record): the visit's line has features {"isles": secs} and, on a fresh
		# test save (never visited), first ["isles"]; the save now says the isles were tried (NEW! on the orb goes).
		var rf: Dictionary = main.isles.run_fields()
		kit.info("%s: isles telemetry features %s first %s" % [mode, str(rf.get("features")), str(rf.get("first"))])
		kit.assert_true(rf.get("features") is Dictionary and float((rf["features"] as Dictionary).get("isles", 0.0)) > 0.0 and float((rf["features"] as Dictionary)["isles"]) == float(rf["secs"]), "%s: the visit's RUN line has features.isles = its seconds (%s)" % [mode, str(rf)])
		if not OS.has_environment("ISLES_SEED"):
			kit.assert_true(rf.get("first") is Array and (rf["first"] as Array).has("isles"), "%s: the RUN line says it was the family's first visit (%s)" % [mode, str(rf.get("first"))])
		kit.assert_true(bool(main.save.data.get("isles_tried", false)), "%s: the save says the WIND ISLES were tried (the NEW! tag goes)" % mode)
	var ghosts := 0
	for s in main.flyers:
		if not main.party.is_active(int(s)):
			ghosts += 1
	kit.assert_eq(ghosts, 0, "%s: no plane left behind" % mode)
	kit.assert_true(main.sky != null and absf(main.isles.hour - main.isles.HOUR_START) > 0.2, "%s: the day goes by (hour %.1f)" % [mode, main.isles.hour])
