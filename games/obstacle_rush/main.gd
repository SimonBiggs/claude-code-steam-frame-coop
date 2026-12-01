extends Node3D
## OBSTACLE RUSH: a bouncy toy obstacle course on a picnic table.
## - TV players (slots 1..6, or 0 too in local play without a headset) are wobbly jelly-bean RUNNERS:
##   left stick runs, A jumps. Get to the finish flag! A bonk is a comical tumble; falling off just
##   pops you back at the last checkpoint with a boing. Nobody is ever out.
## - The VR player (slot 0, host) is the GIANT at the side of the table: grab bouncy balls from the
##   bucket by your right hip (right trigger) and throw them at the runners; touch anything to play
##   with it (boop runners, hold or spin the spinner, poke bounce pads, lift doors, flick the flag).
##   Left stick walks along the table. (giant.gd)
## - A SHOW is four courses (course.gd). The family's very first show is the four lessons, one new
##   thing each: gaps, a spinner, bounce pads, doors (some are pretend). After that every show is four
##   SEEDED courses mixing those pieces (coursegen.gd), a little harder show by show (story.gd), and the
##   first show of the day opens with TODAY'S COURSE. The last course of a show has the golden crown.
##   When everyone is at the flag: cheers, confetti, a flag on the board goes up, next course. No
##   timers, no numbers: four flags show how far the show has got, stars show the stars still out.
##   Stragglers hop to the finish by themselves after a while, so nobody waits long.
## - STORY (story.gd): COACH JELLY dreams of a full grandstand. Every course cleared and every golden
##   STAR grabbed (on bold spots: over a gap, on the spinner, high in a pad's flight, behind a door)
##   brings a fan bean to the stands behind the course (stands.gd); the fans stay (saved), new stands
##   get built, and the stands get flags, balloons, a band, fireworks, a trophy and gold as they fill.
##   Story cards (a picture + a few words) tell it. One RUN telemetry line per course (and on quit).
## - PRACTICE (the first course): the TV runners get a glowing ring over the first gap; the giant gets
##   a glowing target on the course and a see-through ghost glove that shows the throw (core/ghost_hand.gd).
## - Text: the TV shows one short line at most (A Jump!, the course name); VR gets one short headline.
## - CPU runners fill up to three runners (solo VR: the giant plays with three CPU runners).
## - SECOND PASS (deep.gd): GENTLE / BRAVE / HARD picked on pick orbs before the first seeded course of a session,
##   COACH JELLY'S GIFTS (spring shoes, glide cape, star magnet, bubble, zoom shoes) before every later course of a
##   show (both picks.gd: runners stand under a big orb over the start; the VR giant alone reaches into a small one),
##   warned surprises (a SWINGING LOG, RISING WATER: hazards.gd, steady warn bands, never on a show's first course),
##   seasonal courses (season.gd) and COACH JELLY'S MEDAL HALL that grows with every show (hall.gd). State: "deep"
##   [mode, gift, season], "hz" (the surprise told now), "shields", "medals"; events "orbs", "take", "hz_hit".
## Modes as in games/engine_template: local (split screen without a headset), host (VR on the Steam
## Frame, simulates everything), client (the TV machine: its runners move locally and instantly, the
## rest is mirrored from snapshots).

const NetScript := preload("res://core/net.gd")
const PauseMenuScript := preload("res://core/pause_menu.gd")
const SfxScript := preload("res://core/sfx.gd")
const MusicScript := preload("res://core/music.gd")
const Party := preload("res://core/party.gd")
const SplitView := preload("res://core/split_view.gd")
const VrRig := preload("res://core/vr_rig.gd")
const CameraRig := preload("res://core/camera_rig.gd")
const Save := preload("res://core/save.gd")
const UiKit := preload("res://core/ui_kit.gd")
const HudKit := preload("res://core/hud_kit.gd")
const Awards := preload("res://core/awards.gd")
const MeshKit := preload("res://core/mesh_kit.gd")
const SkyKit := preload("res://core/sky_kit.gd")
const Course := preload("res://games/obstacle_rush/course.gd")
const Runner := preload("res://games/obstacle_rush/runner.gd")
const RunnerLook := preload("res://games/obstacle_rush/runner_look.gd")
const CpuBrain := preload("res://games/obstacle_rush/cpu_brain.gd")
const Giant := preload("res://games/obstacle_rush/giant.gd")
const GhostHand := preload("res://core/ghost_hand.gd")
const CourseGen := preload("res://games/obstacle_rush/coursegen.gd")
const Story := preload("res://games/obstacle_rush/story.gd")
const Stands := preload("res://games/obstacle_rush/stands.gd")
const Seeded := preload("res://core/seeded.gd")
const Telemetry := preload("res://core/telemetry.gd")
const StoryCard := preload("res://core/story_card.gd")
const PickOrbs := preload("res://core/pick_orbs.gd")
const Deep := preload("res://games/obstacle_rush/deep.gd")
const PicksScript := preload("res://games/obstacle_rush/picks.gd")
const HazardsScript := preload("res://games/obstacle_rush/hazards.gd")
const GiftsScript := preload("res://games/obstacle_rush/gifts.gd")
const SeasonScript := preload("res://games/obstacle_rush/season.gd")
const HallScript := preload("res://games/obstacle_rush/hall.gd")
const SeasonKit := preload("res://core/season_kit.gd")

## A runner owned here bumped pretend door k (bots learn from it like the CPU brains do).
signal fake_door_hit(rid: int, k: int)

const GAME_ID := "obstacle_rush"
const MIN_RUNNERS := 3
const HOP_IN_TIME := 70.0  ## after this, runners still on the course hop to the flag by themselves
const AFTER_FIRST := 35.0  ## ... or this long after the first person got there
const FLAG_DOWN := 3.6  ## the board's flags (above the grandstand) ...
const FLAG_UP := 7.0  ## ... and raised for a course done
const VR_CARD_UP := 0.3  ## VR story cards float this far (m) above eye level, over the course's high floors
const TABLE_W := 42.0  ## the picnic table (coursegen.gd keeps courses within x -19..19)

# --- The networking contract ---
var net: Node
var ready_to_play := false
var party: Party
## Any number of TV machines (TV, Steam Decks) may join, and a flat host (no VR) works (docs/MULTI_MACHINE.md).
var multi_machine := true
var split: SplitView
var vr_rig: VrRig
var save: Save
var sfx: Node
var music: Node
var awards: Awards
var sky: SkyKit.SkyRig

var course: Course
var giant: Giant
var ghost: GhostHand  # practice, VR giant: the see-through glove (core/ghost_hand.gd)...
var ghost_ball: MeshInstance3D  # ...and the ball it throws
var runners := {}  ## rid -> Runner (slot 0..6 people, 10+ CPU)
var brains := {}  ## rid -> CpuBrain (host)
var cams := {}  ## slot -> CameraRig
var huds := {}  ## slot -> UiKit root (-1 = shared view)
var flag_rows := {}  ## slot -> HBoxContainer
var prompts := {}  ## slot -> Control ("A Jump!")
var join_prompt: Control
var jumped := {}  ## slot -> true once they jumped (the A prompt goes away)
var ring_done := {}  ## rid -> true (practice ring)
var board: Node3D  ## the four course flags behind the course
var board_flags: Array[Node3D] = []
var course_t := 0.0
var first_t := -1.0
var phase_t := 0.0
var send_t := 0.0
var finish_log: Array = []  ## [course, rid] (bots)
var headline: Label3D
var headline_t := 0.0
var again_btn: Node3D
var results_ui: Control
var tv_banner: Control
var built_key := ""  ## var_to_str of the course description built here
var stands: Stands
var show_no := 0  ## host: which show this is (0 = the lessons)
var daily_show := false  ## host: this show opens with TODAY'S COURSE
var force_shows := -1  ## bots: pretend this many shows were played (0 = the lessons)
var star_rows := {}  ## slot -> HBoxContainer (stars on this course)
var asked_stars := {}  ## client: stars already asked for this course
var run := {}  ## host: this course's numbers (telemetry)
var vr_story: Node3D
var story_rng := RandomNumberGenerator.new()

