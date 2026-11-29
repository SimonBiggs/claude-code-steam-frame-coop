extends Node
## Launcher + lobby for the collection.
## - Steam Frame (OpenXR up, or DUO_HOST): hosts a lobby and shows the game list in VR.
## - TV (DUO_JOIN=<host>): joins the lobby and shows a controller-friendly picker.
## Whoever picks, both machines start the same game, which then does its own host/join.
## With a single game, ARCADE_GAME=<id>, or no lobby partner, it behaves like a plain local menu.

const GAMES := [
	{"id": "duo_arena", "multi": true, "cat": "action", "name": "DUO ARENA", "scene": "res://games/duo_arena/main.tscn",
		"blurb": "Neon first-person co-op arena shooter"},
	{"id": "ghost_lantern", "multi": true, "cat": "action", "name": "GHOST LANTERN", "scene": "res://games/ghost_lantern/main.tscn",
		"blurb": "Spooky-cute ghost hunt: VR lantern reveals ghosts, TV players vacuum them up"},
	{"id": "snowball_blitz", "multi": true, "cat": "action", "name": "SNOWBALL BLITZ", "scene": "res://games/snowball_blitz/main.tscn",
		"blurb": "Cosy snow-fort defence: throw real snowballs in VR, pack the walls on the TV"},
	{"id": "cannon_cove", "multi": true, "cat": "action", "name": "CANNON COVE", "scene": "res://games/cannon_cove/main.tscn",
		"blurb": "Pirate co-op: VR gunner aims the cannons, TV deckhands load them and patch leaks"},
	{"id": "kitchen_rush", "multi": true, "cat": "party", "name": "KITCHEN RUSH", "scene": "res://games/kitchen_rush/main.tscn",
		"blurb": "Co-op cooking chaos: VR chef chops and plates, TV runners fetch and serve"},
	{"id": "giants_table", "multi": true, "cat": "action", "name": "GIANT'S TABLE", "scene": "res://games/giants_table/main.tscn",
		"blurb": "Be a VR giant protecting a tiny tabletop village; TV players are the knights"},
	{"id": "rocket_workshop", "multi": true, "cat": "cosy", "name": "ROCKET WORKSHOP", "scene": "res://games/rocket_workshop/main.tscn",
		"blurb": "Cosy rocket puzzle: the VR pilot works the controls, the TV crew read the blueprints out loud"},
	{"id": "marble_maze", "multi": true, "cat": "sports", "name": "MARBLE MAZE", "scene": "res://games/marble_maze/main.tscn",
		"blurb": "Ball racing: VR tilts a giant tabletop maze, everyone on the TV is a marble"},
	{"id": "hide_and_seek", "multi": true, "cat": "party", "name": "HIDE AND SEEK", "scene": "res://games/hide_and_seek/main.tscn",
		"blurb": "VR seeker with a torch; TV hiders sneak or disguise as lamps, plants and boxes"},
	{"id": "block_builders", "multi": true, "cat": "cosy", "name": "BLOCK BUILDERS", "scene": "res://games/block_builders/main.tscn",
		"blurb": "VR giant builds bridges and springs; tiny TV runners race to the flag"},
	{"id": "dragon_rider", "multi": true, "cat": "action", "name": "DRAGON RIDER", "scene": "res://games/dragon_rider/main.tscn",
		"blurb": "VR steers a friendly dragon with the reins; TV gunners pop balloons from its back"},
	{"id": "bee_garden", "multi": true, "cat": "cosy", "name": "BEE GARDEN", "scene": "res://games/bee_garden/main.tscn",
		"blurb": "Cosy, no fighting: VR gardener plants and waters, TV bees make honey"},
	{"id": "paint_and_guess", "multi": true, "cat": "party", "name": "PAINT AND GUESS", "scene": "res://games/paint_and_guess/main.tscn",
		"blurb": "VR paints a secret word in the air; TV players race to guess it"},
	{"id": "rhythm_band", "multi": true, "cat": "party", "name": "RHYTHM BAND", "scene": "res://games/rhythm_band/main.tscn",
		"blurb": "VR drums with your hands; TV players hit notes on their highways"},
	{"id": "penalty_shootout", "multi": true, "cat": "sports", "name": "PENALTY SHOOTOUT", "scene": "res://games/penalty_shootout/main.tscn",
		"blurb": "VR goalkeeper saves with big gloves; TV strikers aim, power up and bend shots"},
	{"id": "fishing_lake", "multi": true, "cat": "cosy", "name": "FISHING LAKE", "scene": "res://games/fishing_lake/main.tscn",
		"blurb": "Relaxing: VR casts and reels from the jetty; TV rowers herd fish and net treasure"},
	{"id": "kart_race", "multi": true, "cat": "sports", "name": "KART RACE", "scene": "res://games/kart_race/main.tscn",
		"blurb": "VR turns a real steering wheel; TV racers drive in split screen, with items and ramps"},
	{"id": "tiny_town_tycoon", "multi": true, "cat": "cosy", "name": "TINY TOWN TYCOON", "scene": "res://games/tiny_town_tycoon/main.tscn",
		"blurb": "Build a cosy toy town together: the mayor places the buildings, the drivers bring it to life"},
	{"id": "party_board", "multi": true, "cat": "party", "name": "PARTY BOARD", "scene": "res://games/party_board/main.tscn",
		"blurb": "A Mario-Party-style board game on a diorama island: roll, hop, shop and duel for STARS, with a minigame after every round"},
	{"id": "mech_titans", "multi": true, "cat": "action", "name": "MECH TITANS", "scene": "res://games/mech_titans/main.tscn",
		"blurb": "Giant robot vs cute kaiju: VR pilot punches and beams from the cockpit, TV jets, trucks, drones and tanks support"},
	{"id": "roller_coaster", "multi": true, "cat": "cosy", "name": "COASTER CREW", "scene": "res://games/roller_coaster/main.tscn",
		"blurb": "VR builds a roller coaster with their hands on a tabletop park; TV players ride it, hands up!"},
	{"id": "mini_golf_party", "multi": true, "cat": "sports", "name": "MINI GOLF PARTY", "scene": "res://games/mini_golf_party/main.tscn",
		"blurb": "Life-size mini golf in a sunny garden: swing a real putter in VR or aim and hold A on the TV, and everyone putts at once!"},
	{"id": "obstacle_rush", "multi": true, "cat": "party", "name": "OBSTACLE RUSH", "scene": "res://games/obstacle_rush/main.tscn",
		"blurb": "Race jelly-bean runners over a bouncy toy course while the VR giant lobs beach balls!"},
	{"id": "starship_crew", "multi": true, "cat": "action", "name": "STARSHIP CREW", "scene": "res://games/starship_crew/main.tscn",
		"blurb": "Fly the little starship through glowing rings while the crew zaps space rocks and silly aliens all the way home!"},
	{"id": "dungeon_delve", "multi": true, "cat": "action", "name": "DUNGEON DELVE", "scene": "res://games/dungeon_delve/main.tscn",
		"blurb": "Soot the grumpy dragon took Cinder's treasure! New: a 10-minute QUICK DIVE, and Cinder's sparks to catch between floors - every run a new build"},
	{"id": "crystal_saga", "multi": true, "cat": "action", "name": "CRYSTAL SAGA", "scene": "res://games/crystal_saga/main.tscn",
		"blurb": "Be the hero in VR! Swing your sword, raise your hand for magic, and restore the Crystal of Light with your party."},
	{"id": "balloon_pop", "multi": true, "cat": "party", "name": "BALLOON POP", "scene": "res://games/balloon_pop/main.tscn",
		"blurb": "Pop the balloons floating up all around you: VR punches and squeezes, TV players run and jump!"},
	{"id": "sheep_round_up", "multi": true, "cat": "cosy", "name": "SHEEP ROUND-UP", "scene": "res://games/sheep_round_up/main.tscn",
		"blurb": "Sheepdogs herd, the giant farmer scoops - get every fluffy sheep into the pen!"},
	{"id": "fruit_catch", "multi": true, "cat": "party", "name": "FRUIT CATCH", "scene": "res://games/fruit_catch/main.tscn",
		"blurb": "Shake the giant tree and catch the falling fruit in your baskets!"},
	{"id": "whack_a_mole", "multi": true, "cat": "party", "name": "WHACK-A-MOLE", "scene": "res://games/whack_a_mole/main.tscn",
		"blurb": "Silly moles pop out of a big table: bonk them with a giant mallet or a tiny hammer!"},
	{"id": "tower_stack", "multi": true, "cat": "party", "name": "TOWER STACK", "scene": "res://games/tower_stack/main.tscn",
		"blurb": "Build the tallest tower together: helpers push jelly blocks to the bouncy pad, the giant stacks them high."},
	{"id": "elemental_bender", "multi": true, "cat": "action", "name": "ELEMENTAL BENDER", "scene": "res://games/elemental_bender/main.tscn",
		"blurb": "Help Kiko the temple fox! Bend air, water, earth and fire to stop the Shadow Raiders and grow the Spirit Tree."},
	{"id": "treasure_dig", "multi": true, "cat": "party", "name": "TREASURE DIG", "scene": "res://games/treasure_dig/main.tscn",
		"blurb": "Dig up treasure on a sandy island while the VR giant's magic telescope shows where it hides!"},
	{"id": "paper_planes", "multi": true, "cat": "party", "name": "PAPER PLANES", "scene": "res://games/paper_planes/main.tscn",
		"blurb": "Help Pip the post bird fly lost letters home! Fly the hoops and build the valley."},
	{"id": "bubble_bath", "multi": true, "cat": "party", "name": "BUBBLE BATH", "scene": "res://games/bubble_bath/main.tscn",
		"blurb": "Steer tiny boats to round up rubber ducks and sail them down the plug-hole, while the giant splashes up waves."},
	{"id": "snowman_maker", "multi": true, "cat": "cosy", "name": "SNOWMAN MAKER", "scene": "res://games/snowman_maker/main.tscn",
		"blurb": "Help Tumble the penguin get the village ready for the Winter Fair! Roll, stack and dress snowmen - give the visitors the hat they wish for."},
	{"id": "sky_bots", "multi": true, "cat": "adventure", "name": "SKY BOTS", "scene": "res://games/sky_bots/main.tscn",
		"blurb": "Hop, hover and punch through floating sky islands as little robots - the VR giant lifts platforms and flicks grumbles!"},
	{"id": "dodge_ball", "multi": true, "cat": "party", "name": "SOFT DODGEBALL", "scene": "res://games/dodge_ball/main.tscn",
		"blurb": "A friendly VR giant throws squishy balls; dodge them and bop the target on his belly!"},
	# Finished 2026-10-24 but reading-based: hidden until the family says yes (.backlog.md). Uncomment to show.
	# {"id": "quiz_show", "multi": true, "cat": "party", "name": "QUIZ SHOW", "scene": "res://games/quiz_show/main.tscn",
	# 	"blurb": "A TV quiz for the whole family: pick a level, answer with the coloured buttons, guess the hidden picture!"},
	# {"id": "mystery_manor", "multi": true, "cat": "adventure", "name": "MYSTERY MANOR", "scene": "res://games/mystery_manor/main.tscn",
	# 	"blurb": "Something is missing! Find the sparkly clues in a spooky old house, then catch who did it."},
]
## Tabs on the TV (LB/RB) and in VR (stick left/right). Empty categories are hidden.
const CATEGORIES := [
	# What's New (arcade/whats_new.gd): a picture board of what changed in the games lately, a sparkly NEW! on what
	# nobody in the family has opened yet. First, so a fresh arcade with news opens on it (else on the HALL).
	{"id": "new", "name": "NEW!", "color": Color(1.0, 0.95, 0.55)},
	# The big games (asked for by the kids, 2026-11-15): only games with about 10 HOURS of unique, non-repeating play
	# (a story, many different places, unlocks, saves). A game joins with "in_depth": true next to its "cat" in GAMES
	# (a short hour estimate beside it); a deep but repetitive loop doesn't count. Shown even with no games yet
	# ("always"), with the "empty" line instead of cards. 2026-11-15 count of unique play (levels, bosses, story,
	# unlocks read from each game's code): none reaches 10 h yet. Biggest: Dungeon Delve 4-6 h, Mech Titans 4-5 h,
	# Crystal Saga 3-4 h, Party Board 3-4 h, Duo Arena 2.5-3.5 h, Marble Maze 2.5-3.5 h; most others 1-3 h.
	{"id": "in_depth", "name": "IN-DEPTH", "color": Color(0.55, 1.0, 0.85), "always": true,
		"empty": "No games here yet!\nThis is for the BIG games:\nabout 10 hours of new things to play."},
	# The Family Trophy Hall (arcade/hall.gd): every story game's friend, how far the family grew it, today's golden
	# stars. First, so it's what a fresh arcade shows. A filter like 1 PLAYER: games with a games/<game>/progress.gd.
	{"id": "hall", "name": "HALL", "color": Color(1.0, 0.82, 0.3)},
	{"id": "action", "name": "ACTION", "color": Color(1.0, 0.45, 0.35)},
	{"id": "adventure", "name": "ADVENTURE", "color": Color(0.65, 0.5, 1.0)},
	{"id": "party", "name": "PARTY", "color": Color(1.0, 0.8, 0.3)},
	{"id": "sports", "name": "SPORTS & RACING", "color": Color(0.35, 0.9, 0.5)},
	{"id": "cosy", "name": "COSY & PUZZLE", "color": Color(0.45, 0.8, 1.0)},
	# A filter, not a home category: every game one person can play (SOLO below), made-for-solo ones first.
	{"id": "solo", "name": "1 PLAYER", "color": Color(1.0, 0.6, 0.85)},
]
## Playable by ONE player (Simon, 2026-10-24: a "supports single player" tier and filter). 2 = made for solo (a solo
## mode or CPU partners; a ★ badge on the card), 1 = works alone but best with friends, missing = needs people
## (Hide and Seek, Paint and Guess). From dev.soloCheck() (every game played offscreen with one pad) + each game's
## own solo features. One table so it lives in one place.
const SOLO := {
	"bee_garden": 2, "block_builders": 2, "dodge_ball": 2, "dragon_rider": 2, "duo_arena": 2, "elemental_bender": 2,
	"ghost_lantern": 2, "giants_table": 2, "kart_race": 2, "kitchen_rush": 2, "marble_maze": 2, "obstacle_rush": 2,
	"party_board": 2, "penalty_shootout": 2, "rocket_workshop": 2, "roller_coaster": 2, "snowball_blitz": 2,
	"snowman_maker": 2, "starship_crew": 2, "treasure_dig": 2, "paper_planes": 2, "sky_bots": 2, "dungeon_delve": 2,
	"balloon_pop": 1, "bubble_bath": 1, "cannon_cove": 1, "crystal_saga": 1, "fishing_lake": 1,
	"fruit_catch": 1, "mech_titans": 1, "mini_golf_party": 1, "rhythm_band": 1,
	"sheep_round_up": 1, "tiny_town_tycoon": 1, "tower_stack": 1, "whack_a_mole": 1, "quiz_show": 1, "mystery_manor": 1,
}
const VrText := preload("res://core/vr_text.gd")
const SafeApply := preload("res://core/safe_apply.gd")
const Machine := preload("res://core/machine.gd")
const Who := preload("res://core/who.gd")
const LobbySend := preload("res://core/lobby_send.gd")  # RPCs only to machines still connected (never .rpc() in the lobby)
const Hall := preload("res://arcade/hall.gd")
const Progress := preload("res://core/progress.gd")
const WhatsNew := preload("res://arcade/whats_new.gd")
const DEFAULT_PORT := 7777
const JOIN_TIMEOUT_MS := 5000

