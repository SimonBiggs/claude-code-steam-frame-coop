extends Node
## Headless bot test of the arcade launcher, at Steam Deck size (1280x800, kind "deck") and TV size (1920x1080,
## kind "tv"). Each screen size is emulated with a SubViewport that applies the project's canvas_items/expand
## stretch (so the menu sees the same visible rect as on the real screen). Checks:
## - every category tab opens with all its cards, one of them focused;
## - on the biggest tab (1 PLAYER) moving down/right to the LAST card scrolls so that card is fully on screen;
## - the hint at the bottom is fully inside the screen and below the cards; the title band covers the status line;
## - Start opens "Quit the arcade?" on a Deck (not on the TV kind); B and Start close it;
## - A on a card launches that game.
## Run like every bot test: dev.bots.run("arcade"), or
##   godot-test --headless --path . --fixed-fps 60 --quit-after 3600 res://tests/arcade_bot.tscn

const BotKit := preload("res://tests/bot_kit.gd")
const DEV := 41  # a virtual pad (BotKit swallows the real ones)
const BASE := Vector2(1920, 1080)  # project.godot viewport size (stretch canvas_items, aspect expand)
const SCREENS := [
	{"name": "Deck", "size": Vector2i(1280, 800), "kind": "deck", "can_quit": true},
	{"name": "TV", "size": Vector2i(1920, 1080), "kind": "tv", "can_quit": false},
]


func _ready() -> void:
	# The checks live in a node under the root: launching a game replaces this scene.
	var r := Runner.new()
	r.name = "ArcadeBotRunner"
	get_tree().root.add_child.call_deferred(r)