# Second pass (deep.gd)
var picks: Node  # picks.gd
var hazards: Node3D  # hazards.gd
var gifts_node: Node3D  # gifts.gd
var season_node: Node3D  # season.gd
var hall: Node3D  # hall.gd
var mode := "brave"  # every machine (the "deep" state)
var gift := ""  # every machine: this course's gift ("" none)
var season := ""
var mode_picked := false  # host: the mode was picked this session
var gift_for := ""  # host: "show/course" the picked gift is for
var pending_course := 0  # host: the course waiting for a pick
var shields := {}  # host: runner id -> true while their BUBBLE is up
var bot_tricks := false  # host (bots, What's New: OR_TRICKS_NOW): surprises on a show's first course too
var hazard_hits := 0  # host: runners caught by surprises this course (telemetry)
var shield_pops := 0  # host: bubbles popped this course (telemetry)
var session_seed := 0  # host: this session's gift offers


func _ready() -> void:
	var menu := PauseMenuScript.new()
	menu.main = self
	add_child(menu)
	net = NetScript.new()
	net.name = "Net"
	net.main = self
	add_child(net)
	net.state_changed.connect(_on_state_changed)
	party = Party.new()
	party.name = "Party"
	add_child(party)
	party.player_joined.connect(_on_player_joined)
	party.player_left.connect(_on_player_left)
	save = Save.new()
	save.game_id = GAME_ID
	save.defaults = Story.save_defaults()
	add_child(save)
	if int(save.data.world) < 0:
		save.data.world = Seeded.fresh_seed()  # this family's own courses
		save.mark_dirty()
	story_rng.randomize()
	sfx = SfxScript.new()
	add_child(sfx)
	sfx.warm([], true)
	music = MusicScript.new()
	add_child(music)
	music.play_mood("party")
	music.prepare(["victory"])
	awards = Awards.new()
	awards.define("speedy", "SPEEDY BEAN", "First to the flag %s times", "firsts")
	awards.define("bouncy", "BOUNCIEST", "%s big bonks", "tumbles", "max", 2.0)
	awards.define("hopper", "HOP STAR", "%s jumps", "jumps", "max", 5.0)
	awards.define("thrower", "BALL WIZARD", "%s bonks with a ball", "bonks")
	awards.define("starry", "STAR GRABBER", "%s stars", "grabs")
	if OS.has_environment("DUO_JOIN"):
		net.join_finished.connect(func(ok: bool) -> void: _setup("client" if ok else "local"))
		net.join(OS.get_environment("DUO_JOIN"))
	else:
		if VrRig.headset_available() or OS.has_environment("DUO_HOST"):
			net.host()
		_setup(net.mode)


func _setup(mode: String) -> void:
	var flat: bool = mode == "host" and not net.has_vr  # flat host (TV / Deck hosting): slot 0 is a pad runner here
	if VrRig.wanted(mode) and not flat:
		vr_rig = VrRig.new()
		add_child(vr_rig)
	_build_world(vr_rig != null)
	giant = Giant.new()
	add_child(giant)
	giant.setup(self, vr_rig, mode != "client")
	if vr_rig != null:
		ghost = GhostHand.new()
		ghost.look = GhostHand.Look.GLOVE
		ghost.size = giant.S
		add_child(ghost)
		var sm := SphereMesh.new()
		sm.radius = 0.5
		sm.height = 1.0
		sm.radial_segments = 12
		sm.rings = 6
		ghost_ball = ghost.prop(sm, Color(1.0, 0.95, 0.5, 0.6), false)
	if mode != "host" or vr_rig == null:
		split = SplitView.new()
		split.camera_far = 900.0
		add_child(split)
		split.bind_party(party)
		var sc := split.shared_camera()
		sc.global_position = Vector3(0.0, 13.0, -21.0)  # across the table: the giant waves from behind the course
		UiKit.look(sc, Vector3(0.0, 0.5, 1.0), Vector3.UP)
		_make_hud(-1, split.shared_hud())
		if mode == "client":
			giant.make_avatar()
			split.set_bubble(VrRig.build_mirror(self, giant.avatar_head, false))
		elif vr_rig != null:
			split.set_bubble(vr_rig.mirror)
	party.allow_slot0 = mode != "client" and vr_rig == null
	_setup_deep()
	if mode != "client":
		if force_shows < 0 and OS.has_environment("OR_SHOWS"):  # (tests, screenshots: OR_SHOWS=3 starts on seeded courses)
			force_shows = int(OS.get_environment("OR_SHOWS"))
		if force_shows >= 0:
			save.data.shows = force_shows
		net.state_set("fans", int(save.data.fans))
		stands.apply(int(save.data.fans))
		print("Coach Jelly's show: %d shows done, %d fans, world %d" % [int(save.data.shows), int(save.data.fans), int(save.data.world)])
		_begin_deep()
		_start_show()
	else:
		stands.apply(int(net.state_get("fans", 0)))
		if net.state_has("cdesc"):
			_build_course(net.state_get("cdesc", {}))
		for k in ["deep", "hz", "shields", "medals"]:  # the host's state may have arrived before this machine was set up
			if net.state_has(k):
				_on_deep_state(k, net.state_get(k, null))
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	ready_to_play = true
	print("Obstacle Rush: %s mode%s" % [mode, " with a VR giant" if vr_rig != null else ""])


# --- World ------------------------------------------------------------------------------------

func _build_world(vr: bool) -> void:
	sky = SkyKit.apply(self, "day", vr)
	var ty := Giant.TABLE_Y
	var floor_y := ty - 0.8 * Giant.S
	# The picnic table (with a gingham cloth) and the lawn far below: one mesh each.
	var b := MeshKit.Builder.new()
	b.box(Vector3(TABLE_W, 0.8, 15.0), MeshKit.at(Vector3(0, ty - 0.4, -1.0)), Color(0.72, 0.5, 0.32))
	for i in 14:
		for j in 5:
			if (i + j) % 2 == 0:
				b.box(Vector3(3.0, 0.02, 3.0), MeshKit.at(Vector3(-19.5 + i * 3.0, ty + 0.01, -7.0 + j * 3.0)), Color(1.0, 0.55, 0.6))
	b.box(Vector3(TABLE_W, 0.015, 15.0), MeshKit.at(Vector3(0, ty + 0.005, -1.0)), Color(0.98, 0.95, 0.92))
	for sx in [-TABLE_W * 0.5 + 2.0, TABLE_W * 0.5 - 2.0]:
		for sz in [-7.0, 5.0]:
			b.box(Vector3(1.2, 0.8 * Giant.S - 0.8, 1.2), MeshKit.at(Vector3(sx, (floor_y + ty - 0.8) * 0.5, sz)), Color(0.6, 0.42, 0.27))
	add_child(MeshKit.instance(b.build()))
	var table := StaticBody3D.new()
	table.collision_layer = 1
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(TABLE_W, 0.8, 15.0)
	cs.shape = bs
	cs.position = Vector3(0, ty - 0.4, -1.0)
	table.add_child(cs)
	add_child(table)
	var lawn := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 260.0
	disc.bottom_radius = 260.0
	disc.height = 0.5
	disc.radial_segments = 32
	lawn.mesh = disc
	lawn.material_override = MeshKit.material(Color(0.45, 0.72, 0.36))
	lawn.position.y = floor_y - 0.25
	add_child(lawn)
	var trees := MeshKit.scatter_random(MeshKit.prop("tree"), 16, Vector3(0, floor_y, 0), 170.0, 60.0, 7.0, 11.0, PackedColorArray(), 3)
	add_child(trees)
	var bushes := MeshKit.scatter_random(MeshKit.prop("bush"), 14, Vector3(0, floor_y, 0), 55.0, 30.0, 6.0, 9.0, PackedColorArray(), 4)
	add_child(bushes)
	course = Course.new()
	course.name = "Course"
	add_child(course)
	stands = Stands.new()
	stands.name = "Stands"
	add_child(stands)
	_build_board()


## Four flags on poles behind the course: one goes up for every course done (every machine).
func _build_board() -> void:
	board = Node3D.new()
	board.position = Vector3(0.0, Giant.TABLE_Y, -7.8)  # behind the grandstand
	add_child(board)
	for k in Course.COUNT:
		var pole := MeshKit.Builder.new()
		var x := -6.0 + k * 4.0
		pole.cylinder(0.09, 0.12, 8.5, MeshKit.at(Vector3(x, 4.25, 0)), Color(0.98, 0.97, 0.94), 8)
		pole.sphere(0.25, MeshKit.at(Vector3(x, 8.6, 0)), Color(1.0, 0.85, 0.3), 10)
		board.add_child(MeshKit.instance(pole.build()))
		var f := Node3D.new()
		f.position = Vector3(x, FLAG_DOWN, 0)
		board.add_child(f)
		var fb := MeshKit.Builder.new()
		fb.box(Vector3(1.6, 1.0, 0.06), MeshKit.at(Vector3(0.82, 0, 0)), Course.CANDY[k])
		fb.star(5, 0.3, 0.13, 0.08, MeshKit.at(Vector3(0.82, 0, 0.04)), Color(1.0, 0.95, 0.5), true)
		f.add_child(MeshKit.instance(fb.build()))
		board_flags.append(f)