# The lobby listens one port above the games, so a TV still looking for the lobby never
# connects to a game that's already running on the headset.
var port: int = (int(OS.get_environment("DUO_PORT")) if OS.has_environment("DUO_PORT") else DEFAULT_PORT) + 1
var mode := "local"  # "local", "host", "client"
var selected := 0
var join_deadline := 0
var status: Label
var buttons: Array[Button] = []  # (old menu; kept so a hot reload of an older arcade still works)
var cards: Dictionary = {}  # game index -> Button, for the category on screen
var cat := 0  # index into tabs()
var cat_id := ""  # CATEGORIES id of the tab on screen: what a rebuild keeps (tabs() indices shift when NEW! comes or goes)
var tab_bar: HBoxContainer
var grid: GridContainer
var vr_stick_x_ready := true
var vr_list: Label3D
var vr_cam: XRCamera3D
var hand_r: XRController3D
var stick_ready := true
var trigger_was := true  # a trigger still held from leaving a game must be released first
var starting := false
var pending_start := -1  # lobby host: a start waiting until every machine has the same code (core/safe_apply.gd)
# Many machines (2026-10-24): any number of TV machines / Decks / Frames share one lobby. DUO_JOIN=auto finds
# a lobby (or game) from its LAN beacon; with nobody hosting, this machine hosts a flat lobby (no VR) and the
# others find it. The lobby host picks each game's host when it starts (a Frame if there is one, else itself)
# and tells everyone whom to join, so TV + Decks, or just two Decks, play together without the Frame.
const MAX_LOBBY_MACHINES := 32  # ENet allows 4095; games are limited by seats, not machines
const FIND_SECONDS := 2.2
var machines := {}  # lobby host: peer -> {"kind": String, "ip": String}
var my_kind: String = preload("res://core/machine.gd").kind()
var _lobby_names: Array = []  # lobby host: the names last shown (to say who joined / left)
var _lobby_names_seen := false
var host_has_vr := false
var lobby_id := randi()  # flat hosts that start together: the higher id gives way
var _finding := 0.0  # seconds left looking for a lobby before hosting one
## Counters for tests (tests/arcade_lobby_bot.gd): menu rebuilds, selections sent / received. A storm of either is the
## sign of machines echoing each other's choices.
var stats := {"show_category": 0, "sync_out": 0, "sync_in": 0, "relay": 0, "hall": 0}
var _sel_seq := 0  # how many choices this machine has sent (see _sync_selection)
## Family Trophy Hall data (core/progress.gd rows): this machine's saves (read once, when first needed) and what the
## lobby says the rest of the family has (one family: each game as far as anyone grew it).
var hall_mine := {}
var hall_net := {}
var hall_ready := false  # every game's progress.gd loaded (a few a frame: startup stays fast) and the saves read
var hall_ms := 0.0  # how long reading the saves took
var _hall_auto := -1  # a fresh arcade's first highlighted hall game (re-picked once the hall knows today's stars)
var hall_wall: Sprite3D  # VR picture wall
var _hall_wall_t := 0.0
## What's New (arcade/whats_new.gd): entry ids anyone in the family opened (this machine's save + the lobby's), the
## VR wall, and the "try this" a tile asked for (env for the game it starts: {"game": id, "env": {...}}).
var _news_seen := {}
var _news_loaded := false
var news_wall: Sprite3D
var _news_try := {}