class Runner extends Node:
	var kit: Node
	var vp: SubViewport
	var arcade: Node
	var label := ""

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		kit = BotKit.new()
		add_child(kit)
		kit.verbose = false
		OS.set_environment("DUO_SOLO", "1")  # no lobby networking in the test
		if not OS.has_environment("DUO_PORT"):
			OS.set_environment("DUO_PORT", str(20000 + randi() % 10000))  # never the real 7777 (kids' Decks play there)
		OS.unset_environment("ARCADE_GAME")
		_run()

	func frames(n: int) -> void:
		for i in n:
			await get_tree().process_frame

	func pad(button: JoyButton, down: bool) -> void:
		var e := InputEventJoypadButton.new()
		e.device = DEV
		e.button_index = button
		e.pressed = down
		vp.push_input(e)

	func tap(button: JoyButton) -> void:
		pad(button, true)
		await frames(1)
		pad(button, false)
		await frames(2)

	## A pad press through Godot's Input, like a real pad (the game runs in the main window).
	func press(button: JoyButton) -> void:
		for down in [true, false]:
			var e := InputEventJoypadButton.new()
			e.device = DEV
			e.button_index = button
			e.pressed = down
			Input.parse_input_event(e)
			await frames(2)

	func check(cond: bool, msg: String) -> bool:
		return kit.assert_true(cond, "[%s] %s" % [label, msg])

	## The visible size the project's stretch (canvas_items, expand) gives a window of this size.
	static func stretched(window: Vector2i) -> Vector2:
		var s := minf(window.x / BASE.x, window.y / BASE.y)
		return (Vector2(window) / s).round()

	func _run() -> void:
		await frames(2)
		for sc in SCREENS:
			await _screen(sc)
		kit.finish()

	func _screen(sc: Dictionary) -> void:
		label = str(sc.name)
		OS.set_environment("DUO_MACHINE_KIND", str(sc.kind))
		if get_tree().current_scene != null:
			get_tree().unload_current_scene()  # this test's scene / what the previous screen ended on
		vp = SubViewport.new()
		vp.size = sc.size
		vp.size_2d_override = Vector2i(stretched(sc.size))
		vp.size_2d_override_stretch = true
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp)
		arcade = load("res://arcade.tscn").instantiate()
		vp.add_child(arcade)
		await frames(10)
		var screen := Rect2(Vector2.ZERO, vp.get_visible_rect().size)
		kit.info("%s: window %s, visible %s, %d columns" % [label, str(sc.size), str(screen.size), arcade.grid.columns])
		check(arcade.my_kind == str(sc.kind), "machine kind is %s" % sc.kind)
		check(arcade.grid.columns >= 1 and arcade.grid.columns * 618.0 <= screen.size.x + 1.0,
			"the card columns fit across the screen (%d columns, %.0f px wide)" % [arcade.grid.columns, screen.size.x])

		# Every tab opens with all its cards.
		var tabs: Array[int] = arcade.tabs()
		check(tabs.size() >= 2, "there are category tabs (%d)" % tabs.size())
		var biggest := 0
		for k in tabs.size():
			arcade._show_category(k, true)
			await frames(2)
			var want: int = arcade._games_in(k).size()
			var name := str(arcade.CATEGORIES[tabs[k]].name)
			if want == 0 and bool(arcade.CATEGORIES[tabs[k]].get("always", false)):
				# A tab shown with no games yet (IN-DEPTH): one friendly note, no cards.
				var note: Node = arcade.grid.get_node_or_null("EmptyTab")
				check(note != null and arcade.cards.is_empty() and arcade.grid.get_child_count() == 1,
					"empty tab %s shows its 'no games yet' note" % name)
				continue
			check(want > 0 and arcade.cards.size() == want and arcade.grid.get_child_count() == want,
				"tab %s opens with all %d cards (shows %d)" % [name, want, arcade.cards.size()])
			var f := vp.gui_get_focus_owner()
			check(f != null and arcade.grid.is_ancestor_of(f), "tab %s has a highlighted card" % name)
			if want > arcade._games_in(biggest).size():
				biggest = k
		# The Family Trophy Hall (arcade/hall.gd): the first tab, one tile per story game with its friend, growth and
		# golden star, all inside the tile; it loads a few games a frame, so it's ready within a moment.
		for i in 120:
			if arcade.hall_ready:
				break
			await frames(1)
		check(arcade.hall_ready, "the Trophy Hall finished loading")
		var ht: int = arcade._hall_tab()
		var nt: int = arcade._tab_of("new")
		# IN-DEPTH (the big ~10-hour games): right after What's New, always there (even with no games yet); it shows
		# exactly the games flagged "in_depth", each a real game with a scene.
		var dt: int = arcade._tab_of("in_depth")
		check(dt == nt + 1, "IN-DEPTH is the tab right after What's New (in-depth %d, new %d)" % [dt, nt])
		var flagged: Array[int] = []
		for i in arcade.GAMES.size():
			var g: Dictionary = arcade.GAMES[i]
			check(not g.has("in_depth") or g.in_depth is bool, "%s: in_depth is true/false" % g.id)
			if bool(g.get("in_depth", false)):
				flagged.append(i)
				check(ResourceLoader.exists(str(g.scene)), "IN-DEPTH game %s is a real game (%s)" % [g.id, g.scene])
		if dt >= 0:
			check(arcade._games_in(dt) == flagged, "the IN-DEPTH tab shows exactly the flagged games (%s)" % str(flagged))
		check(ht == dt + 1, "the Trophy Hall is the first tab after What's New and IN-DEPTH (hall %d, in-depth %d)" % [ht, dt])
		# What's New (arcade/whats_new.gd): the first tab, one tile per game with news: its friend, a NEW! badge on
		# what nobody opened yet, pictures and one line, all inside the tile; nothing cut off or overlapping.
		check(nt == 0, "What's New is the first tab (%d)" % nt)
		if nt >= 0:
			arcade._show_category(nt, true)
			await frames(3)
			var nbad := []
			for i in arcade.cards:
				var card: Button = arcade.cards[i]
				var news: Control = card.get_node_or_null("News")
				if news == null or news.find_child("Friend", true, false) == null or news.find_child("Line", true, false) == null:
					nbad.append(str(arcade.GAMES[i].id) + " (missing parts)")
					continue
				var cr := card.get_global_rect().grow(1.0)
				for part in news.find_children("*", "Control", true, false):
					if part.name in ["NewBadge", "Friend", "Pictures", "Line", "Shot"] and not cr.encloses((part as Control).get_global_rect()):
						nbad.append("%s (%s sticks out)" % [arcade.GAMES[i].id, part.name])
			check(nbad.is_empty() and arcade.cards.size() >= 1, "every news tile has its friend and line inside it (%d tiles; %s)" % [arcade.cards.size(), str(nbad)])
		# Every tab: no text cut off by the screen or drawn over other text (core/layout_check.gd).
		for k in tabs.size():
			arcade._show_category(k, true)
			await frames(3)
			var probs: Array = preload("res://core/layout_check.gd").problems(vp)
			check(probs.is_empty(), "tab %s: text fits and doesn't overlap (%s)" % [arcade.CATEGORIES[tabs[k]].name, str(probs.slice(0, 3))])
		if ht >= 0:
			arcade._show_category(ht, true)
			await frames(3)
			var bad := []
			for i in arcade.cards:
				var card: Button = arcade.cards[i]
				var hall: Control = card.get_node_or_null("Hall")
				if hall == null or hall.find_child("Grown", true, false) == null or (hall.find_child("StarDone", true, false) == null and hall.find_child("StarToDo", true, false) == null):
					bad.append(str(arcade.GAMES[i].id) + " (missing parts)")
					continue
				var cr := card.get_global_rect().grow(1.0)
				for part in hall.get_children():
					if not cr.encloses((part as Control).get_global_rect()):
						bad.append("%s (%s sticks out)" % [arcade.GAMES[i].id, part.name])
			check(bad.is_empty() and arcade.cards.size() >= 30, "every hall tile has its friend, growth and star inside it (%d tiles; %s)" % [arcade.cards.size(), str(bad)])
		# LB / RB move between tabs.
		arcade._show_category(0, true)
		await frames(2)
		await tap(JOY_BUTTON_RIGHT_SHOULDER)
		check(arcade.cat == 1, "RB opens the next tab")
		await tap(JOY_BUTTON_LEFT_SHOULDER)
		check(arcade.cat == 0, "LB goes back")
		# A deploy rebuilds the menu (_rebuild_tv_menu): the tab on screen stays, even one with no game of its own (the
		# empty IN-DEPTH tab jumped to ACTION, tests/safe_apply_bot 2026-11-26), kept by its id (not its place in tabs()).
		for k in tabs.size():
			arcade._show_category(k, true)
			await frames(2)
			var want_id: String = arcade.cat_id
			var want_sel: int = arcade.selected
			arcade._rebuild_tv_menu()
			await frames(2)
			check(arcade.cat_id == want_id and arcade.selected == want_sel, "a rebuild keeps tab %s and game %d (now %s / %d)" % [want_id, want_sel, arcade.cat_id, arcade.selected])
		arcade._show_category(0, true)
		await frames(2)

		# Biggest tab: walk the highlight to the last card with the d-pad; the card must be fully on screen.
		arcade._show_category(biggest, true)
		await frames(3)
		var n: int = arcade.grid.get_child_count()
		var last: Control = arcade.grid.get_child(n - 1)
		var cols: int = arcade.grid.columns
		for i in ceili(float(n) / cols) + 1:
			await tap(JOY_BUTTON_DPAD_DOWN)
		for i in cols:
			if vp.gui_get_focus_owner() == last:
				break
			await tap(JOY_BUTTON_DPAD_RIGHT)
		await frames(6)  # follow_focus scrolls deferred
		var scroll: ScrollContainer = arcade.find_child("Cards", true, false)
		check(scroll != null, "the cards are in a ScrollContainer named Cards")
		var fo := vp.gui_get_focus_owner()
		check(fo == last, "the d-pad reaches the last card (focus on card %d of %d) on the biggest tab %s" % [fo.get_index() if fo != null and fo.get_parent() == arcade.grid else -1, n, arcade.CATEGORIES[tabs[biggest]].name])
		if scroll != null:
			var sr := scroll.get_global_rect().grow(1.0)
			var cr := last.get_global_rect()
			check(sr.encloses(cr), "the highlighted last card %s is fully inside the card area %s (it scrolled)" % [str(cr), str(sr)])
			check(screen.grow(1.0).encloses(cr), "the highlighted last card is fully on screen")
			check(sr.end.y <= screen.end.y + 1.0, "the card area ends on screen")
			# And back up to the first card: it scrolls back.
			for i in ceili(float(n) / cols) + 1:
				await tap(JOY_BUTTON_DPAD_UP)
			await frames(6)
			var first: Control = arcade.grid.get_child(0)
			for i in cols:
				await tap(JOY_BUTTON_DPAD_LEFT)
			await frames(6)
			check(sr.encloses(first.get_global_rect()), "going back up scrolls the first card fully into view")

		# Hint label and title band.
		var hint: Label = arcade.find_child("Hint", true, false)
		check(hint != null, "there is a hint label")
		if hint != null:
			var hr := hint.get_global_rect()
			check(screen.grow(0.5).encloses(hr), "the hint %s is fully inside the screen %s" % [str(hr), str(screen.size)])
			check(scroll == null or hr.position.y >= scroll.get_global_rect().end.y - 0.5, "the hint is below the cards")
			check(hint.text.contains("Start: quit") == bool(sc.can_quit), "the hint mentions Start: quit only where Start quits")
		var band: Control = arcade.find_child("TitleBand", true, false)
		var status: Label = arcade.find_child("Status", true, false)
		check(band != null and status != null, "title band and status line exist")
		if band != null and status != null:
			check(band.get_global_rect().end.y >= status.get_global_rect().end.y, "the title band %s covers the status line %s" % [str(band.get_global_rect()), str(status.get_global_rect())])
			check(band.get_global_rect().size.x >= screen.size.x - 1.0, "the title band spans the screen")

		# The screen changes size (a Deck docked to a monitor, a window resized): the menu rebuilds to fit.
		vp.size_2d_override = Vector2i(1100, 800)
		await frames(6)
		check(arcade.grid != null and is_instance_valid(arcade.grid) and arcade.grid.columns == 1,
			"a narrow screen rebuilds the menu with 1 column (got %d)" % (arcade.grid.columns if is_instance_valid(arcade.grid) else -1))
		vp.size_2d_override = Vector2i(stretched(sc.size))
		await frames(6)
		check(is_instance_valid(arcade.grid) and arcade.grid.get_child_count() > 0, "and back again")

		# Start: the quit dialog (only where quitting is allowed).
		await tap(JOY_BUTTON_START)
		await frames(2)
		var open: bool = arcade.quit_panel != null and is_instance_valid(arcade.quit_panel)
		if bool(sc.can_quit):
			check(open, "Start opens the quit dialog on a %s" % label)
			if open:
				var texts := []
				for l in arcade.quit_panel.find_children("*", "Label", true, false):
					texts.append((l as Label).text)
				check(texts.has("Quit the arcade?"), "it asks \"Quit the arcade?\"")
				check(screen.encloses(arcade.quit_panel.get_global_rect()), "the quit dialog is on screen")
				await tap(JOY_BUTTON_B)
				await frames(2)
				check(arcade.quit_panel == null or not is_instance_valid(arcade.quit_panel), "B closes the quit dialog")
				await tap(JOY_BUTTON_START)
				await frames(2)
				check(arcade.quit_panel != null and is_instance_valid(arcade.quit_panel), "Start opens it again")
				await tap(JOY_BUTTON_START)
				await frames(2)
				check(arcade.quit_panel == null or not is_instance_valid(arcade.quit_panel), "Start closes it")
				await tap(JOY_BUTTON_START)
				await frames(2)
				await tap(JOY_BUTTON_A)  # ONE press on the highlighted "Keep playing"
				await frames(2)
				check(arcade.quit_panel == null or not is_instance_valid(arcade.quit_panel), "one A press on \"Keep playing\" closes it")
		else:
			check(not open, "Start does NOT open a quit dialog on the %s" % label)
			if open:
				arcade._toggle_quit_menu()

		# A on a card launches that game.
		await frames(2)
		var f2 := vp.gui_get_focus_owner()
		var want_scene := ""
		for i in arcade.cards:
			if arcade.cards[i] == f2:
				want_scene = str(arcade.GAMES[i].scene)
		check(want_scene != "", "a card is highlighted before pressing A")
		await tap(JOY_BUTTON_A)
		# Wait for the game in seconds, not frames: a lobby host waits 0.4 s (game time) so the "start" reaches the TV, and
		# networked bots run without --fixed-fps, where 40 frames were over long before that (2026-10-30: a false
		# "A launches ... now running: nothing" as host).
		# (game time, not the wall clock: a busy machine runs fewer game seconds per real one, so a 3 s wall deadline could
		# end before the host's 0.4 s of game time did; dev.debt test-wall-clock-wait, 2026-11-29)
		var waited := 0.0
		while waited < 3.0:
			await frames(1)
			waited += get_process_delta_time()
			var c := get_tree().current_scene
			if c != null and c.scene_file_path == want_scene:
				break
		await frames(2)
		var cur := get_tree().current_scene
		check(cur != null and cur.scene_file_path == want_scene,
			"A launches the highlighted game %s (now running: %s)" % [want_scene, cur.scene_file_path if cur else "nothing"])
		vp.queue_free()
		await frames(30)  # let the game run a moment (its errors count too)
		# The game's pause menu (core/pause_menu.gd): Start, d-pad down twice, A on "Back to Arcade" asks, down + A (YES) -> the arcade.
		var menus := get_tree().get_nodes_in_group("pause_menu")
		check(not menus.is_empty(), "the game has the shared pause menu")
		if not menus.is_empty():
			kit.allow_pause = true
			menus[0]._open(DEV)
			await get_tree().create_timer(0.6).timeout  # a kid looks at the menu (A in the first 0.4 s of game time is still gameplay; frames would race it without --fixed-fps)
			for i in 2:
				await press(JOY_BUTTON_DPAD_DOWN)
			var fb := get_viewport().gui_get_focus_owner()
			check(fb is Button and (fb as Button).text == "Back to Arcade", "d-pad down twice highlights Back to Arcade (got %s)" % (fb.get("text") if fb else "nothing"))
			await press(JOY_BUTTON_A)
			# Leaving asks first: NO (keep playing) is focused, YES is one down.
			fb = get_viewport().gui_get_focus_owner()
			check(menus[0].asking_leave() and fb is Button and (fb as Button).text == "No, keep playing", "Back to Arcade asks 'Leave this game?' with NO focused (got %s)" % (fb.get("text") if fb else "nothing"))
			check(get_tree().current_scene.scene_file_path == want_scene, "Back to Arcade alone doesn't leave the game")
			await press(JOY_BUTTON_DPAD_DOWN)
			await press(JOY_BUTTON_A)
			await get_tree().create_timer(1.0).timeout  # net.go_to_arcade waits 0.4 s (game time)
			await frames(5)
			var now := get_tree().current_scene
			check(now != null and now.scene_file_path == "res://arcade.tscn", "Back to Arcade + YES goes back to the arcade (now: %s)" % (now.scene_file_path if now else "nothing"))
			check(not get_tree().paused, "the arcade is not paused")
			kit.allow_pause = false