func _update_board(delta: float) -> void:
	var done := int(net.state_get("flags", 0))
	var t := Time.get_ticks_msec() * 0.001
	for k in board_flags.size():
		var f := board_flags[k]
		var want := FLAG_UP if k < done else FLAG_DOWN
		f.position.y = lerpf(f.position.y, want, 1.0 - exp(-2.5 * delta))
		f.rotation.y = sin(t * 3.0 + k) * (0.25 if k < done else 0.05)
		f.scale = Vector3.ONE * (1.0 + (sin(t * 5.0) * 0.08 if k == int(net.state_get("course", 0)) and k >= done else 0.0))


# --- The show (host / local decide; every machine builds the course from "course" + "seed") ------

func _start_show() -> void:
	awards.reset()
	net.state_set("flags", 0)
	show_no = int(save.data.shows)
	var first := 0
	if OS.has_environment("OR_COURSE") and not has_meta("started"):
		first = clampi(int(OS.get_environment("OR_COURSE")), 0, Course.COUNT - 1)
		show_no = 0
	set_meta("started", true)
	daily_show = show_no > 0 and not (save.data.daily as Dictionary).has(Seeded.today()) and not OS.has_environment("BOT_NO_DAILY")
	_go_course(first)
	if show_no == 0 and first == 0:
		_story(_coach(String(Story.LINES.welcome)))
	elif daily_show:
		_story(_coach(String(Story.LINES.daily), "star"))
	elif show_no > 0:
		_story(_coach(Story.pick(story_rng, "new_show")))


func _go_course(i: int) -> void:
	course_t = 0.0
	first_t = -1.0
	pending_course = i
	var stage := _pick_due(i)
	if gift_for != _gift_key(i):
		gift = ""  # (a gift is for one course)
	var d := Story.describe(Deep.moded(Story.recipe(show_no, int(save.data.world), i, daily_show), mode))
	net.state_set("done", {})
	net.state_set("stars", 0)
	net.state_set("phase", "pick" if stage != "" else "play")
	net.state_set("course", i)
	net.state_set("cdesc", d)
	_build_course(d)
	run = {"show": show_no, "course_i": i, "tumbles": 0, "falls": 0, "fakes": 0, "grabs": 0, "bonks": 0}
	_deep_course(i)
	if stage != "":
		_start_pick(stage)
	else:
		sound_at("whistle", Vector3(course.start_x, 2.0, -course.half_w), -6.0)


## Every machine: build the course the host described (compact: coursegen.gd make()).
func _build_course(d: Dictionary) -> void:
	built_key = var_to_str(d)
	course.build_desc(CourseGen.make(d))
	course.set_star_bits(int(net.state_get("stars", 0)))
	asked_stars.clear()
	stands.place_coach(course.start_x, course.half_w)
	stands.whistle()
	ring_done.clear()
	var i := int(net.state_get("course", 0))
	var n := 0
	var ids := runners.keys()
	ids.sort()
	for rid in ids:
		var r: Runner = runners[rid]
		r.done = false
		r.checkpoint = 0
		if r.owned:
			r.place(course.start_spot(n, ids.size()))
		n += 1
		if brains.has(rid):
			(brains[rid] as CpuBrain).reset(int(rid) * 31 + int(d.get("s", 1)))
	var first_lesson := String(d.get("k", "")) == "lesson" and i == 0
	if split != null and not first_lesson:
		HudKit.banner(_all_huds(), course.course_name(), "", {"duration": 1.8})
	if vr_rig != null:
		show_headline("THROW A BALL!" if first_lesson else course.course_name() + "!")
	_refresh_hud()
	for slot in cams:
		var c: CameraRig = cams[slot]
		c.yaw = -PI * 0.5
		c.snap()
	music.play_mood("party")


## Host: the runners who should exist: everyone seated plus CPU runners to make MIN_RUNNERS.
func _sync_runners() -> void:
	var want: Array[int] = []
	for s in party.active_slots():
		if s != 0 or vr_rig == null:
			want.append(s)
	var cpus := maxi(0, MIN_RUNNERS - want.size())
	for k in cpus:
		want.append(10 + k)
	for rid in want:
		if not runners.has(rid):
			var owned := rid >= 10 or party.is_local(rid)
			var r := _make_runner(rid, owned)
			if owned:
				var p := course.start_spot(runners.size() - 1, maxi(want.size(), 3))
				if course_t > 3.0:
					p = course.checkpoint_spot(0, rid)
				r.place(p)
	for rid in runners.keys():
		if not want.has(int(rid)):
			_remove_runner(int(rid))


func _make_runner(rid: int, owned: bool) -> Runner:
	var r := Runner.new()
	r.main = self
	r.rid = rid
	r.owned = owned
	r.is_cpu = rid >= 10
	r.speed_scale = Runner.CPU_SPEED if rid >= 10 else 1.0
	if rid >= 10:
		r.look = RunnerLook.cpu_look(rid - 10)
	else:
		r.look = RunnerLook.player_look(rid, party.name_of(rid), party.color_of(rid))
	r.name = "Runner%d" % rid
	add_child(r)
	r.place(course.start_spot(0, 1))
	runners[rid] = r
	if rid >= 10 and net.mode != "client":
		var br := CpuBrain.new()
		br.reset(rid * 31 + int((net.state_get("cdesc", {}) as Dictionary).get("s", 1)))
		brains[rid] = br
	if rid < 10:
		if vr_rig == null:
			HudKit.nameplate(r, party.name_of(rid), rid, 1.75, 0.3)
		awards.set_player(rid, party.name_of(rid))
		if party.is_local(rid) and split != null:
			_add_view(rid, r)
	return r


func _remove_runner(rid: int) -> void:
	if runners.has(rid):
		(runners[rid] as Node).queue_free()
		runners.erase(rid)
	brains.erase(rid)
	if cams.has(rid):
		(cams[rid] as Node).queue_free()
		cams.erase(rid)
	if huds.has(rid):
		var h: Control = huds[rid]
		if is_instance_valid(h):
			h.queue_free()
		huds.erase(rid)
	flag_rows.erase(rid)
	prompts.erase(rid)


func _add_view(slot: int, r: Runner) -> void:
	var c := CameraRig.new()
	c.camera = split.camera(slot)
	c.party = party
	c.slot = slot
	c.pivot_height = 1.1
	c.distance = 6.0
	c.pitch = -0.38
	c.yaw = -PI * 0.5
	c.auto_behind = 1.2
	add_child(c)
	c.follow(r, 6.0, 0.0)
	cams[slot] = c
	_make_hud(slot, split.hud(slot))


## Runners still on the course (for the cloud's ball drops).
func runners_racing() -> Array:
	var out: Array = []
	for r in runners.values():
		if not (r as Runner).done:
			out.append(r)
	return out


func _name_of(rid: int) -> String:
	if rid >= 10:
		return RunnerLook.cpu_look(rid - 10)["name"]
	return party.name_of(rid)


# --- Players --------------------------------------------------------------------------------------

func _on_player_joined(slot: int, _device: int) -> void:
	if net.mode == "client":
		if party.is_local(slot) and not runners.has(slot):
			var r := _make_runner(slot, true)
			r.place(course.checkpoint_spot(0, slot))
	else:
		_sync_runners()
	sfx.play("ui_notify", -6.0)
	_refresh_hud()


func _on_player_left(slot: int) -> void:
	if net.mode == "client" or runners.has(slot):
		_remove_runner(slot)
	if net.mode != "client":
		_sync_runners()
	_refresh_hud()


