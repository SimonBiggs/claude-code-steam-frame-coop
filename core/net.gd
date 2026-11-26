extends Node
## Networked co-op over the home network. One machine hosts and simulates the game (usually the Steam Frame
## with the VR player); other machines join (env DUO_JOIN=<host>, or DUO_JOIN=auto to find one), render the
## shared world and drive their own players.
##
## MANY MACHINES (2026-10-24): any number of TV-style machines can join (the TV, Steam Decks...), up to
## `max_machines` (env DUO_MAX_MACHINES, default 32: no practical limit; the game's free seats are). Each says what it is (env DUO_MACHINE_KIND: "tv",
## "deck", ...; machine_kind_of(peer)), so a game can treat e.g. Deck players differently. A game opts in
## with `var multi_machine := true` on main; until then it keeps the old contract (ONE TV machine: any more
## are told the game is full and play on their own). Per-machine signals: machine_joined / machine_left,
## main.on_machine_joined(peer, kind) / on_machine_left(peer). core/party.gd tracks which machine owns
## which seat. A host doesn't need VR: host(false) runs a "flat host" (has_vr false; slot 0 is a normal
## pad/keyboard player), so TV + Decks, or just two Decks, can play together (games opt in, see above).
## Host -> client: 30 Hz snapshots plus reliable one-off events. Client -> host: player 2 state and actions.
##
## Engine additions (docs/engine/systems.md), all optional for a game:
## - Replicated STATE STORE for menu-heavy / turn-based games: the host calls state_set(key, value);
##   changed keys reach the client reliably (batched, at most 30 times a second) and a client that joins
##   late gets everything. Every machine emits state_changed(key, value), so UI code is the same on all.
## - request(slot, action, args): "a player wants to do X". Runs main.on_request() right away on the
##   host / in local play, or sends it to the host from the TV machine. Same code everywhere.
## - just_unpaused(): true briefly after the game was unpaused (or started), to ignore held buttons.
## - STICKY EVENTS: event() kinds that describe what is showing now (the story card, a village / collection a
##   machine draws). The host keeps each one's latest args and replays them to a machine that joins later (to it
##   only), so games need no re-send timers. "story" is sticky in every game; a game adds its own with
##   net.sticky_event("village") in _ready. A client remembers them too: sticky_last(kind).
## - System messages (sys_send / add_sys_handler) used by core/party.gd; games normally don't need them.
## - Most callbacks on `main` are optional now (has_method checks); see the table in the docs.
##
## Bandwidth tips (the Frame's Wi-Fi is shared with the family): snapshots go out 30 times a second and
## are range-coder compressed, but keep them small: round floats you don't need precisely, leave out
## defaults and idle objects, pack bit flags into one int, send one-off things (sounds, bursts, text)
## as event()s, and slowly changing things (scores, menus, turn order, inventories) through the state
## store, which only sends what changed. Never put a value that changes every frame into the store.

signal join_finished(ok: bool)
## Every machine: a replicated state key changed (value null = the key was erased).
signal state_changed(key: String, value: Variant)
## Host: a TV machine connected / went away (every machine; old games treat it as "the TV").
signal client_connected
signal client_disconnected
## Host: a machine said hello (peer id, its kind: "tv", "deck", ...) / went away.
signal machine_joined(peer: int, kind: String)
signal machine_left(peer: int)

const Machine := preload("res://core/machine.gd")
const LobbySend := preload("res://core/lobby_send.gd")  # host -> machine sends skip machines that are leaving
const VrRig := preload("res://core/vr_rig.gd")  # the wrist MENU spot + pointing test, shared with the rig
const Telemetry := preload("res://core/telemetry.gd")  # "_run": copies of the host's RUN lines
const DEFAULT_PORT := 7777
const GROUP := "duo_net"  ## every Net node (core/telemetry.gd finds the host's to share RUN lines)
var PORT: int = int(OS.get_environment("DUO_PORT")) if OS.has_environment("DUO_PORT") else DEFAULT_PORT  # override for parallel tests
const SNAP_INTERVAL := 1.0 / 30.0
const JOIN_TIMEOUT := 5.0
## DUO_JOIN=auto: how long to listen for a host's beacon (it sends one a second).
const AUTO_FIND_SECONDS := 1.6
## State store deltas are batched and sent at most this often (seconds).
const STATE_INTERVAL := 1.0 / 30.0
## Player slots: 0 is the VR / host player, 1..6 are TV players.
const MAX_SLOTS := 7

var main
var mode := "local"  # "local", "host" or "client"
var connected := false  # host: at least one machine joined; client: joined the host
## This machine's kind, sent to the host when joining ("tv", "deck", ...).
var machine_kind: String = Machine.kind()  # tv / deck / frame (core/machine.gd)
## This machine's short name ("TV", "VR", "David"...: core/machine.gd display_name), sent with the hello so join /
## leave messages and seat labels say WHO (core/who.gd). The host replicates every machine's name ("_names").
var machine_name: String = Machine.display_name(machine_kind)
## Host: the name of the machine that left last (on_client_left / on_machine_left can say who went).
var last_left_name := ""
## Host: how many machines may join a game that supports several (multi_machine on main).
var max_machines: int = int(OS.get_environment("DUO_MAX_MACHINES")) if OS.has_environment("DUO_MAX_MACHINES") else 32  # ENet allows 4095; seats are the real limit
## Host: whether the host has a VR player (false: a flat host, see host()).
var has_vr := true
## Host: peer id -> {"kind": String, "name": String} for every joined machine.
var machines := {}
## While a sys message handler runs on the host: the peer that sent it (0 = this machine).
var sys_sender := 0
var snap_t := 0.0
var join_deadline := 0  # Time.get_ticks_msec() when an unanswered join gives up (0 = not joining)
var _state := {}  # replicated key -> value (every machine)
var _state_dirty := {}  # host: keys changed since the last flush
var _state_t := 0.0
var _sys_handlers := {}  # kind -> Array of Callables
var _was_paused := false
var _sticky := {"story": null}  # sticky event kind -> its latest args (null = not sent yet); see sticky_event()
var _joined_msec := 0  # client: when it joined (the "Net: got <sticky kind>" log line tests check)
var _since_unpause := 0.0  # game seconds since the last unpause (or start)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # keep the connection alive while the game is paused
	add_to_group(GROUP)
	preload("res://core/ui_kit.gd").ensure_pad_ui_actions()  # every focus-driven menu works with a pad
	_since_unpause = 0.0  # starting counts as "just unpaused" (held buttons from the arcade)
	_was_paused = get_tree().paused


