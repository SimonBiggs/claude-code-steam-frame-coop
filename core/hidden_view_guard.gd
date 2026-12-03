extends Node
## A hidden view's HUD really stops (a service, core/services.gd). A SubViewport breaks Godot's visibility chain: the
## HUD inside a hidden SubViewportContainer (an inactive player's split view, a prebuilt P2 view, split_view's
## SharedView while the screen is split) still counts as visible, so its animated pictures, story cards, bars and
## tweens kept running and redrawing every frame for a view nobody sees (2026-12-03: Sky Bots in VR ran a hidden
## SharedView's whole HUD; 67 nodes ran _process vs its budget of 65, 6.1 redraws a frame instead of 3.9).
## This hides every CanvasLayer / CanvasItem directly under such a view's SubViewport while the container isn't visible
## in the tree, and shows again only what it hid. A game that hides its HUD while the view shows keeps it hidden; one
## that shows it while the view is hidden gets it hidden again until the view shows. (A game setting visible = false
## on a HUD the guard already hid is a no-op Godot doesn't signal: it comes back with the view.)
## No _process: signals only. tests/hidden_view_guard_test.gd checks it.

const HID := &"hidden_view_guard_hid"

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	get_tree().node_added.connect(_on_node_added)
	for c in get_tree().root.find_children("*", "SubViewportContainer", true, false):
		_watch(c)


func _exit_tree() -> void:
	if get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _on_node_added(n: Node) -> void:
	if n is SubViewportContainer:
		_watch(n)
	elif n is SubViewport or n is CanvasLayer or n is CanvasItem:
		# a view's HUD built (or rebuilt) after the view was hidden
		var p := n.get_parent()
		if p is SubViewport and p.get_parent() is SubViewportContainer:
			_apply.call_deferred(p.get_parent())
		elif n is SubViewport and p is SubViewportContainer:
			_apply.call_deferred(p)


func _watch(c: SubViewportContainer) -> void:
	if not c.visibility_changed.is_connected(_apply):
		c.visibility_changed.connect(_apply.bind(c))
	_apply.call_deferred(c)


func _apply(c: SubViewportContainer) -> void:
	if not is_instance_valid(c) or not c.is_inside_tree():
		return
	var on := c.is_visible_in_tree()
	for vp in c.get_children():
		if not vp is SubViewport:
			continue
		for l in vp.get_children():
			if not (l is CanvasLayer or l is CanvasItem):
				continue
			if not l.visibility_changed.is_connected(_on_layer_changed):
				l.visibility_changed.connect(_on_layer_changed.bind(l, c))
			if on:
				if l.has_meta(HID):
					l.remove_meta(HID)
					l.visible = true
			elif l.visible:
				l.set_meta(HID, true)
				l.visible = false


## A watched layer changed (the signal can arrive after _apply: our own changes are told apart by HID). Hidden by
## someone else -> not ours to bring back; shown while its view is hidden -> hidden again (still ours to bring back).
func _on_layer_changed(l: Node, c: SubViewportContainer) -> void:
	if not is_instance_valid(l):
		return
	if not l.visible:
		if not l.has_meta(HID):
			return
		if is_instance_valid(c) and c.is_inside_tree() and c.is_visible_in_tree():
			l.remove_meta(HID)  # hidden by the game while its view shows
	elif is_instance_valid(c) and c.is_inside_tree() and not c.is_visible_in_tree():
		_apply.call_deferred(c)