# --- Host rules -----------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not ready_to_play:
		return
	if net.mode == "client":
		_step_owned(delta)
		return
	_sync_runners()
	var phase := String(net.state_get("phase", "play"))
	for rid in brains:
		var r: Runner = runners.get(rid)
		if r == null:
			continue
		var br: CpuBrain = brains[rid]
		br.think(r, course, delta)
		r.inp_move = br.out_move if phase == "play" and not hazards.wait_for(r.position) else Vector3.ZERO  # (wait for a told surprise)
		if br.out_jump:
			r.inp_jump = true
	_step_owned(delta)
	course.step(delta, runners.values())
	giant.step(delta)
	if phase == "pick":
		picks.tick(delta)
	if phase == "play":
		course_t += delta
		hazards.host_tick(delta)
		_finish_rules()
	elif phase == "cheer":
		phase_t += delta
		if phase_t > 4.0:
			var c := int(net.state_get("course", 0))
			if c + 1 >= Course.COUNT:
				_end_show()
			else:
				_go_course(c + 1)
	elif phase == "results":
		phase_t += delta
		if phase_t > 45.0:
			_start_show()


## Every machine: TV pads drive their own runners; owned runners move here.
func _step_owned(delta: float) -> void:
	var phase := String(net.state_get("phase", "play"))
	var picking := phase == "pick"
	var playing := phase == "play" or picking  # (in a pick: walk under an orb)
	for slot in party.local_slots():
		if not runners.has(slot):
			continue
		var r: Runner = runners[slot]
		var mv := party.stick(slot, "move") if playing else Vector2.ZERO
		var dir := Vector3.ZERO
		if mv.length() > 0.15 and split != null:
			var cam := split.active_camera(slot)
			var f := -cam.global_basis.z
			f.y = 0.0
			f = f.normalized()
			var right := Vector3(-f.z, 0.0, f.x)
			dir = (right * mv.x - f * mv.y).limit_length(1.0)
		r.inp_move = dir
		if playing and party.just_pressed(slot, "accept"):
			r.inp_jump = true
	for rid in runners:
		var r: Runner = runners[rid]
		if not r.owned:
			continue
		r.phys = Deep.phys(gift)
		r.wade = hazards.wade_at(r.position)
		r.step(delta)
		if picking and r.position.x > course.start_x + Deep.FENCE:  # nobody runs on into the course while the orbs are up
			r.position.x = course.start_x + Deep.FENCE
			r.velocity.x = minf(r.velocity.x, 0.0)
		for e in r.events:
			_runner_event(r, e)
		r.events.clear()
		_practice_ring(r)
		_grab_star(r)
	send_t -= delta
	if net.mode == "client" and send_t <= 0.0:
		send_t = 1.0 / 30.0
		for slot in party.local_slots():
			if runners.has(slot):
				var r: Runner = runners[slot]
				net.send_state(r.position, r.rotation.y, 1.0 if r.tumble_t > 0.0 else 0.0, slot)


func _runner_event(r: Runner, e: Array) -> void:
	var p := r.position
	match String(e[0]):
		"jump":
			_local_sound("jump", p, -10.0, randf_range(1.1, 1.3))
			if r.rid < 10:
				jumped[r.rid] = true
				_tell_host(r.rid, "stat", ["jumps"])
		"land":
			_local_sound("land", p, -16.0, 1.4)
		"pad":
			_local_sound("boing", p, -2.0, 1.0)
		"fell":
			_local_sound("boing", p, -2.0, 0.8)
			_tell_host(r.rid, "stat", ["falls"])
		"bonk":
			_local_sound("crowd_oh", p, -10.0, 1.2)
			_local_sound("bounce", p, -4.0, 1.3)
			_tell_host(r.rid, "stat", ["tumbles"])
		"boop":
			_local_sound("pop", p, -6.0, 1.6)
		"pop":  # a BUBBLE took the bonk
			_local_sound("pop", p, -2.0, 1.2)
			if net.mode == "client":
				net.request(r.rid, "pop", [])
			else:
				_pop_shield(r.rid)
		"fake":
			_local_sound("boing", p, 0.0, 0.7)
			_tell_host(r.rid, "stat", ["fakes"])
			var k := int(e[1])
			course.wobble_door(k)
			fake_door_hit.emit(r.rid, k)
			if brains.has(r.rid) and k < course.doors.size():
				(brains[r.rid] as CpuBrain).bonked_door(float(course.doors[k]["x"]), float(course.doors[k]["z"]))


## A runner's sound: played here, and passed on so the other machine hears it too.
func _local_sound(n: String, p: Vector3, db: float, pitch: float) -> void:
	if net.mode == "client":
		sfx.play_at(n, p, db, pitch)
		net.request(party.local_slots()[0] if not party.local_slots().is_empty() else 1, "snd", [n, p, db, pitch])
	else:
		sound_at(n, p, db, pitch)


func _tell_host(rid: int, action: String, args: Array) -> void:
	if net.mode == "client":
		if rid < 10:
			net.request(rid, action, args)
	else:
		_stat(rid, String(args[0]))


## Host: count a runner's stat (awards for people; the course's telemetry for everyone).
func _stat(rid: int, what: String) -> void:
	if rid < 10:
		awards.add(rid, what)
	if run.has(what):
		run[what] = int(run[what]) + 1


## A runner owned here touches a star: the host takes it (and a fan joins the stands).
func _grab_star(r: Runner) -> void:
	if r.done or String(net.state_get("phase", "play")) != "play":
		return
	var k := course.star_hit(r.position, Deep.star_r(gift))
	if k < 0:
		return
	if net.mode == "client":
		if not asked_stars.has(k):
			asked_stars[k] = true
			sfx.play_at("sparkle", course.stars[k], 0.0)
			net.request(r.rid, "star", [k])
	else:
		_take_star(k, r.rid)


## Host: star k is taken by runner rid.
func _take_star(k: int, rid: int) -> void:
	var bits := int(net.state_get("stars", 0))
	if k < 0 or k >= course.stars.size() or bits & (1 << k):
		return
	bits |= 1 << k
	net.state_set("stars", bits)
	course.set_star_bits(bits)
	_refresh_hud()
	var p := course.stars[k]
	sound_at("sparkle", p, 0.0)
	sound_at("coin", p, -4.0, 1.3)
	confetti(p, Course.STAR_COLOR, 30)
	if net.mode == "host":
		net.event("confetti", [p, Course.STAR_COLOR, 30])
	_stat(rid, "grabs")
	save.data.stars = int(save.data.stars) + 1
	var first := int(save.data.stars) == 1
	_add_fans(Story.FAN_STAR)
	if first:
		_story(_coach(String(Story.LINES.star), "star"))


## Host: fans join the stands (saved). New stands and milestones get a story card.
func _add_fans(n: int) -> void:
	var before := int(save.data.fans)
	save.data.fans = before + n  # (the count keeps going; the stands show the first MAX_FANS)
	save.mark_dirty()
	var after := int(save.data.fans)
	net.state_set("fans", after)
	stands.apply(after)
	if before < Story.MAX_FANS:
		sound_at("pop", Stands.seat(mini(after, Story.MAX_FANS) - 1), -4.0, 1.2)
	var ms := Story.new_milestones(before, after)
	if not ms.is_empty():
		var m: Dictionary = ms[-1]
		_story(_coach(String(m.line), String(m.pic)))
	elif Story.stands_for(after) > Story.stands_for(before):
		_story(_coach(String(Story.LINES.seats), "person"))


## TV practice: fly through the glowing ring over the first gap.
func _practice_ring(r: Runner) -> void:
	if course.ring == null or ring_done.has(r.rid):
		return
	if r.position.distance_to(course.ring_pos - Vector3(0.0, 0.55, 0.0)) < 1.0:
		ring_done[r.rid] = true
		_local_sound("ding", course.ring_pos, -2.0, 1.2)
		confetti(course.ring_pos, r.look.get("color", Color.WHITE), 20)