func _ready() -> void:
	get_tree().paused = false  # the lobby must never start paused (a game can leave the tree paused)
	SafeApply.ensure()  # deploys switch on only here in the menu, all lobby machines together
	_restore_menu_state()
	XRServer.world_scale = 1.0  # a game (Giant's Table) may have left the world scaled up
	var wanted := OS.get_environment("ARCADE_GAME") if OS.has_environment("ARCADE_GAME") else ""
	# ARCADE_GAME only picks the FIRST game: coming back to the arcade must show the lobby, not
	# start that game again.
	if get_tree().root.has_meta("arcade_auto_started"):
		wanted = ""
	elif wanted != "":
		get_tree().root.set_meta("arcade_auto_started", true)
	if wanted != "" or GAMES.size() == 1:
		_launch(_index_of(wanted))
		return
	var xr := XRServer.find_interface("OpenXR")
	if xr != null and xr.is_initialized():
		my_kind = "frame"
	if not OS.has_environment("DUO_JOIN_ORIGINAL"):
		# How this machine networks comes from core/machine.gd: by default "auto" (play locally at once, keep looking
		# for other devices). A VR host still hosts (below); DUO_JOIN / DUO_SOLO override.
		var target := preload("res://core/machine.gd").join_target()
		if my_kind == "frame" or OS.has_environment("DUO_HOST"):
			target = OS.get_environment("DUO_JOIN") if OS.has_environment("DUO_JOIN") else ""
		OS.set_environment("DUO_JOIN_ORIGINAL", target)
		OS.set_environment("DUO_HOST_ORIGINAL", "1" if OS.has_environment("DUO_HOST") else "")
	# Each lobby visit starts from how the machine was launched (a game may have changed these).
	_restore_env()
	Engine.set_meta("duo_full", "-")
	preload("res://core/ui_kit.gd").ensure_pad_ui_actions()  # pad A/B in the lobby's focus-driven menu  # a game that was full last time may have room now
	if OS.get_environment("DUO_JOIN") == "auto":
		_finding = FIND_SECONDS  # _process listens for a lobby, then hosts one if nobody answers
	elif (xr != null and xr.is_initialized()) or OS.has_environment("DUO_HOST"):
		_host_lobby(xr != null and xr.is_initialized())
	elif OS.has_environment("DUO_JOIN"):
		_join_lobby(OS.get_environment("DUO_JOIN"))
	_build_tv_menu()


func _index_of(id: String) -> int:
	for i in GAMES.size():
		if GAMES[i].id == id:
			return i
	return 0


# --- Lobby networking ----------------------------------------------------------

func _restore_env() -> void:
	for k in ["DUO_JOIN", "DUO_HOST"]:
		var v := OS.get_environment(k + "_ORIGINAL")
		if v == "":
			OS.unset_environment(k)
		else:
			OS.set_environment(k, v)
	OS.unset_environment("DUO_FLAT_HOST")
	var tried: Array = get_tree().root.get_meta("news_try_env", []) if get_tree().root.has_meta("news_try_env") else []
	for k in tried:  # a What's New "try this" is for the one game it started
		OS.unset_environment(String(k))
	get_tree().root.remove_meta("news_try_env")


func _host_lobby(with_vr: bool) -> void:
	var peer := ENetMultiplayerPeer.new()
	if peer.create_server(port, MAX_LOBBY_MACHINES) != OK:
		print("Arcade: lobby port busy, picking locally")
		return
	mode = "host"
	host_has_vr = with_vr
	# Joiners only talk to the host (it passes things on itself), so no relaying between them: with it on, a joiner
	# leaving for a game made the host tell the others, who had just left too ("Unable to send packet on channel 0").
	if multiplayer is SceneMultiplayer:
		(multiplayer as SceneMultiplayer).server_relay = false
	multiplayer.multiplayer_peer = peer
	if not multiplayer.peer_connected.is_connected(_on_lobby_peer_joined):  # (hosting again: connect once)
		multiplayer.peer_connected.connect(_on_lobby_peer_joined)
	if not multiplayer.peer_disconnected.is_connected(_on_lobby_peer_left):
		multiplayer.peer_disconnected.connect(_on_lobby_peer_left)
	if with_vr:
		_build_vr_view()
	print("Arcade: lobby hosting on %d" % port)


