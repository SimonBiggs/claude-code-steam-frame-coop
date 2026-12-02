extends RefCounted
## Telemetry: one line per finished run (or quit), so balance can be judged from how the family really
## played. Shared by every game (no per-game copies).
##   const Telemetry := preload("res://core/telemetry.gd")
##   Telemetry.run("dungeon_delve", {"mode": "brave", "depth": 5, "end": "wipe", ...})
## Writes "RUN: {json}" to the game log (stdout, so it lands in .dev/game.log on the TV and Decks) and
## appends the same JSON to user://telemetry.jsonl. Added automatically: game, t (unix time), date,
## machine (core/machine.gd kind), host (OS host name). Tests and bots write user://telemetry_test.jsonl
## instead (core/save.gd test mode), so they never mix with the family's runs.
## Telemetry.read(game_id = "") -> Array of Dictionaries from this machine's file (newest last; copies left out).
## Networked rounds: the host also sends each line to every client machine (net sys "_run"), which logs and
## stores it with "copy": true and "copy_on": <its machine kind>. So a round hosted on a Deck still lands in the
## TV's log (agents can't read the Decks). Readers drop copies when the host's own line is there (same t/seed/game).
## New features (core/new_badge.gd): Telemetry.feature(data, name, secs, first) adds "features": {name: secs} (seconds
## spent in that feature this run / round) and "first": [name] when this was the family's first go at it (the game's
## save said "never tried"). play-record (~/GodotProjects/play-record) prints them, e.g. "dungeon delve (grabber) 5m".
## Names so far: "grabber" (Dungeon Delve: time at Soot's grabber), "isles" (Paper Planes: a WIND ISLES visit).
## Every machine also pushes its own lines to the Steam Machine (core/telemetry_push.gd -> tools/duo-telemetry-recv ->
## ~/.cache/duo-arena/telemetry/<device>.jsonl). Summaries across machines: dev.playstats(), tools/dd-balance.

const Save := preload("res://core/save.gd")
const Machine := preload("res://core/machine.gd")
const Push := preload("res://core/telemetry_push.gd")
const PATH := "user://telemetry.jsonl"
const TEST_PATH := "user://telemetry_test.jsonl"
const MAX_BYTES := 2000000  ## keep the file small: start again (keeping the newest half) past this


static func path() -> String:
	return TEST_PATH if Save.test_mode() else PATH


const START_META := "telemetry_game_start_ms"
static var _last_ms: Dictionary = {}  # game id -> ticks of its last RUN line in this process


## The arcade starts a game (arcade.gd _launch): RUN lines without their own "secs" are timed from here.
static func game_started() -> void:
	Engine.set_meta(START_META, Time.get_ticks_msec())


## Record one run. data: plain values only (numbers, strings, arrays, dictionaries).
## A line without "secs" gets "secs" = time since this game's previous line, or since the arcade
## started the game, with "secs_auto": true: play-record measures real hours from secs, and games that never sent
## it (Sky Bots, Kart Race, Tiny Town...) showed 0 minutes however long they were played (2026-11-19).
## "seconds" doesn't count as a time played: Paper Planes and Snowman Maker send the round's time BUDGET there
## (100 s for a 37 s flight, 2026-11-25).
static func run(game_id: String, data: Dictionary) -> Dictionary:
	var d := data.duplicate(true)
	var now := Time.get_ticks_msec()
	if not d.has("secs"):
		var from := maxi(int(Engine.get_meta(START_META, 0)), int(_last_ms.get(game_id, 0)))
		if from > 0:
			d["secs"] = snappedf((now - from) / 1000.0, 0.1)
			d["secs_auto"] = true
	_last_ms[game_id] = now
	var tree := Engine.get_main_loop() as SceneTree
	var fg: Node = tree.root.get_node_or_null("FirstGoal") if tree != null and tree.root != null else null
	if fg != null and fg.has_method("run_fields"):  # core/first_goal.gd: seconds to the first small win
		var f: Dictionary = fg.call("run_fields", game_id)
		for k in f:
			if not d.has(k):
				d[k] = f[k]
	d["game"] = game_id
	d["t"] = int(Time.get_unix_time_from_system())
	d["date"] = Time.get_datetime_string_from_system()
	d["machine"] = Machine.kind()
	d["host"] = OS.get_environment("HOSTNAME") if OS.has_environment("HOSTNAME") else ""
	var line := JSON.stringify(d)
	print("RUN: " + line)
	_append(path(), line)
	Push.enqueue(line)  # off to the Steam Machine when it's reachable (core/telemetry_push.gd; not in tests)
	_share(line)
	return d


## Add a feature's use to a RUN line's data (before Telemetry.run): seconds in it (added up if called again) and, when
## first, its name in "first". Returns data.
static func feature(data: Dictionary, name: String, secs: float, first: bool = false) -> Dictionary:
	var f: Dictionary = data.get("features", {}) if data.get("features") is Dictionary else {}
	f[name] = snappedf(float(f.get(name, 0.0)) + maxf(0.0, secs), 0.1)
	data["features"] = f
	if first:
		var a: Array = data.get("first", []) if data.get("first") is Array else []
		if not a.has(name):
			a.append(name)
		data["first"] = a
	return data


## Host: send the line to the client machines too (best effort; nothing when playing alone).
static func _share(line: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	for n in tree.get_nodes_in_group("duo_net"):  # core/net.gd GROUP
		if is_instance_valid(n) and str(n.get("mode")) == "host" and bool(n.get("connected")) and n.has_method("sys_send"):
			n.sys_send("_run", [line])
			return


## Client: a copy of the host's RUN line (core/net.gd "_run"). Logged and stored here, marked as a copy.
static func copy(line: String) -> void:
	var j := JSON.new()
	if j.parse(line) != OK or not (j.data is Dictionary) or not (j.data as Dictionary).has("game") or not line.ends_with("}"):
		return
	# Keep the host's text as it is (numbers stay ints) and add the two copy keys.
	var out := line.substr(0, line.length() - 1) + ',"copy":true,"copy_on":%s}' % JSON.stringify(Machine.kind())
	print("RUN: " + out)
	_append(path(), out)


static func _append(p: String, line: String) -> void:
	var f := FileAccess.open(p, FileAccess.READ_WRITE) if FileAccess.file_exists(p) else FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		return
	if f.get_length() > MAX_BYTES:
		var text := f.get_as_text()
		f.close()
		var keep := text.substr(text.length() / 2)
		keep = keep.substr(keep.find("\n") + 1)
		f = FileAccess.open(p, FileAccess.WRITE)
		if f == null:
			return
		f.store_string(keep)
	f.seek_end()
	f.store_string(line + "\n")
	f.close()


static func read(game_id: String = "", p: String = "", copies: bool = false) -> Array:
	var out: Array = []
	var fp := p if p != "" else path()
	if not FileAccess.file_exists(fp):
		return out
	for l in FileAccess.get_file_as_string(fp).split("\n", false):
		var v: Variant = JSON.parse_string(l)
		if v is Dictionary and (game_id == "" or String((v as Dictionary).get("game", "")) == game_id) \
				and (copies or not bool((v as Dictionary).get("copy", false))):
			out.append(v)
	return out
