extends Node3D
## WIND ISLES: Paper Planes' calm exploring mode. Fold your plane and glide over a seeded archipelago (isles_gen.gd)
## at your own pace: ride the UPDRAFTS (swirling paper columns) up, glide to the islands, LAND on the landmarks' roofs
## for a STAMP, find the islanders' folded-paper NOTES (a gentle story, isles_data.gd), unlock paper colours and
## patterns. No failing: touch the sea and your plane floats back up into the nearest updraft.
## Every machine builds the same archipelago from the seed in net state "isles" and flies its own planes (main's
## flyers: positions go to the host like the hoop flights). Finds go to the host (net.request "isles_find"), which
## saves them and tells everyone (state "isles", event "isles_fx"). Today's isles are seeded by the date; B keeps the
## island (save "isles_kept": the MY ISLAND orb next time). The VR player stands on the Kite Tower roof, throwing
## planes over the sea. A soft day-night sky (host's hour in state "isles_hour"), wind streaks you can see.
## Bots: `autopilot` flies every local plane to every landmark through the updraft chains (IslesGen.route).

const IslesGen := preload("res://games/paper_planes/isles_gen.gd")
const IslesData := preload("res://games/paper_planes/isles_data.gd")
const Meshes := preload("res://games/paper_planes/meshes.gd")
const MeshKit := preload("res://core/mesh_kit.gd")
const UiKit := preload("res://core/ui_kit.gd")
const HudKit := preload("res://core/hud_kit.gd")
const StoryCard := preload("res://core/story_card.gd")
const ResCache := preload("res://core/res_cache.gd")
const Telemetry := preload("res://core/telemetry.gd")

