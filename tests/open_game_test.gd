extends SceneTree
## OPEN GAME: tools/open_game.gd (the live switch behind tools/arcade-open, used when the family asks by voice for a
## game) says OK only once the asked-for game really runs, and names what went wrong otherwise. 2026-11-19 19:36 the
## old helper printed "started rhythm_band" while PAINT AND GUESS opened (the headset player pressed start in the menu
## during the helper's wait), so the kids had to ask again. Checks:
##  - an unknown id fails at once and lists the ids;
##  - from the arcade menu: OK once the game's scene runs;
##  - from inside a game: back to the arcade, then OK;
##  - a menu pick at the same moment (the 11-19 race): FAIL naming the game that really started, never OK.
##   godot-test --headless --path . -s res://tests/open_game_test.gd     Prints OPEN GAME TEST: PASS / FAIL.

const OpenGame := preload("res://tools/open_game.gd")
const GdevMain := preload("res://core/dev/gdev_main.gd")
const TIMEOUT := 60.0  # game seconds per step

var fails := 0
var step := "boot"
var t := 0.0
var raced := false


func _expect(ok: bool, what: String) -> void:
	# Expected FAIL verdicts are quoted as "fail": test runners read a bare FAIL anywhere as this test failing.
	print("OPEN GAME TEST: %s %s" % ["ok  " if ok else "FAIL", what.replace("OPEN GAME: FAIL", "OPEN GAME: fail")])
	if not ok:
		fails += 1


func _initialize() -> void:
	Engine.set_meta("save_test_mode", true)  # never the family's saves
	OS.set_environment("OPEN_GAME_QUIET", "1")  # verdicts are checked below, quoted without a bare FAIL (see _expect)
	OS.set_environment("DUO_SOLO", "1")
	if not OS.has_environment("DUO_PORT"):
		OS.set_environment("DUO_PORT", str(20000 + randi() % 10000))
	change_scene_to_file.call_deferred("res://arcade.tscn")


func _arcade_ready() -> bool:
	var s := current_scene
	return s != null and s.has_method("_start_everywhere") and s.is_node_ready()


func _index(id: String) -> int:
	var games: Array = current_scene.GAMES
	for i in games.size():
		if str(games[i].id) == id:
			return i
	return -1


func _next(name: String) -> void:
	step = name
	t = 0.0


func _process(delta: float) -> bool:
	t += delta
	if t > TIMEOUT and step != "done":
		_expect(false, "step '%s' timed out (last verdict: '%s', scene %s)" % [step, OpenGame.last,
			current_scene.scene_file_path if current_scene else "none"])
		_finish()
		return false
	match step:
		"boot":
			if _arcade_ready() and t > 1.0:
				# The real path: gdev's `run PATH` compiles the tool and its run() reads the id file arcade-open writes.
				var idf := OS.get_user_data_dir() + "/open_game_id_test"
				var f := FileAccess.open(idf, FileAccess.WRITE)
				f.store_string("no_such_game\n")
				f.close()
				OS.set_environment("OPEN_GAME_ID_FILE", idf)
				var via := GdevMain.run_file("res://tools/open_game.gd", self)
				_expect(via.begins_with("run result: OPEN GAME: FAIL no arcade game called 'no_such_game'"), "via gdev run + id file: " + via.left(90))
				var r := OpenGame.open(self, "no_such_game")
				_expect(r.begins_with("OPEN GAME: FAIL no arcade game called 'no_such_game'") and r.contains("marble_maze"),
					"an unknown id fails at once with the list of ids: " + r)
				OpenGame.open(self, "marble_maze")
				_next("menu")
		"menu":
			if OpenGame.last != "":
				_expect(OpenGame.last.begins_with("OPEN GAME: OK marble_maze"), "from the menu: " + OpenGame.last)
				_expect(current_scene.scene_file_path == "res://games/marble_maze/main.tscn", "Marble Maze is the running scene")
				OpenGame.open(self, "paint_and_guess")
				_next("in_game")
		"in_game":
			if OpenGame.last != "":
				_expect(OpenGame.last.begins_with("OPEN GAME: OK paint_and_guess"), "from inside a game: " + OpenGame.last)
				_expect(current_scene.scene_file_path == "res://games/paint_and_guess/main.tscn", "Paint and Guess is the running scene")
				OpenGame.open(self, "marble_maze")
				_next("race")
		"race":
			# Someone presses start on another card while the helper waits in the menu (2026-11-19 19:36).
			if not raced and _arcade_ready():
				raced = true
				current_scene._launch(_index("rocket_workshop"))
			if OpenGame.last != "":
				_expect(OpenGame.last.begins_with("OPEN GAME: FAIL ROCKET WORKSHOP started instead of MARBLE MAZE"),
					"a menu pick at the same moment is named, never reported as OK: " + OpenGame.last)
				_expect(OpenGame.last.contains("same moment"), "the verdict says someone picked it in the menu")
				_expect(current_scene.scene_file_path == "res://games/rocket_workshop/main.tscn",
					"the family's own pick is left running (not overridden)")
				_finish()
	return false


func _finish() -> void:
	step = "done"
	print("OPEN GAME TEST: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails else 0)
