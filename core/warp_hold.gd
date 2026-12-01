extends RefCounted
## WARP HOLD: the host moved a body another machine owns (a TV player's hero, a hider sent to jail). Until that
## machine has applied the move, its snapshots still carry the OLD spot, and a host that takes them at once puts the
## body back there for a round trip: Dungeon Delve woke the new floor's room 2 (the camp room sits on the same
## cell), shut its puzzle door and stranded the party with a blank guide (seed 432278, VR host + TV joiner,
## 2026-12-01). Use: `hold.start(p)` where the host places the body, `if not hold.accept(p): return` first thing in
## the body's remote-position setter, `hold.tick(delta)` every frame. A snapshot near the new spot (the owner has
## caught up) ends the hold; HOLD s with none ends it anyway (a lagging owner: never stuck on the host's guess).
## tests/warp_hold_test.gd checks it and that every game warping remote bodies uses it.

const HOLD := 1.5
const NEAR := 2.0

var at := Vector3.INF
var t := 0.0


func start(p: Vector3) -> void:
	at = p
	t = HOLD


func holding() -> bool:
	return at != Vector3.INF


func tick(delta: float) -> void:
	if at == Vector3.INF:
		return
	t -= delta
	if t <= 0.0:
		at = Vector3.INF


## Take this remote position? false = an old one from before the warp (drop it).
func accept(p: Vector3) -> bool:
	if at == Vector3.INF:
		return true
	if Vector2(p.x - at.x, p.z - at.z).length() <= NEAR:
		at = Vector3.INF
		return true
	return false