## Become the host: listen for TV machines. vr false = a flat host without a VR player (TV / Deck hosting).
func host(vr: bool = true) -> void:
	mode = "host"
	has_vr = vr and not OS.has_environment("DUO_FLAT_HOST")  # the arcade picked this machine as a flat host
	_try_listen()


## True when main opted in to several TV machines (and to flat hosts): `var multi_machine := true`.
func multi_machine_ok() -> bool:
	return main != null and is_instance_valid(main) and main.get("multi_machine") == true


## Host: how many machines this game takes now (1 for old one-TV games).
func machine_limit() -> int:
	return maxi(1, max_machines) if multi_machine_ok() else 1


## Inside an RPC handler on the host (on_p2_action, on_request, on_remote_state, sys handlers): the peer
## id of the machine that sent it (0 = this machine).
func sender_peer() -> int:
	return sys_sender if sys_sender != 0 else multiplayer.get_remote_sender_id()


## Host: how many machines are connected (client: 1 when joined).
func peer_count() -> int:
	return machines.size() if mode == "host" else (1 if connected else 0)


## This machine's peer id (1 on the host, 0 when not networked).
func my_peer_id() -> int:
	return multiplayer.get_unique_id() if mode != "local" and multiplayer.multiplayer_peer != null else 0


## Host: a one-off event for one machine only (e.g. a re-sync for a machine that just joined).
func event_to(peer: int, kind: String, args: Array) -> void:
	if mode == "host":
		LobbySend.one(self, peer, &"_event", [kind, args])


## Host: a one-off event for every machine except one (e.g. relaying a sound a machine already played).
func event_except(peer: int, kind: String, args: Array) -> void:
	if mode != "host":
		return
	for p in multiplayer.get_peers():
		if p != peer:
			LobbySend.one(self, p, &"_event", [kind, args])


## Host: a joined machine's kind ("tv", "deck", ...; "" if unknown).
func machine_kind_of(peer: int) -> String:
	return str(machines.get(peer, {}).get("kind", ""))


## Any machine: a machine's short name ("TV", "VR", "David"; this machine for 0 / its own id). Names stay known
## after the machine leaves, so a leave message can still say who. Labels for people: core/who.gd.
func machine_name_of(peer: int) -> String:
	if peer <= 0 or peer == my_peer_id():
		return machine_name
	if machines.has(peer) and str(machines[peer].get("name", "")) != "":
		return str(machines[peer].name)
	var names: Dictionary = state_get("_names", {})
	return str(names.get(peer, names.get(str(peer), "TV")))


## Host: `wanted`, or "wanted 2", "wanted 3"... if another machine here already has that name.
func _unique_name(wanted: String, peer: int) -> String:
	var taken := [machine_name]
	for p in machines:
		if p != peer:
			taken.append(str(machines[p].get("name", "")))
	var nm := wanted
	var n := 2
	while nm in taken:
		nm = "%s %d" % [wanted, n]
		n += 1
	return nm


## Keeps trying while the port is busy (e.g. an older copy of the game is still shutting down).
func _try_listen() -> void:
	_close_old_peer()
	var peer := ENetMultiplayerPeer.new()
	if peer.create_server(PORT, maxi(1, max_machines)) != OK:
		print("Net: port %d busy, retrying" % PORT)
		get_tree().create_timer(1.0).timeout.connect(_try_listen)
		return
	# Busy games' snapshots exceed one network packet (~1.4 KB); compress them (both ends must match).
	peer.host.compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	print("Net: hosting on port %d" % PORT)


## Become a TV machine: join the host at `address` (join_finished tells how it went). "auto" listens for a
## host's beacon on the home network for a moment and joins whoever is hosting (no host: join_finished(false)).
func join(address: String) -> void:
	var here := get_tree().current_scene.scene_file_path if get_tree().current_scene else ""
	if Engine.get_meta("duo_full", "-") == here:
		print("Net: the host's game was full, staying on this machine")
		join_finished.emit.call_deferred(false)  # (the arcade lobby clears duo_full: next game, try again)
		return
	if Engine.has_meta("follow_ip"):
		address = str(Engine.get_meta("follow_ip"))
		Engine.remove_meta("follow_ip")
		Engine.set_meta("following_now", true)
	if address == "auto":
		_join_auto()
		return
	_close_old_peer()
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client(address, PORT) != OK:
		join_finished.emit(false)
		return
	peer.host.compress(ENetConnection.COMPRESS_RANGE_CODER)  # must match the host
	mode = "client"
	multiplayer.multiplayer_peer = peer
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_give_up)
	multiplayer.server_disconnected.connect(_on_server_gone)
	# After a successful game, keep retrying (the host may just be restarting).
	var wait := 3600.0 if Engine.has_meta("duo_joined") else JOIN_TIMEOUT
	join_deadline = Time.get_ticks_msec() + int(wait * 1000.0)
	print("Net: joining %s:%d" % [address, PORT])


func _join_auto() -> void:
	var udp := PacketPeerUDP.new()
	if udp.bind(PORT + 2) != OK:
		print("Net: can't listen for hosts (port %d busy)" % (PORT + 2))
		join_finished.emit.call_deferred(false)
		return
	var until := Time.get_ticks_msec() + int(AUTO_FIND_SECONDS * 1000.0)
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
		if not is_inside_tree():  # the scene changed while we were looking (await resumed on a freed tree)
			udp.close()
			return
		while udp.get_available_packet_count() > 0:
			var msg := udp.get_packet().get_string_from_utf8()
			var ip := udp.get_packet_ip()
			if msg.begins_with("ARCADE_GAME ") and ip != "":
				udp.close()
				print("Net: found a host at %s" % ip)
				join(ip)
				return
	udp.close()
	print("Net: no host on the network")
	join_finished.emit(false)


## The multiplayer peer belongs to the SceneTree and survives scene reloads; close it so the port is freed.
func _close_old_peer() -> void:
	var old := multiplayer.multiplayer_peer
	if old != null and not old is OfflineMultiplayerPeer:
		old.close()
	multiplayer.multiplayer_peer = null


func _exit_tree() -> void:
	if get_meta("follow_udp", false) is PacketPeerUDP:  # _follow_headset's beacon listener
		(get_meta("follow_udp") as PacketPeerUDP).close()
	_close_old_peer()


