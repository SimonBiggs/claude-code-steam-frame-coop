extends Node
## Headless bot for Kart Race. Every kart this machine drives follows the track on autopilot,
## picks up item boxes, uses its items and its boost; then the bot presses "continue" on the results.
## BOT_PLAYERS=N: TV-side karts (local split screen: P1 + up to 5 more; TV machine: up to 6).
## BOT_FAKE_VR=1 (local): P1 is driven through the VR cockpit with fake hands on the steering wheel
## (both bare hands, then both squeezing grip a bit off the rim, then one hand gripping at an odd
## "2 o'clock" spot, then hands resting on a seated lap, which must never hold it: the stick steers), right trigger and
## A, to test the wheel maths without a headset: steering must follow the hands relative to the grip,
## never a rest pose. It also checks the VR comfort limits (no speed jolts, gentle seat height).
## Every kart also tries a rocket start, drifts (CPU / bot auto-drift), and uses the new items; the
## run goes through a whole 3-race cup (BOT_CUP=1 forces it in a short test) to the trophies.
## BOT_FULL=1: full 3-lap races (default: short races so the test finishes in time).
## Local mode also joins one kart by pressing A on a fake controller, and checks Start does NOT join.
## SIMPLE_MODE (main.gd): the run starts with the practice rings (the autopilot drives through them),
## then races on the next track each time; checks the boxes stay away in race 1 (only instant ZOOM /
## STAR effects later), no drift turbos and no rocket starts, and that a ghost-hands demo appears on
## the VR wheel when the fake hands let go.
## Visual teaching (simple mode): records the picture cues each TV view shows (cue_go, cue_steer, ...),
## the ones learned (cue_learned_*), the VR ghost hands squeezing the trigger and the wrong-way arrow,
## and prints "BOT: ERROR instruction text" if a hint label / VR hint panel shows anything but the
## short FINISH! / LAP n headlines. BOT_VR=1 is the same as BOT_FAKE_VR=1.

const FAKE_PAD := 40
const Cups := preload("res://games/kart_race/cups.gd")
const Streak := preload("res://games/kart_race/streak.gd")
var heat_wrong := ""  # HOT STREAK: a CPU racing at a skill its heat doesn't give
var heat_seen := {}  # heats the CPUs raced at

var main
var t := 0.0
var joined := false
var join_time := 0.0
var report_t := 0.0
var cont_t := 0.0
var races := 0
var was_results := false
var fake_err := 0.0
var fake_n := 0
var a_t := 0.0
var hand_ang := 0.0  # where the fake hands are on the rim (relative to the grip)
var phase_was := ""
var bad_lap_hold := false  # fake VR: hands resting on the lap held the wheel
var squeeze_n := 0  # fake VR: frames squeezing grip a bit off the rim...
var squeeze_held := 0  # ...and how many of them held the wheel with both hands
var max_dv := 0.0  # biggest per-second speed change of the VR kart
var max_dy := 0.0  # biggest per-second seat height change
var last_speed := 0.0
var last_seat_y := 0.0
var turbos := 0
var rockets := 0
var items_seen := {}
var cups_done := 0
var practice_seen := false
var practice_rings := 0
var boxes_in_race1 := false
var ghost_seen := false
var max_vr_lines := 0  # simple mode: the most lines of text on any VR label
var seen := {}  # simple mode: picture cues seen / learned
# The Grand Tour (story.gd): generated tracks, story cards, telemetry, the bot ends by itself.
var tracks_seen := {}  # track keys built
var kinds_seen := {}  # "daily" / "story"
var splits_seen := 0
var shortcut_uses := 0
var logged_races := 0
var ending := false
# Bolt's cups (cups.gd / pit.gd / items.gd / shelf.gd): the pit stop, cup races, hazards, kart classes, the shelf.
var pit_seen := false
var pit_picks := 0
var cup_races := 0
var hazards_seen := 0
var classes_seen := {}
var lap_ghost_seen := false
var shelf_seen := false
var gates_seen := 0
var cup_keys := {}
# The second pass (deep.gd): Bolt's gift orbs, warned surprises, hazard outlines, seasons, Bolt's race town.
var gift_orbs_seen := 0
var gifts_given := 0
var season_seen := false
var town_seen := 0


