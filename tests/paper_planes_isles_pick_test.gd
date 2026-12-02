extends Node
## PAPER PLANES: WIND ISLES picked from the game's OWN mode pick (not the What's New "try"), the ways a kid does it
## (2026-12-02: steering a plane into the NEW! ball was hard; even the offscreen bot missed it twice). Three fresh games
## in a row, the family's first visit each time (isles_tried false: the ball wears NEW! + PRESS Y):
##   y      a TV plane far away, flying AWAY from the row: its player presses Y once and lets go: it flies itself in;
##   steer  a TV plane pointed roughly at the ball (a straight line would pass it by more than the catch radius) after a
##          little stick nudge, then let go: main.gd _pick_aim helps it in;
##   vr     a fake VR player (BOT_VR) throws a plane at it; the WIND ISLES ball, its NEW! and name are in view
##          (VrViewCheck.pick_hidden, within 50 degrees of the head looking at the row's middle), no PRESS Y in VR.
## Each must start WIND ISLES taken by that player (picks.history ["mode", "isles", slot]), never the middle by timeout.
##   godot-test --headless --path . --fixed-fps 60 res://tests/paper_planes_isles_pick_test.tscn
## Prints PAPER PLANES ISLES PICK: PASS / FAIL.

const BotKit := preload("res://tests/bot_kit.gd")
const VrViewCheck := preload("res://core/vr_view_check.gd")
const NewBadge := preload("res://core/new_badge.gd")
const Deep := preload("res://games/paper_planes/deep.gd")

const CASES: Array[String] = ["y", "steer", "vr"]
const CASE_FRAMES := 60 * 40  # a case's limit (the NEW! mode pick waits 2 x pick_time before the middle one)

var kit: BotKit
var main: Node
var fails := 0
var case_i := -1
var step := ""
var frames := 0
var slot := -1
var pad := -1
var throw_t := 0.0
var report: Array[String] = []


