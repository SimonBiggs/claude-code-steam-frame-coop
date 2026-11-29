extends RefCounted
## KART RACE HOT STREAK (core/hot_streak.gd, shared with Marble Maze and Sky Bots): the CPU buddies ramp with the family.
## Measured 2026-11-29 (arcade telemetry, every Kart Race run so far): the TV player won the Candy Cup's first race on
## ZOOM; both VR races on ZOOM ended in last place (34 wall bumps, then a quit 28 s into the next race). So ZOOM's CPUs
## now start a little gentler, and a family that keeps winning heats them back up:
##  - a race a human WINS is a "clean" round: every HotStreak.EVERY wins in a row heat the CPUs up one step (a story card
##    says so); a race where the best human came LAST (or nobody finished) cools a step quietly; anything else just ends
##    the streak. TIME TRIAL has no CPUs, so no heat.
##  - heat makes the CPUs a little faster and ease off less when they are ahead (HEAT below). Saved per speed ("heat",
##    "streak" in the save: {"gentle": n, "zoom": n}); a new sitting starts one step cooler (HotStreak.session_start).
##  - FAIR at every heat (check(), tests/kart_deep_test.gd): a CPU never out-drives a clean human in the same kart (skill
##    <= 1 x the catch-up the human gets too), never goes faster than the speed trackgen.gd proves every bend at (so a
##    heated CPU never ends up in the walls), and GENTLE's CPUs always still ease off ahead of the kids.
## Pure data + functions; main.gd keeps the save and applies it on the host (CPUs only drive there).

const HotStreak := preload("res://core/hot_streak.gd")
const Cups := preload("res://games/kart_race/cups.gd")
const TrackGen := preload("res://games/kart_race/trackgen.gd")

## Per speed, per heat: the CPUs' skill (x a human kart's top speed) and how much they slow when ahead of the kids
## (1.0 = not at all; only used when the speed has cpu_ease). Index = heat; its size - 1 = the cap.
const HEAT := {
	"gentle": [{"skill": 0.92, "ease": 0.85}, {"skill": 0.95, "ease": 0.9}],
	"zoom": [{"skill": 0.96, "ease": 1.0}, {"skill": 0.98, "ease": 1.0}, {"skill": 1.0, "ease": 1.0}],
}
const LINE := "%d wins in a row! Racers go faster!"
const PIC := "rocket"  # the HOT STREAK story card's picture (zoom's rocket: the CPUs zoom faster)
const MAX_SPEED := 14.0  # kart.gd MAX_SPEED (a test pins it)
const CPU_KART := "medium"  # CPUs always drive the middle kart (main.gd)


## The most heat a speed allows (0 = no heat: time trial).
static func cap(mode: String) -> int:
	return (HEAT[mode] as Array).size() - 1 if HEAT.has(mode) else 0


## What the CPUs drive like at this heat (clamped to the speed's range).
static func at(mode: String, heat: int) -> Dictionary:
	if not HEAT.has(mode):
		return {"skill": float(Cups.mode(mode).cpu_skill), "ease": 0.85}
	var a: Array = HEAT[mode]
	return a[clampi(heat, 0, a.size() - 1)]


## How the race went for HotStreak.step: 0 = clean (a human won), big = rough (best human last or nobody finished),
## 1 = in between (the streak ends, nothing cools). best_place: the best human's place (<= 0 = nobody finished);
## karts: karts in the race.
static func falls_for(best_place: int, karts: int, humans: int) -> int:
	if best_place == 1:
		return 0
	if best_place <= 0 or (karts > 1 and best_place >= karts):
		return maxi(2, humans)
	return 1


## After a race: [heat, streak, change -1 / 0 / +1]. HotStreak's rules, with this game's caps (not HotStreak.CAPS).
static func step(heat: int, streak: int, falls: int, humans: int, mode: String) -> Array:
	var c := cap(mode)
	if c <= 0:
		return [0, 0, 0]
	var h := clampi(heat, 0, c)
	if falls <= 0:
		streak += 1
		if streak % HotStreak.EVERY == 0 and h < c:
			return [h + 1, streak, 1]
		return [h, streak, 0]
	if falls >= maxi(2, humans) and h > 0:
		return [h - 1, 0, -1]
	return [h, 0, 0]


static func line(streak: int) -> String:
	return LINE % streak


## Problems (empty = fair).
static func check() -> Array[String]:
	var why: Array[String] = []
	var human_kart: Dictionary = Cups.kart(CPU_KART)
	for m in HEAT:
		if not Cups.MODES.has(m):
			why.append("heat for unknown speed %s" % m)
			continue
		var md: Dictionary = Cups.mode(m)
		var prev := 0.0
		for h in (HEAT[m] as Array).size():
			var a := at(m, h)
			var skill := float(a.skill)
			if skill > 1.0:
				why.append("%s heat %d: CPUs out-drive a clean human (skill %.2f)" % [m, h, skill])
			if skill < prev:
				why.append("%s heat %d: CPUs get slower as it heats up" % [m, h])
			prev = skill
			# Fastest a heated CPU cruises: its skill x the full catch-up x the speed x its kart. Every bend is proven at CRUISE.
			var top := MAX_SPEED * skill * (1.0 + float(md.catch)) * float(md.speed) * float(human_kart.top)
			if top > TrackGen.CRUISE + 0.01:
				why.append("%s heat %d: CPUs cruise at %.1f m/s, faster than every bend is proven for (%.1f)" % [m, h, top, TrackGen.CRUISE])
			if bool(md.cpu_ease) and float(a.ease) >= 1.0:
				why.append("%s heat %d: CPUs no longer ease off ahead of the kids" % [m, h])
			if float(a.ease) <= 0.0 or float(a.ease) > 1.0:
				why.append("%s heat %d: ease %.2f" % [m, h, float(a.ease)])
		if cap(m) < 1:
			why.append("%s never heats up" % m)
	if not HEAT.has("gentle") or cap("gentle") > 1:
		why.append("gentle heats up more than one step")
	if cap("trial") != 0:
		why.append("time trial has heat (no CPUs)")
	if line(12).length() > 40:
		why.append("line too long for a story card")
	# The rules: two wins heat, a rough race cools, a middle race just ends the streak, the cap holds.
	var cases := [[[0, 0, 0, 1, "gentle"], [0, 1, 0]], [[0, 1, 0, 1, "gentle"], [1, 2, 1]], [[1, 3, 0, 1, "gentle"], [1, 4, 0]],
		[[1, 2, 2, 1, "gentle"], [0, 0, -1]], [[1, 2, 1, 1, "zoom"], [1, 0, 0]], [[2, 5, 0, 2, "zoom"], [2, 6, 0]],
		[[5, 0, 0, 1, "zoom"], [2, 1, 0]], [[0, 1, 0, 1, "trial"], [0, 0, 0]]]
	for c in cases:
		var a: Array = c[0]
		var got := step(int(a[0]), int(a[1]), int(a[2]), int(a[3]), String(a[4]))
		if var_to_str(got) != var_to_str(c[1]):
			why.append("step%s = %s, want %s" % [str(a), str(got), str(c[1])])
	if falls_for(1, 4, 1) != 0 or falls_for(4, 4, 1) < 2 or falls_for(2, 4, 1) != 1 or falls_for(-1, 4, 2) < 2 or falls_for(1, 1, 1) != 0:
		why.append("falls_for")
	return why
