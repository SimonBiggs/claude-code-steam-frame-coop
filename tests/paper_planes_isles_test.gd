extends SceneTree
## WIND ISLES archipelagos (games/paper_planes/isles_gen.gd): the validator over many seeds and a year+ of days
## (no game, no window):
##   godot-test --headless --path . -s res://tests/paper_planes_isles_test.gd      (SEEDS=500 for more)
## Every island has an updraft and a landing spot; every updraft, landmark and note can be glided to from the start
## through an updraft chain; you can take off again from every roof and landing spot; nothing overlaps; the same
## seed / date gives the same archipelago. Plus the unlocks and the story notes (isles_data.gd).
## Prints "SCRIPT ERROR: ..." for each failure, then PASS / FAIL.

const IslesGen := preload("res://games/paper_planes/isles_gen.gd")
const IslesData := preload("res://games/paper_planes/isles_data.gd")
const Seeded := preload("res://core/seeded.gd")

var fails := 0


func _initialize() -> void:
	var seeds := int(OS.get_environment("SEEDS")) if OS.has_environment("SEEDS") else 120
	var t0 := Time.get_ticks_msec()
	var r := Seeded.validate(func(s: int) -> Dictionary: return IslesGen.make(s), IslesGen.check, Seeded.test_count(seeds), 5,
		[0, 1, 999999, IslesGen.daily_seed("2026-12-02")], "ISLES")
	fails += (r.failures as Array).size()
	var rd := Seeded.validate_days(func(date: String) -> Dictionary: return IslesGen.make(IslesGen.daily_seed(date)),
		IslesGen.check, 400, "TODAY'S ISLES", ["2026-12-02", "2026-12-03"])
	fails += (rd.failures as Array).size()
	# Variety: islands, landmark kinds and note hiding places differ between seeds.
	var kinds := {}
	var wheres := {}
	var counts := {}
	for s in 30:
		var w := IslesGen.make(300 + s)
		counts[(w.islands as Array).size()] = true
		for lm in w.landmarks:
			kinds[lm.kind] = true
		for nt in w.notes:
			wheres[nt.where] = true
	_expect(kinds.size() == IslesGen.LANDMARKS.size(), "every landmark kind appears (%s)" % str(kinds.keys()))
	_expect(wheres.size() >= 4, "notes hide in every kind of place (%s)" % str(wheres.keys()))
	_expect(counts.size() >= 2, "archipelagos differ in size (%s)" % str(counts.keys()))
	_expect(IslesGen.daily_seed("2026-12-02") != IslesGen.daily_seed("2026-12-03"), "a new archipelago every day")
	# A route really is flyable by the same rule: each hop reaches the next updraft, the last reaches the roof.
	var w0 := IslesGen.make(77)
	for i in (w0.landmarks as Array).size():
		var lm: Dictionary = w0.landmarks[i]
		var path: Variant = IslesGen.route(w0, w0.spawn, lm.c, float(lm.roof), i)
		_expect(path is Array, "seed 77: a route to the %s" % lm.name)
	# Unlocks and notes.
	_expect(IslesData.unlocked(IslesData.COLORS, 0) == ["cream"], "a new flyer has cream paper")
	_expect(IslesData.unlocked(IslesData.PATTERNS, 0) == ["plain"], "and no pattern")
	_expect(IslesData.newly(0, 2) == ["SKY BLUE", "STRIPES"], "two finds unlock sky blue and stripes (%s)" % str(IslesData.newly(0, 2)))
	_expect(IslesData.cycle(IslesData.COLORS, "cream", 3) == "sky" and IslesData.cycle(IslesData.COLORS, "rose", 3) == "cream", "colours cycle through the unlocked ones")
	_expect(IslesData.unlocked(IslesData.COLORS, 99).size() == IslesData.COLORS.size(), "every colour can be unlocked")
	_expect(String(IslesData.note_line(0)[0]) == "TILLY" and String(IslesData.note_line(IslesData.NOTES.size())[0]) == "KEEPSAKE", "notes read in story order, then keepsakes")
	for nl in IslesData.NOTES:
		_expect(String(nl[1]).length() <= 110, "a note fits a story card: %s" % String(nl[1]))
	_expect(IslesData.finds({"isles_notes": 3, "isles_book": {"windmill": 2, "lighthouse": 1}}) == 6, "finds = notes + stamps")
	print("ISLES: %d seeds + %d days checked in %d ms" % [int(r.checked), int(rd.checked), Time.get_ticks_msec() - t0])
	print("FAIL paper_planes_isles_test: %d failures" % fails if fails > 0 else "PASS paper_planes_isles_test")
	quit(1 if fails > 0 else 0)


func _expect(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		print("SCRIPT ERROR: %s" % what)
