extends SceneTree
## Machines send RPCs to other machines only while their connection is still up (core/lobby_send.gd): a broadcast
## `.rpc(...)` or an `.rpc_id(id, ...)` reached machines that were leaving too, and ENet printed "ERROR: Unable to send
## packet on channel 0, max channels: 0" (the lobby host's who-left line, a start, a selection relay; 2026-11-26:
## safe_apply_bot and arcade_lobby_bot failed on it). 2026-11-26 (two ants): core/lan_update.gd (update transfers)
## and core/net.gd (every game's host -> machine events, state, snapshots, back-to-arcade) sent directly too.
## Fails:
##   - a `.rpc(` / bare `rpc(` / `callv("rpc` in ANY game script (every .gd outside addons/ and tests/; only
##     core/lobby_send.gd itself may send that way): use LobbySend.all(self, &"method", [args]);
##   - an `.rpc_id(` / bare `rpc_id(` to anyone but the host (1): use LobbySend.one(self, id, &"method", [args]);
##   - LobbySend calling an offline / missing peer live, or sending without a connection;
##   - core/lan_update.gd not cancelling a transfer cleanly when the machine on the other end leaves mid-transfer
##     (the fetch from it stops at once, chunks queued for it are dropped, other machines' transfers carry on).
##     The real multi-machine run of that: tools/lan-update-test j (nightly).
##   godot-test --headless --path . -s res://tests/lobby_send_test.gd   -> LOBBY SEND: PASS / FAIL

const LobbySend := preload("res://core/lobby_send.gd")
const ALLOWED := ["res://core/lobby_send.gd"]

var fails: Array[String] = []


func _initialize() -> void:
	var files: Array[String] = []
	_collect("res://", files)
	var bcast := RegEx.create_from_string("(\\.|^|[^\\w.@\"'])rpc\\(")
	var by_name := RegEx.create_from_string("call(v|_deferred)?\\(\\s*[\"&]+rpc")  # node.callv("rpc_id", ...)
	var one := RegEx.create_from_string("(?:\\.|^|[^\\w.@\"'])rpc_id\\(\\s*([^,)]+)")
	for path in files:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			var code := _strip(lines[i])
			if bcast.search(code) != null or by_name.search(lines[i].split("#")[0]) != null:
				fails.append("%s:%d broadcasts with rpc(): use LobbySend.all(self, &\"method\", [args]) (never to a machine that is leaving)" % [path, i + 1])
			for m in one.search_all(code):
				if m.get_string(1).strip_edges() != "1":
					fails.append("%s:%d sends rpc_id(%s, ...) to another machine: use LobbySend.one(self, id, &\"method\", [args])" % [path, i + 1, m.get_string(1)])
	if files.size() < 50:
		fails.append("only %d scripts scanned: the scan is broken" % files.size())
	_runtime()
	_lan_update_leaving()
	for f in fails:
		print("  FAIL ", f)
	print("LOBBY SEND: %s (%d files scanned)" % ["PASS" if fails.is_empty() else "FAIL (%d)" % fails.size(), files.size()])
	quit(0 if fails.is_empty() else 1)


## Every game script: all of res:// but addons/ (gdev, boot, lan_update guard), tests/ and hidden folders.
func _collect(dir: String, out: Array[String]) -> void:
	for d in DirAccess.get_directories_at(dir):
		var p := dir.path_join(d)
		if d.begins_with(".") or p in ["res://addons", "res://tests"]:
			continue
		_collect(p, out)
	for f in DirAccess.get_files_at(dir):
		var p := dir.path_join(f)
		if f.ends_with(".gd") and not p in ALLOWED:
			out.append(p)


## A line without its comment and string contents (a "rpc(" in a print or a doc line isn't a send).
static func _strip(line: String) -> String:
	var out := ""
	var q := ""
	for c in line:
		if q != "":
			if c == q:
				q = ""
				out += c
			continue
		if c == "#":
			break
		if c == "\"" or c == "'":
			q = c
			out += c
			continue
		out += c
	return out


func _runtime() -> void:
	var n := Node.new()
	root.add_child(n)
	if LobbySend.live(n.multiplayer, 2):
		fails.append("LobbySend.live says yes with no connection (offline peer)")
	if LobbySend.all(n, &"queue_free", []) != 0 or LobbySend.one(n, 2, &"queue_free", []):
		fails.append("LobbySend sent something with no connection")
	if not LobbySend.live_peers(n.multiplayer).is_empty():
		fails.append("LobbySend.live_peers isn't empty with no connection")
	n.free()


## A peer leaving in the middle of a transfer (no connection here, so every machine counts as gone/leaving).
func _lan_update_leaving() -> void:
	var u: Node = load("res://core/lan_update.gd").new()
	root.add_child(u)
	var now := Time.get_ticks_msec()
	# Fetching from peer 2 while serving peers 2 and 3: peer 2 is leaving when the next chunk request goes out.
	u.job = {"peer": 2, "ip": "127.0.0.1", "ver": [1, "steam-machine", "abc"], "stage": "files", "t": now, "i": 0,
		"need": ["core/x.gd"], "off": 0, "f": null}
	u.queue = [[2, "core/a.gd", 0], [3, "core/a.gd", 0], [2, "core/b.gd", 0], [3, "core/b.gd", 32768]]
	u.serving = {2: now, 3: now}
	if u._send(2, &"_u_get", ["core/x.gd", 0]):
		fails.append("lan_update sent to a machine that is leaving")
	if not u.job.is_empty():
		fails.append("lan_update kept fetching from a machine that is leaving (it would wait STALL_MS on it)")
	if u.queue != [[3, "core/a.gd", 0], [3, "core/b.gd", 32768]]:
		fails.append("lan_update: leaving peer 2 should drop only its own queued chunks, got %s" % [u.queue])
	if u.serving.has(2) or not u.serving.has(3):
		fails.append("lan_update: serving list wrong after peer 2 left: %s" % [u.serving])
	# Fetching from peer 4 while peer 3 (only being served) leaves: the fetch carries on.
	u.job = {"peer": 4, "ip": "127.0.0.1", "ver": [1, "steam-machine", "abc"], "stage": "files", "t": now}
	u._on_peer_disconnected(3)
	if u.job.is_empty() or int(u.job.peer) != 4:
		fails.append("lan_update cancelled a fetch from peer 4 when peer 3 left")
	if not u.queue.is_empty():
		fails.append("lan_update kept chunks queued for peer 3 after it left: %s" % [u.queue])
	# The lobby host itself going away cancels a joiner's fetch from it.
	u.job = {"peer": 1, "ip": "127.0.0.1", "ver": [1, "steam-machine", "abc"], "stage": "manifest", "t": now}
	u._on_server_disconnected()
	if not u.job.is_empty():
		fails.append("lan_update kept fetching from the lobby host after it went away")
	u.free()