var menu_was_down := false
var vr_pause_menu: Node3D = null  # the VR PAUSED panel (core/vr_menu.gd) while paused on this VR machine
const VrMenu := preload("res://core/vr_menu.gd")
const VR_TOGGLE_GAP := 0.25  # (a tap on RESUME 0.4 s after the pull that paused is real: engine_sys_test)
var _vr_clock := 0.0  # seconds _check_vr_menu has run (paused too)
var _vr_toggle_at := -100.0
const VR_PAUSE_OUT := 0.55  # metres in front of the head (x world scale): the PAUSED panel sits by the hands
## What a VR pause banner says (games' toggle_vr_pause): the same three ways everywhere.
const VR_PAUSE_HINT := "PAUSED\nTouch RESUME, or press MENU again"
const VR_PAUSE_ITEMS := [
	{"id": "resume", "text": "RESUME", "color": "good", "desc": "Touch it, or point + pull the trigger. Or press MENU again."},
	{"id": "arcade", "text": "Back to the arcade...", "desc": "Asks first"},
]
const VR_LEAVE_ITEMS := [
	{"id": "stay", "text": "NO, keep playing", "color": "good", "desc": ""},
	{"id": "leave", "text": "YES, back to the arcade", "desc": "Everyone leaves this game"},
]


func _process(delta: float) -> void:
	if not has_meta("pad_ui"):  # (also in _ready) so a hot-reloaded net.gd adds pad A/B too
		set_meta("pad_ui", true)
		preload("res://core/ui_kit.gd").ensure_pad_ui_actions()
	_ensure_caption()
	_follow_headset()
	_ensure_fullscreen()
	_hide_tv_cursor()
	_track_pause()
	if not get_tree().paused:
		_since_unpause += delta
	_check_vr_menu()
	_beacon(delta)
	if join_deadline > 0 and Time.get_ticks_msec() > join_deadline:
		_give_up()
	if mode == "host" and connected:
		snap_t -= delta
		if snap_t <= 0.0:
			snap_t = SNAP_INTERVAL
			if main != null and main.has_method("make_snapshot"):
				LobbySend.all(self, &"_snapshot", [main.make_snapshot()])
	_flush_state(delta)


# --- Connection events -------------------------------------------------------