func _ready() -> void:
	preload("res://tests/bot_end.gd").arm(self)  # end by itself in networked runs
	add_to_group("bot_frame_limit")  # ended before its tour is done (BOT_END, --quit-after): on_frame_limit's verdict
	process_mode = Node.PROCESS_MODE_ALWAYS  # keeps running if the Start check opened the pause menu
	main = load("res://games/kart_race/main.tscn").instantiate()
	add_child(main)


func _pad_press(device: int, button: JoyButton) -> void:
	for down in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = device
		e.button_index = button
		e.pressed = down
		Input.parse_input_event(e)


func _want_players() -> int:
	return int(OS.get_environment("BOT_PLAYERS")) if OS.has_environment("BOT_PLAYERS") else 2


func _process(delta: float) -> void:
	t += delta
	if main == null or not main.ready_to_play:
		return
	var mode: String = main.net.mode
	if not has_meta("fast") and mode != "client":
		set_meta("fast", true)
		if not OS.has_environment("BOT_FULL"):
			var frac := 0.45 if (mode == "host" or _want_players() >= 4) else 1.0
			if OS.has_environment("BOT_CUP"):
				frac = 0.3
			main.debug_fast(1, frac)
			print("BOT: short races: 1 lap, finish at %.0f%%" % (frac * 100.0))
			if mode == "local" and not main.SIMPLE_MODE:
				main._start_race(main.cup_track())
	if (OS.has_environment("BOT_FAKE_VR") or OS.has_environment("BOT_VR")) and mode == "local" and main.cockpit == null:
		main.debug_fake_vr()
	if not joined and t > (3.0 if mode == "client" else 1.0):
		joined = true
		join_time = t
		_join_players(mode)
	if mode == "local" and joined and t > join_time + 0.3 and not has_meta("start_checked"):
		set_meta("start_checked", true)
		print("BOT: Start on a new controller: joined=%s, menu opened=%s" % [main.joy_owner.has(FAKE_PAD + 1), get_tree().paused])
		if get_tree().paused:
			_pad_press(FAKE_PAD + 1, JOY_BUTTON_START)  # close the menu again
	if get_tree().paused:
		return
	if has_meta("pad_join") and t > join_time + 0.5:
		remove_meta("pad_join")
		_pad_press(FAKE_PAD, JOY_BUTTON_A)
	if mode == "local" and joined and t > join_time + 0.8 and not has_meta("pad_checked"):
		set_meta("pad_checked", true)
		print("BOT: fake controller %d drives P%d" % [FAKE_PAD, int(main.joy_owner.get(FAKE_PAD, -1)) + 1])
	for k in main.players:
		if k.active and k.is_sim() and k.cockpit == null:
			k.bot = true
	if main.cockpit != null and main.cockpit.fake:
		_drive_fake_vr(delta)
	for k in main.karts:
		if k.active and k.item != "":
			items_seen[k.item] = true
	if main.SIMPLE_MODE:
		_simple_checks()
		_deep_checks()
	var res: bool = main.state == "results"
	_tour_checks(res and not was_results)
	if res and not was_results:
		races += 1
		if main.cup_race >= 2 and not main.SIMPLE_MODE:
			cups_done += 1
			print("BOT %s: CUP FINISHED (%s), trophies for %s" % [mode, main.cup_info()["name"], str(main.trophy_karts)])
		var uses := 0
		for k in main.karts:
			uses += int(k.get_meta("uses", 0))
		print("BOT %s: RACE %d FINISHED on %s (items used %d)" % [mode, races, str(main.track.info["name"]), uses])
	was_results = res
	if res and main.state_t > 2.5:
		cont_t -= delta
		if cont_t <= 0.0:
			cont_t = 1.0
			main.debug_continue()
	report_t -= delta
	if report_t <= 0.0:
		report_t = 4.0
		_report(mode)