## Host: who reached the flag; stragglers hop in after a while.
func _finish_rules() -> void:
	var done: Dictionary = net.state_get("done", {})
	var changed := false
	var all_in := true
	for rid in runners:
		var r: Runner = runners[rid]
		if done.has(rid):
			continue
		if not r.owned and course_t < 2.0:  # the TV machine hasn't moved them to the new start yet
			all_in = false
			continue
		var late := course_t > HOP_IN_TIME or (first_t >= 0.0 and course_t - first_t > AFTER_FIRST)
		var natural := course.finished(r.position)
		if natural or late:
			if not natural:
				_warp(r, Vector3(course.finish_x + 1.7, course.finish_y + 0.5, 0.0))
			done = done.duplicate()
			done[rid] = done.size()
			changed = true
			if done.size() == 1 and rid < 10:
				awards.add(rid, "firsts")
			if rid < 10 and first_t < 0.0:
				first_t = course_t
			if rid < 10:
				awards.add(rid, "stars")
			finish_log.append([int(net.state_get("course", 0)), int(rid), natural, course_t])
			run[("natural" if natural else "hops")] = int(run.get("natural" if natural else "hops", 0)) + 1
			if natural and not run.has("first_t"):
				run["first_t"] = snappedf(course_t, 0.1)
			_celebrate_finish(int(rid))
		else:
			all_in = false
	if changed:
		net.state_set("done", done)
	# The practice course waits for the giant's first good throw (not too long, though).
	if vr_rig != null and course.target != null and course_t < 25.0:
		all_in = false
	if all_in and not runners.is_empty():
		net.state_set("flags", int(net.state_get("course", 0)) + 1)
		net.state_set("phase", "cheer")
		phase_t = 0.0
		sound_at("applause", Vector3(course.finish_x, 2.0, 0.0), -2.0)
		sound_at("fanfare", Vector3(course.finish_x, 2.0, 0.0), -4.0)
		_course_cleared()
		if vr_rig != null:
			vr_rig.pulse(VrRig.RIGHT, 0.6, 0.2)
			vr_rig.pulse(VrRig.LEFT, 0.6, 0.2)


## Host: everyone is in. A fan for the course, TODAY'S COURSE done, fireworks once unlocked, a RUN line.
func _course_cleared() -> void:
	var d: Dictionary = net.state_get("cdesc", {})
	save.data.courses = int(save.data.courses) + 1
	if String(d.get("k", "")) == "daily":
		var dd: Dictionary = save.data.daily
		dd[Seeded.today()] = true
		while dd.size() > 30:
			var keys := dd.keys()
			keys.sort()
			dd.erase(keys[0])
	_telemetry("clear")
	_add_fans(Story.FAN_COURSE)
	if Story.unlocked(int(save.data.fans)).has("fireworks"):
		for k in 3:
			var p := Vector3(-8.0 + k * 8.0, 9.0, -6.0)
			var col: Color = Stands.STAND_COLS[k]
			confetti(p, col, 40)
			if net.mode == "host":
				net.event("confetti", [p, col, 40])
		sound_at("explosion", Vector3(0.0, 9.0, -6.0), -14.0, 1.6)


## Host: one RUN line per course (or quit mid-course): how the family really plays (balance).
func _telemetry(end: String) -> void:
	if net.mode == "client" or course.desc.is_empty():
		return
	var d: Dictionary = net.state_get("cdesc", {})
	var info := run.duplicate()
	var people := 0
	for rid in runners:
		people += 1 if int(rid) < 10 else 0
	info.merge({"end": end, "mode": net.mode, "vr": vr_rig != null, "flat_host": net.mode == "host" and vr_rig == null,
		"players": people + (1 if vr_rig != null else 0), "runners": runners.size(), "kind": String(d.get("k", "")),
		"name": course.course_name(), "seed": int(d.get("s", 0)), "tier": int(d.get("tier", -1)), "attempt": int(d.get("a", -1)),
		"pieces": course.desc.get("pieces", []), "played_s": snappedf(course_t, 0.1), "stars": course.stars.size(),
		"stars_got": course.stars.size() - course.stars_left(), "fans": int(save.data.fans), "shows": int(save.data.shows),
		"throws": giant.throws if giant != null else 0, "pmode": mode, "gift": gift, "season": season,
		"surprises": hazards.count if hazards != null else 0, "surprise_hits": hazard_hits, "shield_pops": shield_pops,
		"medals": int(save.data.get("medal_total", 0)), "picks": picks.history.size() if picks != null else 0}, true)
	Telemetry.run(GAME_ID, info)


func _exit_tree() -> void:
	if ready_to_play and net != null and net.mode != "client" and String(net.state_get("phase", "")) == "play":
		_telemetry("quit")


func _warp(r: Runner, p: Vector3) -> void:
	r.place(p)
	if not r.owned:
		r.warp_hold.start(p)  # here at once on the host too; the TV machine's old spots are dropped
		net.event("warp", [r.rid, p])
	sound_at("boing", p, -4.0, 1.3)


func _celebrate_finish(rid: int) -> void:
	var r: Runner = runners.get(rid)
	if r == null:
		return
	stands.cheer()
	var col: Color = r.look.get("color", Color.WHITE)
	var p := Vector3(course.finish_x, course.finish_y + 3.4, 0.0)
	confetti(p, col, 36)
	sound_at("cheer", p, -4.0)
	sound_at("party_horn", p, -8.0)
	if net.mode == "host":
		net.event("confetti", [p, col, 36])


## Host: a ball hit a runner.
func bonk_runner(rid: int, v: Vector3, _ball: int) -> void:
	var r: Runner = runners.get(rid)
	if r == null:
		return
	if vr_rig != null:
		awards.add(0, "bonks")
		vr_rig.pulse(VrRig.RIGHT, 0.5, 0.08)
	run["bonks"] = int(run.get("bonks", 0)) + 1
	sound_at("ball_hit", r.position, -2.0, 1.1)
	if r.owned:
		r.bonk(v, 1.0)
	else:
		net.event("knock", [rid, v])


## Host: the giant's finger touched a runner.
func boop_runner(rid: int) -> void:
	var r: Runner = runners.get(rid)
	if r == null:
		return
	if r.owned:
		r.boop()
	else:
		net.event("boop", [rid])
		sound_at("pop", r.position, -6.0, 1.6)


func on_course_touch(what: String, p: Vector3) -> void:
	match what:
		"spin":
			sound_at("whoosh", p, -4.0, 0.9)
		"pad":
			sound_at("boing", p, -4.0, 1.2)
		"door":
			sound_at("door", p, -6.0, 1.3)
		"flag":
			sound_at("swish", p, -6.0)
			confetti(p, Color(1.0, 0.4, 0.5), 16)
			if net.mode == "host":
				net.event("confetti", [p, Color(1.0, 0.4, 0.5), 16])


## Host: the again button (results) can be touched too.
func touch_extra(_hand: int, p: Vector3, now: Dictionary, before: Dictionary) -> void:
	if again_btn != null and again_btn.visible and p.distance_to(again_btn.global_position) < 1.4:
		now["again"] = true
		if not before.has("again"):
			sound_at("ui_select", p, -2.0)
			on_request(0, "again", [])


func on_throw() -> void:
	pass


## Host: a ball landed on the practice target.
func target_hit(p: Vector3) -> void:
	if course.target == null:
		return
	course.target.queue_free()
	course.target = null
	net.state_set("target_hit", int(net.state_get("target_hit", 0)) + 1)
	sound_at("sparkle", p, 0.0)
	sound_at("ding", p, -2.0, 1.4)
	confetti(p, Color(1.0, 0.9, 0.3), 40)
	if net.mode == "host":
		net.event("confetti", [p, Color(1.0, 0.9, 0.3), 40])
		net.event("target", [])
	if vr_rig != null:
		vr_rig.pulse(VrRig.RIGHT, 0.8, 0.12)
		show_headline("YES!")


func _end_show() -> void:
	save.data["crowns"] = int(save.data["crowns"]) + 1
	save.data.shows = int(save.data.shows) + 1
	save.mark_dirty()
	_add_fans(Story.FAN_SHOW)
	_story(_coach(Story.pick(story_rng, "show_end"), "crown"))
	_add_medal()
	var data := awards.results({"title": "WHAT A SHOW!", "style": "victory", "score_stat": "stars",
		"score_format": "%d STARS", "continue": "Again!"})
	net.state_set("results", data)
	net.state_set("phase", "results")
	phase_t = 0.0


func sound_at(n: String, p: Vector3, db: float = 0.0, pitch: float = 1.0) -> void:
	sfx.play_at(n, p, db, pitch)
	if net.mode == "host":
		net.event("sfx", [n, p, db, pitch])


## Every machine: a burst of confetti.
func confetti(p: Vector3, col: Color, amount: int) -> void:
	var cp := CPUParticles3D.new()
	cp.one_shot = true
	cp.amount = amount
	cp.lifetime = 1.4
	cp.explosiveness = 0.95
	cp.direction = Vector3.UP
	cp.spread = 50.0
	cp.initial_velocity_min = 4.0
	cp.initial_velocity_max = 8.0
	cp.gravity = Vector3(0.0, -9.0, 0.0)
	var bm := BoxMesh.new()
	bm.size = Vector3(0.18, 0.18, 0.03)
	bm.material = MeshKit.vertex_material(true)
	cp.mesh = bm
	var g := Gradient.new()
	g.colors = PackedColorArray([col, Color(1.0, 0.9, 0.3), Color(1.0, 0.5, 0.7), Color(0.5, 0.9, 1.0)])
	g.offsets = PackedFloat32Array([0.0, 0.33, 0.66, 1.0])
	cp.color_initial_ramp = g
	add_child(cp)
	cp.position = p
	cp.emitting = true
	get_tree().create_timer(1.8).timeout.connect(cp.queue_free)