func _on_lobby_peer_joined(id: int) -> void:
	if mode != "host":
		return
	var ip := ""
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		ip = (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(id).get_remote_address()
	machines[id] = {"kind": "tv", "ip": ip}
	_lobby_status()
	LobbySend.one(self, id, &"_sync_selection", [selected, 1, 0])  # the newcomer shows what everyone has chosen
	LobbySend.one(self, id, &"_hall_data", [Progress.pack(hall_rows())])  # and the family's Trophy Hall
	LobbySend.one(self, id, &"_news_seen_rpc", [WhatsNew.pack(news_seen())])  # and which news the family has opened


func _on_lobby_peer_left(id: int) -> void:
	machines.erase(id)
	_lobby_status()


func _lobby_status() -> void:
	# WHO is here, by name (core/who.gd): "David joined! TV, David and Simon are here: pick a game!"
	var names: Array = [Machine.display_name(my_kind)]
	for id in machines:
		if machines[id].has("name"):  # (a machine is named once its hello arrives)
			names.append(str(machines[id].name))
	var news: Array[String] = []
	for n in names:
		if not n in _lobby_names:
			news.append(Who.joined(n))
	for n in _lobby_names:
		if not n in names:
			news.append(Who.left(n))
	_lobby_names = names
	var line := "Pick a game!" if names.size() < 2 else "%s are here: pick a game!" % Who.names_line(names)
	if not news.is_empty() and _lobby_names_seen:
		line = " ".join(news) + "  " + line
	_lobby_names_seen = true
	print("Arcade: " + line)
	_set_status(line)
	if mode == "host" and not machines.is_empty():
		LobbySend.all(self, &"_lobby_who", [line])  # (not to a machine that is leaving too)


## Lobby host -> every machine: the same "who is here" line on every screen.
@rpc("authority", "call_remote", "reliable")
func _lobby_who(line: String) -> void:
	_set_status(line)


## A joining machine says what it is (tv, deck, frame) and its name ("David": core/machine.gd) so the lobby can
## pick game hosts and say who is here.
@rpc("any_peer", "call_remote", "reliable")
func _hello(kind: String, who: String = "") -> void:
	var id := multiplayer.get_remote_sender_id()
	if mode == "host" and machines.has(id):
		machines[id].kind = kind
		machines[id].name = _unique_lobby_name(who if who != "" else Machine.display_name(kind), id)
		_lobby_status()


## "Deck", "Deck 2"...: two machines with the same name still read apart.
func _unique_lobby_name(wanted: String, id: int) -> String:
	var taken: Array = [Machine.display_name(my_kind)]
	for other in machines:
		if other != id and machines[other].has("name"):
			taken.append(str(machines[other].name))
	var nm := wanted
	var n := 2
	while nm in taken:
		nm = "%s %d" % [wanted, n]
		n += 1
	return nm


## Lobby host: who hosts this game? A Frame (VR) if there is one, else this machine as a flat host.
## Returns "" for this machine, or the address of the machine that should host.
func _pick_game_host() -> String:
	if host_has_vr:
		return ""
	for id in machines:
		if machines[id].kind == "frame" and machines[id].ip != "":
			return machines[id].ip
	return ""


func _join_lobby(address: String) -> void:
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client(address, port) != OK:
		return
	mode = "client"
	multiplayer.multiplayer_peer = peer
	join_deadline = Time.get_ticks_msec() + JOIN_TIMEOUT_MS
	# Named methods, checked one by one: other nodes listen to the same signals (core/lan_update.gd), so "anyone
	# connected?" said yes after a game and the arcade never heard its own connection (joiners dropped out of the
	# lobby every 5 s).
	if not multiplayer.connected_to_server.is_connected(_on_lobby_connected):
		multiplayer.connected_to_server.connect(_on_lobby_connected)
	if not multiplayer.connection_failed.is_connected(_lobby_offline):
		multiplayer.connection_failed.connect(_lobby_offline)
	if not multiplayer.server_disconnected.is_connected(_lobby_offline):
		multiplayer.server_disconnected.connect(_lobby_offline)
	print("Arcade: joining lobby at %s:%d" % [address, port])


func _on_lobby_connected() -> void:
	join_deadline = 0
	_hello.rpc_id(1, my_kind, Machine.display_name(my_kind))
	if hall_ready:  # (else it's sent once loaded)
		_hall_data.rpc_id(1, Progress.pack(hall_mine))  # this machine's progress joins the family's
	_news_seen_rpc.rpc_id(1, WhatsNew.pack(news_seen()))
	_set_status("Connected: pick a game!")
	if OS.has_environment("ARCADE_AUTOPICK"):  # headless tests
		_start_everywhere(int(OS.get_environment("ARCADE_AUTOPICK")))


func _lobby_offline() -> void:
	if mode != "client":
		return
	join_deadline = 0
	_close_peer()
	mode = "local"
	if OS.get_environment("DUO_JOIN_ORIGINAL") == "auto":
		_finding = FIND_SECONDS  # look again, then host a lobby ourselves
	_set_status("No VR player found yet (still looking…). You can also play on the TV")


## True once the lobby connection is up (a joiner's peer exists while it is still connecting, and an RPC sent then
## only logs "Trying to call an RPC via a multiplayer peer which is not connected").
func _lobby_connected() -> bool:
	var p := multiplayer.multiplayer_peer
	return p != null and not p is OfflineMultiplayerPeer and p.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _close_peer() -> void:
	var old := multiplayer.multiplayer_peer
	if old != null and not old is OfflineMultiplayerPeer:
		old.close()
	multiplayer.multiplayer_peer = null
	if multiplayer is SceneMultiplayer:
		(multiplayer as SceneMultiplayer).server_relay = true  # (the default, for the games)


func _exit_tree() -> void:
	_close_peer()
	# Back in the menu (after a game, or the menu scene reloaded by a deploy): the same tab and game highlighted.
	get_tree().root.set_meta("arcade_menu_state", {"selected": selected, "cat": cat, "cat_id": cat_id})


func _restore_menu_state() -> void:
	var st = get_tree().root.get_meta("arcade_menu_state") if get_tree().root.has_meta("arcade_menu_state") else null
	if st is Dictionary:
		selected = clampi(int(st.get("selected", 0)), 0, GAMES.size() - 1)
		cat = int(st.get("cat", 0))
		cat_id = str(st.get("cat_id", ""))
	elif OS.has_environment("DUO_RESUME_GAME"):
		# Restarted by core/vr_watch.gd (VR stopped / rejoined): the game they were playing is picked again.
		var id := OS.get_environment("DUO_RESUME_GAME")
		OS.unset_environment("DUO_RESUME_GAME")
		for i in GAMES.size():
			if str(GAMES[i].id) == id:
				selected = i
				cat = -1  # _build_tv_menu picks its tab (and skips the fresh-arcade Trophy Hall start)
				print("Arcade: back on %s (restarted by core/vr_watch.gd)" % id)
				get_tree().root.set_meta("arcade_menu_state", {"selected": selected, "cat": cat})


@rpc("any_peer", "call_remote", "reliable")
func _request_start(index: int) -> void:
	if mode == "host":
		_start_everywhere(index)


@rpc("authority", "call_local", "reliable")
func _start(index: int, game_host: String = "", lobby_ip: String = "") -> void:
	# The lobby host chose who hosts this game: "" = the lobby host itself (reach it at the lobby's address).
	var me_hosting := (mode == "host" and game_host == "") or (game_host != "" and game_host == lobby_ip)
	var flat := game_host == "" and not host_has_vr and mode == "host" or (mode == "client" and game_host == "" and not bool(get_meta("lobby_vr", false)))
	if flat and not bool(GAMES[clampi(index, 0, GAMES.size() - 1)].get("multi", false)):
		# Not converted to many machines / flat hosts yet: every machine plays this game on its own.
		OS.unset_environment("DUO_HOST")
		OS.unset_environment("DUO_JOIN")
		_launch(index)
		return
	if mode == "host" and game_host == "":
		if not host_has_vr:
			OS.set_environment("DUO_HOST", "1")
			OS.set_environment("DUO_FLAT_HOST", "1")
		OS.unset_environment("DUO_JOIN")
	elif me_hosting:
		OS.set_environment("DUO_HOST", "1")
		OS.unset_environment("DUO_JOIN")
	elif mode == "client":
		OS.unset_environment("DUO_HOST")
		OS.set_environment("DUO_JOIN", game_host if game_host != "" else _lobby_address())
	_launch(index)


## Client: the lobby host's address (what we connected to).
func _lobby_address() -> String:
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		var p := (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(1)
		if p:
			return p.get_remote_address()
	return OS.get_environment("DUO_JOIN")


## One shared selection for every machine in the lobby. The lobby host puts all choices in ONE order: a joiner's own
## choice goes only to the host, which applies it and passes it on to everyone (the chooser too), so every machine
## ends on the host's last word. Before, each machine told all the others directly: two machines choosing at the same
## moment each got the other's choice last and stayed apart for good (tests/arcade_lobby_bot.gd, 2026-10-24).
## origin/seq: who chose and their count, so a joiner skips its own older choices coming back while it moves on.
## Reliable: a lost last choice would leave the machines apart.
@rpc("any_peer", "call_remote", "reliable")
func _sync_selection(index: int, origin: int = 0, seq: int = 0) -> void:
	stats.sync_in += 1
	if mode == "host":
		_select(index, false)
		stats.relay += 1
		LobbySend.all(self, &"_sync_selection", [selected, origin if origin != 0 else multiplayer.get_remote_sender_id(), seq])
		return
	if multiplayer.get_remote_sender_id() != 1:
		return  # only the lobby host's order counts
	if origin == multiplayer.get_unique_id() and seq < _sel_seq:
		return  # one of our own earlier choices coming back: we have moved on since
	_select(index, false)


func _start_everywhere(index: int) -> void:
	if mode == "host" and not SafeApply.start_ok():
		# A deploy is still reaching a lobby machine (or waits to switch on): start once everyone has the same code.
		if pending_start < 0:
			_set_status("Getting the newest version on every machine...")
		pending_start = index
		return
	pending_start = -1
	if mode == "host":
		var game_host := _pick_game_host()
		# Each client needs the chosen host's address; a machine that is itself the chosen host sees its own
		# address there (lobby_ip = its address as the lobby sees it).
		for id in machines:
			LobbySend.one(self, id, &"_start", [index, game_host, machines[id].ip])
		_start(index, game_host, "")
	elif mode == "client":
		if _lobby_connected():  # (still connecting: the lobby can't hear us yet)
			_request_start.rpc_id(1, index)
	else:
		_launch(index)


## Close the lobby connection and load the game; the game sets up its own networking.
func _launch(index: int) -> void:
	if starting:
		return
	# Code that arrived while playing / in the menu switches on first, so the game starts on one version. The switch
	# happens at the end of this frame (this script may be one of the files); launch again a moment later.
	if SafeApply.flush():
		get_tree().create_timer(0.15).timeout.connect(_launch.bind(index))
		return
	starting = true
	var game: Dictionary = GAMES[clampi(index, 0, GAMES.size() - 1)]
	print("Arcade: starting %s" % game.name)
	_apply_news_try(str(game.id))
	# The host keeps the lobby open briefly so the "start" message reaches the TV before it closes;
	# the TV waits a little longer so the host's game is listening by the time it joins.
	var delay := 0.4 if mode == "host" else (0.9 if mode == "client" else 0.1)
	if mode == "client":
		_close_peer()
	if get_meta("lobby_udp", false) is PacketPeerUDP:
		(get_meta("lobby_udp") as PacketPeerUDP).close()
		remove_meta("lobby_udp")
	get_tree().create_timer(delay).timeout.connect(func() -> void:
		_close_peer()
		preload("res://core/telemetry.gd").game_started()  # a RUN line without its own "secs" is timed from here
		get_tree().change_scene_to_file(game.scene))


func _process(_delta: float) -> void:
	if not has_meta("pad_ui"):  # here, not only in _ready: a hot-reloaded arcade gets it too
		set_meta("pad_ui", true)
		preload("res://core/ui_kit.gd").ensure_pad_ui_actions()
	_lobby_net(_delta)
	_hall_load_step()
	_ensure_shared_nodes()
	if pending_start >= 0 and not starting:
		if mode != "host":
			pending_start = -1
		elif SafeApply.start_ok():
			_start_everywhere(pending_start)
	_ensure_fullscreen()
	_hide_tv_cursor()
	if not has_meta("menu_v4") and (not buttons.is_empty() or grid == null) and status != null:
		set_meta("menu_v4", true)  # hot reload: replace an older TV menu with the category tabs
		for c in get_children():
			if c is CanvasLayer:
				c.queue_free()
		buttons.clear()
		_build_tv_menu()
	# The screen changed size (a Deck docked to a TV, a window resized): rebuild the menu for it (columns, scroll area).
	if grid != null and is_instance_valid(grid) and has_meta("built_for") and not (quit_panel and is_instance_valid(quit_panel)) \
			and get_viewport().get_visible_rect().size != get_meta("built_for"):
		_on_hot_reload()
		set_meta("built_for", get_viewport().get_visible_rect().size)
	if join_deadline > 0 and Time.get_ticks_msec() > join_deadline:
		_lobby_offline()
	# TV: if the VR player already started a game without us, join it (their game broadcasts it).
	if mode != "host" and not starting and OS.has_environment("DUO_JOIN"):
		_listen_for_game()
	# TV: keep looking for the VR player's lobby (they may be mid-game or restarting).
	if mode == "local" and not starting and OS.has_environment("DUO_JOIN") and OS.get_environment("DUO_JOIN") != "auto" and not OS.has_environment("ARCADE_GAME"):
		if Time.get_ticks_msec() > int(get_meta("retry_at", 0)):
			set_meta("retry_at", Time.get_ticks_msec() + 4000)
			port = (int(OS.get_environment("DUO_PORT")) if OS.has_environment("DUO_PORT") else DEFAULT_PORT) + 1
			_join_lobby(OS.get_environment("DUO_JOIN"))
	if hall_wall != null and is_instance_valid(hall_wall):
		_hall_wall_t -= _delta
		if _hall_wall_t <= 0.0:  # a few renders a second (the walls hold still: Hall / WhatsNew vr_update), at almost no cost
			_hall_wall_t = 0.2
			(hall_wall.get_node("HallView") as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
			if news_wall != null and is_instance_valid(news_wall):
				(news_wall.get_node("NewsView") as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
	if vr_list:
		_vr_input()
		VrText.follow(vr_list, vr_cam, self, 0.25, 2.2)  # always findable; raised so a seated player's list stays above the floor (2.4 sat 3.86 m away: past core/vr_view_check.gd MAX_D)
		if not has_meta("vr_floor"):
			set_meta("vr_floor", true)
			_build_vr_floor()


# --- TV menu ---------------------------------------------------------------

func _build_tv_menu() -> void:
	var layer := CanvasLayer.new()
	layer.name = "TvMenu"
	add_child(layer)
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.03, 0.08)
	layer.add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var glow := ColorRect.new()  # a soft band of colour behind the title
	glow.name = "TitleBand"
	glow.color = Color(0.12, 0.08, 0.3)
	layer.add_child(glow)
	glow.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	glow.custom_minimum_size = Vector2(0, 172)  # covers the title and the status line under it
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	layer.add_child(box)
	# Fills the screen (28 px top, 14 px bottom) so the card area takes exactly the height that is left, on any screen.
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_top = 28
	box.offset_bottom = -14
	var title := Label.new()
	title.text = "LIVING ROOM ARCADE"
	title.add_theme_font_size_override("font_size", 60)
	title.add_theme_color_override("font_color", Color(0.4, 0.95, 1.0))
	title.add_theme_color_override("font_outline_color", Color(0.1, 0.05, 0.3))
	title.add_theme_constant_override("outline_size", 10)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	status = Label.new()
	status.name = "Status"
	status.add_theme_font_size_override("font_size", 24)
	status.add_theme_color_override("font_color", Color(0.75, 0.8, 0.95))
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(status)
	_set_status({"host": "Waiting for the TV... (or pick in VR)", "client": "Looking for the VR player..."}.get(mode, "Pick a game"))
	tab_bar = HBoxContainer.new()
	tab_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	tab_bar.add_theme_constant_override("separation", 10)
	box.add_child(tab_bar)
	grid = GridContainer.new()
	# As many 600 px columns as the screen really fits (a 16:9 TV: 3; a 16:10 Steam Deck: 2), instead of a fixed 3
	# that ran off the Deck's screen.
	var vis_w := get_viewport().get_visible_rect().size.x
	grid.columns = clampi(int((vis_w - 40.0) / 618.0), 1, 3)
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 16)
	var center := CenterContainer.new()
	center.custom_minimum_size = Vector2(minf(1860.0, vis_w - 20.0), 0)
	center.add_child(grid)
	# Any tab can hold more games than fit (the 1 PLAYER tab has 35): the cards scroll, following the highlight.
	var scroll := ScrollContainer.new()
	scroll.name = "Cards"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	scroll.custom_minimum_size.x = center.custom_minimum_size.x
	scroll.add_child(center)
	box.add_child(scroll)
	var hint := Label.new()
	hint.name = "Hint"
	hint.text = "LB / RB (Q / E): change category   ·   D-pad / arrows: choose   ·   A / Enter: play" + ("   ·   Start: quit" if _can_quit() else "") + "   ·   more games: just ask Claude!"
	hint.add_theme_font_size_override("font_size", 20)
	hint.add_theme_color_override("font_color", Color(0.6, 0.65, 0.8))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # two lines on a narrow screen instead of running off the sides
	box.add_child(hint)
	# A fresh arcade opens on the Family Trophy Hall, today's first golden star highlighted (back from a game, or
	# rebuilt: the tab and game as before).
	if not get_tree().root.has_meta("arcade_menu_state") and not has_meta("hall_first"):
		set_meta("hall_first", true)
		var ht := _hall_tab()
		var nt := _tab_of("new")
		if nt >= 0 and WhatsNew.unseen(news_seen()) > 0 and not _games_in(nt).is_empty():
			cat = nt  # something new nobody has opened yet: the What's New board first
			selected = _games_in(nt)[0]
		elif ht >= 0 and not _games_in(ht).is_empty():
			cat = ht
			selected = _games_in(ht)[0]
			_hall_auto = selected
	# Keep the tab on screen when it shows the selected game (rebuilt after a deploy or a resize, or back from a game);
	# a game can be in two tabs (1 PLAYER and its own), so don't jump to its own tab.
	# The tab is kept by its id, not its place (the NEW! tab comes and goes, shifting every index after it), and a tab
	# someone chose stays even with no game of its own on it (the empty IN-DEPTH tab: a deploy jumped them to ACTION).
	if cat >= 0 and cat_id != "" and _tab_of(cat_id) >= 0:
		cat = _tab_of(cat_id)
	if cat < 0 or cat >= tabs().size() or (not _games_in(cat).has(selected) and not (cat_id != "" and _games_in(cat).is_empty())):
		cat = maxi(0, tabs().find(_cat_index_of(selected)))
	_show_category(cat, false)
	set_meta("built_for", get_viewport().get_visible_rect().size)


## The Family Trophy Hall's tab (index into tabs()), -1 if none.
func _hall_tab() -> int:
	return _tab_of("hall")


## A category's tab (index into tabs()), -1 if it has none.
func _tab_of(cat_id: String) -> int:
	var t := tabs()
	for k in t.size():
		if str(CATEGORIES[t[k]].id) == cat_id:
			return k
	return -1


## Categories that have at least one game, as indices into CATEGORIES.
func tabs() -> Array[int]:
	var out: Array[int] = []
	for c in CATEGORIES.size():
		if bool(CATEGORIES[c].get("always", false)):
			out.append(c)
			continue
		for g in GAMES:
			if _in_category(g, str(CATEGORIES[c].id)):
				out.append(c)
				break
	return out


func _in_category(g: Dictionary, cat_id: String) -> bool:
	if cat_id == "solo":
		return int(SOLO.get(str(g.get("id", "")), 0)) > 0
	if cat_id == "hall":
		return Progress.has(str(g.get("id", "")))
	if cat_id == "in_depth":
		return bool(g.get("in_depth", false))
	if cat_id == "new":
		return WhatsNew.has(str(g.get("id", ""))) and Progress.has(str(g.get("id", "")))
	return str(g.get("cat", "action")) == cat_id


func _cat_index_of(game_index: int) -> int:
	var id := str(GAMES[clampi(game_index, 0, GAMES.size() - 1)].get("cat", "action"))
	for c in CATEGORIES.size():
		if str(CATEGORIES[c].id) == id:
			return c
	return 0


func _games_in(tab: int) -> Array[int]:
	var out: Array[int] = []
	var t := tabs()
	if t.is_empty():
		return out
	var c: int = t[clampi(tab, 0, t.size() - 1)]
	var id := str(CATEGORIES[c].id)
	if id == "hall":  # today's unfinished golden stars first
		return Hall.order(GAMES, hall_rows())
	if id == "new":  # what nobody has opened yet first
		return WhatsNew.order(GAMES, news_seen())
	for i in GAMES.size():
		if _in_category(GAMES[i], id):
			out.append(i)
	if id == "solo":  # made-for-solo games first, otherwise the usual order
		out.sort_custom(func(a: int, b: int) -> bool:
			var sa := int(SOLO.get(str(GAMES[a].id), 0))
			var sb := int(SOLO.get(str(GAMES[b].id), 0))
			return sa > sb if sa != sb else a < b)
	return out


## Show one category's game cards (focus the selected game if it's in it, else the first).
func _show_category(tab: int, focus_first: bool) -> void:
	var t := tabs()
	if t.is_empty() or grid == null:
		return
	stats.show_category += 1
	cat = wrapi(tab, 0, t.size())
	cat_id = str(CATEGORIES[t[cat]].id)
	for child in tab_bar.get_children():
		tab_bar.remove_child(child)  # (out at once: a tab refresh later this frame counts tabs by their place)
		child.queue_free()
	for k in t.size():
		var cd: Dictionary = CATEGORIES[t[k]]
		if str(cd.id) == "hall":
			tab_bar.add_child(Hall.tab(hall_rows(), k == cat, cd.color))
			continue
		if str(cd.id) == "new":
			tab_bar.add_child(WhatsNew.tab(news_seen(), k == cat, cd.color))
			continue
		var tab_label := Label.new()
		tab_label.text = "  %s  " % cd.name
		tab_label.add_theme_font_size_override("font_size", 26 if k == cat else 22)
		var on := k == cat
		tab_label.add_theme_color_override("font_color", Color(0.05, 0.05, 0.1) if on else (cd.color as Color))
		var sb := StyleBoxFlat.new()
		sb.bg_color = (cd.color as Color) if on else Color(0.1, 0.1, 0.18)
		sb.set_corner_radius_all(18)
		if str(cd.id) == "in_depth":  # stands out in the row: a glowing outline, like the hall's star tab
			tab_label.name = "InDepthTab"
			sb.set_border_width_all(3)
			sb.border_color = Color(1, 1, 1, 0.9) if on else (cd.color as Color)
			sb.shadow_color = Color(cd.color as Color, 0.45)
			sb.shadow_size = 8
		sb.content_margin_top = 6
		sb.content_margin_bottom = 6
		tab_label.add_theme_stylebox_override("normal", sb)
		tab_bar.add_child(tab_label)
	for child in grid.get_children():
		grid.remove_child(child)
		child.queue_free()
	cards.clear()
	var colour: Color = CATEGORIES[t[cat]].color
	var games := _games_in(cat)
	var hall := str(CATEGORIES[t[cat]].id) == "hall"
	var news := str(CATEGORIES[t[cat]].id) == "new"
	if games.is_empty():
		grid.add_child(_empty_tab_note(str(CATEGORIES[t[cat]].get("empty", "No games here yet!")), colour))
	for i in games:
		var b := _make_news_card(i, colour) if news else (_make_hall_card(i, colour) if hall else _make_card(i, colour))
		grid.add_child(b)
		cards[i] = b
	var target: int = selected if cards.has(selected) and not focus_first else (games[0] if not games.is_empty() else 0)
	if cards.has(target):
		(cards[target] as Button).grab_focus()


## A tab with no games yet (IN-DEPTH): one friendly panel instead of cards. LB / RB still change tabs.
func _empty_tab_note(text: String, colour: Color) -> Control:
	var panel := PanelContainer.new()
	panel.name = "EmptyTab"
	panel.custom_minimum_size = Vector2(minf(1100.0, get_viewport().get_visible_rect().size.x - 80.0), 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.08, 0.15)
	sb.border_color = colour
	sb.set_border_width_all(4)
	sb.set_corner_radius_all(22)
	sb.set_content_margin_all(40)
	panel.add_theme_stylebox_override("panel", sb)
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 36)
	label.add_theme_color_override("font_color", colour)
	panel.add_child(label)
	return panel


## arcade/thumbs/<id>.jpg (screenshots taken offscreen by Claude's dev.thumbs()), loaded straight from the
## file so they need no import step; null (a text-only card) when there isn't one.
func _thumb(id: String) -> Texture2D:
	var path := "res://arcade/thumbs/%s.jpg" % id
	var cache: Dictionary = get_meta("thumbs", {})  # node meta: survives hot reloads and menu rebuilds, freed with the arcade
	if cache.has(path):
		return cache[path]
	var tex: Texture2D = null
	if FileAccess.file_exists(path):
		var img := Image.new()  # from the bytes: no "loaded resource as image file" warning per card
		if img.load_jpg_from_buffer(FileAccess.get_file_as_bytes(path)) == OK:
			tex = ImageTexture.create_from_image(img)
	cache[path] = tex
	set_meta("thumbs", cache)
	return tex


## A game card's button (the look of every card, and pressing / highlighting it).
func _card_button(i: int, colour: Color, on_press: Callable = Callable()) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(600, 136)  # five rows plus the help line fit on a 1080p TV
	b.focus_mode = Control.FOCUS_ALL
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.08, 0.08, 0.15)
	normal.border_color = colour.darkened(0.45)
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(16)
	var focus := normal.duplicate() as StyleBoxFlat
	focus.bg_color = Color(0.13, 0.12, 0.24)
	focus.border_color = colour
	focus.set_border_width_all(6)
	focus.shadow_color = Color(colour, 0.35)
	focus.shadow_size = 12
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", focus)
	b.add_theme_stylebox_override("pressed", focus)
	b.add_theme_stylebox_override("focus", focus)
	b.pressed.connect(on_press if on_press.is_valid() else _start_everywhere.bind(i))
	b.focus_entered.connect(_on_card_focus.bind(i))
	return b