func _on_peer_connected(id: int) -> void:
	if mode != "host":
		return
	if machines.size() >= machine_limit():
		# Full (or an old one-TV game): tell it, so it plays on its own instead of waiting, then drop it.
		print("Net: machine %d turned away (%d/%d)" % [id, machines.size(), machine_limit()])
		LobbySend.one(self, id, &"_sys_down", ["_full", [machine_limit()]])
		# Drop it once that message is out (not on a timer: meanwhile broadcasts to it would error).
		if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
			var pp := (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(id)
			if pp:
				pp.peer_disconnect_later()
		return
	machines[id] = {"kind": "tv"}
	connected = true
	print("Net: machine %d joined (%d now)" % [id, machines.size()])
	_state_dirty.clear()
	LobbySend.one(self, id, &"_state_full", [_state])  # a late joiner gets the whole store
	_replay_sticky(id)  # ... and the current story card etc. (before on_client_joined: anything newer arrives after)
	if main != null and main.has_method("on_client_joined"):
		main.on_client_joined()
	client_connected.emit()


func _on_peer_disconnected(id: int) -> void:
	if not machines.has(id):
		return  # one we turned away
	last_left_name = machine_name_of(id)
	machines.erase(id)
	connected = not machines.is_empty()
	print("Net: machine %d (%s) left (%d now)" % [id, last_left_name, machines.size()])
	if main != null and main.has_method("on_machine_left"):
		main.on_machine_left(id)
	machine_left.emit(id)
	# Old one-TV games: "the TV left". Multi-machine games get it only when the last machine leaves.
	if not multi_machine_ok() or machines.is_empty():
		if main != null and main.has_method("on_client_left"):
			main.on_client_left()
		client_disconnected.emit()


func _on_connected() -> void:
	connected = true
	Engine.remove_meta("following_now")
	join_deadline = 0
	Engine.set_meta("duo_joined", true)
	_joined_msec = Time.get_ticks_msec()
	print("Net: joined the host as a %s (%s)" % [machine_kind, machine_name])
	_sys_up.rpc_id(1, "_hello", [machine_kind, machine_name])
	join_finished.emit(true)


func _give_up() -> void:
	if mode != "client" or connected:
		return
	join_deadline = 0
	multiplayer.multiplayer_peer = null
	mode = "local"
	if Engine.has_meta("following_now"):
		Engine.remove_meta("following_now")
		Engine.set_meta("follow_block_until", Time.get_ticks_msec() + 60000)  # don't chase that game again for a minute
	if Engine.has_meta("duo_joined"):
		print("Net: host not reachable, retrying")
		get_tree().create_timer(1.0).timeout.connect(get_tree().reload_current_scene)
	else:
		print("Net: no host found, playing locally")
		join_finished.emit(false)


func _on_server_gone() -> void:
	if mode != "client":
		return  # we left on purpose (e.g. the host's game was full)
	print("Net: host disconnected, reconnecting")
	connected = false
	multiplayer.multiplayer_peer = null
	get_tree().create_timer(1.0).timeout.connect(get_tree().reload_current_scene)


# --- Sending -----------------------------------------------------------------

## Host: broadcast a one-off event (sound, burst, banner, ...) to the client.
func event(kind: String, args: Array) -> void:
	if mode != "client" and _sticky.has(kind):
		_sticky[kind] = args.duplicate(true)  # even before anyone joined: the first machine catches up too
	if mode == "host" and connected:
		LobbySend.all(self, &"_event", [kind, args])


## Any machine (call it in _ready on every machine): make an event kind STICKY. The host remembers its latest
## event() args and replays them to each machine that joins later, so a state-like one-off (a village, a
## collection, the current card) needs no re-send timer. "story" is always sticky.
func sticky_event(kind: String) -> void:
	if not _sticky.has(kind):
		_sticky[kind] = null


## Any machine: the latest args of a sticky event kind (null: none yet). Clients remember what they received.
func sticky_last(kind: String) -> Variant:
	return _sticky.get(kind)


## Host: a joined machine catches up on every sticky event sent so far (the plain _event RPC: works with any version).
func _replay_sticky(peer: int) -> void:
	var sent: Array[String] = []
	for k in _sticky:
		if _sticky[k] != null:
			LobbySend.one(self, peer, &"_event", [k, _sticky[k]])
			sent.append(str(k))
	if not sent.is_empty():
		print("Net: machine %d caught up on %s" % [peer, ", ".join(sent)])


## Client: report a local player's position and view every physics tick.
func send_state(pos: Vector3, yaw: float, pitch: float, index: int = 1) -> void:
	if mode == "client" and connected:
		_px_state.rpc_id(1, index, pos, yaw, pitch)


## Client: a local player did something the host must simulate (fire, dash, restart, join).
func send_action(action: String, args: Array, index: int = 1) -> void:
	if mode == "client" and connected:
		_px_action.rpc_id(1, index, action, args)


## Any machine: player `slot` wants to do `action`. On the host and in local play the game's
## main.on_request(slot, action, args) runs right away (classic games: on_p2_action); on the TV
## machine it is sent to the host. Write game logic once, call it the same way everywhere.
func request(slot: int, action: String, args: Array = []) -> void:
	if mode == "client":
		if connected:
			_px_request.rpc_id(1, slot, action, args)
	else:
		_dispatch_request(slot, action, args)


func _dispatch_request(slot: int, action: String, args: Array) -> void:
	if main == null:
		return
	if action == "pause" and not _classic_game():
		# The shared pause menu sends "pause" [bool]; engine-style games get it handled here.
		var paused: bool = args.size() > 0 and bool(args[0])
		_set_paused(paused, slot, false)
		return
	if main.has_method("on_request"):
		main.on_request(slot, action, args)
	elif main.has_method("on_p2_action"):
		main.on_p2_action(action, args, slot)


## Host / local: pause or resume everyone (used by the VR wrist MENU when the game has no
## toggle_vr_pause()). Calls main.on_pause_changed(paused, by_slot) on both machines if it exists.
func toggle_pause(by_slot: int = 0) -> void:
	_set_paused(not get_tree().paused, by_slot, true)


func _set_paused(paused: bool, by_slot: int, from_vr: bool) -> void:
	get_tree().paused = paused
	_track_pause()
	if mode == "host" and connected:
		sys_send("_pause", [paused, by_slot])
	if not paused or from_vr:
		get_tree().call_group("pause_menu", "sync_remote_pause", paused)
	if main != null and main.has_method("on_pause_changed"):
		main.on_pause_changed(paused, by_slot)
		get_tree().call_group("pause_menu", "hide_game_banner")  # this machine's open menu already says PAUSED


## True for `window` seconds after the game was unpaused (or started): ignore buttons that are
## still held from the pause menu or the arcade. Works on every machine, in any callback.
func just_unpaused(window: float = 0.3) -> bool:
	_track_pause()
	if get_tree().paused:
		return false
	return _since_unpause < window


func _track_pause() -> void:
	if not is_inside_tree():
		return
	var p := get_tree().paused
	if _was_paused and not p:
		_since_unpause = 0.0
	_was_paused = p


# --- Replicated state store ------------------------------------------------------------

## Host / local: set a replicated value (null erases the key). Only changed keys are sent, in
## one reliable batch per frame (at most 30 Hz). Arrays and dictionaries are copied, so changing
## yours afterwards does nothing until you call state_set again. Emits state_changed here too.
func state_set(key: String, value: Variant) -> void:
	if mode == "client":
		if not has_meta("warned_state"):
			set_meta("warned_state", true)
			push_warning("Net: state_set('%s') on the TV machine is ignored; use request() and let the host set it" % key)
		return
	if value is Array or value is Dictionary:
		value = value.duplicate(true)
	if typeof(value) == TYPE_NIL:
		if not _state.has(key):
			return
		_state.erase(key)
	else:
		if _state.has(key) and typeof(_state[key]) == typeof(value) and _state[key] == value:
			return
		_state[key] = value
	_state_dirty[key] = true
	state_changed.emit(key, value)


## Any machine: read a replicated value (or `default` if it was never set / was erased).
func state_get(key: String, default: Variant = null) -> Variant:
	return _state.get(key, default)


## Any machine: true if the key is set.
func state_has(key: String) -> bool:
	return _state.has(key)


const FORCED_MODE_KEY := "mode_forced"

## A mode forced by an env setting (DB_MODE=hard, DD_MODE=heroic...: bots, launchers, the arcade's What's New "try"):
## the game skips its mode pick. Host / local: the env value ("" when unset), shared as net state "mode_forced" so
## every machine agrees. TV machine: always the host's (its own env is ignored), so a forced mode is set on the HOST
## only (2026-11-12: Dungeon Delve needed DD_MODE on both machines; bots failed "mode picked" checks on forced modes).
## Bots ask the same thing with BotKit.mode_forced(net, key). tests/forced_mode_test.gd fails games and bots that
## read a *_MODE env directly.
func forced_mode(env_key: String) -> String:
	if mode == "client":
		return String(_state.get(FORCED_MODE_KEY, ""))
	var v := OS.get_environment(env_key)
	if v != "":
		state_set(FORCED_MODE_KEY, v)
	return v


## Any machine: a copy of the whole store (for debugging or a late UI build).
func state_all() -> Dictionary:
	return _state.duplicate(true)


## Host / local: erase every key (e.g. a new match). Erasures replicate like changes.
func state_clear() -> void:
	for k in _state.keys():
		if not str(k).begins_with("_"):  # engine keys (machine names, seat owners: core/who.gd) outlive a new match
			state_set(str(k), null)


func _flush_state(delta: float) -> void:
	if mode != "host" or _state_dirty.is_empty():
		return
	if not connected:
		_state_dirty.clear()  # a client that connects later gets everything in _state_full
		return
	_state_t -= delta
	if _state_t > 0.0:
		return
	_state_t = STATE_INTERVAL
	var changes := {}
	for k in _state_dirty:
		changes[k] = _state.get(k)  # null = erased
	_state_dirty.clear()
	LobbySend.all(self, &"_state_delta", [changes])


@rpc("authority", "call_remote", "reliable")
func _state_delta(changes: Dictionary) -> void:
	for k in changes:
		var key := str(k)
		var v: Variant = changes[k]
		if typeof(v) == TYPE_NIL:
			_state.erase(key)
		else:
			_state[key] = v
		state_changed.emit(key, v)


@rpc("authority", "call_remote", "reliable")
func _state_full(all: Dictionary) -> void:
	for k in _state.keys():
		if not all.has(k):
			_state.erase(k)
			state_changed.emit(str(k), null)
	for k in all:
		var key := str(k)
		var v: Variant = all[k]
		var same: bool = _state.has(key) and typeof(_state[key]) == typeof(v) and _state[key] == v
		_state[key] = v
		if not same:
			state_changed.emit(key, v)


# --- System messages (engine modules such as core/party.gd) ----------------------------

## Register a handler for engine messages of one kind: handler(args: Array). Kept per kind; freed
## nodes' handlers are dropped automatically. Re-registering the same Callable is a no-op.
func add_sys_handler(kind: String, handler: Callable) -> void:
	var list: Array = _sys_handlers.get(kind, [])
	if not list.has(handler):
		list.append(handler)
	_sys_handlers[kind] = list


## Host: send an engine message to one machine only.
func sys_send_to(peer: int, kind: String, args: Array) -> void:
	if mode == "host":
		LobbySend.one(self, peer, &"_sys_down", [kind, args])


## Send an engine message to the other machine(s) (host -> every client, or client -> host), reliably.
func sys_send(kind: String, args: Array) -> void:
	if not connected:
		return
	if mode == "host":
		LobbySend.all(self, &"_sys_down", [kind, args])
	elif mode == "client":
		_sys_up.rpc_id(1, kind, args)


@rpc("any_peer", "call_remote", "reliable")
func _sys_up(kind: String, args: Array) -> void:
	if mode != "host":
		return
	var from := multiplayer.get_remote_sender_id()
	if not machines.has(from):
		return  # turned away
	if kind == "_hello":
		var k := str(args[0]) if args.size() > 0 else "tv"
		var wanted := str(args[1]) if args.size() > 1 and str(args[1]) != "" else Machine.display_name(k)
		machines[from] = {"kind": k, "name": _unique_name(wanted, from)}
		var names: Dictionary = state_get("_names", {}).duplicate()
		names[1] = machine_name
		names[from] = machines[from].name
		state_set("_names", names)  # every machine can label every seat (core/who.gd)
		print("Net: machine %d is a %s (%s)" % [from, k, machines[from].name])
		if main != null and main.has_method("on_machine_joined"):
			main.on_machine_joined(from, machines[from].kind)
		machine_joined.emit(from, machines[from].kind)
		return
	sys_sender = from
	_sys_dispatch(kind, args)
	sys_sender = 0


@rpc("authority", "call_remote", "reliable")
func _sys_down(kind: String, args: Array) -> void:
	if mode != "client":
		return
	if kind == "_full":
		# The host's game takes no more machines: play on our own (no reconnect loop for this game).
		print("Net: the host's game is full (%d machine(s)), playing on this machine" % int(args[0]))
		Engine.set_meta("duo_full", get_tree().current_scene.scene_file_path if get_tree().current_scene else "")
		join_deadline = 0
		connected = false
		multiplayer.multiplayer_peer = null
		mode = "local"
		join_finished.emit(false)
		return
	if kind == "_pause":
		var paused: bool = bool(args[0])
		get_tree().paused = paused
		_track_pause()
		get_tree().call_group("pause_menu", "sync_remote_pause", paused)
		if main != null and main.has_method("on_pause_changed"):
			main.on_pause_changed(paused, int(args[1]))
			get_tree().call_group("pause_menu", "hide_game_banner")  # this machine's open menu already says PAUSED
		return
	if kind == "_run":
		if args.size() > 0:
			Telemetry.copy(str(args[0]))  # the host's RUN line, so this machine's log has it too
		return
	_sys_dispatch(kind, args)


func _sys_dispatch(kind: String, args: Array) -> void:
	var list: Array = _sys_handlers.get(kind, [])
	for h in list.duplicate():
		var c: Callable = h
		if c.is_valid():
			c.call(args)
		else:
			list.erase(h)


## Leave the current game and return both machines to the arcade picker.
func go_to_arcade() -> void:
	if has_meta("leaving"):
		return
	set_meta("leaving", true)
	if mode == "client" and connected:
		_request_arcade.rpc_id(1)
	elif mode == "host" and connected:
		LobbySend.all(self, &"_to_arcade")  # (call_local: .rpc() ran it here too)
		_to_arcade()
	else:
		_to_arcade()


@rpc("any_peer", "call_remote", "reliable")
func _request_arcade() -> void:
	if mode == "host":
		LobbySend.all(self, &"_to_arcade")
		_to_arcade()


@rpc("authority", "call_local", "reliable")
func _to_arcade() -> void:
	get_tree().paused = false
	# Let the message reach the other machine before this one drops the connection.
	get_tree().create_timer(0.4).timeout.connect(func() -> void:
		_close_old_peer()
		preload("res://core/safe_apply.gd").change_scene("res://arcade.tscn"))


# --- RPCs (same node path /root/Main/Net on both machines) -------------------

@rpc("authority", "call_remote", "unreliable_ordered")
func _snapshot(s: Array) -> void:
	if mode == "client" and main != null and main.has_method("apply_snapshot"):
		main.apply_snapshot(s)


@rpc("authority", "call_remote", "reliable")
func _event(kind: String, args: Array) -> void:
	if mode == "client" and _sticky.has(kind):
		if _sticky[kind] == null:  # tools/multibot.ts --late checks this line on a machine that joined late
			print("Net: got %s %d ms after joining" % [kind, Time.get_ticks_msec() - _joined_msec])
		_sticky[kind] = args
	if main != null and main.has_method("apply_event"):
		main.apply_event(kind, args)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _px_state(index: int, pos: Vector3, yaw: float, pitch: float) -> void:
	if mode != "host" or main == null or index <= 0 or index >= MAX_SLOTS:
		return
	if _classic_game():
		if index < main.players.size() and _seat_ok(index, "", []):
			main.players[index].apply_remote_state(pos, yaw, pitch)
	elif main.has_method("on_remote_state"):
		main.on_remote_state(index, pos, yaw, pitch)


@rpc("any_peer", "call_remote", "reliable")
func _px_action(index: int, action: String, args: Array) -> void:
	if mode != "host" or main == null or index <= 0 or index >= MAX_SLOTS:
		return
	if _classic_game():
		# Classic games (on_p2_action): the host must have created player index already.
		if index < main.players.size() and _seat_ok(index, action, args):
			main.on_p2_action(action, args, index)
		return
	_dispatch_request(index, action, args)


## Client -> host: net.request() from the TV machine.
@rpc("any_peer", "call_remote", "reliable")
func _px_request(slot: int, action: String, args: Array) -> void:
	if mode == "host" and slot > 0 and slot < MAX_SLOTS:
		_dispatch_request(slot, action, args)


## Classic many-machine games (core/classic_seats.gd on main.seats): does the sending machine own seat
## `index`? Other machines' state and actions are dropped here, so no player script needs its own check.
## Games without the helper accept everything, as before.
func _seat_ok(index: int, action: String, args: Array) -> bool:
	var seats = main.get("seats")
	return seats == null or not (seats is Object and seats.has_method("remote_ok")) or seats.remote_ok(index, action, args)


## A game written for the classic contract (players array + on_p2_action), like the first 17 games.
func _classic_game() -> bool:
	return main.has_method("on_p2_action") and "players" in main


## VR pause: a MENU button on the left wrist (tap it with the right hand, or point and pull the
## trigger), or the left menu / Y button where SteamVR passes them through. Runs even while paused.
## While paused, a PAUSED panel floats low and close in front, by the hands (core/vr_menu.gd, reach mode): a big
## RESUME (touch it, or point + pull the trigger) and "Back to the arcade...", which ASKS first (NO, keep playing /
## YES). Pressing MENU again resumes too (the panel says so). The wrist ARCADE button asks the same question.
## 2026-11-19 (a guest in the Frame): "do you aim at the resume?", MENU pressed again and again, and trying things
## left Kitchen Rush for the arcade (a held pull went there after 1.5 s), whose list then started Rhythm Band.
## Nothing leaves a game without that YES now (tests/vr_wrist_menu_test.gd).
func _check_vr_menu() -> void:
	_vr_clock += get_process_delta_time()
	if main == null:
		return
	var hl: XRController3D = null
	var hr = null
	var rig = main.get("vr_rig")  # core/vr_rig.gd
	if rig != null and is_instance_valid(rig) and rig.is_inside_tree() and rig.get("hand_l") != null:
		hl = rig.hand_l
		hr = rig.hand_r
	elif "players" in main and not main.players.is_empty() and main.players[0].get("vr") == true:
		hl = main.players[0].hand_l
		hr = main.players[0].get("hand_r")
	if hl == null or not is_instance_valid(hl):
		return
	var btn := _wrist_button(hl)
	var ws := 1.0  # games like Giant's Table scale the world (XROrigin3D.world_scale)
	if hl.get_parent() is XROrigin3D:
		ws = (hl.get_parent() as XROrigin3D).world_scale
	if btn != null:
		btn.position = VrRig.WRIST_MENU_OFFSET * ws  # well out beside the wrist: games put their own displays on the glove (Party Board coins, Duo Arena HP)
		btn.pixel_size = 0.0012 * ws
	var on_btn := false
	var trig := false
	if hr != null and btn != null:
		on_btn = VrRig.points_at(hr, btn.global_position, ws, 0.08, 0.07)
		trig = (rig.trigger_value() if rig != null and hl == rig.get("hand_l") else hr.get_float("trigger")) > 0.7
		btn.modulate = Color(1.0, 0.9, 0.3) if on_btn else Color(0.55, 0.95, 1.0)
	var touching: bool = hr != null and btn != null and (btn.global_position - hr.global_position).length() < 0.08 * ws
	# A touch has to be held briefly, so brushing past the wrist while busy doesn't pause.
	if touching:
		set_meta("touch_t", float(get_meta("touch_t", 0.0)) + get_process_delta_time())
	else:
		set_meta("touch_t", 0.0)
	var held_touch: bool = float(get_meta("touch_t", 0.0)) > 0.35
	var paused := get_tree().paused
	# Every trigger job here counts only a pull by where and when it STARTED (a held trigger is play:
	# shooting, popping, reeling). pull_start = this frame's fresh pull. pull_fresh = the pull still held
	# started after the pause began; a pause that begins under a held pull (the pull that paused, or
	# any other) makes it stale, so it can never count toward leaving (2026-11-11: a held trigger swept
	# across the wrist paused, then the same hold went to the arcade).
	var pull_start: bool = trig and not bool(get_meta("trig_was", false))
	if paused and not bool(get_meta("vr_paused_was", false)):
		set_meta("pull_fresh", false)
		set_meta("leave_t", 0.0)
	if pull_start:
		set_meta("pull_fresh", paused)
	set_meta("vr_paused_was", paused)
	# While paused, an ARCADE button appears above RESUME: touch it, or point at it and pull the
	# trigger, to go back to the arcade (Simon: "why can't I just press the menu's buttons?").
	var abtn := _wrist_arcade_button(hl)
	abtn.visible = paused
	if paused and hr != null and btn != null:
		abtn.position = btn.position + Vector3(0.0, 0.055, 0.0) * ws
		abtn.pixel_size = btn.pixel_size
		var to2: Vector3 = abtn.global_position - hr.global_position
		var on_arc := VrRig.points_at(hr, abtn.global_position, ws, 0.07, 0.06)
		if on_arc and on_btn:
			# Pointing between the two: the one closer to the ray wins.
			var fwd2: Vector3 = -hr.global_basis.z
			var to1: Vector3 = btn.global_position - hr.global_position
			var off1 := (to1 - fwd2 * to1.dot(fwd2)).length()
			var off2 := (to2 - fwd2 * to2.dot(fwd2)).length()
			if off1 < off2:
				on_arc = false
			else:
				on_btn = false
		abtn.modulate = Color(1.0, 0.9, 0.3) if on_arc else Color(1.0, 0.7, 0.55)
		btn.modulate = Color(1.0, 0.9, 0.3) if on_btn else Color(0.55, 0.95, 1.0)
		if to2.length() < 0.07 * ws:
			set_meta("arc_touch_t", float(get_meta("arc_touch_t", 0.0)) + get_process_delta_time())
		else:
			set_meta("arc_touch_t", 0.0)
		# A pull that starts on ARCADE (so after the pause began), or a touch held 0.3 s.
		if ((on_arc and pull_start) or float(get_meta("arc_touch_t", 0.0)) > 0.3) and not bool(get_meta("arc_asked", false)):
			print("Net: VR arcade button (asks first)")
			set_meta("arc_asked", true)
			_vr_pause_panel(true, hr, rig)
			_ask_leave()
		elif not (on_arc and trig) and float(get_meta("arc_touch_t", 0.0)) <= 0.0:
			set_meta("arc_asked", false)
	# While paused, a pull that STARTS on the button resumes only when released quickly, so a new pull
	# HELD while paused (even pointing near the wrist, e.g. with a fishing rod) goes to the arcade.
	# The pull that paused (still held) never resumes the moment it is released.
	var tap_resume := false
	if paused and on_btn and trig and (float(get_meta("btn_hold", 0.0)) > 0.0 or pull_start):
		set_meta("btn_hold", float(get_meta("btn_hold", 0.0)) + get_process_delta_time())
	elif float(get_meta("btn_hold", 0.0)) > 0.0:
		tap_resume = float(get_meta("btn_hold", 0.0)) < 0.5 and not trig
		set_meta("btn_hold", 0.0)
	# Pausing by pointing needs a FRESH pull that starts on the button: a held trigger sweeping
	# across the wrist is play, not a menu press.
	var down: bool = hl.is_button_pressed("menu_button") or hl.is_button_pressed("by_button") \
		or held_touch or (on_btn and pull_start and not paused) or tap_resume
	if has_meta("leaving"):
		down = false  # on the way to the arcade: a late trigger release must not pause again
	if down and not menu_was_down:
		# Say which path did it, so a pause nobody meant can be traced in a log.
		var why := "tap RESUME" if tap_resume else ("pull on MENU" if on_btn and pull_start and not paused \
			else ("touch MENU" if held_touch else "menu button"))
		_vr_toggle(why)
	# (No more "a pull HELD 1.5 s while paused leaves": a guest trying to resume pulled and held, 2026-11-19.)
	menu_was_down = down
	_vr_pause_panel(get_tree().paused, hr, rig)
	set_meta("trig_was", trig)
	if btn != null:
		btn.text = "RESUME" if get_tree().paused else "MENU"


## Pause / resume from VR (wrist MENU, the menu button, the panel's RESUME). A second toggle within VR_TOGGLE_GAP
## seconds is a bounce (one press read twice), not "resume".
func _vr_toggle(why: String) -> void:
	if _vr_clock - _vr_toggle_at < VR_TOGGLE_GAP:  # (game seconds: bot tests run faster than real time)
		print("Net: VR pause toggle ignored (%s, a bounce)" % why)
		return
	_vr_toggle_at = _vr_clock
	print("Net: VR pause toggled (%s)" % why)
	if main.has_method("toggle_vr_pause"):
		main.toggle_vr_pause()
	else:
		toggle_pause(0)


## The VR PAUSED panel: open while paused on this VR machine, gone when play goes on (any way: the panel, the
## wrist, MENU, the TV resuming) or the game is leaving.
func _vr_pause_panel(paused: bool, hr: Node3D, rig: Node) -> void:
	var is_open := vr_pause_menu != null and is_instance_valid(vr_pause_menu)
	if not paused or has_meta("leaving") or hr == null:
		if is_open:
			vr_pause_menu.close()
		vr_pause_menu = null
		return
	if is_open:
		return
	var cam: Node3D = rig.get("camera") if rig != null and rig.get("camera") != null else get_viewport().get_camera_3d()
	if cam == null or not cam.is_inside_tree():
		return
	var m: Node3D = VrMenu.new()
	m.name = "VrPauseMenu"
	m.process_mode = Node.PROCESS_MODE_ALWAYS
	# By the hands: half a metre out in front, at hand height (never below 0.6 m under the eyes), big rows.
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var ws := XRServer.world_scale
	var hands_y: float = hr.global_position.y
	var hl: Node3D = rig.get("hand_l") if rig != null else null
	if hl != null and is_instance_valid(hl):
		hands_y = (hands_y + hl.global_position.y) * 0.5
	var at: Vector3 = cam.global_position + fwd * VR_PAUSE_OUT * ws
	at.y = clampf(hands_y + 0.12 * ws, cam.global_position.y - 0.6 * ws, cam.global_position.y - 0.15 * ws)
	m.setup({"title": "PAUSED", "items": VR_PAUSE_ITEMS, "cam": cam, "hand": hr, "touch": true, "follow": false,
		"distance": VR_PAUSE_OUT, "position": at, "width": 0.8, "row_height": 0.2, "close_on_choose": false,
		"trigger_fn": func() -> float: return _vr_trigger(rig, hr)})
	m.chosen.connect(_on_vr_pause_choice)
	main.add_child(m)
	vr_pause_menu = m
	print("Net: VR pause panel open")


func _vr_trigger(rig: Node, hr: Node3D) -> float:
	if rig != null and is_instance_valid(rig) and rig.has_method("trigger_value"):
		return float(rig.call("trigger_value"))
	return (hr as XRController3D).get_float("trigger") if hr is XRController3D and is_instance_valid(hr) else 0.0


## Leaving the game always asks first (NO is where the hand already is).
func _ask_leave() -> void:
	if vr_pause_menu != null and is_instance_valid(vr_pause_menu):
		vr_pause_menu.setup({"title": "LEAVE THIS GAME?", "items": VR_LEAVE_ITEMS, "start": 0, "width": 0.8, "row_height": 0.2})
		print("Net: VR asks: leave this game?")


func _on_vr_pause_choice(id: String, _item: Dictionary) -> void:
	match id:
		"resume", "stay":
			_vr_toggle("panel " + id.to_upper())
		"arcade":
			_ask_leave()
		"leave":
			print("Net: VR leave confirmed")
			go_to_arcade()


func _wrist_arcade_button(hl: XRController3D) -> Label3D:
	var b := hl.get_node_or_null("WristArcade") as Label3D
	if b == null:
		b = Label3D.new()
		b.name = "WristArcade"
		b.text = "ARCADE"
		b.font_size = 40
		b.outline_size = 18
		b.pixel_size = 0.0012
		b.process_mode = Node.PROCESS_MODE_ALWAYS
		b.visible = false
		hl.add_child(b)
		preload("res://core/vr_layer.gd").mark(b)  # on the VR glove: never on the TV cameras
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_face_camera(b, cam)
	return b


func _wrist_button(hl: XRController3D) -> Label3D:
	var btn := hl.get_node_or_null("WristMenu") as Label3D
	if btn == null:
		btn = Label3D.new()
		btn.name = "WristMenu"
		btn.font_size = 40
		btn.outline_size = 18
		btn.pixel_size = 0.0012
		btn.no_depth_test = false
		btn.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		btn.process_mode = Node.PROCESS_MODE_ALWAYS
		hl.add_child(btn)
		preload("res://core/vr_layer.gd").mark(btn)  # on the VR glove: never on the TV cameras
		btn.position = Vector3(0.0, 0.07, 0.1)
	btn.no_depth_test = false  # (re)applied so buttons made before this fix also let the hand pass in front
	# No billboard in VR: each eye would see it turned differently (cross-eyed, Abigail/Simon).
	# Turn it towards the head once per frame instead; a Label3D reads from its +Z side.
	btn.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_face_camera(btn, cam)
	return btn


## Host: once a second, tell the home network which game is running (UDP broadcast on port + 2),
## so a TV still sitting in the arcade lobby can jump straight into it.
func _beacon(delta: float) -> void:
	if mode != "host":
		return
	set_meta("beacon_t", float(get_meta("beacon_t", 0.0)) - delta)
	if float(get_meta("beacon_t", 0.0)) > 0.0:
		return
	set_meta("beacon_t", 1.0)
	if not has_meta("beacon"):
		var udp := PacketPeerUDP.new()
		udp.set_broadcast_enabled(true)
		udp.set_dest_address("255.255.255.255", PORT + 2)
		set_meta("beacon", udp)
	var u: PacketPeerUDP = get_meta("beacon")
	var scene := get_tree().current_scene
	if scene != null and scene.scene_file_path != "":
		u.put_packet(("ARCADE_GAME " + scene.scene_file_path).to_utf8_buffer())


## "Claude:" captions from frame-say (addons/gdev/caption.gd, a dev tool that may be missing).
## Added once to the root so it survives game changes; created here because net.gd hot-reloads,
## so it switches on in a running game without a restart.
func _ensure_caption() -> void:
	var root := get_tree().root
	if not root.has_meta("vr_text_guard"):
		var g: Node = (load("res://core/vr_text_guard.gd") as GDScript).new()
		g.name = "VrTextGuard"
		root.set_meta("vr_text_guard", g)
		root.add_child.call_deferred(g)
	if root.has_meta("claude_caption") or not ResourceLoader.exists("res://addons/gdev/caption.gd"):
		return
	var c: Node = (load("res://addons/gdev/caption.gd") as GDScript).new()
	c.name = "ClaudeCaption"
	root.set_meta("claude_caption", c)
	root.add_child.call_deferred(c)


## The TV machine (no VR) runs fullscreen (Simon). Done once per launch, so F11/Alt+Enter still work.
func _ensure_fullscreen() -> void:
	var root := get_tree().root
	if root.has_meta("fullscreen_done") or DisplayServer.get_name() == "headless":
		return
	root.set_meta("fullscreen_done", true)
	var xr := XRServer.primary_interface
	if xr != null and xr.is_initialized():
		return  # the headset draws through OpenXR, not the window
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


## No mouse pointer over the TV picture (Simon); it comes back as soon as the mouse moves.
func _hide_tv_cursor() -> void:
	var root := get_tree().root
	if root.has_meta("cursor_hidden") or DisplayServer.get_name() == "headless":
		return
	root.set_meta("cursor_hidden", true)
	var xr := XRServer.primary_interface
	if xr == null or not xr.is_initialized():
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN


## TV machine playing on its own (it couldn't reach the headset when this game started): listen for the
## headset's "ARCADE_GAME <scene>" beacon and switch to that game as a client, so the TV and the
## headset never end up in different games (it happened twice on 2026-10-04).
func _follow_headset() -> void:
	if mode != "local" or not OS.has_environment("DUO_JOIN") or has_meta("following"):
		return
	if not get_meta("follow_udp", false) is PacketPeerUDP:  # (not has_meta: a hot-reloaded old build stored false)
		# The port may be taken (another TV machine on this computer): retry now and then. Never store
		# null in a meta: a null value ERASES it (get_meta then errors every frame).
		if Time.get_ticks_msec() < int(get_meta("follow_retry_ms", 0)):
			return
		var bound := PacketPeerUDP.new()
		if bound.bind(PORT + 2) != OK:
			set_meta("follow_retry_ms", Time.get_ticks_msec() + 2000)
			return
		set_meta("follow_udp", bound)
	# (a default + return: "get_meta 'follow_udp' missing" showed once in a VR sweep, 2026-11-11)
	var got: Variant = get_meta("follow_udp", false)
	if not got is PacketPeerUDP:
		return
	var udp := got as PacketPeerUDP
	while udp.get_available_packet_count() > 0:
		var msg := udp.get_packet().get_string_from_utf8()
		var sender := udp.get_packet_ip()
		if not msg.begins_with("ARCADE_GAME "):
			continue
		var scene := msg.substr(12)
		if Engine.get_meta("duo_full", "-") == scene:
			continue  # that game turned us away as full: keep playing here
		# A follow that failed backs off for a minute: retrying at once reloaded the game every 5 s and the TV
		# flashed black (2026-10-24: a Deck hosting Balloon Pop, the TV joining the Frame's address instead).
		if Time.get_ticks_msec() < int(Engine.get_meta("follow_block_until", 0)):
			continue
		print("Net: %s is playing %s; joining it" % [sender, scene])
		Engine.set_meta("follow_ip", sender)  # join() uses the machine that sent the beacon, not DUO_JOIN
		set_meta("following", true)
		udp.close()
		get_tree().paused = false
		# Code that waited while this game ran switches on before the next game loads (core/safe_apply.gd).
		preload("res://core/safe_apply.gd").change_scene(scene)
		return


## Turn a wrist button to face the head. Looking straight down at the wrist made the direction parallel to
## UP: looking_at gave a NaN basis, the button vanished, and reusing its (now NaN) scale kept it broken.
static func _face_camera(n: Node3D, cam: Camera3D) -> void:
	var d := n.global_position - cam.global_position
	if d.length() < 0.01:
		return
	var sc := n.global_basis.get_scale()
	if not sc.is_finite() or sc.length() < 0.001:
		sc = Vector3.ONE
	n.global_basis = preload("res://core/ui_kit.gd").face(d, Vector3.UP, cam.global_basis.y).scaled(sc)