## Host / local: a player asked for something (from any machine).
func on_request(slot: int, action: String, args: Array) -> void:
	match action:
		"again":
			if String(net.state_get("phase", "")) == "results":
				_start_show()
		"snd":
			if args.size() >= 4:
				sfx.play_at(String(args[0]), args[1], float(args[2]), float(args[3]))
				# the other TV machines hear it too (the sender already played it)
				net.event_except(net.sender_peer(), "sfx", [String(args[0]), args[1], float(args[2]), float(args[3])])
		"stat":
			if args.size() >= 1 and slot < 10:
				_stat(slot, String(args[0]))
		"star":
			if args.size() >= 1 and String(net.state_get("phase", "")) == "play":
				_take_star(int(args[0]), slot)
		"pop":
			_pop_shield(slot)


## Host: a TV player's runner moved on the TV machine.
func on_remote_state(slot: int, pos: Vector3, yaw: float, pitch: float) -> void:
	if runners.has(slot):
		(runners[slot] as Runner).set_remote(pos, yaw, 1 if pitch > 0.5 else 0)


# --- Every machine: animation, VR extras, HUD ------------------------------------------------------

func _process(delta: float) -> void:
	if not ready_to_play:
		return
	for r in runners.values():
		(r as Runner).animate(delta)
	if net.mode == "client":
		course.animate(delta, runners.values())
	_update_board(delta)
	_headline(delta)
	if gifts_node != null:
		gifts_node.follow(runners, Time.get_ticks_msec() * 0.001)
	if ghost != null:
		_ghost(delta)
	if again_btn != null and again_btn.visible:
		again_btn.scale = Vector3.ONE * (1.0 + sin(Time.get_ticks_msec() * 0.006) * 0.08)
	for slot in prompts:
		var pr: Control = prompts[slot]
		if is_instance_valid(pr):
			pr.visible = not jumped.has(slot) and String(net.state_get("phase", "play")) == "play"
	if join_prompt != null:
		join_prompt.visible = party.local_slots().is_empty()


func _ghost(delta: float) -> void:
	var playing := String(net.state_get("phase", "play")) == "play"
	var first := giant.throws == 0  # a giant who hasn't thrown yet (any course: a new VR player in a later show too)
	var idle := giant.throws > 0 and giant.last_throw_t > 30.0
	var on := playing and giant.held < 0 and (first or idle) and course_t > 1.5
	var to := course.target_pos if course.target != null else Vector3(vr_rig.head_position().x, 0.3, 0.0)
	_ghost_demo(on, giant._home_spot(0), to, delta)


## Practice for the VR giant: SHOWS the move instead of text. The see-through glove dips into the ball
## bucket (from), picks up a ball, swings and throws it in an arc onto the glowing target (to). It loops
## on the first course until the giant throws a ball, and comes back when they haven't for a while.
func _ghost_demo(on: bool, from: Vector3, to: Vector3, delta: float) -> void:
	if not ghost.gate(on, delta):
		return
	var cycle := 3.6
	var t := ghost.play("throw", cycle, delta)
	var wind := from + Vector3(0.0, 3.0, 2.0)  # back towards you
	var rel := from.lerp(to, 0.25) + Vector3(0.0, 4.0, 0.0)
	# Reach down into the bucket, grab, lift and wind back, swing forward...
	var p: Vector3 = GhostHand.track([[0.0, from + Vector3(0.0, 2.5, 0.0)], [0.6, from, 0.0, 0.5], [0.9, from],
		[1.5, wind, 0.0, -2.0], [1.9, rel, 0.0, 2.0]], t).p
	var bp := p
	if t >= 1.9:  # ...let go: the ball flies to the target
		p = rel + Vector3(0.0, 0.3, 0.0) * (t - 1.9)
		var k := clampf((t - 1.9) / 1.0, 0.0, 1.0)
		bp = rel.lerp(to, k) + Vector3(0.0, sin(k * PI) * 2.0, 0.0)
	elif t < 0.75:
		bp = from  # still in the bucket
	ghost.set_alpha(ghost.fade(cycle, 0.3, 0.5))
	ghost.pose(Transform3D(GhostHand.yaw_to(to - from), p + Vector3(0.0, 0.2, 0.0)))
	ghost_ball.visible = t > 0.75 or t < 0.6
	ghost_ball.global_position = bp


## VR: one short headline, far away over the course, facing the giant (turned on Y only).
func show_headline(text: String) -> void:
	if vr_rig == null:
		return
	if headline == null:
		headline = Label3D.new()
		headline.font_size = 96
		headline.outline_size = 26
		headline.modulate = Color(1.0, 0.92, 0.35)
		headline.outline_modulate = Color(0.0, 0.0, 0.0, 0.95)
		headline.double_sided = false
		headline.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(headline)
	headline.text = text
	headline.visible = true
	headline_t = 3.0
	var cam := vr_rig.camera
	var f := vr_rig.head_forward()
	headline.pixel_size = 0.0035 * Giant.S
	headline.global_position = cam.global_position + f * 2.6 * Giant.S + Vector3.UP * 0.2 * Giant.S
	var d := headline.global_position - cam.global_position
	headline.global_basis = Basis(Vector3.UP, atan2(-d.x, -d.z))


func _headline(delta: float) -> void:
	if headline == null or not headline.visible or headline_t < 0.0:
		return
	headline_t -= delta
	if headline_t <= 0.0:
		headline.visible = false


func _make_hud(slot: int, parent: Control) -> void:
	var ui := UiKit.ui_root(parent)
	huds[slot] = ui
	var card := UiKit.panel("card")
	ui.add_child(card)
	card.position = Vector2(24.0, 20.0)
	var row := UiKit.hbox(6)
	card.add_child(row)
	flag_rows[slot] = row
	if slot >= 0:
		var pr := UiKit.panel("pill")
		pr.add_child(UiKit.prompts([["A", "Jump!"]]))
		ui.add_child(pr)
		_bottom(pr)
		prompts[slot] = pr
	else:
		join_prompt = UiKit.panel("pill")
		join_prompt.add_child(UiKit.prompts([["A", "Join"]]))
		ui.add_child(join_prompt)
		_bottom(join_prompt)
	_refresh_hud()


func _bottom(c: Control) -> void:
	UiKit.pin(c, Control.PRESET_CENTER_BOTTOM)
	c.grow_horizontal = Control.GROW_DIRECTION_BOTH
	c.grow_vertical = Control.GROW_DIRECTION_BEGIN
	c.offset_top = -60.0
	c.offset_bottom = -60.0


## Top-left on every view: the four course flags (gold = done), then this course's stars (gold =
## grabbed). No numbers.
func _refresh_hud() -> void:
	var done := int(net.state_get("flags", 0))
	for slot in flag_rows:
		var row: HBoxContainer = flag_rows[slot]
		if not is_instance_valid(row):
			continue
		for c in row.get_children():
			c.queue_free()
		for k in Course.COUNT:
			row.add_child(UiKit.icon("flag", "gold" if k < done else "dim", 28.0))
		if course != null and not course.stars.is_empty():
			var gap := Control.new()
			gap.custom_minimum_size = Vector2(14.0, 0.0)
			row.add_child(gap)
			for k in course.stars.size():
				row.add_child(UiKit.icon("star", "gold" if course.star_bits & (1 << k) else "dim", 28.0))


## A story beat: Coach Jelly (or a picture) and a few words, on every machine.
func _story(beat: Dictionary) -> void:
	if net.mode == "host":
		net.event("story", [beat.get("who", ""), beat.get("line", ""), beat.get("pic", ""), (beat.get("color", Story.COACH_COLOR) as Color).to_html()])
	show_story(beat)


func show_story(beat: Dictionary) -> void:
	if not huds.is_empty():
		StoryCard.show(_all_huds(), beat)
	if vr_rig != null:
		var vb := beat.duplicate()
		vb["vr_height"] = VR_CARD_UP  # above the toy course: a step or a high floor right in front would hide it at eye level
		vr_story = StoryCard.show_vr(self, vr_rig.camera, vb)