## A Family Trophy Hall tile (arcade/hall.gd): the game's screenshot, its story friend, how far the family grew it,
## today's golden star. Pressing it plays the game, like any card.
func _make_hall_card(i: int, colour: Color) -> Button:
	var id := str(GAMES[i].id)
	var b := _card_button(i, colour)
	b.name = "Hall_" + id
	Hall.fill_tile(b, id, hall_rows().get(id, {}), _thumb(id))
	return b


## A What's New tile (arcade/whats_new.gd): the game's friend with a sparkly NEW!, pictures of what's new, one short
## line, its screenshot. Pressing it opens the news (seen by the family now) and plays the game.
func _make_news_card(i: int, colour: Color) -> Button:
	var id := str(GAMES[i].id)
	var b := _card_button(i, colour, _open_news.bind(i))
	b.name = "News_" + id
	WhatsNew.fill_tile(b, id, news_seen(), _thumb(id))
	return b


## The ids anyone in the family has opened (this machine's save, read once, plus what the lobby said).
func news_seen() -> Dictionary:
	if not _news_loaded:
		_news_loaded = true
		_news_seen = WhatsNew.load_seen()
	return _news_seen


## A What's New tile pressed (TV / Deck): everyone's board loses that sparkle, the game starts with its "try this".
func _open_news(i: int) -> void:
	var id := str(GAMES[i].id)
	var env := WhatsNew.try_of(id, news_seen())
	_news_try = {"game": id, "env": env}
	var ids := WhatsNew.ids_of(id)
	if WhatsNew.merge(news_seen(), ids):
		WhatsNew.store_seen(news_seen())
	if mode == "host" and not machines.is_empty():
		LobbySend.all(self, &"_news_seen_rpc", [ids, id, env])
	elif mode == "client" and _lobby_connected():
		_news_seen_rpc.rpc_id(1, ids, id, env)  # (sent before the start request: the host hears it first)
	_start_everywhere(i)