## Story checks every frame; at each results: count; after BOT_RACES races (default 3) end with a verdict.
func _tour_checks(new_results: bool) -> void:
	var key: String = main.track.key
	if key != "" and not tracks_seen.has(key):
		tracks_seen[key] = true
		splits_seen += main.track.splits.size()
		if not main.track_desc.is_empty():
			kinds_seen["daily" if main.Story.is_daily(main.track_desc) else "story"] = true
	if new_results:
		for k in main.karts:
			if k.active:
				shortcut_uses += k.st_short
		if main.race_logged:
			logged_races += 1
	var want := int(OS.get_environment("BOT_RACES")) if OS.has_environment("BOT_RACES") else 3
	var mode: String = main.net.mode
	if not ending and main.SIMPLE_MODE and races >= want and main.state == "results" and (main.state_t > 2.0 or mode == "client"):
		_end_run(mode)
		return
	if not ending and mode == "client" and races >= 1 and not main.net.connected:
		print("BOT: the host left")
		_end_run(mode)
		return
	var max_t := float(OS.get_environment("BOT_MAX_T")) if OS.has_environment("BOT_MAX_T") else 600.0
	if not ending and t > max_t:
		set_meta("too_slow", "only %d races in %.0f s" % [races, t])
		_end_run(mode)


## tests/bot_end.gd quit_quietly: the run is being ended before the tour finished (solo VR's BOT_END=62, the
## --quit-after limit, a networked end): check what a short run must have shown; the shared tally prints BOT RESULT.
func on_frame_limit(_note := "") -> void:
	if ending or main == null:
		return
	var BotEnd := preload("res://tests/bot_end.gd")
	var gen := 0
	for k in tracks_seen:
		if str(k).begins_with("gen:"):
			gen += 1
	BotEnd.check(gen >= 1, "a generated track was built (mode %s, t=%.0f)" % [main.net.mode, t])
	BotEnd.check(races >= 1 or main.state in ["race", "countdown", "results"], "racing started (mode %s, races %d, state %s)" % [main.net.mode, races, main.state])
	BotEnd.check(int(main.surprises.st.early) == 0, "no surprise landed on anyone before its circle had shown (%s)" % str(main.surprises.st))
	if main.season != "" and gen >= 1:
		BotEnd.check(season_seen, "the season's things by the road (%s)" % main.season)
	if pit_seen:
		BotEnd.check(gift_orbs_seen == 3, "Bolt's three gift orbs at the pit stop (%d)" % gift_orbs_seen)
	if races >= 1:
		check_host_mode(main.net, main.speed_mode)