func _coach(line: String, pic: String = "coach") -> Dictionary:
	return {"who": "COACH JELLY", "line": line, "pic": pic, "color": Story.COACH_COLOR, "duration": 3.5}


func _all_huds() -> Array:
	var out: Array = []
	for k in huds:
		if is_instance_valid(huds[k]):
			out.append(huds[k])
	return out


# --- Store, results, pause ----------------------------------------------------------------------

func _on_state_changed(key: String, value: Variant) -> void:
	_on_deep_state(key, value)
	match key:
		"cdesc":
			if net.mode == "client" and value is Dictionary and var_to_str(value) != built_key:
				_build_course(value)
		"stars":
			course.set_star_bits(int(value))
			_refresh_hud()
		"fans":
			stands.apply(int(value))
		"flags":
			_refresh_hud()
		"done":
			var d: Dictionary = value if value is Dictionary else {}
			if net.mode == "client" and d.size() > 0:
				stands.cheer()
			for rid in runners:
				var r: Runner = runners[rid]
				var was := r.done
				r.done = d.has(rid)
				if r.done and not was and r.owned:
					r.inp_move = Vector3.ZERO
		"phase":
			if String(value) == "results":
				_show_results(net.state_get("results", {}))
			else:
				_hide_results()
			if String(value) == "cheer":
				music.play_mood("victory")
				if vr_rig != null:
					show_headline("HOORAY!")


func _show_results(data: Dictionary) -> void:
	_hide_results()
	music.play_mood("victory")
	for r in runners.values():
		var rn: Runner = r
		confetti(rn.position + Vector3(0, 2, 0), rn.look.get("color", Color.WHITE), 20)
	if split != null:
		var screen := Awards.results_screen(huds[-1], data, {"party": party, "min_time": 5.0})
		screen.continued.connect(func() -> void:
			var seats := party.local_slots()
			net.request(seats[0] if not seats.is_empty() else 0, "again"))
		results_ui = screen
	if vr_rig != null:
		show_headline("WHAT A SHOW!")
		headline_t = 6.0
		if again_btn == null:
			again_btn = Node3D.new()
			var b := MeshKit.Builder.new()
			b.cylinder(1.0, 1.1, 0.5, MeshKit.at(Vector3(0, 0.25, 0)), Color(0.3, 0.9, 0.4), 20, true)
			b.cylinder(1.3, 1.3, 0.25, MeshKit.at(Vector3(0, 0.0, 0)), Color(0.98, 0.97, 0.94), 20)
			again_btn.add_child(MeshKit.instance(b.build()))
			add_child(again_btn)
		again_btn.visible = true
		var hp := vr_rig.head_position()
		again_btn.global_position = Vector3(hp.x - 2.5, Giant.TABLE_Y, 4.2)


func _hide_results() -> void:
	if results_ui != null and is_instance_valid(results_ui):
		results_ui.queue_free()
	results_ui = null
	if again_btn != null:
		again_btn.visible = false


func results_showing() -> bool:
	return String(net.state_get("phase", "")) == "results"


func on_pause_changed(paused: bool, _by_slot: int) -> void:
	if vr_rig != null:
		if paused:
			show_headline("PAUSED")
			headline_t = -1.0
		elif headline != null:
			headline.visible = false
	if split != null:
		if tv_banner == null:
			var ui := UiKit.ui_root(self, 6)
			ui.process_mode = Node.PROCESS_MODE_ALWAYS
			tv_banner = UiKit.panel("accent")
			ui.add_child(tv_banner)
			tv_banner.add_child(UiKit.title("PAUSED"))
			UiKit.pin(tv_banner, Control.PRESET_CENTER)
			tv_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
			tv_banner.grow_vertical = Control.GROW_DIRECTION_BOTH
		tv_banner.visible = paused
		if paused:
			UiKit.pop_in(tv_banner)


# --- Second pass: modes, Coach Jelly's gifts, surprises, seasons, the medal hall (deep.gd) -------------------------

## Every machine: the second pass's nodes.
func _setup_deep() -> void:
	picks = PicksScript.new()
	picks.main = self
	add_child(picks)
	net.sticky_event("orbs")  # a machine joining mid-pick sees the orbs (picks.gd)
	hazards = HazardsScript.new()
	hazards.main = self
	add_child(hazards)
	gifts_node = GiftsScript.new()
	gifts_node.main = self
	add_child(gifts_node)
	season_node = SeasonScript.new()
	add_child(season_node)
	hall = HallScript.new()
	hall.name = "MedalHall"
	add_child(hall)


## Host, once per session: the season, the family's last mode, the medal hall, for every machine.
func _begin_deep() -> void:
	session_seed = Seeded.fresh_seed()
	season = SeasonKit.override("obstacle_rush", Seeded.season(), Deep.SEASONS)
	mode = Deep.mode_of(String(save.data.mode) if String(save.data.mode) != "" else "brave")
	if net.forced_mode("OR_MODE") != "":  # (What's New "try" / bots: straight in)
		mode = Deep.mode_of(net.forced_mode("OR_MODE"))
		mode_picked = true
	if OS.has_environment("OR_GIFT") and not Deep.gift(OS.get_environment("OR_GIFT")).is_empty():
		gift = OS.get_environment("OR_GIFT")  # (What's New "try": the first course with that gift)
		gift_for = "try"
		mode_picked = true
	bot_tricks = OS.has_environment("OR_TRICKS_NOW")
	_send_deep()
	_send_medals()
	var sd := Deep.season_data(season)
	_story(_coach(String(sd.line), String(sd.pic)))


## Host: the mode, the gift and the season for every machine.
func _send_deep() -> void:
	net.state_set("deep", [mode, gift, season])
	net.state_set("mode", mode)  # (the shared "host's difficulty" key: tests/bot_kit.gd check_host_mode)


## Host: the medal hall for every machine.
func _send_medals() -> void:
	net.state_set("medals", [int(save.data.medal_total), (save.data.medals as Array).duplicate()])


func _gift_key(i: int) -> String:
	return "%d/%d" % [show_no, i]


## Host: the pick course i waits for ("" none): the mode once a session before the first seeded course, a gift before
## every later course of a show. Never on the lessons.
func _pick_due(i: int) -> String:
	if gift_for == "try":
		gift_for = _gift_key(i)
	if show_no <= 0:
		return ""
	if not mode_picked:
		return "mode"
	if i >= 1 and gift_for != _gift_key(i):
		return "gift"
	return ""


## Host, when course i is built (and again once its gift is picked): its gift, bubbles and surprises.
func _deep_course(i: int) -> void:
	_send_deep()
	hazard_hits = 0
	shield_pops = 0
	shields.clear()
	if gift == "bubble":
		for rid in runners:
			shields[int(rid)] = true
	net.state_set("shields", shields.keys())
	var spec := {"mode": mode, "season": season, "course": i, "first": bot_tricks}
	var list := Deep.hazards(course.desc, spec)
	hazards.host_begin(list)
	if gift != "":
		var gd := Deep.gift(gift)
		_story(_coach(String(gd.line), String(gd.pic)))
	print("Obstacle Rush course %d: %s mode, %s, gift %s, surprises %s" % [i, mode, season, gift if gift != "" else "none",
		str(list.map(func(e: Dictionary) -> String: return "%s@%.1f" % [e.kind, float(e.x)]))])


## Nobody here could take a pick (no runner who is a person, no VR giant): the middle comes sooner.
func pick_nobody() -> bool:
	return vr_rig == null and _people() == 0


## Runners who are people (not the CPU runners).
func _people() -> int:
	var n := 0
	for rid in runners:
		if int(rid) < 10:
			n += 1
	return n


## Host: put up the pick orbs (the course waits for them; runners can walk about behind the start).
func _start_pick(stage: String) -> void:
	var entries: Array = []
	var opts: Array = []
	if stage == "mode":
		opts = PickOrbs.mode_ids(mode)
		for id in opts:
			var md := PickOrbs.mode(String(id))
			entries.append({"id": id, "name": md.name, "pic": md.pic, "color": md.color})
		_story(_coach("Easy or tricky?"))
	else:
		opts = Deep.gift_choices(int(save.data.medal_total), String(save.data.last_gift),
			Seeded.derive(session_seed, "gift " + _gift_key(pending_course)))
		for id in opts:
			var gd := Deep.gift(String(id))
			entries.append({"id": id, "name": gd.name, "pic": gd.pic, "color": gd.color})
		_story(_coach("A gift for you!", "gift"))
	net.state_set("phase", "pick")
	sound_at("chime", Vector3(course.start_x, 2.0, 0.0), -6.0, 1.3)
	picks.begin(stage, entries, opts, vr_rig != null and _people() == 0, _on_picked)