## Lobby: news the family has opened. A joiner tells the host; the host keeps everyone's and passes it on. try_game /
## try_env: a tile was just pressed, so its game starts with that "try this" on whichever machine hosts it.
@rpc("any_peer", "call_remote", "reliable")
func _news_seen_rpc(ids: Array, try_game: String = "", try_env: Dictionary = {}) -> void:
	if mode != "host" and multiplayer.get_remote_sender_id() != 1:
		return
	var grew := WhatsNew.merge(news_seen(), ids)
	if try_game != "":
		_news_try = {"game": try_game, "env": try_env}
	if grew:
		WhatsNew.store_seen(news_seen())
	if mode == "host" and not machines.is_empty() and (grew or try_game != ""):
		LobbySend.all(self, &"_news_seen_rpc", [WhatsNew.pack(news_seen()) if grew else ids, try_game, try_env])
	if grew and not starting:
		_news_changed()


## The game starting is the one a news tile asked for: set its "try this" env, if this machine hosts it (the game's
## own host starts the new thing; joiners mirror it). _restore_env clears it back in the arcade.
func _apply_news_try(game_id: String) -> void:
	var t := _news_try
	_news_try = {}
	if str(t.get("game", "")) != game_id:
		return
	var join := OS.get_environment("DUO_JOIN")
	if join != "" and join != "auto":
		return
	var env: Dictionary = t.get("env", {})
	for k in env:
		OS.set_environment(String(k), str(env[k]))
	get_tree().root.set_meta("news_try_env", env.keys())
	if not env.is_empty():
		print("Arcade: What's New: %s starts with %s" % [game_id, str(env)])


## Which news is seen changed: redraw the tab (and the tiles, if the board is on screen) and the VR wall.
func _news_changed() -> void:
	if grid != null and is_instance_valid(grid) and not (quit_panel and is_instance_valid(quit_panel)):
		var t := tabs()
		var on_news := not t.is_empty() and str(CATEGORIES[t[clampi(cat, 0, t.size() - 1)]].id) == "new"
		_applying_remote = true
		if on_news:
			_show_category(cat, false)
			stats.show_category -= 1  # (a redraw, not a choice: tests/arcade_lobby_bot.gd counts choices' rebuilds)
		else:
			_show_tabs_only()
		_applying_remote = false
	_refresh_news_wall()


## Hall data: this machine's saves merged with the family's from the lobby.
func hall_rows() -> Dictionary:
	return Progress.merge(hall_mine, hall_net) if not hall_net.is_empty() else hall_mine


## Each frame until ready: load a few games' progress.gd (~0.5 ms each), then read the saves and show the hall.
func _hall_load_step() -> void:
	if hall_ready or not Progress.load_some(3.0):
		return
	hall_ready = true
	var t0 := Time.get_ticks_usec()
	hall_mine = Progress.summaries()
	hall_ms = (Time.get_ticks_usec() - t0) / 1000.0
	print("Arcade: Family Trophy Hall: %d games (found in %.1f ms, loaded over a few frames in %.1f ms, saves read in %.1f ms)" % [hall_mine.size(), Progress.scan_ms, Progress.load_ms, hall_ms])
	if mode == "host" and not machines.is_empty():
		LobbySend.all(self, &"_hall_data", [Progress.pack(hall_rows())])
	elif mode == "client" and _lobby_connected():
		_hall_data.rpc_id(1, Progress.pack(hall_mine))
	var pick := -1
	if _hall_auto >= 0 and selected == _hall_auto and cat == _hall_tab() and mode != "client":  # (a joiner follows the host)
		var first := _games_in(cat)
		if not first.is_empty() and first[0] != selected:
			pick = first[0]  # today's first unfinished golden star
	_hall_auto = -1
	_hall_changed()
	if pick >= 0 and grid != null and cards.has(pick):
		(cards[pick] as Button).grab_focus()  # (a choice like any other: the lobby hears it)


## Lobby: family progress. A joiner sends the host its own; the host merges everyone's and sends the whole family
## to every machine (so a Deck shows what was grown on the TV, and the TV what David grew on his Deck).
@rpc("any_peer", "call_remote", "reliable")
func _hall_data(packed: Array) -> void:
	var rows := Progress.unpack(packed)
	var before := hall_rows()
	if mode == "host":
		hall_net = Progress.merge(hall_net, rows)
	elif multiplayer.get_remote_sender_id() == 1:
		hall_net = rows
	else:
		return
	if hall_rows() == before:
		return  # nothing new: no redraw, no traffic
	if mode == "host" and not machines.is_empty():
		LobbySend.all(self, &"_hall_data", [Progress.pack(hall_rows())])
	_hall_changed()


## The hall's numbers changed: redraw the tab (and the tiles, if the hall is on screen) and the VR wall.
func _hall_changed() -> void:
	if grid != null and is_instance_valid(grid) and not (quit_panel and is_instance_valid(quit_panel)):
		var t := tabs()
		var on_hall := not t.is_empty() and str(CATEGORIES[t[clampi(cat, 0, t.size() - 1)]].id) == "hall"
		_applying_remote = true  # (re-focusing the same game is not a new choice)
		if on_hall:
			_show_category(cat, false)
			stats.show_category -= 1  # (counted as a hall redraw: tests/arcade_lobby_bot.gd counts choices' rebuilds)
		else:
			_show_tabs_only()
		_applying_remote = false
		stats.hall += 1
	_refresh_hall_wall()


func _show_tabs_only() -> void:
	for child in tab_bar.get_children():
		if child.is_queued_for_deletion() or not (child.name == "HallTab" or child.name == "NewsTab"):
			continue  # (a tab bar rebuilt this frame still holds its old tabs until the frame ends)
		var at := child.get_index()
		var t := tabs()
		if at < 0 or at >= t.size() or cat >= t.size():
			continue
		var on := t[cat] == t[at]
		var fresh := Hall.tab(hall_rows(), on, CATEGORIES[t[at]].color) if child.name == "HallTab" \
			else WhatsNew.tab(news_seen(), on, CATEGORIES[t[at]].color)
		tab_bar.add_child(fresh)
		tab_bar.move_child(fresh, at)
		tab_bar.remove_child(child)
		child.queue_free()


func _make_card(i: int, colour: Color) -> Button:
	var g: Dictionary = GAMES[i]
	var b := _card_button(i, colour)
	# A screenshot of the game on the left (kids pick by picture), name and blurb beside it.
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 16)
	b.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 12
	row.offset_right = -18
	row.offset_top = 12
	row.offset_bottom = -12
	var thumb := _thumb(str(g.id))
	if thumb:
		var pic := TextureRect.new()
		pic.texture = thumb
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		pic.custom_minimum_size = Vector2(198, 112)
		pic.clip_contents = true
		row.add_child(pic)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	row.add_child(v)
	var name_label := Label.new()
	name_label.text = str(g.name) + (" ★" if int(SOLO.get(str(g.id), 0)) == 2 else "")  # ★ = made for solo (1 PLAYER tab)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.add_theme_font_size_override("font_size", 28)
	name_label.add_theme_color_override("font_color", colour)
	v.add_child(name_label)
	var blurb := Label.new()
	blurb.text = str(g.blurb)
	blurb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	blurb.add_theme_font_size_override("font_size", 17)
	blurb.max_lines_visible = 3  # a long blurb ends in "…" instead of spilling out of the card
	blurb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	blurb.add_theme_color_override("font_color", Color(0.85, 0.87, 0.95))
	v.add_child(blurb)
	return b


## gdev hot reload hook: rebuild what _ready built once (the TV menu is sized to the screen at build time).
func _on_hot_reload() -> void:
	preload("res://core/ui_kit.gd").ensure_pad_ui_actions()
	if quit_panel and is_instance_valid(quit_panel):
		return
	_rebuild_tv_menu.call_deferred()