func _expect(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("PAPER PLANES ISLES PICK: FAIL [%s] %s" % [_case(), what])


func _case() -> String:
	return CASES[case_i] if case_i >= 0 and case_i < CASES.size() else "-"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Engine.set_meta("save_test_mode", true)  # never the family's saves
	OS.set_environment("DUO_SOLO", "1")
	if not OS.has_environment("DUO_PORT"):
		OS.set_environment("DUO_PORT", str(20000 + randi() % 10000))
	kit = BotKit.new()
	add_child(kit)
	_next_case()


func _next_case() -> void:
	if main != null:
		if pad >= 0:  # (the roster outlives the game: the next case starts with nobody)
			var ps: int = main.party.owner_of(pad)
			if ps >= 0:
				main.party.leave(ps)
			main.party.remove_virtual_pad(pad)
			pad = -1
		main.queue_free()
		main = null
	case_i += 1
	frames = 0
	slot = -1
	throw_t = 0.0
	if case_i >= CASES.size():
		step = "done"
		return
	if _case() == "vr":
		OS.set_environment("BOT_VR", "1")
	else:
		OS.unset_environment("BOT_VR")
	step = "start"


func _physics_process(delta: float) -> void:
	frames += 1
	match step:
		"start":
			if frames < 3:  # (the last case's game is gone first)
				return
			main = load("res://games/paper_planes/main.tscn").instantiate()
			main.set("pick_time", 12.0)
			add_child(main)
			kit.main = main
			# The family's first visit: NEW! on the WIND ISLES ball (the last case's visit saved isles_tried: a pick
			# already up is put up again without it).
			main.save.data["isles_tried"] = false
			main.save.data["isles_notes"] = 0
			if main.picks != null and main.picks.showing():
				main.call("_start_pick")
			if _case() != "vr":
				pad = kit.join_bot(main.party)
			step = "wait_pick"
			frames = 0
		"wait_pick":
			if _case() != "vr" and slot < 0:
				var ls: Array = main.party.local_slots()
				if not ls.is_empty() and main.flyers.has(int(ls[0])):
					slot = int(ls[0])
			if main.picks != null and main.picks.showing() and main.picks.stage == "mode" and main.picks.can_take() \
					and (slot >= 0 or _case() == "vr"):
				_begin_case()
				step = "act"
				frames = 0
			elif frames > CASE_FRAMES:
				_expect(false, "the mode pick with WIND ISLES never came up")
				_next_case()
		"act":
			_act(delta)
			if String(main.net.state_get("phase", "")) == "isles":
				_finish_case()
			elif frames > CASE_FRAMES or not main.picks.showing():
				_expect(false, "WIND ISLES wasn't taken (phase %s, picks %s)" % [String(main.net.state_get("phase", "")), str(main.picks.history)])
				_next_case()
		"done":
			if frames < 20:  # (the last game's sounds finish going first: one still playing at quit leaks)
				return
			print("PAPER PLANES ISLES PICK: %s (%s)" % ["PASS" if fails == 0 else "FAIL", ", ".join(report)])
			get_tree().quit(1 if fails > 0 else 0)
			step = "quit"


func _isles_index() -> int:
	return (main.picks.options as Array).find("isles")


func _begin_case() -> void:
	var ii := _isles_index()
	_expect(ii >= 0, "WIND ISLES is on the mode pick (%s)" % str(main.picks.options))
	_expect(main.picks.orbs.new_index() == ii, "the WIND ISLES ball is the NEW! one")
	var orb: Node3D = main.picks.orbs.orbs[ii] if ii >= 0 else null
	var badge: Node3D = orb.get_node_or_null(NewBadge.NAME_3D) if orb != null else null
	_expect(badge != null, "NEW! over the WIND ISLES ball")
	var line: Label3D = badge.get_node_or_null("Line") if badge != null else null
	if _case() == "vr":
		_expect(line == null, "no PRESS Y in VR (a VR player throws)")
		_vr_view_checks(ii)
		return
	_expect(line != null and line.text == main.picks.NEW_PRESS, "PRESS Y under its NEW! on the TV")
	var f = main.flyers[slot]
	var c: Vector3 = main.picks.orb_position(ii)
	if _case() == "y":  # far off and flying away from the row: only Y brings it back
		f.node.position = Vector3(-8.0, 3.0, -16.0)
		f.yaw = 0.0  # heading -Z, away from the row
		f.pitch = 0.0
		kit.slot_stick(main.party, slot, "left", Vector2.ZERO)
		kit.slot_press(main.party, slot, "y")
	else:  # pointed roughly at it, ~13 m out: flying straight would pass it by
		var s := c + Vector3(4.5, 0.4, -12.5)  # (outside the row: the straight line passes no other ball either)
		f.node.position = s
		f.yaw = PI  # heading +Z
		f.pitch = 0.0
		var miss := (c - s).slide(Vector3(0, 0, 1)).length()
		_expect(miss > Deep.catch_r() + 0.5, "the straight line misses the ball (%.1f m off, catch %.1f m): the help is what takes it" % [miss, Deep.catch_r()])
		kit.slot_stick(main.party, slot, "left", Vector2(-0.6, 0.0))  # a little nudge AWAY, then let go (_act)


func _act(delta: float) -> void:
	match _case():
		"y":
			if frames == 30:
				_expect(main.flyers[slot].homing == _isles_index(), "Y set the plane flying into the NEW! ball")
		"steer":
			if frames == 9:
				kit.slot_stick(main.party, slot, "left", Vector2.ZERO)
		"vr":
			_drive_vr(delta)


## The fake VR player: every 2 s pull the trigger (a plane in the hand), wind up, flick it at the WIND ISLES ball.
func _drive_vr(delta: float) -> void:
	var rig = main.vr_rig
	if rig == null:
		return
	kit.vr_head_home(rig)
	var target: Vector3 = main.picks.orb_position(_isles_index())
	if target == Vector3.INF:
		return
	kit.vr_look_at(rig, target)
	throw_t += delta
	var rh: Node3D = rig.hand_r
	if throw_t < 0.05:
		rh.position = Vector3(0.2, 1.3, -0.3)
		rh.basis = Basis()
		kit.vr_trigger(rig, 1.0)
	elif throw_t < 0.5:
		rh.position = rh.position.move_toward(Vector3(0.3, 1.5, 0.2), 2.5 * delta)
	elif throw_t < 0.68:
		var dir: Vector3 = ((rig as Node3D).global_basis.inverse() * (target - rh.global_position)).normalized()
		rh.position += dir * 6.0 * delta
	elif throw_t < 0.75:
		kit.vr_trigger(rig, 0.0)
	elif throw_t > 2.0:
		throw_t = 0.0


## What a Steam Frame player sees of the row: looking at its middle, the WIND ISLES ball (picture, NEW!, name) in view
## and nothing in front of it.
func _vr_view_checks(ii: int) -> void:
	var rig = main.vr_rig
	_expect(rig != null, "a fake VR player (BOT_VR)")
	if rig == null:
		return
	kit.vr_head_home(rig)
	var n: int = (main.picks.orbs.orbs as Array).size()
	var mid := Vector3.ZERO
	for i in n:
		mid += main.picks.orb_position(i)
	kit.vr_look_at(rig, mid / maxf(1.0, n))
	var cam: Camera3D = rig.camera
	var orb: Node3D = main.picks.orbs.orbs[ii]
	var to := orb.global_position - cam.global_position
	var ang := rad_to_deg((-cam.global_basis.z).angle_to(to))
	_expect(ang < 50.0, "the WIND ISLES ball is in view looking at the row (%.0f degrees off)" % ang)
	var hid := VrViewCheck.pick_hidden(cam, orb)
	_expect(hid.is_empty(), "nothing hides the WIND ISLES ball in VR: %s" % str(hid))
	report.append("vr view %.0f deg" % ang)


func _finish_case() -> void:
	var h: Array = main.picks.history
	var last: Array = h[h.size() - 1] if not h.is_empty() else []
	var want := 0 if _case() == "vr" else slot
	_expect(last.size() >= 3 and String(last[0]) == "mode" and String(last[1]) == "isles" and int(last[2]) == want,
		"WIND ISLES taken by P%d (history %s)" % [want, str(h)])
	report.append("%s %.1f s" % [_case(), frames / 60.0])
	print("PAPER PLANES ISLES PICK: %s took WIND ISLES in %.1f s" % [_case(), frames / 60.0])
	_next_case()
