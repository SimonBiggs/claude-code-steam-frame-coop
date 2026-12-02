extends RefCounted
## NEW! - the arcade's ONE look for "something new here, try it" (gold tag that gently pulses), shared by the
## arcade's What's New board (arcade/whats_new.gd tiles and tab) and the games' own first screens / worlds:
##   const NewBadge := preload("res://core/new_badge.gd")
##   add_child(NewBadge.tag())                         # 2D: a tilted gold "NEW!" tag (Control), pulsing
##   var b := NewBadge.tag_3d("SOOT'S GRABBER")       # 3D: "NEW!" + an optional line + a bobbing gold arrow down
##   b.position = thing + Vector3(0, 2.2, 0); add_child(b)   # the arrow's tip is at the node's origin
##   PickOrbs entries with "new": true get one over their orb by themselves (core/pick_orbs.gd).
## A game shows it until the family has TRIED the thing (a "tried" flag in the game's own save, published by the
## host as net state so every lobby machine shows or hides it together), then never again. Telemetry.feature
## (core/telemetry.gd) records the time spent in it and whether that was the family's first go.

const UiKit := preload("res://core/ui_kit.gd")

const GOLD := Color(1.0, 0.86, 0.3)
const INK := Color(0.25, 0.08, 0.2)  ## the tag's writing / the 3D outline
const NAME_3D := "NewBadge3D"


## The 2D tag (a gold tag tilted a little, gently pulsing). s = size factor.
static func tag(s: float = 1.0) -> Control:
	var t := PanelContainer.new()
	t.name = "NewBadge"
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.add_theme_stylebox_override("panel", UiKit.stylebox(GOLD, 1.0, 12.0 * s, Color(1, 1, 1, 0.9), 2.0 * s, 0.0, Vector2(8, 1) * s))
	var l := Label.new()
	l.text = "NEW!"
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", int(22 * s))
	l.add_theme_color_override("font_color", INK)
	t.add_child(l)
	t.rotation = deg_to_rad(-10.0)
	t.ready.connect(func() -> void:
		t.pivot_offset = t.size * 0.5
		var tw := t.create_tween().set_loops()
		tw.tween_property(t, "scale", Vector2.ONE * 1.1, 0.6).set_trans(Tween.TRANS_SINE)
		tw.tween_property(t, "scale", Vector2.ONE, 0.6).set_trans(Tween.TRANS_SINE))
	return t


## The 3D tag: a pulsing gold "NEW!" (always facing the camera), an optional short line under it, and a gold arrow
## bobbing down at the thing. The node's origin is the arrow's tip: put it just above the thing. s = size factor
## (1.0 = right for a room-sized camera ~8 m away; VR and big worlds scale it).
static func tag_3d(line: String = "", s: float = 1.0, arrow: bool = true) -> Node3D:
	var root := Node3D.new()
	root.name = NAME_3D
	var top := 0.0
	if arrow:
		var a := MeshInstance3D.new()
		a.name = "Arrow"
		var cm := CylinderMesh.new()  # a cone, tip down
		cm.top_radius = 0.22 * s
		cm.bottom_radius = 0.0
		cm.height = 0.42 * s
		cm.radial_segments = 12
		cm.rings = 1
		a.mesh = cm
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = GOLD
		a.material_override = mat
		a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		a.position.y = 0.21 * s
		root.add_child(a)
		top = 0.5 * s
	if line != "":
		var l2 := _label(line, 44, s)
		l2.name = "Line"
		l2.modulate = Color(1, 1, 1)
		l2.position.y = top + 0.16 * s
		root.add_child(l2)
		top += 0.34 * s
	var l := _label("NEW!", 84, s)
	l.name = "New"
	l.position.y = top + 0.3 * s
	root.add_child(l)
	root.ready.connect(func() -> void:
		var tw := root.create_tween().set_loops()
		tw.tween_property(l, "scale", Vector3.ONE * 1.15, 0.6).set_trans(Tween.TRANS_SINE)
		tw.tween_property(l, "scale", Vector3.ONE, 0.6).set_trans(Tween.TRANS_SINE)
		if arrow:
			var ar := root.get_node("Arrow") as Node3D
			var tw2 := root.create_tween().set_loops()
			tw2.tween_property(ar, "position:y", 0.21 * s + 0.18 * s, 0.45).set_trans(Tween.TRANS_SINE)
			tw2.tween_property(ar, "position:y", 0.21 * s, 0.45).set_trans(Tween.TRANS_SINE))
	return root


static func _label(text: String, font: int, s: float) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = font
	l.pixel_size = 0.006 * s
	l.outline_size = 20
	l.modulate = GOLD
	l.outline_modulate = INK
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.render_priority = 3  # (like the pick orbs' names: over other see-through words, still depth tested)
	l.outline_render_priority = 2
	return l


## Show / hide the 3D tag under parent (made once with tag_3d(line, s), placed at `at` in parent's space).
static func show_3d(parent: Node3D, on: bool, at: Vector3, line: String = "", s: float = 1.0) -> void:
	if parent == null:
		return
	var b := parent.get_node_or_null(NAME_3D) as Node3D
	if on and b == null:
		b = tag_3d(line, s)
		b.position = at
		parent.add_child(b)
	elif b != null:
		b.visible = on