## Build the new menu first, then drop the old one in the same frame: no blank (black) frame in between, and the
## same tab, highlighted game and focus as before.
func _rebuild_tv_menu() -> void:
	var old: Array[Node] = []
	for c in get_children():
		if c is CanvasLayer:
			old.append(c)
			c.name = "OldMenu"  # the new one gets the real name (TvMenu)
	buttons.clear()
	cards.clear()
	_build_tv_menu()
	for c in old:
		remove_child(c)
		c.queue_free()


## Quitting the arcade: on handhelds (Steam Deck) and plain local launches; never on the TV, which stays on (kids).
func _can_quit() -> bool:
	return my_kind != "tv" or OS.has_environment("ARCADE_ALLOW_QUIT")


var quit_panel: PanelContainer
var quit_opener := -1  # the pad that opened the quit dialog (-2 keyboard); only it may answer (same rule as the pause menu)
var quit_a_held := {}  # pads already holding A when the dialog opened (UiKit.held_pads): they must let go first

func _toggle_quit_menu() -> void:
	if quit_panel and is_instance_valid(quit_panel):
		quit_panel.queue_free()
		quit_panel = null
		if cards.has(selected):
			(cards[selected] as Button).grab_focus()
		return
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	layer.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	quit_panel = PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.1, 0.09, 0.2)
	box.border_color = Color(0.45, 0.85, 1.0)
	box.set_border_width_all(3)
	box.set_corner_radius_all(18)
	box.set_content_margin_all(28)
	quit_panel.add_theme_stylebox_override("panel", box)
	layer.add_child(quit_panel)
	preload("res://core/ui_kit.gd").pin(quit_panel, Control.PRESET_CENTER)
	quit_panel.tree_exited.connect(layer.queue_free)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	quit_panel.add_child(v)
	var t := Label.new()
	t.text = "Quit the arcade?"
	t.add_theme_font_size_override("font_size", 34)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	for item in [["Keep playing", _toggle_quit_menu], ["Quit", func() -> void: preload("res://core/vr_watch.gd").quit_on_purpose(get_tree())]]:
		var b := Button.new()
		b.text = item[0]
		b.custom_minimum_size = Vector2(360, 64)
		b.add_theme_font_size_override("font_size", 28)
		b.pressed.connect(item[1])
		v.add_child(b)
	(v.get_child(1) as Button).grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if grid == null or starting:
		return
	var start := event as InputEventJoypadButton
	var esc := event as InputEventKey
	if _can_quit() and ((start and start.pressed and start.button_index == JOY_BUTTON_START) or (esc and esc.pressed and not esc.echo and esc.physical_keycode == KEY_ESCAPE) or (quit_panel and start and start.pressed and start.button_index == JOY_BUTTON_B)):
		get_viewport().set_input_as_handled()
		if not (quit_panel and is_instance_valid(quit_panel)):
			quit_opener = start.device if start else -2
			quit_a_held = preload("res://core/ui_kit.gd").held_pads(JOY_BUTTON_A)
		_toggle_quit_menu()
		return
	if quit_panel and is_instance_valid(quit_panel):
		# The dialog presses its own focused button on pad A (don't rely on ui_accept having A: a hot-reloaded arcade
		# never ran ensure_pad_ui_actions at startup, and A did nothing).
		if start and quit_opener >= 0 and start.device != quit_opener:
			return  # another player's pad
		if start and not start.pressed and start.button_index == JOY_BUTTON_A:
			quit_a_held.erase(start.device)
		if start and start.pressed and start.button_index == JOY_BUTTON_A and not quit_a_held.has(start.device):
			var f := get_viewport().gui_get_focus_owner()
			if f is BaseButton and quit_panel.is_ancestor_of(f):
				get_viewport().set_input_as_handled()
				(f as BaseButton).pressed.emit()
		return
	var step := 0
	var pad := event as InputEventJoypadButton
	if pad and pad.pressed:
		if pad.button_index == JOY_BUTTON_LEFT_SHOULDER:
			step = -1
		elif pad.button_index == JOY_BUTTON_RIGHT_SHOULDER:
			step = 1
		elif pad.button_index == JOY_BUTTON_A or pad.button_index == JOY_BUTTON_X:
			# A picks the highlighted game: ui_accept has no pad button, so A only worked while Steam turned
			# it into Enter. X too (kids pressed X and nothing happened). _launch ignores a second start.
			var f := get_viewport().gui_get_focus_owner()
			if f is BaseButton:
				get_viewport().set_input_as_handled()
				(f as BaseButton).pressed.emit()
				return
	var key := event as InputEventKey
	if key and key.pressed and not key.echo:
		if key.physical_keycode == KEY_Q or key.physical_keycode == KEY_PAGEUP:
			step = -1
		elif key.physical_keycode == KEY_E or key.physical_keycode == KEY_PAGEDOWN or key.physical_keycode == KEY_TAB:
			step = 1
	if step != 0:
		get_viewport().set_input_as_handled()
		_show_category(cat + step, true)


func _set_status(text: String) -> void:
	if status:
		status.text = text


var _applying_remote := false  # moving the focus because ANOTHER machine chose: must not broadcast it back

## A card got focus: a local choice is told to the other machines; one applied from them is not (echoing it made
## machines with different choices bounce the selection forever, rebuilding the menu each time: the Decks "glitched
## when several were connected", 2026-10-24).
func _on_card_focus(i: int) -> void:
	_select(i, not _applying_remote)


## Keep the TV focus and the VR highlight in step (and tell the other machine).
func _select(index: int, broadcast: bool) -> void:
	selected = clampi(index, 0, GAMES.size() - 1)
	if not broadcast and grid != null:
		_applying_remote = true
		var want := tabs().find(_cat_index_of(selected))
		if want >= 0 and want != cat and not cards.has(selected):  # (already on screen in this tab: stay)
			_show_category(want, false)
		if cards.has(selected) and not (cards[selected] as Button).has_focus():
			(cards[selected] as Button).grab_focus()
		_applying_remote = false
	if broadcast and mode != "local" and _lobby_connected():
		stats.sync_out += 1
		_sel_seq += 1
		if mode == "host":
			LobbySend.all(self, &"_sync_selection", [selected, 1, _sel_seq])
		else:
			_sync_selection.rpc_id(1, selected, multiplayer.get_unique_id(), _sel_seq)
	_refresh_vr()


# --- VR view (host) ------------------------------------------------------------

func _build_vr_view() -> void:
	get_viewport().use_xr = true
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.03, 0.03, 0.08)
	env.environment = e
	add_child(env)
	var origin := XROrigin3D.new()
	add_child(origin)
	vr_cam = XRCamera3D.new()
	origin.add_child(vr_cam)
	hand_r = XRController3D.new()
	hand_r.tracker = "right_hand"
	hand_r.pose = "aim"
	origin.add_child(hand_r)
	vr_list = Label3D.new()
	vr_list.font_size = 44
	vr_list.outline_size = 22
	vr_list.pixel_size = 0.0026
	vr_list.width = 1100.0
	vr_list.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vr_list.modulate = Color(0.85, 0.97, 1.0)
	add_child(vr_list)
	vr_list.position = Vector3(0, 1.5, -2.2)
	# The Family Trophy Hall as a picture wall to the left of the list, turned to face the player.
	hall_wall = Hall.vr_panel()
	add_child(hall_wall)
	hall_wall.position = Vector3(-2.6, 1.45, -1.2)
	hall_wall.rotation.y = deg_to_rad(52.0)
	hall_wall.set_meta("vr_placed", true)  # core/vr_view_check.gd checks it (distance, facing, nothing in front)
	# What's New as a picture wall to the right, the mirror of the hall.
	news_wall = WhatsNew.vr_panel()
	add_child(news_wall)
	news_wall.position = Vector3(2.6, 1.45, -1.2)
	news_wall.rotation.y = deg_to_rad(-52.0)
	news_wall.set_meta("vr_placed", true)
	_refresh_vr()


func _refresh_vr() -> void:
	if vr_list == null:
		return
	var lines: Array[String] = ["LIVING ROOM ARCADE", ""]
	var t := tabs()
	var my_tab := maxi(0, t.find(_cat_index_of(selected)))
	lines.append("<   %s   >" % CATEGORIES[t[my_tab]].name if not t.is_empty() else "")
	lines.append("")
	var games := _games_in(my_tab)
	# A window of games around the selection so the list stays a comfortable size.
	var pos := maxi(0, games.find(selected))
	var first := clampi(pos - 3, 0, maxi(0, games.size() - 7))
	var last := mini(games.size(), first + 7)
	if first > 0:
		lines.append("^ more ^")
	for k in range(first, last):
		var i: int = games[k]
		lines.append((">>  %s  <<" if i == selected else "%s") % GAMES[i].name)
	if last < games.size():
		lines.append("v more v")
	lines.append("")
	lines.append("POINT + TRIGGER: PLAY")
	# What each text line is, for pointing: a game index, -2 = the category line, -1 = nothing.
	var rows: Array[int] = []
	for k in lines.size():
		rows.append(-1)
	rows[2] = -2
	var row := 4 + (1 if first > 0 else 0)
	for k in range(first, last):
		rows[row] = games[k]
		row += 1
	set_meta("vr_rows", rows)
	vr_list.text = "\n".join(lines)
	_refresh_hall_wall()
	_refresh_news_wall()


func _refresh_news_wall() -> void:
	if news_wall != null and is_instance_valid(news_wall):
		WhatsNew.vr_update(news_wall, GAMES, news_seen(), selected)


func _refresh_hall_wall() -> void:
	if hall_ready and hall_wall != null and is_instance_valid(hall_wall):
		Hall.vr_update(hall_wall, GAMES, hall_rows(), selected)