func _end_run(mode: String) -> void:
	ending = true
	var fails: Array[String] = []
	if has_meta("too_slow"):
		fails.append(str(get_meta("too_slow")))
	var gen := 0
	for k in tracks_seen:
		if str(k).begins_with("gen:"):
			gen += 1
	if gen < 1:
		fails.append("no generated track built")
	if main.story_count < 1:
		fails.append("no story card shown")
	if mode != "client" and races >= 2:
		if not pit_seen or pit_picks < 1:
			fails.append("a pit stop with picks at the gates (seen %s, picks %d)" % [pit_seen, pit_picks])
		if cup_races < 1 and not OS.has_environment("KART_PICK"):
			fails.append("a cup race after the pit stop")
		if cup_races >= 1 and hazards_seen < 1:
			fails.append("hazards on the cup tracks")
		if OS.has_environment("KART_ITEM") and main.items_given.size() < 5:
			fails.append("the power-ups given (%s)" % str(main.items_given.keys()))
		if races >= 3 and OS.has_environment("KART_PIT") and Cups.medals(main.shelf) < 1 and main.speed_mode == "gentle":
			fails.append("a gentle cup finished puts a cup on Bolt's shelf")
	# The second pass: every tell before its hit, gifts, surprises, outlines, seasons, the town.
	var sst: Dictionary = main.surprises.st
	if int(sst.early) > 0:
		fails.append("a surprise landed on someone before its circle had shown %.1f s (%d)" % [main.Deep.TELL, int(sst.early)])
	if pit_seen and gift_orbs_seen != 3:
		fails.append("Bolt's three gift orbs at the pit stop (%d)" % gift_orbs_seen)
	if mode != "client" and pit_seen and races >= 1 and gifts_given < 1:
		fails.append("Bolt's gifts given at the pit stop")
	if OS.has_environment("KART_SURPRISE") and cup_races >= 2 and int(sst.tells) < 1:
		fails.append("surprises told on the road (%s)" % str(sst))
	if cup_races >= 1 and hazards_seen > 0 and int(sst.hz_tells) < 1 and mode != "client":
		fails.append("the hazards' outlines as karts come up to them")
	if main.season != "" and not season_seen:
		fails.append("the season's things by the road (%s)" % main.season)
	if _town_buildings(main.town_races) > 0 and town_seen < 1:
		fails.append("Bolt's race town by the start (%d races)" % main.town_races)
	if pit_seen and gates_seen < 1:
		fails.append("the pit stop's gates drawn on the TV")
	if not shelf_seen:
		fails.append("Bolt's trophy shelf by the start")
	if not check_host_mode(main.net, main.speed_mode):
		fails.append("this machine plays at the host's speed")
	if mode != "client":
		if not kinds_seen.has("daily") and not OS.has_environment("KART_PIT") or not kinds_seen.has("story"):
			fails.append("today's track and a story track both raced (%s)" % str(kinds_seen.keys()))
		if logged_races < races:
			fails.append("a RUN line for every race (%d of %d)" % [logged_races, races])
		if splits_seen < 1:
			fails.append("split lanes on some track")
	if heat_wrong != "":
		fails.append("HOT STREAK: " + heat_wrong)
	if mode != "client" and logged_races >= 1 and Streak.cap(main.speed_mode) > 0 and main.save != null \
			and not (main.save.data.get("streak", {}) as Dictionary).has(main.speed_mode):
		fails.append("HOT STREAK: the %s streak was saved after a race" % main.speed_mode)
	if OS.has_environment("KART_HEAT") and mode != "client" and not heat_seen.is_empty() \
			and not heat_seen.has(mini(int(OS.get_environment("KART_HEAT")), Streak.cap(main.speed_mode))):
		fails.append("HOT STREAK: KART_HEAT=%s raced at heats %s" % [OS.get_environment("KART_HEAT"), str(heat_seen.keys())])
	if bad_lap_hold:
		fails.append("VR: hands resting on a seated driver's lap must not hold the wheel")
	if squeeze_n > 30 and squeeze_held < squeeze_n * 0.9:
		fails.append("VR: both hands squeezing grip near the rim hold the wheel (%d of %d frames)" % [squeeze_held, squeeze_n])
	for f in fails:
		print("SCRIPT ERROR: BOT ASSERT FAILED: " + f)
	print("BOT TOUR: mode=%s races=%d tracks=%d (generated %d) kinds=%s splits=%d shortcut_trips=%d story_cards=%d hats=%d runs=%d" % [
		mode, races, tracks_seen.size(), gen, ",".join(PackedStringArray(kinds_seen.keys())), splits_seen, shortcut_uses,
		main.story_count, main.hats_won, logged_races])
	print("BOT DEEP: mode=%s pit=%s picks=%d gates=%d cup_races=%d hazards=%d classes=%s speed=%s items=%s shelf=%s medals=%d lap_ghost=%s" % [
		mode, pit_seen, pit_picks, gates_seen, cup_races, hazards_seen, ",".join(PackedStringArray(classes_seen.keys())), main.speed_mode,
		",".join(PackedStringArray(main.items_given.keys())), shelf_seen, Cups.medals(main.shelf), lap_ghost_seen])
	print("BOT DEEP2: mode=%s season=%s/%s gift_orbs=%d gifts=%s surprises=%s town=%d heats=%s saved_heat=%s" % [mode, main.season, season_seen, gift_orbs_seen,
		str(main.gifts), str(sst), town_seen, str(heat_seen.keys()), str(main.save.data.get("heat", {}) if main.save != null else {})])
	print("BOT RESULT: %s" % ("PASS" if fails.is_empty() else "FAIL"))
	preload("res://tests/bot_end.gd").quit_quietly(get_tree(), 0 if fails.is_empty() else 1)


func _town_buildings(races: int) -> int:
	return main.Deep.town_size(races).x