## Host: the team picked (or the middle one was taken for them): on with the course.
func _on_picked(stage: String, opt: Variant, _slot: int) -> void:
	if stage == "mode":
		mode = Deep.mode_of(String(opt))
		mode_picked = true
		save.data.mode = mode
		save.mark_dirty()
		_story({"who": "COACH JELLY", "line": String(PickOrbs.MODE_LINES.get(mode, "Let's go!")), "pic": String(PickOrbs.mode(mode).pic),
			"color": PickOrbs.mode_color(mode), "duration": 3.0})
		_send_deep()
		print("Picked mode: %s" % mode)
		_go_course(pending_course)  # built again in the picked mode (a gift may come next)
		return
	gift = String(opt)
	gift_for = _gift_key(pending_course)
	save.data.last_gift = gift
	save.data.gifts = int(save.data.gifts) + 1
	save.mark_dirty()
	print("Picked gift: %s" % gift)
	_deep_course(pending_course)
	net.state_set("phase", "play")
	sound_at("whistle", Vector3(course.start_x, 2.0, -course.half_w), -6.0)


## Host: a surprise's tell started (hazards.gd).
func hazard_told(e: Dictionary) -> void:
	save.data.surprises = int(save.data.surprises) + 1
	print("Surprise: %s at x %.1f (w %.2f) after %.1f s" % [e.kind, float(e.x), float(e.w), course_t])


## Host: a surprise caught runner rid (hazards.gd): the machine that runs it bumps it.
func hazard_hit(rid: int, e: Dictionary) -> void:
	var r: Runner = runners.get(rid)
	if r == null:
		return
	hazard_hits += 1
	if r.owned:
		_apply_hazard(r, e)
	else:
		net.event("hz_hit", [rid, Deep.pack(e)])


## The machine running runner r: GENTLE a little hop; BRAVE / HARD a comical tumble back (a BUBBLE pops instead).
func _apply_hazard(r: Runner, e: Dictionary) -> void:
	var hit := float(Deep.mode_data(mode).hit) * (0.6 if String(e.get("kind", "")) == "water" else 1.0)
	_local_sound("splash" if String(e.get("kind", "")) == "water" else "boing", r.position, -4.0, 1.1)
	if hit <= 0.0:
		r.boop()
	else:
		r.bonk(Vector3.LEFT, hit)


## Host: runner rid's BUBBLE took a bonk.
func _pop_shield(rid: int) -> void:
	if not shields.has(rid):
		return
	shields.erase(rid)
	shield_pops += 1
	net.state_set("shields", shields.keys())


## Host, at a show's end: a medal in the hall (its mode's colour); gifts open and gold cups come as it fills.
func _add_medal() -> void:
	var list: Array = save.data.medals
	list.append(mode)
	while list.size() > Deep.HALL_SHOWN:
		list.remove_at(0)
	save.data.medals = list
	var total := int(save.data.medal_total) + 1
	save.data.medal_total = total
	save.mark_dirty()
	_send_medals()
	_story(_coach("A new medal!", "medal"))
	for g in Deep.GIFTS:
		if int(g.unlock) == total:
			_story(_coach("A new gift!", String(g.pic)))
	if total % Deep.TROPHY_EVERY == 0 and Deep.trophies(total) > Deep.trophies(total - 1):
		_story(_coach("A gold cup!", "trophy"))


## Every machine, when the pick orbs pop up (picks.gd show_row): a clear banner over the course's.
func pick_banner() -> void:
	if split != null:
		HudKit.banner(_all_huds(), "PICK ONE!", "", {"duration": 2.4, "color": Color(1.0, 0.85, 0.3)})
	show_headline("PICK ONE!")


## Every machine: the second pass's replicated state.
func _on_deep_state(key: String, value: Variant) -> void:
	match key:
		"deep":
			var dv: Array = value if value is Array else []
			if dv.size() >= 3:
				mode = String(dv[0])
				gift = String(dv[1])
				season = String(dv[2])
				if hazards != null:
					hazards.mode = mode
				if season_node != null and season != "":
					season_node.set_season(season)
				if gifts_node != null:
					gifts_node.set_gift(gift)
		"hz":
			var hz := Deep.unpack(value if value is Array else [])
			if hazards != null and course != null:
				hazards.show_now(hz, course.half_w)
			if not hz.is_empty():
				var nm := String(Deep.KIND_NAMES.get(String(hz.kind), "LOOK OUT!"))
				if split != null:
					HudKit.banner(_all_huds(), nm, "", {"duration": 2.0, "color": HazardsScript.color_of(String(hz.kind))})
				show_headline(nm)
		"shields":
			var ids: Array = value if value is Array else []
			if gifts_node != null:
				gifts_node.set_shields(ids)
			for rid in runners:
				var r: Runner = runners[rid]
				if r.owned:
					r.shield = ids.has(int(rid))
		"medals":
			var mv: Array = value if value is Array else []
			if hall != null and mv.size() >= 2:
				hall.set_medals(int(mv[0]), mv[1])


# --- Networking -----------------------------------------------------------------------------------

func make_snapshot() -> Array:
	var ids := PackedInt32Array()
	var pos := PackedVector3Array()
	var yaw := PackedFloat32Array()
	var st := PackedInt32Array()
	for rid in runners:
		var r: Runner = runners[rid]
		ids.append(int(rid))
		pos.append(r.position)
		yaw.append(r.rotation.y)
		st.append(1 if r.tumble_t > 0.0 else 0)
	var pose := vr_rig.pack_pose() if vr_rig != null else PackedFloat32Array()
	return [pose, ids, pos, yaw, st, giant.pack(), course.pack()]


func apply_snapshot(s: Array) -> void:
	if not ready_to_play or s.size() < 7:
		return
	var dt := get_process_delta_time()
	giant.apply_pose(s[0], 1.0)
	if split != null and (s[0] as PackedFloat32Array).is_empty():
		split.clear_bubble()  # a flat host: no VR player to show in the bubble
	var ids: PackedInt32Array = s[1]
	var pos: PackedVector3Array = s[2]
	var yaw: PackedFloat32Array = s[3]
	var st: PackedInt32Array = s[4]
	var seen := {}
	for i in ids.size():
		var rid := ids[i]
		seen[rid] = true
		if party.is_local(rid):
			continue
		if not runners.has(rid):
			var r := _make_runner(rid, false)
			r.position = pos[i]
			r.done = (net.state_get("done", {}) as Dictionary).has(rid)
		(runners[rid] as Runner).set_remote(pos[i], yaw[i], st[i])
	for rid in runners.keys():
		if not seen.has(rid) and not party.is_local(int(rid)):
			_remove_runner(int(rid))
	giant.unpack(s[5], dt)
	course.unpack(s[6], dt, runners.values())


func apply_event(kind: String, args: Array) -> void:
	match kind:
		"sfx":
			sfx.play_at(String(args[0]), args[1], float(args[2]), float(args[3]))
		"confetti":
			confetti(args[0], args[1], int(args[2]))
		"knock":
			var r: Runner = runners.get(int(args[0]))
			if r != null and r.owned:
				r.bonk(args[1], 1.0)
		"boop":
			var r2: Runner = runners.get(int(args[0]))
			if r2 != null and r2.owned:
				r2.boop()
		"warp":
			var r3: Runner = runners.get(int(args[0]))
			if r3 != null and r3.owned:
				r3.place(args[1])
		"target":
			if course.target != null:
				course.target.queue_free()
				course.target = null
		"orbs":
			if picks != null:
				picks.show_row(String(args[0]), args[1], args[2], bool(args[3]) if args.size() > 3 else false)
		"take":
			if picks != null:
				picks.take_fx(int(args[0]), int(args[1]))
		"hz_hit":
			var r4: Runner = runners.get(int(args[0]))
			if r4 != null and r4.owned:
				_apply_hazard(r4, Deep.unpack(args[1]))
		"story":
			if args.size() >= 4:
				show_story({"who": String(args[0]), "line": String(args[1]), "pic": String(args[2]),
					"color": Color.from_string(String(args[3]), Story.COACH_COLOR), "duration": 3.5})