func _vr_input() -> void:
	var stick := hand_r.get_vector2("primary")
	var games := _games_in(maxi(0, tabs().find(_cat_index_of(selected))))
	if absf(stick.y) > 0.7 and stick_ready and not games.is_empty():
		stick_ready = false
		var pos := maxi(0, games.find(selected))
		_select(games[wrapi(pos + (-1 if stick.y > 0.0 else 1), 0, games.size())], true)
	elif absf(stick.y) < 0.3:
		stick_ready = true
	if absf(stick.x) > 0.7 and vr_stick_x_ready:
		vr_stick_x_ready = false
		var t := tabs()
		var next_tab := wrapi(t.find(_cat_index_of(selected)) + (1 if stick.x > 0.0 else -1), 0, t.size())
		var in_next := _games_in(next_tab)
		if not in_next.is_empty():
			_select(in_next[0], true)
			if grid != null:
				_show_category(next_tab, true)
	elif absf(stick.x) < 0.3:
		vr_stick_x_ready = true
	var aim := _vr_pointed_row()
	var trig := hand_r.get_float("trigger") > 0.6
	if aim.x >= 0 and aim.x != selected:
		_select(aim.x, true)  # pointing at a game highlights it
	if trig and not trigger_was:
		if aim.x == -2:
			_switch_vr_tab(1 if aim.y > 0 else -1)
		else:
			_start_everywhere(selected)
	trigger_was = trig


## Simon: pick games by pointing. Returns (row value, side): the game index (or -2 for the category
## line, -1 for nothing) under the right hand's ray, and which half of the line it hits (1 = right).
## Also draws the pointer laser.
func _vr_pointed_row() -> Vector2i:
	var laser: MeshInstance3D = get_meta("vr_laser", false) if has_meta("vr_laser") else null
	if laser == null:
		laser = MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.003
		cm.bottom_radius = 0.003
		cm.height = 1.0
		cm.radial_segments = 6
		cm.rings = 1
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(0.4, 0.9, 1.0)
		cm.material = m
		laser.mesh = cm
		add_child(laser)
		set_meta("vr_laser", laser)
	var out := Vector2i(-1, 0)
	var from := hand_r.global_position
	var dir := -hand_r.global_basis.z.normalized()
	var length := 3.0
	var rows: Array = get_meta("vr_rows", []) if has_meta("vr_rows") else []
	var xf := vr_list.global_transform
	var n := xf.basis.z.normalized()
	var denom := dir.dot(n)
	if absf(denom) > 0.05:
		var t := (xf.origin - from).dot(n) / denom
		if t > 0.0 and t < 6.0:
			var local := xf.affine_inverse() * (from + dir * t)
			var font: Font = vr_list.font if vr_list.font != null else ThemeDB.fallback_font
			var lh := (font.get_height(vr_list.font_size) + vr_list.line_spacing) * vr_list.pixel_size
			var top := lh * vr_list.text.count("\n") * 0.5 + lh * 0.5
			var half_w := vr_list.width * vr_list.pixel_size * 0.5
			var row := int(floor((top - local.y) / lh))
			if absf(local.x) < half_w and row >= 0 and row < rows.size():
				out = Vector2i(int(rows[row]), 1 if local.x > 0.0 else 0)
				length = t
	laser.visible = hand_r.get_has_tracking_data()
	laser.global_transform = Transform3D(_laser_basis(dir, length), from + dir * length * 0.5)
	return out


func _laser_basis(dir: Vector3, length: float) -> Basis:
	var up := dir
	var side := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var fwd := side.cross(up).normalized()
	return Basis(side, up * length, fwd)


func _switch_vr_tab(step: int) -> void:
	var t := tabs()
	if t.is_empty():
		return
	var next_tab := wrapi(t.find(_cat_index_of(selected)) + step, 0, t.size())
	var in_next := _games_in(next_tab)
	if not in_next.is_empty():
		_select(in_next[0], true)
		if grid != null:
			_show_category(next_tab, true)


## A glowing floor and a ring of pillars so the VR lobby isn't a black void.
func _build_vr_floor() -> void:
	var floor_mesh := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(30, 30)
	floor_mesh.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.05, 0.06, 0.14)
	fm.emission_enabled = true
	fm.emission = Color(0.1, 0.25, 0.5)
	fm.emission_energy_multiplier = 0.4
	floor_mesh.material_override = fm
	add_child(floor_mesh)
	for i in 12:
		var a := TAU * i / 12.0
		var pillar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.3, 3.0, 0.3)
		pillar.mesh = bm
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color.from_hsv(float(i) / 12.0, 0.6, 1.0)
		pillar.material_override = m
		pillar.position = Vector3(sin(a) * 7.0, 1.5, cos(a) * 7.0)
		add_child(pillar)


## DUO_JOIN=auto: look for a lobby or a running game on the home network; nobody there after FIND_SECONDS =
## host a flat lobby. Lobby hosts announce themselves once a second ("ARCADE_LOBBY <id> <vr>"); a flat host
## that hears a VR host, or a flat host with a lower id, gives way and joins it.
func _lobby_net(delta: float) -> void:
	if starting or (OS.get_environment("DUO_JOIN_ORIGINAL") != "auto" and mode != "host"):
		return
	var base: int = int(OS.get_environment("DUO_PORT")) if OS.has_environment("DUO_PORT") else DEFAULT_PORT
	if not get_meta("lobby_udp", false) is PacketPeerUDP:
		# Port taken: retry twice a second (a null meta value erases the meta).
		if Time.get_ticks_msec() < int(get_meta("lobby_retry_ms", 0)):
			return
		var u := PacketPeerUDP.new()
		u.set_broadcast_enabled(true)
		if u.bind(base + 2) != OK:
			set_meta("lobby_retry_ms", Time.get_ticks_msec() + 500)
			return
		set_meta("lobby_udp", u)
	var udp = get_meta("lobby_udp")
	while (udp as PacketPeerUDP).get_available_packet_count() > 0:
		var msg := (udp as PacketPeerUDP).get_packet().get_string_from_utf8()
		var ip := (udp as PacketPeerUDP).get_packet_ip()
		if msg.begins_with("ARCADE_GAME ") and mode != "host":
			var scene := msg.substr(12)
			for i in GAMES.size():
				if GAMES[i].scene == scene:
					print("Arcade: %s is already being played at %s, joining" % [GAMES[i].name, ip])
					OS.set_environment("DUO_JOIN", ip)
					mode = "client"
					_launch(i)
					return
		elif msg.begins_with("ARCADE_LOBBY "):
			var f := msg.split(" ")
			var their_id := int(f[1]) if f.size() > 1 else 0
			var their_vr := f.size() > 2 and f[2] == "1"
			if their_id == lobby_id:
				continue  # our own beacon
			if mode == "local" and _finding > 0.0:
				_finding = 0.0
				set_meta("lobby_vr", their_vr)
				print("Arcade: found a lobby at %s" % ip)
				_join_lobby(ip)
			elif mode == "host" and not host_has_vr and machines.is_empty() and (their_vr or their_id < lobby_id):
				print("Arcade: another lobby at %s, joining it instead" % ip)
				_close_peer()
				mode = "local"
				_join_lobby(ip)
	if mode == "local" and _finding > 0.0:
		_finding -= delta
		if _finding <= 0.0:
			print("Arcade: no lobby found, hosting one (no VR)")
			_host_lobby(false)
	if mode == "host":
		set_meta("lobby_beacon_t", float(get_meta("lobby_beacon_t", 0.0)) - delta)
		if float(get_meta("lobby_beacon_t", 0.0)) <= 0.0:
			set_meta("lobby_beacon_t", 1.0)
			(udp as PacketPeerUDP).set_dest_address("255.255.255.255", base + 2)
			(udp as PacketPeerUDP).put_packet(("ARCADE_LOBBY %d %d" % [lobby_id, 1 if host_has_vr else 0]).to_utf8_buffer())


func _listen_for_game() -> void:
	if not get_meta("listen", false) is PacketPeerUDP:
		# Port taken: retry twice a second (a null meta value erases the meta).
		if Time.get_ticks_msec() < int(get_meta("listen_retry_ms", 0)):
			return
		var udp := PacketPeerUDP.new()
		var base: int = int(OS.get_environment("DUO_PORT")) if OS.has_environment("DUO_PORT") else DEFAULT_PORT
		if udp.bind(base + 2) != OK:
			set_meta("listen_retry_ms", Time.get_ticks_msec() + 500)
			return
		set_meta("listen", udp)
	var u = get_meta("listen")
	var udp: PacketPeerUDP = u
	while udp.get_available_packet_count() > 0:
		var msg := udp.get_packet().get_string_from_utf8()
		if not msg.begins_with("ARCADE_GAME "):
			continue
		var scene := msg.substr(12)
		for i in GAMES.size():
			if GAMES[i].scene == scene:
				print("Arcade: the VR player is already playing %s, joining" % GAMES[i].name)
				udp.close()
				remove_meta("listen")
				mode = "client"
				_launch(i)
				return


## The lobby doesn't use core/net.gd, so start the same root-level helpers the games get from it:
## the VR text guard (also a capture mirror, so the live view isn't black here) and Claude's captions.
func _ensure_shared_nodes() -> void:
	var root := get_tree().root
	SafeApply.ensure()
	for pair in [["vr_text_guard", "res://core/vr_text_guard.gd"], ["claude_caption", "res://addons/gdev/caption.gd"]]:
		if root.has_meta(pair[0]) or not ResourceLoader.exists(pair[1]):
			continue
		var n: Node = (load(pair[1]) as GDScript).new()
		root.set_meta(pair[0], n)
		root.add_child.call_deferred(n)
	# LAN updates (core/lan_update.gd): needs a fixed name (/root/LanUpdate) so its RPCs reach the same node on every
	# machine, and the pinned root key (addons/lan_update, installed with the game: older installs simply don't update).
	if root.get_node_or_null("Boot") != null:
		return  # services (LanUpdate, SafeApply, the VR text guard) are Boot's (core/services.gd); below: older installs
	if not root.has_meta("lan_update") and FileAccess.file_exists("res://addons/lan_update/root.pub.pem") \
			and ResourceLoader.exists("res://core/lan_update.gd"):
		var u: Node = (load("res://core/lan_update.gd") as GDScript).new()
		u.name = "LanUpdate"
		root.set_meta("lan_update", u)
		root.add_child.call_deferred(u)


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
