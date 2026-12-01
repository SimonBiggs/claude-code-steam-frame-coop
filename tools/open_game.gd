extends RefCounted
## LIVE GAME SWITCH: open one arcade game for everyone (VR host + TV/Deck machines) in the running arcade, the same way
## the arcade menu does; from inside a game it goes back to the arcade for everyone first (net.go_to_arcade, like the
## pause menu). Used when the family asks by voice ("open the racing game").
##   tools/arcade-open GAME_ID     writes .dev/open_game_id, sends gdev `run tools/open_game.gd`, prints the verdict.
## Every try ends in ONE line: "OPEN GAME: OK <id> ..." once that game's scene is really running, or
## "OPEN GAME: FAIL <why>". Never "started" before it started.
## Why (2026-11-19 19:36, a real VR sitting): the kids asked for Rhythm Band. The old .dev/open_game.gd went back to
## the arcade, and in the 1.5 s it waited there the headset player pressed start on the highlighted card, so PAINT AND
## GUESS began. The arcade's _launch ignores a second start while one is under way, yet the script still printed
## "started rhythm_band"; Claude believed it and the kids had to ask again. Now a start that is already under way is
## named, and the game that actually loads is checked against the one asked for (tests/open_game_test.gd).

const ID_FILE := "res://.dev/open_game_id"
const ARCADE_SCRIPT := "res://arcade/arcade.gd"
const SETTLE := 1.5  # seconds in the arcade before starting: the lobby reconnects the TV/Deck machines
const ARCADE_WAIT := 20.0  # leaving a game for the arcade must not take longer than this
const LOAD_WAIT := 30.0  # the chosen game's scene must be running by then (a deploy may hold the start a little)
const STEP := 0.25

static var last := ""  # the newest verdict line (tests read it)


func run(tree: SceneTree) -> Variant:
	var path := OS.get_environment("OPEN_GAME_ID_FILE") if OS.has_environment("OPEN_GAME_ID_FILE") else ProjectSettings.globalize_path(ID_FILE)
	var id := FileAccess.get_file_as_string(path).strip_edges() if FileAccess.file_exists(path) else ""
	if id == "":
		return _verdict("FAIL no game id in %s (use tools/arcade-open GAME_ID)" % path)
	return open(tree, id)


## Starts opening `id`; the result arrives later as an OPEN GAME: line (and in `last`). Returns what happens first.
static func open(tree: SceneTree, id: String) -> String:
	last = ""
	var games: Array = (load(ARCADE_SCRIPT) as GDScript).get_script_constant_map().get("GAMES", [])
	var index := -1
	for i in games.size():
		if str(games[i].id) == id:
			index = i
	if index < 0:
		var ids: Array[String] = []
		for g in games:
			ids.append(str(g.id))
		return _verdict("FAIL no arcade game called '%s' (ids: %s)" % [id, ", ".join(ids)])
	var s := tree.current_scene
	if s == null:
		return _verdict("FAIL no scene is running")
	if _is_arcade(s):
		_start_in(tree, s, index, games)
		return "opening %s from the arcade menu" % games[index].name
	if s.get("net") != null and s.net.has_method("go_to_arcade"):
		s.net.go_to_arcade()
	else:
		tree.paused = false
		preload("res://core/safe_apply.gd").change_scene("res://arcade.tscn")
	_await_arcade(tree, index, games, s.get_instance_id(), 0.0, -1.0)
	return "leaving %s for the arcade, then %s" % [s.name, games[index].name]


static func _is_arcade(s: Node) -> bool:
	return s != null and is_instance_valid(s) and s.has_method("_start_everywhere")


## Wait for the arcade scene (a new one, not the game we left), then SETTLE seconds, then start. Lambdas capture
## instance ids, never nodes: the scenes they watch get freed on the way.
static func _await_arcade(tree: SceneTree, index: int, games: Array, left_id: int, waited: float, seen: float) -> void:
	tree.create_timer(STEP, true).timeout.connect(func() -> void:
		var a := tree.current_scene
		var t := waited + STEP
		var a_id := a.get_instance_id() if a else 0
		if _is_arcade(a) and a_id != left_id and a.is_node_ready():
			if bool(a.get("starting")):
				_await_game(tree, a_id, index, games, 0.0, true)  # someone picked a game in the menu meanwhile
				return
			var since := t if seen < 0.0 else seen
			if t - since >= SETTLE:
				_start_in(tree, a, index, games)
				return
			_await_arcade(tree, index, games, left_id, t, since)
		elif seen >= 0.0 and a != null and a_id != left_id:
			_await_game(tree, 0, index, games, 0.0, true)  # the menu came and went: a game someone picked is loading
		elif t < ARCADE_WAIT:
			_await_arcade(tree, index, games, left_id, t, -1.0)
		else:
			_verdict("FAIL the arcade menu didn't come back within %d s (still on %s)" % [ARCADE_WAIT, a.name if a else "nothing"]))


static func _start_in(tree: SceneTree, a: Node, index: int, games: Array) -> void:
	if bool(a.get("starting")):
		# Someone picked a game in the menu at the same moment: say which, never pretend ours started.
		_await_game(tree, a.get_instance_id(), index, games, 0.0, true)
		return
	a._start_everywhere(index)
	if int(a.get("pending_start")) == index:
		print("OPEN GAME: waiting: a deploy is still reaching a lobby machine; %s starts once every machine has it" % games[index].name)
	_await_game(tree, a.get_instance_id(), index, games, 0.0, false)


## Watch until a game scene replaces the arcade, then check it is the one asked for.
static func _await_game(tree: SceneTree, arcade_id: int, index: int, games: Array, waited: float, raced: bool) -> void:
	tree.create_timer(STEP, true).timeout.connect(func() -> void:
		var s := tree.current_scene
		var t := waited + STEP
		if s != null and s.get_instance_id() != arcade_id and not _is_arcade(s) and s.is_node_ready():
			var want: Dictionary = games[index]
			if s.scene_file_path == str(want.scene):
				_verdict("OK %s is running (%s)%s" % [want.id, want.name, " (someone picked it in the menu too)" if raced else ""])
			else:
				var got := s.scene_file_path
				for g in games:
					if str(g.scene) == got:
						got = str(g.name)
				_verdict("FAIL %s started instead of %s%s" % [got, want.name,
					" (someone started it in the arcade menu at the same moment; not overriding their pick)" if raced else ""])
		elif t < LOAD_WAIT:
			_await_game(tree, arcade_id, index, games, t, raced)
		else:
			_verdict("FAIL %s didn't start within %d s (still on %s)" % [games[index].name, LOAD_WAIT, s.name if s else "nothing"]))


static func _verdict(line: String) -> String:
	last = "OPEN GAME: " + line
	# OPEN_GAME_QUIET=1 (tests/open_game_test.gd): it checks FAIL verdicts on purpose, and a bare "OPEN GAME: FAIL"
	# line in a passing test's output fails it in dev.land and the nightly (nightly 2026-12-01). An env var, not a
	# static: gdev's `run` compiles its own copy of this script. tools/arcade-open needs the print.
	if OS.get_environment("OPEN_GAME_QUIET") != "1":
		print(last)
	return last