const TURN := 1.6  ## rad/s at full stick
const DIVE_SPEED := 5.0  ## extra m/s nose down
const DIVE_SINK := 4.0  ## extra sink nose down
const FLARE_SLOW := 3.0  ## m/s slower nose up
const TAKEOFF_VY := 6.0  ## m/s up for TAKEOFF_T s (gains > IslesGen.LAUNCH_UP)
const TAKEOFF_T := 1.0
const FLOAT_T := 3.2  ## seconds to float back up after touching the sea
const HOUR_START := 9.0
const DAY_SECS_PER_HOUR := 45.0  ## 6:00-19:00 (about 10 minutes of daylight)
const NIGHT_SECS_PER_HOUR := 12.0  ## the night passes quicker (about 2 minutes)
const PAPER_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 paper : source_color = vec4(1.0);
uniform vec4 ink : source_color = vec4(0.32, 0.36, 0.55, 1.0);
uniform int pattern = 0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
float star5(vec2 q) {
	float k = 0.3 + 0.13 * cos(5.0 * atan(q.y, q.x));
	return 1.0 - step(k * 0.55, length(q));
}
void fragment() {
	vec2 p = lp.xz;
	float m = 0.0;
	if (pattern == 1) { m = step(0.5, fract(p.x * 7.0)); }
	else if (pattern == 2) { m = 1.0 - step(0.2, length(fract(p * 9.0) - 0.5)); }
	else if (pattern == 3) { m = step(0.55, fract(p.y * 6.0 + sin(p.x * 18.0) * 0.18)); }
	else if (pattern == 4) { m = star5(fract(p * 5.0) - 0.5); }
	else if (pattern == 5) { vec2 g = floor(p * 8.0); m = mod(g.x + g.y, 2.0); }
	ALBEDO = mix(paper.rgb, ink.rgb, m * 0.8) * COLOR.rgb;
	ROUGHNESS = 0.9;
}
"""
const GRASS := [Color(0.62, 0.84, 0.56), Color(0.7, 0.87, 0.58), Color(0.6, 0.82, 0.66), Color(0.76, 0.86, 0.56), Color(0.66, 0.8, 0.6)]
const SAND := Color(0.98, 0.9, 0.74)
const SEA := Color(0.52, 0.78, 0.86)
const SHALLOW := Color(0.66, 0.9, 0.9)


class Fly:  # one local plane's glide
	var vy := 0.0
	var state := 0  # 0 flying, 1 landed, 2 floating back up, 3 taking off
	var t := 0.0
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var on_lm := -1  # the landmark it's sitting on
	var isle := -1  # the island it was last over
	var cam_ready := false
	var wind: CPUParticles3D
	var pending := {}  # "l3" / "n2": asked the host already
	var ap_t := 0.0  # autopilot: seconds to the next plan
	var ap_path: Array = []
	var ap_goal := ""
	var ap_side := 1.0


var main: Node
var world := {}
var seed_v := 0
var state := {}  # the host's net state "isles"
var flies := {}  # slot -> Fly (this machine's planes)
var autopilot := false  ## bots: every local plane flies itself to every landmark, then every note
var hour := HOUR_START
var clock := 0.0
var started_ms := 0
var new_stamps := 0  # host: this visit (telemetry)
var new_notes := 0
var lm_nodes: Array = []  # [{node, ring, flag, sails}]
var note_nodes: Array = []
var up_nodes: Array = []
var hidden: Array = []  # the valley's nodes this mode hid
var hud_seen := {}  # hud root -> true (its valley children hidden)
var cards := {}  # slot -> {root, stamps, notes, isle, prompts}
var _hide_t := 0.0
var _hid_once := false
var _hour_send := 0.0
var _vr_placed := false
var _shared_a := 0.0
var _seen_finds := -1


# --- Building ---------------------------------------------------------------------------------

## Every machine: build the archipelago `w` (IslesGen.make).
func build(w: Dictionary) -> void:
	world = w
	seed_v = int(w.seed)
	if started_ms == 0:
		started_ms = Time.get_ticks_msec()
	name = "WindIsles"
	_hide_valley()
	_build_sea()
	_build_islands()
	for i in (w.landmarks as Array).size():
		_build_landmark(i)
	for i in (w.updrafts as Array).size():
		_build_updraft(i)
	for i in (w.notes as Array).size():
		_build_note(i)
	for isl in w.islands:
		_build_pad(isl)
	if main.sky != null:
		main.sky.set_time_of_day(hour)


func _build_sea() -> void:
	var sea := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(7000.0, 7000.0)
	sea.mesh = pm
	var m := StandardMaterial3D.new()
	m.albedo_color = SEA
	m.roughness = 0.35
	m.metallic_specular = 0.6
	sea.material_override = m
	sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sea.name = "Sea"
	add_child(sea)
	var b := MeshKit.Builder.new()
	for isl in world.islands:
		var c: Vector2 = isl.c
		b.disc(float(isl.r) * 1.32, MeshKit.at(Vector3(c.x, 0.03, c.y)), SHALLOW, 32)
		b.disc(float(isl.r) * 1.12, MeshKit.at(Vector3(c.x, 0.05, c.y)), SHALLOW.lerp(Color.WHITE, 0.35), 32)
	var sh := MeshKit.instance(b.build(), false)
	sh.name = "Shallows"
	add_child(sh)


## One mesh for every island: a radial grid on IslesGen's height (what the planes land on), sand to grass.
func _build_islands() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := 12
	var segs := 36
	var trees: Array = []
	var tree_cols := PackedColorArray()
	var rocks: Array = []
	var r := RandomNumberGenerator.new()
	r.seed = seed_v
	for ii in (world.islands as Array).size():
		var isl: Dictionary = world.islands[ii]
		var c: Vector2 = isl.c
		var rad := float(isl.r)
		var grass: Color = GRASS[int(isl.tint) % GRASS.size()]
		var pts: Array = []
		for ri in rings + 1:
			var row: Array = []
			var d := rad * float(ri) / float(rings)
			for si in segs:
				var a := TAU * float(si) / float(segs)
				var xz := c + Vector2(cos(a), sin(a)) * minf(d, rad * 0.999)
				var h := IslesGen._island_h(isl, xz)
				var col := SAND if h < 0.5 else grass.lerp(Color(1.0, 1.0, 0.85), clampf((h - float(isl.h) * 0.7) / maxf(float(isl.h), 0.1), 0.0, 0.25))
				if h >= 0.5 and h < 0.9:
					col = SAND.lerp(grass, (h - 0.5) / 0.4)
				row.append([Vector3(xz.x, h, xz.y), col])
			pts.append(row)
		for ri in rings:
			for si in segs:
				var s2 := (si + 1) % segs
				var q := [pts[ri][si], pts[ri][s2], pts[ri + 1][s2], pts[ri + 1][si]]
				for k in [0, 2, 1, 0, 3, 2]:
					var v: Array = q[k]
					st.set_color(v[1])
					st.add_vertex(v[0])
		# Trees on the green, never on a roof, an updraft or a landing spot.
		var n := int(rad * (0.5 if isl.big else 0.25))
		for k in n:
			var a := r.randf() * TAU
			var xz := c + Vector2(cos(a), sin(a)) * rad * sqrt(r.randf()) * 0.78
			var h := IslesGen._island_h(isl, xz)
			if h < 1.0 or IslesGen.building_at(world, xz, 3.0) >= 0 or xz.distance_to(Vector2((isl.pad as Vector3).x, (isl.pad as Vector3).z)) < 5.0:
				continue
			var s := r.randf_range(1.2, 2.1)
			trees.append(Transform3D(Basis(Vector3.UP, r.randf() * TAU).scaled(Vector3.ONE * s), Vector3(xz.x, h - 0.1, xz.y)))
			tree_cols.append([Color(1.0, 0.8, 0.86), Color(0.85, 1.0, 0.85), Color(1.0, 1.0, 0.9), Color(0.9, 0.95, 1.0)][r.randi() % 4])
		for k in 3 + int(rad / 12.0):
			var a := r.randf() * TAU
			var xz := c + Vector2(cos(a), sin(a)) * rad * r.randf_range(0.86, 1.02)
			rocks.append(Transform3D(Basis(Vector3.UP, r.randf() * TAU).scaled(Vector3.ONE * r.randf_range(1.0, 2.4)), Vector3(xz.x, -0.3, xz.y)))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = MeshKit.vertex_material()
	mi.name = "Islands"
	add_child(mi)
	if not trees.is_empty():
		add_child(MeshKit.scatter(MeshKit.prop("tree"), trees, tree_cols))
	if not rocks.is_empty():
		add_child(MeshKit.scatter(MeshKit.prop("rock"), rocks, PackedColorArray([Color(0.92, 0.9, 0.95)]), PackedColorArray(), false))


## A landmark: its building, the landing ring on its roof (soft blue until stamped, then gold) and a little flag.
func _build_landmark(i: int) -> void:
	var lm: Dictionary = world.landmarks[i]
	var base := float(lm.base) - 0.4
	var hgt := float(lm.roof) - base
	var foot := float(lm.foot)
	var b := MeshKit.Builder.new()
	var sails: Node3D = null
	var beam: Node3D = null
	var wall := Color(1.0, 0.96, 0.9)
	var win := Color(1.0, 0.86, 0.5)
	match String(lm.kind):
		"kite_tower":
			b.cylinder(foot * 0.55, foot * 0.7, hgt - 0.4, MeshKit.at(Vector3(0.0, (hgt - 0.4) * 0.5, 0.0)), Color(0.86, 0.7, 0.55), 10)
			b.cylinder(foot, foot, 0.4, MeshKit.at(Vector3(0.0, hgt - 0.2, 0.0)), Color(0.95, 0.85, 0.7), 16)
			for k in 4:
				var a := k * TAU / 4.0 + 0.4
				var tip := Vector3(cos(a) * 7.0, hgt + 3.0 + k * 0.6, sin(a) * 7.0)  # (out over the edge: never a string in a VR face)
				b.tube(Vector3(cos(a) * foot * 0.9, hgt, sin(a) * foot * 0.9), tip, 0.04, 0.03, Color(0.4, 0.35, 0.3), 4)
				b.box(Vector3(1.4, 1.4, 0.06), MeshKit.at(tip, Vector3.ONE, Vector3(0.0, -a, PI * 0.25)), [Color(1.0, 0.6, 0.65), Color(0.6, 0.8, 1.0), Color(1.0, 0.88, 0.45), Color(0.7, 0.95, 0.75)][k])
			for k in 6:
				b.box(Vector3(0.5, 0.7, 0.1), MeshKit.at(Vector3(cos(k * 1.05) * foot * 0.6, hgt * 0.6, sin(k * 1.05) * foot * 0.6), Vector3.ONE, Vector3(0.0, -k * 1.05 + PI * 0.5, 0.0)), win, true)
		"lighthouse":
			var rings := 5
			for k in rings:
				var y0 := (hgt - 3.0) * float(k) / float(rings)
				var r0 := lerpf(foot * 0.95, foot * 0.65, float(k) / float(rings))
				var r1 := lerpf(foot * 0.95, foot * 0.65, float(k + 1) / float(rings))
				b.cylinder(r1, r0, (hgt - 3.0) / float(rings), MeshKit.at(Vector3(0.0, y0 + (hgt - 3.0) / float(rings) * 0.5, 0.0)), Color(1.0, 0.62, 0.62) if k % 2 == 1 else wall, 14)
			b.cylinder(foot * 0.55, foot * 0.55, 2.2, MeshKit.at(Vector3(0.0, hgt - 1.9, 0.0)), Color(1.0, 0.95, 0.7), 12, true)
			b.cylinder(foot, foot, 0.35, MeshKit.at(Vector3(0.0, hgt - 0.18, 0.0)), Color(0.45, 0.5, 0.65), 16)
			beam = MeshKit.instance(_beam_mesh(), false)
			beam.position = Vector3(0.0, hgt - 1.9, 0.0)
		"windmill":
			b.cylinder(foot * 0.75, foot, hgt - 1.2, MeshKit.at(Vector3(0.0, (hgt - 1.2) * 0.5, 0.0)), wall, 12)
			b.cylinder(foot * 0.8, foot * 0.8, 1.2, MeshKit.at(Vector3(0.0, hgt - 0.6, 0.0)), Color(0.95, 0.66, 0.5), 12)
			b.box(Vector3(1.0, 1.6, 0.2), MeshKit.at(Vector3(0.0, 0.8, foot * 0.98)), Color(0.6, 0.45, 0.35))
			b.box(Vector3(0.6, 0.6, 0.1), MeshKit.at(Vector3(0.0, hgt * 0.55, foot * 0.85)), win, true)
			var sb := MeshKit.Builder.new()
			for k in 4:
				var a := k * TAU / 4.0
				sb.box(Vector3(0.9, 5.5, 0.1), MeshKit.at(Vector3(cos(a), sin(a), 0.0) * 3.0, Vector3.ONE, Vector3(0.0, 0.0, a - PI * 0.5)), Color(1.0, 0.98, 0.92))
			sb.sphere(0.4, MeshKit.at(Vector3.ZERO), Color(0.6, 0.45, 0.35), 8)
			sails = MeshKit.instance(sb.build(), false)
			sails.position = Vector3(0.0, hgt - 2.2, foot * 0.9 + 0.3)
		"bell_tower":
			b.box(Vector3(foot * 1.3, hgt - 3.6, foot * 1.3), MeshKit.at(Vector3(0.0, (hgt - 3.6) * 0.5, 0.0)), Color(0.98, 0.9, 0.82))
			for k in 4:
				var a := k * TAU / 4.0 + PI * 0.25
				b.box(Vector3(0.5, 3.2, 0.5), MeshKit.at(Vector3(cos(a) * foot * 0.8, hgt - 2.0, sin(a) * foot * 0.8)), Color(0.98, 0.9, 0.82))
			b.sphere(0.9, MeshKit.at(Vector3(0.0, hgt - 2.0, 0.0), Vector3(1.0, 1.1, 1.0)), Color(0.95, 0.78, 0.4), 10)
			b.box(Vector3(foot * 2.0, 0.4, foot * 2.0), MeshKit.at(Vector3(0.0, hgt - 0.2, 0.0)), Color(0.55, 0.62, 0.8))
			b.box(Vector3(0.7, 1.0, 0.1), MeshKit.at(Vector3(0.0, hgt * 0.45, foot * 0.66)), win, true)
		"tea_house":
			b.box(Vector3(foot * 1.6, hgt - 1.0, foot * 1.2), MeshKit.at(Vector3(0.0, (hgt - 1.0) * 0.5, 0.0)), Color(0.98, 0.88, 0.8))
			b.box(Vector3(foot * 2.0, 0.5, foot * 1.7), MeshKit.at(Vector3(0.0, hgt - 0.75, 0.0)), Color(0.55, 0.75, 0.62))
			b.box(Vector3(foot * 1.7, 0.4, foot * 1.4), MeshKit.at(Vector3(0.0, hgt - 0.2, 0.0)), Color(0.9, 0.8, 0.65))
			for k in 3:
				b.box(Vector3(0.9, 1.0, 0.1), MeshKit.at(Vector3(-foot * 0.5 + k * foot * 0.5, (hgt - 1.0) * 0.5, foot * 0.61)), win, true)
			for k in 4:
				var a := k * TAU / 4.0 + 0.7
				b.sphere(0.32, MeshKit.at(Vector3(cos(a) * foot * 0.75, hgt + 0.6, sin(a) * foot * 0.6)), Color(1.0, 0.55, 0.45), 8, true)
		"star_tower":
			b.cylinder(foot * 0.8, foot * 0.9, hgt - 2.2, MeshKit.at(Vector3(0.0, (hgt - 2.2) * 0.5, 0.0)), Color(0.9, 0.9, 1.0), 12)
			b.dome(foot, MeshKit.at(Vector3(0.0, hgt - 2.2, 0.0), Vector3(1.0, 2.2 / foot, 1.0)), Color(0.62, 0.6, 0.9), 14)
			b.box(Vector3(0.5, 2.0, 0.6), MeshKit.at(Vector3(0.0, hgt - 1.4, foot * 0.75), Vector3.ONE, Vector3(-0.5, 0.0, 0.0)), Color(0.35, 0.38, 0.55))
			for k in 5:
				b.box(Vector3(0.45, 0.6, 0.1), MeshKit.at(Vector3(cos(k * 1.26) * foot * 0.82, hgt * 0.4, sin(k * 1.26) * foot * 0.82), Vector3.ONE, Vector3(0.0, -k * 1.26 + PI * 0.5, 0.0)), win, true)
		"old_tree":
			b.cylinder(foot * 0.3, foot * 0.45, hgt - 3.0, MeshKit.at(Vector3(0.0, (hgt - 3.0) * 0.5, 0.0)), Color(0.62, 0.48, 0.4), 9)
			b.ellipsoid(Vector3(foot * 1.15, 2.4, foot * 1.15), MeshKit.at(Vector3(0.0, hgt - 1.6, 0.0)), Color(0.98, 0.72, 0.8), 12)
			b.ellipsoid(Vector3(foot * 0.8, 1.6, foot * 0.8), MeshKit.at(Vector3(foot * 0.7, hgt - 3.0, 0.4)), Color(0.95, 0.66, 0.76), 10)
			b.ellipsoid(Vector3(foot * 0.7, 1.4, foot * 0.7), MeshKit.at(Vector3(-foot * 0.6, hgt - 3.3, -0.5)), Color(1.0, 0.78, 0.84), 10)
			b.box(Vector3(0.6, 0.8, 0.1), MeshKit.at(Vector3(0.0, 1.0, foot * 0.4)), Color(0.4, 0.3, 0.25))
		"stone_arch":
			for sx in [-1.0, 1.0]:
				b.box(Vector3(1.6, hgt - 1.2, 1.8), MeshKit.at(Vector3(sx * foot * 0.75, (hgt - 1.2) * 0.5, 0.0)), Color(0.9, 0.86, 0.92))
			b.box(Vector3(foot * 2.2, 1.2, 2.2), MeshKit.at(Vector3(0.0, hgt - 0.6, 0.0)), Color(0.85, 0.82, 0.9))
			b.ellipsoid(Vector3(foot * 0.9, 0.6, 1.0), MeshKit.at(Vector3(0.0, hgt + 0.1, 0.0)), Color(0.66, 0.86, 0.6), 10)
	var node := MeshKit.instance(b.build(null, MeshKit.glow_material()), true)
	node.name = "Landmark_%s" % String(lm.kind)
	node.position = Vector3((lm.c as Vector2).x, base, (lm.c as Vector2).y)
	node.rotation.y = float(i) * 1.3
	add_child(node)
	if sails != null:
		node.add_child(sails)
	if beam != null:
		node.add_child(beam)
	# The landing ring on the roof (a stamp to collect: it glows soft blue; gold once stamped).
	var ring := MeshInstance3D.new()
	ring.mesh = _ring_mesh()
	ring.position = Vector3((lm.c as Vector2).x, float(lm.roof) + 0.08, (lm.c as Vector2).y)
	ring.scale = Vector3.ONE * foot * 0.85
	ring.material_override = MeshKit.material(Color(0.65, 0.85, 1.0), 1.2)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)
	# A paper flag over it, seen from far away (only until stamped).
	var flag := MeshKit.instance(_flag_mesh(), false)
	flag.position = ring.position + Vector3(0.0, 3.2, 0.0)
	add_child(flag)
	lm_nodes.append({"node": node, "ring": ring, "flag": flag, "sails": sails, "beam": beam})


func _ring_mesh() -> Mesh:
	return ResCache.get_or_make("pp_isles_ring_v1", func() -> Resource:
		var tm := TorusMesh.new()
		tm.inner_radius = 0.86
		tm.outer_radius = 1.0
		tm.rings = 24
		tm.ring_segments = 6
		return tm) as Mesh


## A soft see-through beam for the lighthouse lamp (it turns).
func _beam_mesh() -> Mesh:
	return ResCache.get_or_make("pp_isles_beam_v1", func() -> Resource:
		var b := MeshKit.Builder.new()
		for sx in [-1.0, 1.0]:
			b.cone(2.2, 26.0, MeshKit.aim(Vector3(sx * 13.0, 0.0, 0.0), Vector3(-sx, 0.0, 0.0)), Color(0.35, 0.32, 0.2), 10)
		return b.build(MeshKit.additive_material())) as Mesh


## A paper pennant on a pole: "a stamp waits here".
func _flag_mesh() -> Mesh:
	return ResCache.get_or_make("pp_isles_flag_v1", func() -> Resource:
		var b := MeshKit.Builder.new()
		b.cylinder(0.05, 0.05, 3.2, MeshKit.at(Vector3(0.0, -1.6, 0.0)), Color(0.5, 0.45, 0.4), 5)
		b.wedge(Vector3(0.06, 0.9, 1.5), MeshKit.at(Vector3(0.0, -0.45, 0.75), Vector3.ONE, Vector3(0.0, 0.0, 0.0)), Color(1.0, 0.55, 0.55))
		b.sphere(0.12, MeshKit.at(Vector3.ZERO), Color(1.0, 0.85, 0.4), 6, true)
		return b.build(null, MeshKit.glow_material())) as Mesh


## An updraft: a slow swirl of paper scraps rising in a soft spiral ribbon, up to its top.
func _build_updraft(i: int) -> void:
	var u: Dictionary = world.updrafts[i]
	var c: Vector2 = u.c
	var rad := float(u.r)
	var top := float(u.top)
	var gnd := maxf(IslesGen.ground(world, c), 0.0)
	var node := Node3D.new()
	node.position = Vector3(c.x, gnd, c.y)
	add_child(node)
	var b := MeshKit.Builder.new()
	var turns := 3.0
	var steps := 48
	for strand in 2:
		var prev := Vector3.ZERO
		for k in steps + 1:
			var t := float(k) / float(steps)
			var a := t * turns * TAU + strand * PI
			var rr := rad * lerpf(0.55, 0.85, t)
			var p := Vector3(cos(a) * rr, t * (top - gnd), sin(a) * rr)
			if k > 0:
				b.tube(prev, p, 0.14, 0.14, Color(1.0, 1.0, 1.0, 0.0).lerp(Color(0.45, 0.55, 0.6), sin(t * PI)), 4)
			prev = p
	var swirl := MeshKit.instance(b.build(_swirl_material()), false)
	node.add_child(swirl)
	var pt := CPUParticles3D.new()
	pt.amount = 22
	pt.lifetime = 5.0
	pt.preprocess = 5.0
	pt.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	pt.emission_sphere_radius = rad * 0.7
	pt.direction = Vector3.UP
	pt.spread = 8.0
	pt.gravity = Vector3.ZERO
	pt.initial_velocity_min = (top - gnd) / 5.5
	pt.initial_velocity_max = (top - gnd) / 4.5
	pt.angular_velocity_min = -90.0
	pt.angular_velocity_max = 90.0
	pt.scale_amount_min = 0.7
	pt.scale_amount_max = 1.3
	pt.mesh = ResCache.get_or_make("pp_isles_scrap_v2", func() -> Resource:
		var q := QuadMesh.new()
		q.size = Vector2(0.45, 0.32)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 0.98, 0.92)
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		UiKit.see_through(m)
		m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA  # (scraps never pass across the lens)
		m.distance_fade_min_distance = 3.0
		m.distance_fade_max_distance = 9.0
		q.material = m
		return q) as Mesh
	pt.position = Vector3(0.0, 0.5, 0.0)
	node.add_child(pt)
	up_nodes.append({"node": node, "swirl": swirl})


## The updraft's ribbon: additive like MeshKit.additive_material, but fading out near a camera (a plane circling inside
## the column sees the swirl round it, not a white band across the screen).
func _swirl_material() -> Material:
	return ResCache.get_or_make("pp_isles_swirl_mat_v1", func() -> Resource:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
		m.distance_fade_min_distance = 6.0
		m.distance_fade_max_distance = 22.0
		return m) as Material


## A folded-paper note: a little envelope that bobs and turns, with a soft sparkle.
func _build_note(i: int) -> void:
	var nt: Dictionary = world.notes[i]
	var node := Node3D.new()
	node.position = nt.p
	add_child(node)
	var mi := MeshInstance3D.new()
	mi.mesh = ResCache.get_or_make("pp_isles_note_v1", func() -> Resource:
		var b := MeshKit.Builder.new()
		b.box(Vector3(0.9, 0.6, 0.06), MeshKit.at(Vector3.ZERO), Color(1.0, 0.97, 0.88))
		b.wedge(Vector3(0.9, 0.3, 0.07), MeshKit.at(Vector3(0.0, 0.08, 0.01), Vector3.ONE, Vector3(0.0, 0.0, PI)), Color(0.93, 0.88, 0.78))
		b.sphere(0.08, MeshKit.at(Vector3(0.0, -0.05, 0.06)), Color(1.0, 0.45, 0.45), 6, true)
		return b.build(null, MeshKit.glow_material())) as Mesh
	mi.scale = Vector3.ONE * 1.4
	node.add_child(mi)
	var sp := CPUParticles3D.new()
	sp.amount = 8
	sp.lifetime = 1.6
	sp.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	sp.emission_sphere_radius = 0.9
	sp.gravity = Vector3(0.0, 0.4, 0.0)
	sp.initial_velocity_max = 0.2
	sp.scale_amount_min = 0.5
	sp.mesh = ResCache.get_or_make("pp_isles_spark_v1", func() -> Resource:
		var sm := SphereMesh.new()
		sm.radius = 0.06
		sm.height = 0.12
		sm.radial_segments = 6
		sm.rings = 3
		sm.material = MeshKit.material(Color(1.0, 0.95, 0.7), 2.0)
		return sm) as Mesh
	node.add_child(sp)
	note_nodes.append(node)


## A landing spot: a soft round meadow mark and a paper windsock (it points where the wind blows).
func _build_pad(isl: Dictionary) -> void:
	var p: Vector3 = isl.pad
	var b := MeshKit.Builder.new()
	b.disc(2.6, MeshKit.at(Vector3(0.0, 0.06, 0.0)), Color(1.0, 0.97, 0.85), 20)
	b.disc(2.1, MeshKit.at(Vector3(0.0, 0.08, 0.0)), GRASS[int(isl.tint) % GRASS.size()].lightened(0.15), 20)
	b.cylinder(0.05, 0.05, 2.6, MeshKit.at(Vector3(2.9, 1.3, 0.0)), Color(0.55, 0.5, 0.45), 5)
	var wind: Vector3 = world.wind
	var sock := atan2(wind.x, wind.z)
	b.cylinder(0.18, 0.32, 1.3, MeshKit.at(Vector3(2.9, 2.45, 0.0) + Vector3(sin(sock), 0.0, cos(sock)) * 0.65, Vector3.ONE, Vector3(PI * 0.5, sock, 0.0)), Color(1.0, 0.62, 0.5), 8)
	var mi := MeshKit.instance(b.build(), false)
	mi.position = p
	add_child(mi)


## A deploy changed this script or the generator: rebuild the archipelago from the same seed (planes keep flying).
func _on_hot_reload() -> void:
	if world.is_empty():
		return
	for c in get_children():
		c.queue_free()
	for slot in flies:
		(flies[slot] as Fly).wind = null
	lm_nodes.clear()
	note_nodes.clear()
	up_nodes.clear()
	build(IslesGen.make(seed_v))
	apply_state(state)


# --- The valley steps aside ---------------------------------------------------------------------

## Hide the hoop flights' valley (ground, village, signs, Pip ...): everything drawn that isn't a plane, the VR
## player, the paper stack, the sky or this. Again every second for the valley's named pieces that may be rebuilt later
## (village places, the season's drift); unnamed newcomers (confetti bursts, popups) are this mode's own.
func _hide_valley() -> void:
	var later := _hid_once
	_hid_once = true
	var keep := {self: true}
	for slot in main.flyers:
		keep[main.flyers[slot].node] = true
	for n in [main.vr_rig, main.vr_avatar, main.stack_node, main.sky]:
		if n != null:
			keep[n] = true
	for c in main.get_children():
		if keep.has(c) or not c is Node3D or c is Light3D or c is XROrigin3D:
			continue
		if not c is VisualInstance3D and not (c == main.pip or c == main.gust or c == main.hangar or c == main.hazards):
			continue
		if c.name.begins_with("Dart") or (later and not (String(c.name).begins_with("Place") or c == main.drift)):
			continue
		if (c as Node3D).visible:
			(c as Node3D).visible = false
			hidden.append(c)
	if main.picks != null and main.picks.get("orbs") is Node3D:
		(main.picks.orbs as Node3D).visible = false


## A HUD's valley readouts (score card, flight timer) step aside; story cards and toasts added later still show.
func _hide_hud(root: Control) -> void:
	for c in root.get_children():
		if c != main.join_prompt and not String(c.name).begins_with("Isles"):
			(c as CanvasItem).visible = false


# --- Every frame ----------------------------------------------------------------------------------

func tick(delta: float) -> void:
	clock += delta
	_tick_hour(delta)
	_hide_t -= delta
	if _hide_t <= 0.0:
		_hide_t = 1.0
		_hide_valley()
	for k in main.huds:
		var root: Control = main.huds[k]
		if is_instance_valid(root) and not hud_seen.has(root):
			hud_seen[root] = true
			_hide_hud(root)
	if main.vr_rig != null and not _vr_placed:
		_place_vr()
	if main.split != null:
		for slot in main.party.local_slots():
			if main.flyers.has(slot):
				_fly(slot, delta)
		if main.party.local_slots().is_empty():
			_shared_view(delta)
	for slot in flies.keys():
		if not main.flyers.has(slot) or not main.party.is_local(int(slot)):
			_drop_fly(int(slot))
	for slot in main.flyers:
		_style(main.flyers[slot])
	_animate(delta)


func _tick_hour(delta: float) -> void:
	var night := hour >= 19.0 or hour < 6.0
	hour = fposmod(hour + delta / (NIGHT_SECS_PER_HOUR if night else DAY_SECS_PER_HOUR), 24.0)
	if main.net.mode != "client":
		_hour_send -= delta
		if _hour_send <= 0.0:
			_hour_send = 5.0
			main.net.state_set("isles_hour", snappedf(hour, 0.01))
	if main.sky != null:
		main.sky.set_time_of_day(hour)


## Client: the host's sky hour (the clocks drift apart a little between updates).
func set_hour(h: float) -> void:
	if absf(wrapf(h - hour, -12.0, 12.0)) > 0.05:
		hour = h


func _animate(delta: float) -> void:
	for i in up_nodes.size():
		(up_nodes[i].swirl as Node3D).rotation.y += delta * (0.35 + 0.05 * (i % 3))
	for i in note_nodes.size():
		var n: Node3D = note_nodes[i]
		n.rotation.y += delta * 0.8
		n.position.y = float((world.notes[i].p as Vector3).y) + sin(clock * 1.6 + i) * 0.25
	for e in lm_nodes:
		if e.sails != null:
			(e.sails as Node3D).rotation.z += delta * 0.7
		if e.beam != null:
			(e.beam as Node3D).rotation.y += delta * 0.6
			(e.beam as Node3D).visible = hour >= 18.5 or hour < 6.5
		var fl: Node3D = e.flag
		fl.rotation.y = atan2((world.wind as Vector3).x, (world.wind as Vector3).z) + sin(clock * 2.0) * 0.15


## The shared view with nobody playing: a slow look round the archipelago.
func _shared_view(delta: float) -> void:
	var cam: Camera3D = main.split.shared_camera()
	if cam == null:
		return
	_shared_a += delta * 0.05
	cam.far = 4000.0
	var sp: Vector3 = world.spawn
	cam.global_position = Vector3(sin(_shared_a) * 120.0, 60.0, cos(_shared_a) * 120.0)
	UiKit.look(cam, Vector3(sp.x, 8.0, sp.z), Vector3.UP)


func _place_vr() -> void:
	_vr_placed = true
	var lm: Dictionary = world.landmarks[0]
	var feet := Vector3((lm.c as Vector2).x, float(lm.roof), (lm.c as Vector2).y)
	var sp: Vector3 = world.spawn
	var to := Vector3(sp.x, 0.0, sp.z) - Vector3(feet.x, 0.0, feet.z)
	main.vr_rig.bounds = Rect2(feet.x - 2.0, feet.z - 2.0, 4.0, 4.0)
	main.vr_rig.place(feet, atan2(-to.x, -to.z) + PI)


# --- Flying (this machine's planes) ---------------------------------------------------------------

func _fly_of(slot: int) -> Fly:
	if flies.has(slot):
		return flies[slot]
	var fs := Fly.new()
	flies[slot] = fs
	var f = main.flyers[slot]
	var sp: Vector3 = world.spawn
	var k := float(flies.size() - 1)
	f.node.position = sp + Vector3(cos(k * 2.1) * 3.0, -k * 1.5, sin(k * 2.1) * 3.0)
	f.yaw = float(world.spawn_yaw)
	f.pitch = 0.0
	f.node.basis = Basis.from_euler(Vector3(0.0, f.yaw, 0.0))
	fs.ap_side = 1.0 if slot % 2 == 0 else -1.0
	_make_wind(fs)
	_make_card(slot)
	main.hints.hint("isles_fly", "Glide! Ride the swirls up!", {"to": slot, "icon": "star"})
	return fs


## The wind you can see: long soft streaks drifting past this plane.
func _make_wind(fs: Fly) -> void:
	var w := CPUParticles3D.new()
	w.amount = 36
	w.lifetime = 3.0
	w.preprocess = 3.0
	w.local_coords = false
	w.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	w.emission_box_extents = Vector3(40.0, 14.0, 40.0)
	var wd: Vector3 = (world.wind as Vector3).normalized()
	w.direction = wd
	w.spread = 4.0
	w.gravity = Vector3.ZERO
	w.initial_velocity_min = 9.0
	w.initial_velocity_max = 13.0
	w.particle_flag_align_y = true
	w.mesh = ResCache.get_or_make("pp_isles_streak_v2", func() -> Resource:
		var cm := CylinderMesh.new()
		cm.top_radius = 0.025
		cm.bottom_radius = 0.025
		cm.height = 3.2
		cm.radial_segments = 4
		cm.rings = 1
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 1.0, 1.0, 0.4)
		UiKit.see_through(m)
		m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA  # (a streak never sweeps across the lens)
		m.distance_fade_min_distance = 5.0
		m.distance_fade_max_distance = 14.0
		cm.material = m
		return cm) as Mesh
	add_child(w)
	fs.wind = w


func _drop_fly(slot: int) -> void:
	var fs: Fly = flies[slot]
	if fs.wind != null and is_instance_valid(fs.wind):
		fs.wind.queue_free()
	flies.erase(slot)
	if cards.has(slot):
		var c: Dictionary = cards[slot]
		if is_instance_valid(c.root):
			(c.root as Control).queue_free()
		cards.erase(slot)


func _fly(slot: int, delta: float) -> void:
	var f = main.flyers[slot]
	var fs := _fly_of(slot)
	var mv: Vector2 = main.party.stick(slot, "move")
	var go: bool = main.party.just_pressed(slot, "accept")
	if autopilot:
		var ap := _autopilot(slot, f, fs, delta)
		mv = Vector2(ap.x, ap.y)
		go = ap.z > 0.5
	_buttons(slot)
	var p: Vector3 = f.node.position
	fs.t += delta
	match fs.state:
		1:  # landed: A or a push on the stick takes off
			if fs.t > 0.6 and (go or mv.length() > 0.6):
				fs.state = 3
				fs.t = 0.0
				fs.vy = TAKEOFF_VY
				main.sfx.play("whoosh", -6.0, 1.1)
			else:
				f.pitch = lerpf(f.pitch, 0.0, 1.0 - exp(-6.0 * delta))
				f.roll = lerpf(f.roll, 0.0, 1.0 - exp(-6.0 * delta))
				_settle(f, fs, delta)
				_finish(slot, f, fs, delta)
				return
		2:  # floating back up after touching the sea
			var k := clampf((fs.t - 0.8) / (FLOAT_T - 0.8), 0.0, 1.0)
			k = k * k * (3.0 - 2.0 * k)
			f.node.position = fs.from.lerp(fs.to, k) + Vector3(0.0, sin(fs.t * 3.0) * 0.15, 0.0)
			f.roll = sin(fs.t * 2.0) * 0.2
			if fs.t >= FLOAT_T:
				fs.state = 0
				fs.vy = 0.0
			_finish(slot, f, fs, delta)
			return
	var pitch_in := clampf(-mv.y, -1.0, 1.0)  # stick up = nose up (like the hoop flights)
	var speed := IslesGen.SPEED + (DIVE_SPEED * -pitch_in if pitch_in < 0.0 else -FLARE_SLOW * pitch_in)
	var sink := IslesGen.SINK + (DIVE_SINK * -pitch_in if pitch_in < 0.0 else -0.4 * pitch_in)
	var lift := 0.0
	var pull := Vector3.ZERO
	var xz := Vector2(p.x, p.z)
	for u in world.updrafts:
		var d := xz.distance_to(u.c)
		if d < float(u.r):
			lift = maxf(lift, IslesGen.LIFT * (1.0 - 0.5 * pow(d / float(u.r), 2.0)) * clampf((float(u.top) - p.y) / 3.0, 0.0, 1.0))
			var to_c: Vector2 = ((u.c as Vector2) - xz) * (1.2 / float(u.r))
			pull = Vector3(to_c.x, 0.0, to_c.y)
	var want_vy := -sink + lift
	if fs.state == 3:
		want_vy = TAKEOFF_VY
		if fs.t >= TAKEOFF_T:
			fs.state = 0
	fs.vy = lerpf(fs.vy, want_vy, 1.0 - exp(-(6.0 if fs.state == 3 else 2.0) * delta))
	var yaw_rate := -mv.x * TURN
	# Soft edge of the world: drift home.
	if xz.length() > IslesGen.WORLD_R + 60.0:
		var home := atan2(xz.x, xz.y)
		yaw_rate += clampf(wrapf(home - f.yaw, -PI, PI) * 1.5, -TURN, TURN)
	f.yaw = wrapf(f.yaw + yaw_rate * delta, -PI, PI)
	f.roll = lerpf(f.roll, clampf(yaw_rate * 0.4, -0.7, 0.7), 1.0 - exp(-4.0 * delta))
	f.pitch = lerpf(f.pitch, atan2(fs.vy, speed) * 0.8, 1.0 - exp(-4.0 * delta))
	var fwd := Vector3(-sin(f.yaw), 0.0, -cos(f.yaw))
	f.prev = p
	p += (fwd * speed + world.wind + pull + Vector3(0.0, fs.vy, 0.0)) * delta
	p.y = minf(p.y, IslesGen.ALT_CAP)
	f.node.position = p
	_touch(slot, f, fs)
	_finish(slot, f, fs, delta)


## Touching things: a roof (land: a stamp), the ground (land), the sea (float back up), a note (pick it up).
func _touch(slot: int, f, fs: Fly) -> void:
	var p: Vector3 = f.node.position
	var xz := Vector2(p.x, p.z)
	for i in (world.notes as Array).size():
		if p.distance_to(world.notes[i].p) < IslesGen.NOTE_R:
			_ask(slot, fs, "n", i)
	if fs.state == 3 and fs.t < 0.4:
		return
	for i in (world.landmarks as Array).size():
		var lm: Dictionary = world.landmarks[i]
		if xz.distance_to(lm.c) < float(lm.foot) * 1.5 and p.y < float(lm.roof) + 2.0 and fs.vy < 1.0:
			fs.state = 1
			fs.t = 0.0
			fs.on_lm = i
			fs.vy = 0.0
			fs.to = Vector3((lm.c as Vector2).x, float(lm.roof) + 0.25, (lm.c as Vector2).y) + (Vector3(xz.x, 0.0, xz.y) - Vector3((lm.c as Vector2).x, 0.0, (lm.c as Vector2).y)).limit_length(float(lm.foot) * 0.5)
			main.sfx.play("pop", -4.0, 0.9)
			main.party.rumble(slot, 0.3, 0.1, 0.15)
			_ask(slot, fs, "l", i)
			return
	var g := IslesGen.ground(world, xz)
	if p.y < g + 0.35 and g > 0.15:
		fs.state = 1
		fs.t = 0.0
		fs.on_lm = -1
		fs.vy = 0.0
		fs.to = Vector3(p.x, g + 0.3, p.z)
		main.sfx.play("pop", -6.0, 0.8)
		return
	if p.y < 0.2:
		fs.state = 2
		fs.t = 0.0
		fs.vy = 0.0
		fs.from = Vector3(p.x, 0.15, p.z)
		fs.to = IslesGen.rescue_spot(world, p)
		main.sfx.play("splash", -4.0)
		var cols: Array[Color] = [Color(1.0, 1.0, 1.0), SHALLOW]
		main.burst(Vector3(p.x, 0.3, p.z), cols, 24, 1.2)
		return


## Sitting on a roof or meadow: the plane settles where it landed.
func _settle(f, fs: Fly, delta: float) -> void:
	f.node.position = f.node.position.lerp(fs.to, 1.0 - exp(-8.0 * delta))


func _ask(slot: int, fs: Fly, kind: String, i: int) -> void:
	var key := "%s%d" % [kind, i]
	if fs.pending.has(key) or _found(kind, i):
		return
	fs.pending[key] = true
	main.net.request(slot, "isles_find", [kind, i, seed_v])


func _found(kind: String, i: int) -> bool:
	var arr: Variant = state.get("found_" + kind, [])
	return arr is Array and (arr as Array).has(i)


func _finish(slot: int, f, fs: Fly, delta: float) -> void:
	f.node.basis = Basis.from_euler(Vector3(f.pitch, f.yaw, 0.0))
	if fs.wind == null:
		_make_wind(fs)
	if fs.wind != null:
		fs.wind.global_position = f.node.position + (world.wind as Vector3).normalized() * -20.0
	var isle := -1
	for i in (world.islands as Array).size():
		if Vector2(f.node.position.x, f.node.position.z).distance_to(world.islands[i].c) < float(world.islands[i].r):
			isle = i
	if isle >= 0 and isle != fs.isle and cards.has(slot):
		(cards[slot].isle as Label).text = String(world.islands[isle].name)
		HudKit.toast(main.huds.get(slot), String(world.islands[isle].name), {"icon": "star", "where": "top", "duration": 2.5, "sound": ""})
	if isle >= 0:
		fs.isle = isle
	if main.net.mode == "client":
		main.send_t -= delta
		if main.send_t <= 0.0:
			main.send_t = 1.0 / 30.0
			main.net.send_state(f.node.position, f.yaw, f.pitch, slot)
	_chase(slot, f, fs, delta)
	if cards.has(slot):
		var pr: Control = cards[slot].prompts
		var landed := fs.state == 1
		if bool(pr.get_meta("landed", false)) != landed:
			pr.set_meta("landed", landed)
			_fill_prompts(pr, landed)


func _chase(slot: int, f, fs: Fly, delta: float) -> void:
	var cam: Camera3D = main.split.camera(slot)
	if cam == null:
		return
	var p: Vector3 = f.node.position
	var back := Vector3(-sin(f.yaw), 0.0, -cos(f.yaw))
	var want := p - back * 5.2 + Vector3.UP * (1.9 if fs.state != 1 else 2.8)
	var g := IslesGen.ground(world, Vector2(want.x, want.z))
	want.y = maxf(want.y, maxf(g, 0.0) + 1.2)
	if not fs.cam_ready:
		fs.cam_ready = true
		cam.global_position = want
		cam.far = 4000.0  # (the whole archipelago and the sea to the horizon; the valley's views stop nearer)
	cam.global_position = cam.global_position.lerp(want, 1.0 - exp(-3.5 * delta))
	var look := p + back * 4.0 + Vector3.UP * 0.6
	if cam.global_position.distance_to(look) > 0.1:
		UiKit.look(cam, look, Vector3.UP)


## X: next paper colour, Y: next pattern, B: keep this island.
func _buttons(slot: int) -> void:
	var finds := int(state.get("finds", 0))
	var look := _look_of(slot)
	if main.party.just_pressed(slot, "x"):
		main.net.request(slot, "isles_look", [IslesData.cycle(IslesData.COLORS, String(look[0]), finds), String(look[1])])
		main.sfx.play("card", -4.0)
	if main.party.just_pressed(slot, "y"):
		main.net.request(slot, "isles_look", [String(look[0]), IslesData.cycle(IslesData.PATTERNS, String(look[1]), finds)])
		main.sfx.play("card", -4.0, 1.2)
	if main.party.just_pressed(slot, "back"):
		main.net.request(slot, "isles_keep", [seed_v])


func _look_of(slot: int) -> Array:
	var looks: Variant = state.get("looks", {})
	if looks is Dictionary and (looks as Dictionary).has(str(slot)):
		var l: Variant = looks[str(slot)]
		if l is Array and (l as Array).size() >= 2:
			return l
	return ["cream", "plain"]


## The plane's paper: this player's colour and pattern (a shader drawing the pattern on the folded paper).
func _style(f) -> void:
	var look := _look_of(int(f.slot))
	var key := "%s_%s" % [look[0], look[1]]
	for c in f.body.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).mesh == Meshes.plane():
			var mi := c as MeshInstance3D
			if mi.get_meta("isles_look", "") != key:
				mi.set_meta("isles_look", key)
				mi.material_override = paper_material(String(look[0]), String(look[1]))


static func paper_material(color_id: String, pattern_id: String) -> Material:
	return ResCache.get_or_make("pp_isles_paper_%s_%s_v1" % [color_id, pattern_id], func() -> Resource:
		var sh: Shader = ResCache.get_or_make("pp_isles_paper_shader_v1", func() -> Resource:
			var s := Shader.new()
			s.code = PAPER_SHADER
			return s)
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("paper", IslesData.color_of(color_id))
		m.set_shader_parameter("ink", IslesData.INK)
		m.set_shader_parameter("pattern", IslesData.pattern_index(pattern_id))
		return m) as Material


# --- HUD --------------------------------------------------------------------------------------------

func _make_card(slot: int) -> void:
	var root: Control = main.huds.get(slot)
	if root == null or not is_instance_valid(root):
		return
	var card := UiKit.panel("card")
	card.name = "IslesCard"
	root.add_child(card)
	card.position = Vector2(24.0, 20.0)
	var col := UiKit.vbox(4)
	card.add_child(col)
	var top := UiKit.hbox()
	col.add_child(top)
	top.add_child(UiKit.badge(main.party.name_of(slot), slot))
	var isle := UiKit.label("WIND ISLES", "heading", "accent")
	top.add_child(isle)
	var row := UiKit.hbox(8)
	col.add_child(row)
	row.add_child(UiKit.icon("star", "gold", 30.0))
	var stamps := UiKit.label("", "heading")
	row.add_child(stamps)
	row.add_child(StoryCard.picture("envelope", 34.0, Color(1.0, 0.85, 0.6), false))
	var notes := UiKit.label("", "heading")
	row.add_child(notes)
	var pr := UiKit.panel("pill")
	pr.name = "IslesPrompts"
	root.add_child(pr)
	UiKit.pin(pr, Control.PRESET_CENTER_BOTTOM)
	pr.grow_horizontal = Control.GROW_DIRECTION_BOTH
	pr.grow_vertical = Control.GROW_DIRECTION_BEGIN
	pr.offset_top = -24.0
	pr.offset_bottom = -24.0
	_fill_prompts(pr, false)
	cards[slot] = {"root": card, "stamps": stamps, "notes": notes, "isle": isle, "prompts": pr}
	_refresh_cards()


func _fill_prompts(pr: Control, landed: bool) -> void:
	for c in pr.get_children():
		c.queue_free()
	var rows: Array = [["A", "Fly!"]] if landed else []
	rows.append_array([["X", "Colour"], ["Y", "Pattern"], ["B", "Keep isle"]])
	pr.add_child(UiKit.prompts(rows))


func _refresh_cards() -> void:
	var nl := (world.landmarks as Array).size()
	var nn := (world.notes as Array).size()
	var fl: Array = state.get("found_l", [])
	var fn: Array = state.get("found_n", [])
	for slot in cards:
		var c: Dictionary = cards[slot]
		if is_instance_valid(c.stamps):
			(c.stamps as Label).text = "%d/%d" % [fl.size(), nl]
			(c.notes as Label).text = "%d/%d" % [fn.size(), nn]


# --- Shared state (every machine) ------------------------------------------------------------------

func apply_state(st: Dictionary) -> void:
	state = st
	var fl: Array = st.get("found_l", [])
	var fn: Array = st.get("found_n", [])
	for i in lm_nodes.size():
		var got := fl.has(i)
		(lm_nodes[i].ring as MeshInstance3D).material_override = MeshKit.material(Color(1.0, 0.82, 0.35) if got else Color(0.65, 0.85, 1.0), 1.6 if got else 1.2)
		(lm_nodes[i].flag as Node3D).visible = not got
	for i in note_nodes.size():
		(note_nodes[i] as Node3D).visible = not fn.has(i)
	for slot in flies:
		var fs: Fly = flies[slot]
		for k in fs.pending.keys():
			if _found(String(k).substr(0, 1), int(String(k).substr(1))):
				fs.pending.erase(k)
	var finds := int(st.get("finds", 0))
	if _seen_finds >= 0 and finds > _seen_finds:
		for nm in IslesData.newly(_seen_finds, finds):
			HudKit.toast(main._all_huds(), "NEW PAPER: %s" % String(nm), {"icon": "gem", "where": "top_right", "duration": 3.5})
	_seen_finds = finds
	_refresh_cards()


## Every machine: a find's sparkle and sound (kind "l" a stamp, "n" a note, "kept" the island kept, "done" all found).
func fx(kind: String, i: int, slot: int) -> void:
	match kind:
		"l":
			var lm: Dictionary = world.landmarks[i]
			var at := Vector3((lm.c as Vector2).x, float(lm.roof) + 1.5, (lm.c as Vector2).y)
			var cols: Array[Color] = [Color(1.0, 0.85, 0.4), Color(1.0, 1.0, 1.0), main.party.color_of(slot)]
			main.burst(at, cols, 40, 1.2)
			main.sfx.play_at("achievement", at, -2.0)
			HudKit.popup(main, at + Vector3.UP * 2.0, "STAMP!", {"style": "crit", "size": 2.4, "time": 2.2})
			HudKit.toast(main._all_huds(), "%s STAMP!" % String(lm.name), {"icon": "star", "color": "gold", "where": "top_right", "duration": 3.0})
		"n":
			var at2: Vector3 = world.notes[i].p
			var cols2: Array[Color] = [Color(1.0, 0.97, 0.88), Color(1.0, 0.75, 0.7)]
			main.burst(at2, cols2, 30, 0.8)
			main.sfx.play_at("magic", at2, -2.0, 1.2)
		"kept":
			HudKit.toast(main._all_huds(), "ISLAND KEPT!", {"icon": "heart", "color": "accent", "where": "top", "duration": 3.0,
				"sub": "It's waiting for you next time"})
			main.sfx.play("achievement", -4.0, 1.2)
		"done":
			HudKit.banner(main._all_huds(), "EVERY STAMP!", "You've seen all of these isles", {"duration": 3.5, "y": 0.22})
			main.sfx.play("achievement", -2.0, 0.9)


# --- Host -------------------------------------------------------------------------------------------

## Host / local: the state every machine builds from.
static func make_state(seed_value: int, data: Dictionary) -> Dictionary:
	var f: Dictionary = (data.get("isles_found", {}) as Dictionary).get(str(seed_value), {})
	return {"seed": seed_value, "found_l": (f.get("l", []) as Array).duplicate(), "found_n": (f.get("n", []) as Array).duplicate(),
		"looks": (data.get("isles_looks", {}) as Dictionary).duplicate(true), "finds": IslesData.finds(data),
		"kept": int(data.get("isles_kept", 0))}


func host_request(slot: int, action: String, args: Array) -> void:
	var save: Node = main.save
	match action:
		"isles_find":
			if args.size() < 3 or int(args[2]) != seed_v:
				return  # (a late request from another archipelago)
			_host_find(slot, String(args[0]), int(args[1]))
		"isles_look":
			if args.size() < 2:
				return
			var finds := int(state.get("finds", 0))
			var c := String(args[0])
			var pt := String(args[1])
			if not IslesData.unlocked(IslesData.COLORS, finds).has(c) or not IslesData.unlocked(IslesData.PATTERNS, finds).has(pt):
				return
			var looks: Dictionary = save.data["isles_looks"]
			looks[str(slot)] = [c, pt]
			save.mark_dirty()
			_publish()
		"isles_keep":
			if save.data["isles_kept"] != seed_v:
				save.data["isles_kept"] = seed_v
				save.mark_dirty()
				_publish()
			fx("kept", 0, slot)
			main.net.event("isles_fx", ["kept", 0, slot])


func _host_find(slot: int, kind: String, i: int) -> void:
	var save: Node = main.save
	var all: Dictionary = save.data["isles_found"]
	var key := str(seed_v)
	if not all.has(key):
		all[key] = {"l": [], "n": []}
	var mine: Dictionary = all[key]
	var list: Array = mine[kind]
	var count := (world.landmarks as Array).size() if kind == "l" else (world.notes as Array).size()
	if i < 0 or i >= count or list.has(i):
		return
	list.append(i)
	if kind == "l":
		var book: Dictionary = save.data["isles_book"]
		var lk := String(world.landmarks[i].kind)
		book[lk] = int(book.get(lk, 0)) + 1
		new_stamps += 1
	else:
		var n := int(save.data["isles_notes"])
		var line := IslesData.note_line(n)
		save.data["isles_notes"] = n + 1
		new_notes += 1
		main._story({"who": String(line[0]), "line": String(line[1]), "pic": "note", "color": "f4c98a", "duration": 6.0})
	# Keep only this archipelago's, today's and the kept island's finds.
	for k in all.keys():
		if k != key and k != str(IslesGen.daily_seed()) and k != str(save.data["isles_kept"]):
			all.erase(k)
	save.mark_dirty()
	_publish()
	fx(kind, i, slot)
	main.net.event("isles_fx", [kind, i, slot])
	if kind == "l" and (mine.l as Array).size() == (world.landmarks as Array).size():
		fx("done", 0, slot)
		main.net.event("isles_fx", ["done", 0, slot])


func _publish() -> void:
	var st := make_state(seed_v, main.save.data)
	main.net.state_set("isles", st)


## Host: one telemetry line per visit (the play record measures this mode by it).
func _exit_tree() -> void:
	if main == null or main.net == null or main.net.mode == "client" or world.is_empty():
		return
	Telemetry.run("paper_planes", run_fields())


## Host: the visit's telemetry line (features {"isles": secs}, "first" on the family's first visit: play-record).
func run_fields() -> Dictionary:
	var secs := snappedf((Time.get_ticks_msec() - started_ms) / 1000.0, 0.1)
	var d := {"mode": "isles", "secs": secs, "seed": seed_v,
		"kept": seed_v == int(main.save.data.get("isles_kept", 0)), "stamps": new_stamps, "notes": new_notes,
		"landmarks": (world.landmarks as Array).size(), "players": main.flyers.size(), "end": "quit"}
	return Telemetry.feature(d, "isles", secs, bool(main.get("isles_first_visit")))


# --- Autopilot (bots) -------------------------------------------------------------------------------

## The stick (x: turn, y: pitch, stick up = -1 nose up) and z = 1 to take off, steering to the next landmark not yet
## stamped (then the notes) through the updraft chain IslesGen.route plans.
func _autopilot(slot: int, f, fs: Fly, delta: float) -> Vector3:
	var p: Vector3 = f.node.position
	if fs.state == 1:
		return Vector3(0.0, 0.0, 1.0 if fs.t > 1.0 else 0.0)
	fs.ap_t -= delta
	var goal := _ap_goal(p)
	if goal.is_empty():
		return Vector3(0.3 * fs.ap_side, 0.0, 0.0)  # all found: circle gently
	var gxz: Vector2 = goal.xz
	var need := float(goal.need)
	if fs.ap_t <= 0.0 or fs.ap_goal != String(goal.key):
		fs.ap_t = 0.5
		fs.ap_goal = String(goal.key)
		var r: Variant = IslesGen.route(world, p, gxz, need, int(goal.skip))
		fs.ap_path = r if r is Array else [_nearest_up(p)]
	var xz := Vector2(p.x, p.z)
	if not fs.ap_path.is_empty():
		var u: Dictionary = world.updrafts[int(fs.ap_path[0])]
		var c: Vector2 = u.c
		var d := xz.distance_to(c)
		if d < float(u.r) * 0.9:
			if p.y >= float(u.top) - 2.0:
				fs.ap_path.pop_front()
				fs.ap_t = 0.0
			# circle inside the column, nose up (slow, tight)
			var a := atan2(xz.y - c.y, xz.x - c.x) + 0.9 * fs.ap_side
			var aim := c + Vector2(cos(a), sin(a)) * float(u.r) * 0.4
			return Vector3(_steer(f, xz, aim), -0.8, 0.0)
		return Vector3(_steer(f, xz, c), -0.3, 0.0)
	var dist := xz.distance_to(gxz)
	var above := p.y - float(goal.aim_y)
	if dist < 35.0 and above > -0.5:  # the final approach: committed (no going back to an updraft)
		fs.ap_path = []
		fs.ap_t = 0.5
		var slope := dist / maxf(above, 0.1)
		if slope < 3.0 and above > 2.0:  # too high: circle down round it
			var a2 := atan2(xz.y - gxz.y, xz.x - gxz.x) + 0.6 * fs.ap_side
			return Vector3(_steer(f, xz, gxz + Vector2(cos(a2), sin(a2)) * 12.0), 0.5, 0.0)
		return Vector3(_steer(f, xz, gxz), 0.0 if slope > 6.0 else 0.3, 0.0)
	return Vector3(_steer(f, xz, gxz), -0.3 if p.y - need < dist / 7.0 + 2.0 else 0.0, 0.0)


func _steer(f, xz: Vector2, to: Vector2) -> float:
	var d := to - xz
	var want := atan2(-d.x, -d.y)
	return -clampf(wrapf(want - float(f.yaw), -PI, PI) * 2.0, -1.0, 1.0)


func _nearest_up(p: Vector3) -> int:
	var best := 0
	for i in (world.updrafts as Array).size():
		if Vector2(p.x, p.z).distance_to(world.updrafts[i].c) < Vector2(p.x, p.z).distance_to(world.updrafts[best].c):
			best = i
	return best


## The autopilot's next goal: the nearest landmark not stamped, then the nearest note ({} when all found).
func _ap_goal(p: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	for i in (world.landmarks as Array).size():
		if _found("l", i):
			continue
		var lm: Dictionary = world.landmarks[i]
		var d := Vector2(p.x, p.z).distance_to(lm.c)
		if d < best_d:
			best_d = d
			best = {"key": "l%d" % i, "xz": lm.c, "need": float(lm.roof) + 0.5, "aim_y": float(lm.roof) + 0.8, "skip": i}
	if not best.is_empty():
		return best
	for i in (world.notes as Array).size():
		if _found("n", i):
			continue
		var np: Vector3 = world.notes[i].p
		var d2 := p.distance_to(np)
		if d2 < best_d:
			best_d = d2
			best = {"key": "n%d" % i, "xz": Vector2(np.x, np.z), "need": np.y - IslesGen.MARGIN + 0.5, "aim_y": np.y, "skip": -1}
	return best