## Bolt's cups: the pit stop's gates and picks, cup tracks with hazards, kart classes, the shelf, the lap ghost.
func _deep_checks() -> void:
	if main.state == "pit":
		pit_seen = true
		gates_seen = maxi(gates_seen, main.pit.get_child_count())
		if main.net.mode != "client":
			pit_picks = maxi(pit_picks, main.pit.picks.size())
	if main.Story.is_cup(main.track_desc) and main.state == "race" and not cup_keys.has(str(main.track.key)):
		cup_keys[str(main.track.key)] = true
		cup_races += 1
		hazards_seen += main.track.hazards.size()
	for k in main.karts:
		if k.active:
			classes_seen[k.kart_class] = true
	if main.shelf_node != null and is_instance_valid(main.shelf_node) and main.shelf_node.is_inside_tree():
		shelf_seen = true
	if main.state == "pit" and main.gift_orbs.showing():
		gift_orbs_seen = maxi(gift_orbs_seen, main.gift_orbs.orbs.size())
	gifts_given = maxi(gifts_given, main.gifts.size())
	if main.track.built != null and main.track.built.get_node_or_null("Season") != null:
		season_seen = true
	if main.town_node != null and is_instance_valid(main.town_node) and main.town_node.is_inside_tree():
		town_seen = maxi(town_seen, int(main.town_node.get_meta("buildings", 0)))
	if main.ghost_node != null and main.ghost_node.visible and main.ghost_path.is_empty():
		lap_ghost_seen = true
	# HOT STREAK (streak.gd): the host's CPUs drive at their heat's skill.
	if main.net.mode != "client" and main.state == "race":
		heat_seen[main.race_heat] = true
		for j in main.cpus.size():
			var c = main.cpus[j]
			var want: float = float(Streak.at(main.speed_mode, main.race_heat).skill) * (1.0 - 0.02 * j)
			if c.active and absf(c.cpu_skill - want) > 0.001 and heat_wrong == "":
				heat_wrong = "%s heat %d: CPU %d skill %.3f, want %.3f" % [main.speed_mode, main.race_heat, j, c.cpu_skill, want]


func _join_players(mode: String) -> void:
	if mode == "host":
		return
	var cap := 5 if mode == "local" else 6
	var target := clampi(_want_players(), 1, cap)
	var extra := target - 1
	print("BOT: %s mode, joining %d extra karts" % [mode, extra])
	if mode == "local":
		_pad_press(FAKE_PAD + 1, JOY_BUTTON_START)  # Start must open the menu, not join
		if extra > 0:
			set_meta("pad_join", true)
			extra -= 1
	for i in extra:
		var p = main.debug_join()
		print("BOT: debug_join -> %s" % ("P%d" % (p.index + 1) if p != null else "none"))


