extends SceneTree
## core/hidden_view_guard.gd: a hidden view's HUD stops (its animated pictures stop processing), comes back when the
## view shows, a HUD the game hid itself stays hidden, and a HUD built while the view is hidden starts hidden.
##   godot-test --headless --path . -s res://tests/hidden_view_guard_test.gd   -> HIDDEN VIEW GUARD: PASS / FAIL

const Guard := preload("res://core/hidden_view_guard.gd")
const StoryCard := preload("res://core/story_card.gd")

var fails: Array[String] = []


func _expect(ok: bool, what: String) -> void:
	if not ok:
		fails.append(what)
		print("HIDDEN VIEW GUARD: FAIL ", what)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _initialize() -> void:
	_run.call_deferred()


func _view(hud_parent_layer: bool) -> Dictionary:
	var c := SubViewportContainer.new()
	root.add_child(c)
	var vp := SubViewport.new()
	vp.disable_3d = true
	c.add_child(vp)
	var hud: Node = CanvasLayer.new() if hud_parent_layer else Control.new()
	vp.add_child(hud)
	var pic: Control = StoryCard.picture("star", 64.0, Color.WHITE)
	if hud is CanvasLayer:
		var r := Control.new()
		hud.add_child(r)
		r.add_child(pic)
	else:
		hud.add_child(pic)
	return {"c": c, "hud": hud, "pic": pic}


func _run() -> void:
	var listed := false
	for e in preload("res://core/services.gd").SERVICES:
		listed = listed or String(e.path) == "res://core/hidden_view_guard.gd"
	_expect(listed, "core/services.gd doesn't start core/hidden_view_guard.gd")
	var guard: Node = root.get_node_or_null("HiddenViewGuard")
	if guard == null:  # Boot didn't start services in this run: start our own copy
		guard = Guard.new()
		guard.name = "HiddenViewGuardTest"
		root.add_child(guard)
	await _frames(2)
	for layer in [true, false]:
		var v := _view(layer)
		var kind := "CanvasLayer HUD" if layer else "Control HUD"
		await _frames(2)
		_expect(v.pic.is_processing(), "%s: a shown view's animated picture should run" % kind)
		v.c.visible = false
		await _frames(2)
		_expect(not v.pic.is_processing(), "%s: a hidden view's animated picture still runs _process" % kind)
		_expect(not v.pic.is_visible_in_tree(), "%s: a hidden view's HUD still counts as visible" % kind)
		v.c.visible = true
		await _frames(2)
		_expect(v.pic.is_processing() and v.hud.visible, "%s: the HUD didn't come back with its view" % kind)
		# the game hides its own HUD: it must stay hidden when the view hides and shows again
		v.hud.visible = false
		await _frames(1)
		v.c.visible = false
		await _frames(1)
		v.c.visible = true
		await _frames(2)
		_expect(not v.hud.visible, "%s: a HUD the game hid itself came back when its view showed again" % kind)
		v.hud.visible = true
		await _frames(1)
		# a HUD added while the view is hidden starts hidden
		v.c.visible = false
		await _frames(1)
		var late := CanvasLayer.new()
		(v.c.get_child(0) as SubViewport).add_child(late)
		var lp: Control = StoryCard.picture("star", 64.0, Color.WHITE)
		late.add_child(lp)
		await _frames(2)
		_expect(not lp.is_processing(), "%s: a HUD built while the view is hidden still runs" % kind)
		v.c.visible = true
		await _frames(2)
		_expect(lp.is_processing(), "%s: a HUD built while hidden didn't show with its view" % kind)
		v.c.queue_free()
	await _frames(1)
	print("HIDDEN VIEW GUARD: %s" % ("PASS" if fails.is_empty() else "FAIL (%d)" % fails.size()))
	quit(0 if fails.is_empty() else 1)
