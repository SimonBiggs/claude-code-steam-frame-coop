extends Node
## LAN update test driver (run by tools/lan-update-test as a joining machine's main scene): it stays alive at the
## root, opens the real arcade, and when the updater has downloaded + verified an update it starts a "game" at once.
## The update must NOT be applied during the game, only after returning to the arcade menu.
## Own runner: tools/lan-update-test.py (brepl dev.bots.all skips it; alone or under multibot it FAILs on purpose).
## LAN_BOT_LEAVE=fetching / serving (tools/lan-update-test "j"): instead, this machine LEAVES the lobby in the middle of
## a transfer (closes its connection, the way a machine leaving for a game does) once it is fetching file data /
## serving one; the other machines' logs are checked by the runner.

const ARCADE := "res://arcade.tscn"
var t := 0.0
var phase := "wait"
var before := ""
var leave := OS.get_environment("LAN_BOT_LEAVE")
var left_at := -1.0


func _ready() -> void:
	if not has_meta("driver"):
		var d: Node = (get_script() as GDScript).new()
		d.set_meta("driver", true)
		d.name = "LanUpdateBot"
		get_tree().root.add_child.call_deferred(d)
		get_tree().change_scene_to_file.call_deferred(ARCADE)
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	before = FileAccess.get_file_as_string("res://.update/manifest.json")


func _process(delta: float) -> void:
	if not has_meta("driver"):
		return
	t += delta
	if t > 120.0:
		print("BOT RESULT: FAIL (timed out in phase %s)" % phase)
		preload("res://tests/bot_end.gd").quit_quietly(get_tree(), 1)
		return
	var u := get_node_or_null("/root/LanUpdate")
	if u == null:
		return
	if leave != "":
		_leave_mode(u)
		return
	match phase:
		"wait":
			if not (u.get("waiting") as Dictionary).is_empty():
				print("BOT: update verified, starting a game before the menu can apply it")
				var game := Node3D.new()
				game.name = "Main"
				var ps := PackedScene.new()
				ps.pack(game)
				game.free()
				get_tree().change_scene_to_packed(ps)
				phase = "game"
				t = 100.0 - 6.0  # 6 s in the game
		"game":
			if t >= 100.0:
				var now := FileAccess.get_file_as_string("res://.update/manifest.json")
				if now != before:
					print("BOT ASSERT FAILED: the update was applied during a game")
				elif (u.get("waiting") as Dictionary).is_empty():
					print("BOT ASSERT FAILED: the verified update was dropped during the game")
				else:
					print("BOT: still the old version after 6 s in a game (deferred)")
				u.applied.connect(func(v: String) -> void:
					print("BOT: applied %s after returning to the arcade" % v)
					print("BOT RESULT: PASS")
					preload("res://tests/bot_end.gd").quit_quietly(get_tree(), 0))
				get_tree().change_scene_to_file(ARCADE)
				phase = "back"
				t = 60.0


func _leave_mode(u: Node) -> void:
	if left_at == INF:
		return
	if left_at < 0.0:
		var job: Dictionary = u.get("job")
		var mid := not job.is_empty() and str(job.get("stage", "")) == "files" and int(job.get("off", 0)) > 0 if leave == "fetching" \
			else not (u.get("serving") as Dictionary).is_empty() and not (u.get("queue") as Array).is_empty()
		if mid:
			print("BOT: leaving the lobby in the middle of the transfer (%s)" % leave)
			multiplayer.multiplayer_peer.close()
			left_at = t
		return
	# (the arcade rejoins the lobby by itself a moment later and may start fetching again: only the cancel counts)
	if (u.get("job") as Dictionary).is_empty():
		print("BOT: the fetch was cancelled %.2f s after leaving" % (t - left_at))
		print("BOT RESULT: PASS")
		left_at = INF
		preload("res://tests/bot_end.gd").quit_quietly(get_tree(), 0)
	elif t - left_at > 3.0:
		print("BOT ASSERT FAILED: still fetching 3 s after leaving the lobby")
		print("BOT RESULT: FAIL")
		left_at = INF
		preload("res://tests/bot_end.gd").quit_quietly(get_tree(), 1)