## Put the fake hands on the wheel where a person would, and turn them the way the autopilot wants.
## The wheel follows the hands relative to how they grabbed it, so the bot moves its hands from where
## they are (like a person) rather than to absolute positions.
func _drive_fake_vr(delta: float) -> void:
	var c = main.cockpit
	var k = c.kart
	k.auto_inputs(delta)
	var want_steer: float = k.steer
	var want_ang: float = -want_steer * c.FULL_LOCK
	var b: Basis = c.wheel_basis()
	var up: Vector3 = b * Vector3(0, 0, -1)
	var ctr: Vector3 = c.wheel_center()
	var r: float = c.WHEEL_R
	var cyc := fmod(t, 17.0)
	var phase := "both" if cyc < 6.0 else ("squeeze" if cyc < 9.0 else ("one" if cyc < 12.5 else "off"))
	if phase != phase_was:
		phase_was = phase
		hand_ang = c.wheel_angle  # regrip where the wheel is now
	# Turn the hands towards the wanted wheel angle at a human-ish speed.
	hand_ang = move_toward(hand_ang, want_ang, 4.0 * delta)
	var wob := sin(t * 7.0) * 0.008
	# Resting on a seated driver's lap, in front of the body just below the wheel: must NOT hold it.
	var lap: Vector3 = c.EYE + Vector3(-0.15, -0.6, -0.25)
	c.fake_grip_l = 0.0
	c.fake_grip_r = 0.0
	match phase:
		"both":
			c.fake_r = ctr + b.x * (r * cos(hand_ang) + wob) + up * (r * sin(hand_ang))
			c.fake_l = ctr + b.x * (r * cos(hand_ang + PI)) + up * (r * sin(hand_ang + PI) + wob)
		"squeeze":
			# A first-timer squeezing grip with both hands a bit off the rim (10 cm out, 8 cm in front).
			var r2 := r + 0.1
			c.fake_grip_l = 1.0
			c.fake_grip_r = 1.0
			c.fake_r = ctr + b.x * (r2 * cos(hand_ang) + wob) + up * (r2 * sin(hand_ang)) + b.y * 0.08
			c.fake_l = ctr + b.x * (r2 * cos(hand_ang + PI)) + up * (r2 * sin(hand_ang + PI) + wob) + b.y * 0.08
		"one":
			# One hand only, gripping near 2 o'clock: must NOT steer by itself.
			var a2 := hand_ang + 0.6
			c.fake_r = ctr + b.x * (r * cos(a2) + wob) + up * (r * sin(a2))
			c.fake_l = lap
		_:
			c.fake_r = lap + Vector3(0.3, 0, 0)
			c.fake_l = lap
			# (after the hands got there: held is last frame's; a finished kart drives itself, no hands read)
			if c.wheel_held() and cyc > 12.9 and main.state == "race" and not k.finished and k.rocket_t <= 0.0:
				bad_lap_hold = true
				print("BOT: lap hands hold the wheel: grip=%s L=%s R=%s" % [c.grip, c.fake_l, c.fake_r])
	c.fake_trigger = 0.0 if k.reverse_t > 0.0 else 1.0
	c.fake_stick = Vector2(0, -1) if k.reverse_t > 0.0 else Vector2.ZERO
	if phase == "off":
		c.fake_stick.x = clampf(want_steer, -1.0, 1.0)  # hands off: the left stick steers
	if main.state == "countdown":
		c.fake_trigger = 1.0 if main.lights >= 3 else 0.0  # rocket start timing
	if main.SIMPLE_MODE and main.state == "wait" and main.practice_t < 4.0:
		c.fake_trigger = 0.0  # a new driver who doesn't know the trigger yet: the ghost hand shows it
	a_t += delta
	c.fake_a = (k.item != "" or k.charge >= 1.0) and fmod(a_t, 0.5) < 0.1 and a_t > 1.0
	if main.state == "race" and phase != "off":
		fake_err += absf(-c.wheel_angle / c.FULL_LOCK - want_steer)
		fake_n += 1
	if main.state == "race" and phase == "squeeze" and fmod(cyc - 6.0, 17.0) > 0.3:
		squeeze_n += 1
		squeeze_held += 1 if c.grip == "LR" else 0
	# Comfort checks: speed and seat height must change smoothly.
	if main.state == "race" and delta > 0.0:
		max_dv = maxf(max_dv, absf(k.speed - last_speed) / delta)
		var sy: float = c.seat.global_position.y
		max_dy = maxf(max_dy, absf(sy - last_seat_y) / delta)
	last_speed = k.speed
	last_seat_y = c.seat.global_position.y


func _simple_checks() -> void:
	# Pretend the humans are driving the wrong way for a moment in race 1 (the red arrow cues).
	if main.state == "race" and main.round_n == 1 and main.race_t > 6.0 and main.race_t < 7.0:
		for p in main.players:
			if p.active and p.is_local() and not p.finished:
				p.wrong_t = 2.0
				p.wrong_dir = 1.0 if p.index % 2 == 0 else -1.0
	if main.state == "wait" and main.practice_gate >= 0:
		practice_seen = true
		practice_rings = maxi(practice_rings, main.practice_gate)
	if main.state == "race" and main.round_n == 1 and main.track.boxes_on:
		boxes_in_race1 = true
	var c = main.cockpit
	if c != null and c.ghost_l != null and c.ghost_l.visible:
		ghost_seen = true
	if c != null:
		for l in [c.panel_l, c.panel_r, c.panel_hint, main.vr_center]:
			if l != null and l.visible and str(l.text) != "":
				max_vr_lines = maxi(max_vr_lines, str(l.text).split("\n").size())
		if c.panel_hint.visible:
			_check_tip("VR", str(c.panel_hint.text))
		if c.ghost_r != null and c.ghost_r.visible and c.ghost_r.fingers[0].rotation.x > -1.15:
			seen["ghost_trigger"] = true
		if c.wrong_arrow != null and c.wrong_arrow.visible:
			seen["wrong_arrow"] = true
	# Visual teaching: picture cues instead of words.
	for p in main.players:
		if p.hint_label == null or not p.active:
			continue
		_check_tip("P%d" % (p.index + 1), str(p.hint_label.text))
		var cue = p.hint_label.get_node_or_null("Cue")
		if cue != null and cue.visible:
			seen["cue_" + str(p.get_meta("cue", ""))] = true
	for p in main.players:
		var done: Dictionary = p.get_meta("cue_done", {})
		for k in done:
			if int(done[k]) >= 2:
				seen["cue_learned_" + str(k)] = true


