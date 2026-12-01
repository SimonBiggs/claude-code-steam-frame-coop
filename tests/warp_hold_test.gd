extends SceneTree
## WARP HOLD (core/warp_hold.gd): when the host moves a body another machine drives, that machine's snapshots from
## before the move must not put it back (Dungeon Delve seed 432278, VR host + TV joiner, 2026-12-01: the old spot
## woke the next floor's room 2 behind a puzzle door and stranded the party with a blank guide).
## 1. WarpHold drops old spots, takes the first one near the new spot, and lets go after HOLD s by itself.
## 2. A Dungeon Delve / Crystal Saga hero the host warps stays put through old snapshots, then follows its owner.
## 3. Every game that tells another machine to move its own body (net.event "warp" / "teleport") holds the body on
##    the host too: WarpHold, or kart_race's tp_guard.
##   godot-test --headless --path . -s res://tests/warp_hold_test.gd     Prints WARP HOLD: PASS / FAIL.

const WarpHold := preload("res://core/warp_hold.gd")

var fails := 0


func _expect(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("WARP HOLD: FAIL ", what)


func _initialize() -> void:
	# 1. The hold itself.
	var h := WarpHold.new()
	_expect(h.accept(Vector3(50, 0, 50)), "no hold: every spot is taken")
	h.start(Vector3(0, 0, 0))
	_expect(not h.accept(Vector3(0, 0, 12)), "an old spot (12 m away) is dropped while holding")
	h.tick(0.5)
	_expect(not h.accept(Vector3(0, 0, 12)), "still dropped half a second later")
	_expect(h.accept(Vector3(0.5, 0, 0.4)), "a spot near the warp (the owner caught up) is taken")
	_expect(not h.holding() and h.accept(Vector3(0, 0, 12)), "...and ends the hold")
	h.start(Vector3(0, 0, 0))
	h.tick(WarpHold.HOLD + 0.1)
	_expect(h.accept(Vector3(0, 0, 12)), "a lagging owner: the hold lets go after HOLD s")

	# 2. The heroes that the hosts warp with _warp_hero.
	for path in ["res://games/dungeon_delve/hero.gd", "res://games/crystal_saga/hero.gd"]:
		var hero: Node3D = load(path).new()
		_expect(hero.has_method("warp_remote"), "%s has warp_remote" % path)
		if not hero.has_method("warp_remote"):
			hero.free()
			continue
		hero.owned = false
		hero.warp_remote(Vector3(4, 0, 48))
		hero.set_remote(Vector3(4, 0, 24), 0.0, false)  # the owner's snapshot from before the warp
		_expect(hero.position.distance_to(Vector3(4, 0, 48)) < 0.01, "%s: an old snapshot doesn't pull the warped hero back (at %s)" % [path, hero.position])
		hero.set_remote(Vector3(4.5, 0, 48.3), 0.0, false)
		_expect(hero._target.distance_to(Vector3(4.5, 0, 48.3)) < 0.01, "%s: the owner's next spots are followed again" % path)
		hero.free()

	# 3. Every game that moves a remote body holds it.
	for id in DirAccess.get_directories_at("res://games"):
		var src := ""
		for fn in DirAccess.get_files_at("res://games/%s" % id):
			if fn.ends_with(".gd"):
				src += FileAccess.get_file_as_string("res://games/%s/%s" % [id, fn])
		var rx := RegEx.create_from_string("net\\.event\\(\"(warp|teleport)\"")
		if rx.search(src) == null:
			continue
		_expect(src.contains("WarpHold") or src.contains("tp_guard"), "games/%s sends another machine a warp/teleport but doesn't hold the body on the host (core/warp_hold.gd)" % id)
		if src.contains("func _warp_hero("):
			_expect(src.contains("warp_remote("), "games/%s: _warp_hero must call warp_remote for a TV machine's hero" % id)
	print("WARP HOLD: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)
