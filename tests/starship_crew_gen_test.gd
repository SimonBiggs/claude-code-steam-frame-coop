extends SceneTree
## STARSHIP CREW seeded missions: proves every mission is flyable and fair (no game, no window).
##   godot-test --headless --path . -s res://tests/starship_crew_gen_test.gd      (SEEDS=500 for more)
## For every kind and tier (several laps each) and TODAY'S MISSION: games/starship_crew/missiongen.gd
## check() (rings in bounds and each one reachable from the last, laps join up, every rock and alien on
## the TV screen long enough to zap, no overlapping waves, never too many at once, plenty of stars,
## targets on both sides of the screen); same seed -> same mission; higher tiers are busier and faster;
## the lessons and every trip pass; hand-broken missions are caught; the story rules (story.gd);
## and it all stays fast. The real proof is the bot flying generated trips (SC_TRIPS=3).
## Prints "SCRIPT ERROR: ..." for each failure.

const MissionGen := preload("res://games/starship_crew/missiongen.gd")
const Story := preload("res://games/starship_crew/story.gd")
const Seeded := preload("res://core/seeded.gd")
const Space := preload("res://games/starship_crew/space.gd")
const TestTime := preload("res://tests/test_time.gd")

var fails := 0


func _initialize() -> void:
	var seeds := int(OS.get_environment("SEEDS")) if OS.has_environment("SEEDS") else 40
	var total := 0
	var t0 := TestTime.start()
	var gens := 0
	var busy := {}
	for kind in MissionGen.KINDS:
		for tier in MissionGen.TIERS:
			for lap in [0, 1, 7]:
				var r := Seeded.validate(func(s: int) -> Dictionary: return MissionGen.generate(s, kind, tier, lap),
					func(m: Dictionary) -> Array: return MissionGen.check(m), seeds, 3 + tier + lap, [0, 1, 999999], "MISSION %s T%d L%d" % [kind, tier, lap])
				total += int(r.checked)
				gens += int(r.checked) * 2
				fails += (r.failures as Array).size()
			var b := 0.0
			for s in 20:
				b += MissionGen.busyness(MissionGen.generate(500 + s * 17, kind, tier))
			busy["%s%d" % [kind, tier]] = b
	var per_ms := TestTime.ms_since(t0) / maxf(1.0, gens)
	print("mission gen: %.2f ms per mission + check (%d missions)" % [per_ms, gens])
	_expect(per_ms < 30.0, "a mission generates and checks in under 30 ms here (%.2f ms)" % per_ms)
	for kind in MissionGen.KINDS:
		_expect(float(busy["%s%d" % [kind, MissionGen.TIERS - 1]]) > float(busy["%s0" % kind]),
			"%s: higher tiers are busier (%s)" % [kind, str(busy)])
	_expect(MissionGen.speed_for(MissionGen.TIERS - 1) > MissionGen.speed_for(0), "higher tiers fly faster")
	# Every rock wave and alien wave shows up.
	var rocks := 0
	var ufos := 0
	var rings := 0
	for s in 30:
		for e in MissionGen.generate(s, "mixed", 2).events:
			match int(e[1]):
				Space.RING: rings += 1
				Space.ROCK: rocks += 1
				Space.UFO: ufos += 1
	_expect(rings > 0 and rocks > 0 and ufos > 0, "a star party has rings, rocks and aliens (%d %d %d)" % [rings, rocks, ufos])
	# Trips: the lessons, generated trips and TODAY'S MISSION all pass the validator.
	for world in [5, 1234, 777777]:
		for trips in [0, 1, 2, 5, 12]:
			var tp := Story.trip(trips, world, trips == 2, "2026-11-0%d" % (trips % 9 + 1))
			_expect(tp.size() == Story.MISSIONS, "a trip has %d missions" % Story.MISSIONS)
			for m in tp:
				for lap in 2:
					for w in MissionGen.check(MissionGen.generate(int(m.s), String(m.k), int(m.tier), lap)):
						_fail("world %d trip %d %s: %s" % [world, trips, String(m.k), w])
					total += 1
	# TODAY'S MISSION over 400+ days (and the 60 from whenever this runs), the way a trip starts it: the first
	# mission of Story.trip(..., daily_due, date), laps 0, 1 and 7 (a long mission keeps lapping), MissionGen.check.
	var days := {}
	var rd := Seeded.validate_days(func(date: String) -> Array:
			var dm: Dictionary = Story.trip(3, 77, true, date)[0]
			var out: Array = [dm]
			for lap in [0, 1, 7]:
				out.append(MissionGen.generate(int(dm.s), String(dm.k), int(dm.tier), lap))
			return out,
		func(day: Array) -> Array:
			var dm: Dictionary = day[0]
			var why: Array = []
			if Story.mission_name(dm) != "TODAY'S MISSION!" or not bool(dm.daily):
				why.append("the trip's first mission isn't TODAY'S MISSION!")
			for k in range(1, day.size()):
				for w in MissionGen.check(day[k]):
					why.append("%s lap %d: %s" % [dm.k, [0, 1, 7][k - 1], w])
			days[var_to_str(day[1].events)] = true
			return why, 400, "TODAY'S MISSION", ["2026-11-11", "2026-11-12"])
	total += int(rd.checked)
	fails += (rd.failures as Array).size()
	_expect(days.size() >= int(rd.checked) * 3 / 4, "daily missions differ (%d unique of %d)" % [days.size(), int(rd.checked)])
	# Hand checks: the validator catches broken missions.
	var m0 := MissionGen.generate(42, "rings", 3)
	var b1 := m0.duplicate(true)
	for e in b1.events:
		if int(e[1]) == Space.RING:
			e[2] = 7.0
			e[3] = -3.0
			break
	_expect(not MissionGen.check(b1).is_empty(), "a first ring far from the middle is caught")
	var b2 := m0.duplicate(true)
	var seen := 0
	for e in b2.events:
		if int(e[1]) == Space.RING:
			seen += 1
			if seen == 3:
				e[2] = -float(e[2]) - 6.5 * signf(float(e[2]) + 0.01)
				break
	_expect(not MissionGen.check(b2).is_empty(), "a ring too far to reach in time is caught")
	var b3 := MissionGen.generate(42, "rocks", 1).duplicate(true)
	for e in b3.events:
		if int(e[1]) == Space.ROCK:
			e[2] = 200.0
			break
	_expect(not MissionGen.check(b3).is_empty(), "a rock off the side of the TV screen is caught")
	var b4 := MissionGen.generate(42, "rocks", 1).duplicate(true)
	for e in b4.events:
		if int(e[1]) == Space.ROCK:
			var twin: Array = (e as Array).duplicate()
			(b4.events as Array).insert((b4.events as Array).find(e) + 1, twin)
			break
	_expect(not MissionGen.check(b4).is_empty(), "two rocks on top of each other are caught")
	var b5 := MissionGen.generate(42, "aliens", 1).duplicate(true)
	b5.events = (b5.events as Array).filter(func(e: Array) -> bool: return int(e[1]) == Space.RING)
	_expect(not MissionGen.check(b5).is_empty(), "a mission with nothing for the gunners is caught")
	var b6 := MissionGen.generate(42, "rocks", 1).duplicate(true)
	for e in b6.events:
		if int(e[1]) == Space.ROCK:
			e[2] = absf(float(e[2])) + 0.5
	_expect(not MissionGen.check(b6).is_empty(), "targets all on one side are caught")
	# Pictures: every story card picture has a drawing (all games), and every picture the captain uses exists.
	var StoryCard := load("res://core/story_card.gd")
	for e in StoryCard.check():  # (tests/story_pictures_test.gd checks the pictures in depth)
		_expect(false, e)
	var icons := ["star", "crown", "music", "trophy", "flag", "heart"]
	for part in Story.PARTS:
		_expect(StoryCard.has_picture(String(part.pic)) or icons.has(String(part.pic)), "station part picture %s exists" % part.pic)
	for pic in ["captain", "planet"]:
		_expect(StoryCard.has_picture(pic), "picture %s exists" % pic)
	# Story.
	for w in Story.self_check():
		_fail("story: " + w)
	print("mission gen: %d missions checked, %d failures" % [total, fails])
	print("BOT RESULT: %s" % ("PASS" if fails == 0 else "FAIL"))
	quit(0 if fails == 0 else 1)


func _expect(ok: bool, what: String) -> void:
	if not ok:
		_fail(what)


func _fail(what: String) -> void:
	fails += 1
	print("SCRIPT ERROR: mission gen: " + what)