## Only the short headlines may show as text in a hint spot: anything else is a how-to sentence.
func _check_tip(who: String, text: String) -> void:
	if text == "" or text == "FINISH!" or (text.begins_with("LAP ") and text.length() <= 6 and who == "VR"):
		return
	if not seen.has("tip_text"):
		print("BOT: ERROR instruction text on %s: %s" % [who, text])
	seen["tip_text"] = true


func _exit_tree() -> void:
	if main == null:
		return
	if main.SIMPLE_MODE:
		print("BOT SIMPLE: mode=%s practice_seen=%s rings=%d boxes_in_race1=%s box_effects=%s ghost_hands=%s max_vr_lines=%d" % [
			main.net.mode, practice_seen, practice_rings, boxes_in_race1, ",".join(PackedStringArray(main.items_given.keys())),
			ghost_seen, max_vr_lines])
		var ks: Array = seen.keys()
		ks.sort()
		print("BOT CUES: mode=%s %s" % [main.net.mode, ",".join(PackedStringArray(ks))])
	print("BOT SUMMARY: mode=%s races=%d cups=%d items_seen=%s turbos=%d fake_vr_err=%.3f max_dv=%.1f max_seat_dy=%.1f" % [
		main.net.mode, races, cups_done, ",".join(PackedStringArray(items_seen.keys())), _turbos(),
		fake_err / maxf(1.0, float(fake_n)), max_dv, max_dy])


func _turbos() -> int:
	var n := 0
	for k in main.karts:
		n += k.st_turbo
	return n


func _report(mode: String) -> void:
	var act: Array[String] = []
	for k in main.karts:
		if k.active:
			act.append("%s:%s %.0fm%s%s" % [k.kart_name, main.ordinal(k.place), k.total, " " + str(k.item) if k.item != "" else "",
				" FIN" if k.finished else ""])
	var views := 0
	for p in main.players:
		if p.has_meta("view") and p.get_meta("view").visible:
			views += 1
	var synced := 0
	for p in main.players:
		if p.remote and p.active and p.net_started:
			synced += 1
	var extra := ""
	if main.cockpit != null and main.cockpit.fake and fake_n > 0:
		extra = " fakeVR(steer err %.2f, held L=%s R=%s grip=%s, max dv %.1f m/s/s, max seat dy %.1f m/s)" % [fake_err / fake_n,
			main.cockpit.held_l, main.cockpit.held_r, main.cockpit.grip, max_dv, max_dy]
	var turbo := 0
	for k in main.karts:
		turbo += k.st_turbo
	extra += " cup=%s r%d pts=%s turbos=%d items_seen=%s lights=%d" % [main.cup_info()["name"], main.cup_race + 1,
		str(main.cup_pts), turbo, ",".join(PackedStringArray(items_seen.keys())), main.lights]
	print("BOT %s t=%.0f race=%d state=%s race_t=%.0f track=%s views=%d remote_synced=%d bananas=%d races_done=%d%s [%s]" % [
		mode, t, main.round_n, main.state, main.race_t, str(main.track.info["name"]), views, synced,
		main.bananas.size(), races, extra, ", ".join(act)])


## Every machine plays at the host's difficulty (tests/bot_kit.gd host_mode_problem, counted on BotEnd's tally: no kit here).
func check_host_mode(net: Node, mine: String, key := "mode") -> bool:
	var why: String = preload("res://tests/bot_kit.gd").host_mode_problem(net, mine, key)
	return preload("res://tests/bot_end.gd").check(why == "", why)
