extends Node3D
## Battle scene controller for the Iron Rain ground skirmish.

const ENEMY_PER_WAVE := 3
const WAVE_DELAY := 5.0
const SQUAD_SPREAD := 1.6
const DUEL_RING_RADIUS := 7.0
const COVER_SEARCH_RADIUS := 7.5
const COVER_STANDOFF := 1.25
const COVER_SLOT_SPACING := 1.45

const CAM_PAN_SPEED := 18.0
const CAM_ZOOM_STEP := 2.2
const CAM_MIN_DIST := 10.0
const CAM_MAX_DIST := 34.0
const CAM_BOUNDS_X := 18.0
const CAM_BOUNDS_Z := 18.0

@onready var camera: Camera3D = $Camera3D
@onready var hud: Label = $HUD/TopLeft
@onready var soldiers_root: Node3D = $Soldiers
@onready var enemies_root: Node3D = $Enemies
@onready var enemy_scene_script: GDScript = preload("res://scripts/enemy.gd")
@onready var commander_script: GDScript = preload("res://scripts/gold_commander.gd")

var _kills := 0
var _total_soldiers := 0
var _veterans := 0
var _wave_delay := WAVE_DELAY
var _game_over := false
var _arena_root: Node3D
var _duel_ring: MeshInstance3D

const CAM_ORBIT_SPEED := 1.8

var _cam_yaw := 0.0
var _cam_pitch := 0.78
var _cam_target := Vector3(0.0, 0.0, -2.0)
var _cam_distance := 22.0
var _cam_offset := Vector3(0.0, 16.0, 14.0)
var _panning_drag := false
var _last_mouse_pos := Vector2.ZERO
var _bound_timer: float = 0.0
var _active_bound_team: String = "alpha"

func _ready() -> void:
	randomize()
	_build_arena_dressing()
	_build_lighting()
	_build_duel_ring()
	_setup_nav()
	_collect_soldiers()
	_spawn_wave()
	_init_camera()
	hud.text = _build_hud()


func _init_camera() -> void:
	if not camera:
		return
	var offset: Vector3 = camera.global_position - _cam_target
	if offset.length() > 1.0:
		_cam_distance = clampf(offset.length(), CAM_MIN_DIST, CAM_MAX_DIST)
		_cam_yaw = atan2(offset.x, offset.z)
		var horiz := Vector2(offset.x, offset.z).length()
		_cam_pitch = clampf(atan2(offset.y, maxf(horiz, 0.001)), 0.35, 1.25)
	_apply_camera_transform(1.0)


func _update_camera(delta: float) -> void:
	if not camera:
		return

	var yaw_input := 0.0
	if Input.is_key_pressed(KEY_Q):
		yaw_input -= 1.0
	if Input.is_key_pressed(KEY_E):
		yaw_input += 1.0
	if yaw_input != 0.0:
		_cam_yaw += yaw_input * CAM_ORBIT_SPEED * delta

	var key_dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_A):
		key_dir.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		key_dir.x += 1.0
	if Input.is_key_pressed(KEY_W):
		key_dir.z -= 1.0
	if Input.is_key_pressed(KEY_S):
		key_dir.z += 1.0

	var move_2d := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var raw_input := key_dir if key_dir != Vector3.ZERO else Vector3(move_2d.x, 0.0, move_2d.y)
	if raw_input != Vector3.ZERO:
		var basis_yaw := Basis(Vector3.UP, _cam_yaw)
		var world_move: Vector3 = (basis_yaw * raw_input.normalized())
		world_move.y = 0.0
		if world_move.length() > 0.001:
			_cam_target += world_move.normalized() * CAM_PAN_SPEED * delta
			_clamp_camera_target()

	_apply_camera_transform(clampf(delta * 10.0, 0.0, 1.0))


func _apply_camera_transform(weight: float) -> void:
	var cos_p := cos(_cam_pitch)
	var dir := Vector3(
		sin(_cam_yaw) * cos_p,
		sin(_cam_pitch),
		cos(_cam_yaw) * cos_p
	).normalized()
	var desired_pos: Vector3 = _cam_target + dir * _cam_distance
	camera.global_position = camera.global_position.lerp(desired_pos, weight)
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		var desired_size: float = clampf(_cam_distance * 0.9, 6.0, 42.0)
		camera.size = lerpf(camera.size, desired_size, weight)
	camera.look_at(_cam_target + Vector3(0.0, 0.8, 0.0), Vector3.UP)


func _build_arena_dressing() -> void:
	_arena_root = Node3D.new()
	_arena_root.name = "ArenaDressing"
	add_child(_arena_root)

	var ground_mesh: MeshInstance3D = get_node_or_null("Ground/GroundMesh")
	if ground_mesh:
		var gmat := StandardMaterial3D.new()
		gmat.albedo_color = Color(0.16, 0.17, 0.20)
		gmat.roughness = 0.92
		gmat.metallic = 0.08
		ground_mesh.material_override = gmat

	var strip_mat := _make_mat(Color(0.28, 0.30, 0.35), 0.7, 0.15)
	for z_pos: float in [-12.0, -4.0, 4.0, 12.0]:
		_spawn_box(Vector3(0.0, 0.03, z_pos), Vector3(36.0, 0.04, 0.25), strip_mat, false, "")
	_spawn_box(Vector3(0.0, 0.03, 0.0), Vector3(0.25, 0.04, 36.0), strip_mat, false, "")

	var crater_mat := _make_mat(Color(0.10, 0.09, 0.09), 0.95, 0.0)
	var ember_mat := _make_mat(Color(0.9, 0.28, 0.1), 0.4, 0.2, Color(1.0, 0.25, 0.05), 1.1)
	for pos: Vector3 in [
		Vector3(-9.0, 0.02, -7.0),
		Vector3(8.5, 0.02, -11.0),
		Vector3(0.0, 0.02, -2.0),
		Vector3(-6.0, 0.02, 8.0),
	]:
		_spawn_ring(pos, 1.8, 2.3, crater_mat)
		_spawn_ring(pos + Vector3(0, 0.01, 0), 1.95, 2.08, ember_mat)

	var cover_mat := _make_mat(Color(0.30, 0.33, 0.38), 0.78, 0.2)
	var cap_mat := _make_mat(Color(0.55, 0.46, 0.20), 0.55, 0.35)
	var cover_coords: Array[Vector3] = [
		Vector3(-6.5, 0.0, -5.5),
		Vector3(0.0, 0.0, -6.0),
		Vector3(6.5, 0.0, -5.5),
		Vector3(-8.0, 0.0, 2.5),
		Vector3(0.0, 0.0, 3.0),
		Vector3(8.0, 0.0, 2.5),
	]
	for p: Vector3 in cover_coords:
		_spawn_box(p + Vector3(0.0, 0.85, 0.0), Vector3(3.4, 1.7, 1.1), cover_mat, true, "cover")
		_spawn_box(p + Vector3(0.0, 1.76, 0.0), Vector3(3.5, 0.12, 0.45), cap_mat, false, "")
		_spawn_box(p + Vector3(2.05, 0.45, 0.0), Vector3(0.75, 0.9, 1.0), cover_mat, false, "")

	var pillar_mat := _make_mat(Color(0.22, 0.24, 0.29), 0.85, 0.25)
	for i in range(-18, 22, 6):
		_spawn_box(Vector3(float(i), 1.8, -19.5), Vector3(1.6, 3.6, 1.6), pillar_mat, false, "")
		_spawn_box(Vector3(float(i), 1.4, 19.5), Vector3(1.6, 2.8, 1.6), pillar_mat, false, "")
	for z in range(-12, 16, 6):
		_spawn_box(Vector3(-20.5, 1.6, float(z)), Vector3(1.6, 3.2, 1.6), pillar_mat, false, "")
		_spawn_box(Vector3(20.5, 1.6, float(z)), Vector3(1.6, 3.2, 1.6), pillar_mat, false, "")


func _build_lighting() -> void:
	if get_node_or_null("ArenaLight") != null:
		return
	var sun := DirectionalLight3D.new()
	sun.name = "ArenaLight"
	sun.light_color = Color(1.0, 0.92, 0.82)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	sun.rotation_degrees = Vector3(-52.0, 32.0, 0.0)
	add_child(sun)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.07, 0.08, 0.11)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.32, 0.36, 0.46)
	env.ambient_light_energy = 0.65
	env.fog_enabled = true
	env.fog_light_color = Color(0.11, 0.12, 0.16)
	env.fog_density = 0.012
	var world_env := WorldEnvironment.new()
	world_env.name = "ArenaEnv"
	world_env.environment = env
	add_child(world_env)


func _build_duel_ring() -> void:
	_duel_ring = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = DUEL_RING_RADIUS - 0.18
	torus.outer_radius = DUEL_RING_RADIUS + 0.18
	_duel_ring.mesh = torus
	_duel_ring.material_override = _make_mat(
		Color(1.0, 0.55, 0.15, 0.75), 0.3, 0.4, Color(1.0, 0.45, 0.1), 1.8
	)
	_duel_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_duel_ring.visible = false
	add_child(_duel_ring)


func _update_duel_ring() -> void:
	if not _duel_ring:
		return
	for s in soldiers_root.get_children():
		if s.get("alive") == true and s.get("role") == 1 and s.get("in_gold_duel") == true:
			var opp := s.get("duel_opponent") as Node3D
			if is_instance_valid(opp) and opp.is_inside_tree():
				var s_node := s as Node3D
				if s_node:
					var mid: Vector3 = (s_node.global_position + opp.global_position) * 0.5
					mid.y = 0.06
					_duel_ring.global_position = mid
					_duel_ring.visible = true
					return
	_duel_ring.visible = false


func _spawn_box(pos: Vector3, size: Vector3, mat: Material, solid: bool, group_name: String) -> void:
	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	mesh_inst.material_override = mat
	if not solid:
		mesh_inst.position = pos
		mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_arena_root.add_child(mesh_inst)
		return
	var body := StaticBody3D.new()
	body.position = pos
	body.collision_layer = 1
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	mesh_inst.position = Vector3.ZERO
	body.add_child(mesh_inst)
	if group_name != "":
		body.add_to_group(group_name)
	_arena_root.add_child(body)


func _spawn_ring(pos: Vector3, inner_r: float, outer_r: float, mat: Material) -> void:
	var inst := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = inner_r
	torus.outer_radius = outer_r
	inst.mesh = torus
	inst.material_override = mat
	inst.position = pos
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_arena_root.add_child(inst)


func _make_mat(
	col: Color,
	roughness: float,
	metallic: float,
	emission: Color = Color.BLACK,
	emission_energy: float = 0.0
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = roughness
	mat.metallic = metallic
	if emission_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emission
		mat.emission_energy_multiplier = emission_energy
	if col.a < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat


func _setup_nav() -> void:
	var ground_mesh: MeshInstance3D = get_node_or_null("Ground/GroundMesh")
	if not ground_mesh or not ground_mesh.mesh:
		return

	var gnav := NavigationRegion3D.new()
	gnav.name = "GroundNav"

	var nm := NavigationMesh.new()
	nm.agent_radius = 0.65
	nm.agent_height = 1.8
	nm.agent_max_climb = 0.4
	nm.cell_size = 0.25

	if ground_mesh.mesh.get_surface_count() > 0:
		nm.create_from_mesh(ground_mesh.mesh)

	gnav.navigation_mesh = nm
	ground_mesh.get_parent().add_child(gnav)

	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_BOTH
	nm.geometry_collision_mask = 1
	call_deferred("_safe_rebake_nav", gnav, ground_mesh.mesh)


func _safe_rebake_nav(gnav: NavigationRegion3D, fallback_mesh: Mesh) -> void:
	if not is_instance_valid(gnav) or not gnav.navigation_mesh:
		return
	await get_tree().physics_frame
	if not is_instance_valid(gnav):
		return
	gnav.bake_navigation_mesh()
	await get_tree().physics_frame
	if not is_instance_valid(gnav):
		return
	if gnav.navigation_mesh.get_polygon_count() == 0 and fallback_mesh and fallback_mesh.get_surface_count() > 0:
		var fallback_nm := NavigationMesh.new()
		fallback_nm.create_from_mesh(fallback_mesh)
		gnav.navigation_mesh = fallback_nm


func _collect_soldiers() -> void:
	for s in soldiers_root.get_children():
		if s.has_method("get_label"):
			_total_soldiers += 1
			s.died.connect(_on_soldier_died)
			s.promoted.connect(_on_soldier_promoted)


func _process(delta: float) -> void:
	_bound_timer -= delta
	if _bound_timer <= 0.0:
		_bound_timer = 1.6
		_update_gray_bounding()
	_update_camera(delta)
	_update_duel_ring()
	if _game_over:
		return
	_wave_delay -= delta
	if _wave_delay <= 0.0 and _enemies_alive() == 0:
		_spawn_wave()
		_wave_delay = WAVE_DELAY
	hud.text = _build_hud()


func _clamp_camera_target() -> void:
	_cam_target.x = clampf(_cam_target.x, -CAM_BOUNDS_X, CAM_BOUNDS_X)
	_cam_target.z = clampf(_cam_target.z, -CAM_BOUNDS_Z, CAM_BOUNDS_Z)


func _enemies_alive() -> int:
	var n := 0
	for e in enemies_root.get_children():
		if e.get("alive") == true:
			n += 1
	return n


func _spawn_wave() -> void:
	_ensure_commander_alive()
	var xs := [-5.0, 0.0, 5.0]
	for i in ENEMY_PER_WAVE:
		var e = enemy_scene_script.new()
		e.position = Vector3(xs[i % xs.size()], 0.0, -9.0 - randf_range(-1.0, 1.0))
		enemies_root.add_child(e)
		e.died.connect(_on_enemy_died)
	var gold = enemy_scene_script.new()
	gold.is_gold = true
	gold.position = Vector3(randf_range(-3.0, 3.0), 0.0, -12.0 - randf_range(-1.0, 1.0))
	enemies_root.add_child(gold)
	gold.died.connect(_on_enemy_died)

func _ensure_commander_alive() -> void:
	for s in soldiers_root.get_children():
		if s.get("alive") == true and s.get("role") == 1:
			return
	var cmdr: CharacterBody3D = commander_script.new()
	cmdr.name = "Commander"
	cmdr.position = Vector3(0.0, 0.0, 6.0)
	soldiers_root.add_child(cmdr)
	cmdr.died.connect(_on_soldier_died)
	cmdr.promoted.connect(_on_soldier_promoted)

func _get_active_duel_midpoints() -> Array[Vector3]:
	var mids: Array[Vector3] = []
	for s in soldiers_root.get_children():
		if s and s.is_inside_tree() and s.get("alive") == true and s.get("role") == 1 and s.get("in_gold_duel") == true:
			var opp := s.get("duel_opponent") as Node3D
			if is_instance_valid(opp) and opp.is_inside_tree():
				var s_node := s as Node3D
				if s_node:
					var mid: Vector3 = (s_node.global_position + opp.global_position) * 0.5
					mid.y = 0.0
					mids.append(mid)
	return mids


func _clamp_to_arena_bounds(pos: Vector3) -> Vector3:
	var clamped := pos
	clamped.y = 0.0
	clamped.x = clampf(clamped.x, -CAM_BOUNDS_X, CAM_BOUNDS_X)
	clamped.z = clampf(clamped.z, -CAM_BOUNDS_Z, CAM_BOUNDS_Z)
	return clamped


func _push_outside_duel_zones(pos: Vector3, duel_mids: Array[Vector3], min_radius: float) -> Vector3:
	var out := _clamp_to_arena_bounds(pos)
	for mid in duel_mids:
		var offset := out - mid
		offset.y = 0.0
		var d := offset.length()
		if d < min_radius:
			var dir := Vector3(1.0, 0.0, 0.0) if d < 0.05 else offset.normalized()
			out = _clamp_to_arena_bounds(mid + dir * (min_radius + 0.5))
	return out


func _update_gray_bounding() -> void:
	var duel_mids := _get_active_duel_midpoints()
	var grays: Array[Node3D] = []
	for s in soldiers_root.get_children():
		if not s or not s.is_inside_tree() or s.get("alive") != true or s.get("role") == 1:
			continue
		if s.get("in_gold_duel") == true or not s.has_method("set_bound_order"):
			continue
		if float(s.get("_manual_order_timer")) > 0.0:
			continue
		var s_node := s as Node3D
		if s_node == null:
			continue
		var inside_duel_zone := false
		for mid in duel_mids:
			if s_node.global_position.distance_to(mid) <= DUEL_RING_RADIUS:
				inside_duel_zone = true
				break
		if inside_duel_zone:
			continue
		grays.append(s_node)
	if grays.is_empty():
		return

	var enemies: Array[Node3D] = []
	for e in enemies_root.get_children():
		if e and e.is_inside_tree() and e.get("alive") == true:
			enemies.append(e as Node3D)
	if enemies.is_empty():
		return

	_active_bound_team = "bravo" if _active_bound_team == "alpha" else "alpha"

	for i in range(grays.size()):
		var g: Node3D = grays[i]
		var team := "alpha" if (i % 2 == 0) else "bravo"

		var nearest_enemy: Node3D = enemies[0]
		var best_dist := g.global_position.distance_to(nearest_enemy.global_position)
		for e in enemies:
			var d := g.global_position.distance_to(e.global_position)
			if d < best_dist:
				best_dist = d
				nearest_enemy = e

		var to_enemy: Vector3 = nearest_enemy.global_position - g.global_position
		to_enemy.y = 0.0
		var dist := to_enemy.length()
		if dist < 0.1:
			continue
		var forward := to_enemy.normalized()
		var right := Vector3(-forward.z, 0.0, forward.x)
		var flank_side := -1.0 if (i % 2 == 0) else 1.0

		if team == _active_bound_team:
			if dist > 3.2:
				var step := minf(5.5, maxf(2.5, dist - 3.0))
				var peek_offset := right * (flank_side * 2.8)
				var dest := _push_outside_duel_zones(
					g.global_position + forward * step + peek_offset,
					duel_mids,
					DUEL_RING_RADIUS
				)
				g.call("set_bound_order", dest, "bound")
			else:
				g.call("set_bound_order", _clamp_to_arena_bounds(g.global_position), "cover")
		else:
			var cover_dest := _push_outside_duel_zones(
				g.global_position + right * (flank_side * 1.6),
				duel_mids,
				DUEL_RING_RADIUS
			)
			g.call("set_bound_order", cover_dest, "bound")


func _on_enemy_died(_e: Node3D) -> void:
	_kills += 1
	if _enemies_alive() == 0 and not _game_over:
		_game_over = true
		hud.text += "\n\n  [ VICTORY - all hostiles eliminated ]"


func _on_soldier_died(_s: Node3D) -> void:
	if _soldiers_alive() == 0:
		_game_over = true
		hud.text += "\n\n  [ DEFEAT - legion wiped ]"


func _on_soldier_promoted(s: Node3D) -> void:
	_veterans += 1
	_spawn_promotion_popup(s)


func _spawn_promotion_popup(s: Node3D) -> void:
	var label := Label3D.new()
	label.text = "[SOLDIER PROMOTED TO VETERAN!]"
	label.font_size = 48
	label.pixel_size = 0.005
	label.modulate = Color(1.0, 0.85, 0.3)
	label.outline_size = 8
	label.outline_modulate = Color(0.1, 0.08, 0.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = s.global_position + Vector3(0.0, 2.2, 0.0)
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var host := get_tree().current_scene
	if host == null:
		host = get_tree().root
	host.add_child(label)
	var t := get_tree().create_tween()
	t.tween_property(label, "position:y", label.position.y + 1.2, 1.2)
	t.parallel().tween_property(label, "modulate:a", 0.0, 1.2)
	t.tween_callback(label.queue_free)


func _soldiers_alive() -> int:
	var n := 0
	for s in soldiers_root.get_children():
		if s.get("alive") == true:
			n += 1
	return n


func _build_hud() -> String:
	return ("Iron Rain - Ground Skirmish\n"
		+ "  Kills: %d    Veterans: %d    Soldiers: %d/%d    Hostiles: %d\n" % [_kills, _veterans, _soldiers_alive(), _total_soldiers, _enemies_alive()]
		+ "  [Right-click] move squad / take cover    [Space] RALLY fire    [WASD/Arrows/MMB] pan    [Wheel] zoom")


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			_panning_drag = event.pressed
			_last_mouse_pos = event.position
			get_viewport().set_input_as_handled()
			return
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cam_distance = maxf(CAM_MIN_DIST, _cam_distance - CAM_ZOOM_STEP)
			get_viewport().set_input_as_handled()
			return
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cam_distance = minf(CAM_MAX_DIST, _cam_distance + CAM_ZOOM_STEP)
			get_viewport().set_input_as_handled()
			return
	elif event is InputEventMouseMotion and _panning_drag:
		var delta_px: Vector2 = event.position - _last_mouse_pos
		_last_mouse_pos = event.position
		_cam_yaw -= delta_px.x * 0.008
		_cam_pitch = clampf(_cam_pitch + delta_px.y * 0.005, 0.35, 1.25)
		return

	if _game_over:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		_on_click_move(event)
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_SPACE:
		_rally()


func _ground_point(event: InputEvent) -> Vector3:
	var cam := get_viewport().get_camera_3d()
	if not cam:
		return global_position
	var from := cam.project_ray_origin(event.position)
	var dir := cam.project_ray_normal(event.position)
	if absf(dir.y) < 0.0001:
		return global_position
	var t := -from.y / dir.y
	if t < 0.0:
		return global_position
	return from + dir * t


func _on_click_move(event: InputEvent) -> void:
	var p := _ground_point(event)
	var squad := _living_soldiers()
	var cover_slots := _find_safe_cover_slots(p, squad.size())

	for i in squad.size():
		if i < cover_slots.size():
			squad[i].set_move_target(cover_slots[i])
		else:
			var offset_x := (float(i - cover_slots.size()) - 1.5) * 1.4
			squad[i].set_move_target(p + Vector3(offset_x, 0.0, 0.0))


func _rally() -> void:
	var centroid := global_position
	var count := 0
	for s in _living_soldiers():
		centroid += s.global_position
		count += 1
	if count > 0:
		centroid = centroid / float(count + 1)
	var target: Node3D = null
	var best_d := INF
	for e in enemies_root.get_children():
		if e.has_method("hurt") and e.get("alive") == true:
			var enemy_node := e as Node3D
			if enemy_node == null:
				continue
			var d := centroid.distance_to(enemy_node.global_position)
			if d < best_d:
				best_d = d
				target = enemy_node
	if not target:
		return
	for s in _living_soldiers():
		var dir: Vector3 = target.global_position - s.global_position
		dir.y = 0.0
		if dir.length() < 0.001:
			dir = Vector3(0.0, 0.0, -1.0)
		dir = dir.normalized()
		var range_now: float = float(s.base_range)
		var spot := target.global_position - dir * (range_now * 0.7)
		s.set_move_target(spot)
		s.rally_target = target


func _living_soldiers() -> Array:
	var out: Array = []
	for s in soldiers_root.get_children():
		if s.has_method("set_move_target") and s.get("alive") == true:
			out.append(s)
	return out


func _find_safe_cover_slots(origin: Vector3, count: int) -> Array[Vector3]:
	var slots: Array[Vector3] = []
	if count <= 0:
		return slots

	var threat_pos := _nearest_enemy_pos(origin)
	var duel_mids := _get_active_duel_midpoints()
	var candidates: Array[Dictionary] = []

	for node in get_tree().get_nodes_in_group("cover"):
		var body := node as Node3D
		if body == null or not body.is_inside_tree():
			continue

		var cover_pos := body.global_position
		cover_pos.y = 0.0
		var dist_to_click := origin.distance_to(cover_pos)
		if dist_to_click > COVER_SEARCH_RADIUS:
			continue

		var away_from_enemy := cover_pos - threat_pos
		away_from_enemy.y = 0.0
		if away_from_enemy.length_squared() < 0.0001:
			away_from_enemy = Vector3(0.0, 0.0, 1.0)
		else:
			away_from_enemy = away_from_enemy.normalized()

		var right_axis := Vector3.UP.cross(away_from_enemy).normalized()
		var half_extent := _estimate_cover_half_extent(body)
		var slot_count := maxi(1, int(floor((half_extent * 2.0) / COVER_SLOT_SPACING)) + 1)

		for s_idx in slot_count:
			var lane_offset := (float(s_idx) - float(slot_count - 1) * 0.5) * COVER_SLOT_SPACING
			var candidate_pos := cover_pos + away_from_enemy * COVER_STANDOFF + right_axis * lane_offset
			candidate_pos.y = 0.0
			candidate_pos = _push_outside_duel_zones(candidate_pos, duel_mids, DUEL_RING_RADIUS)

			var score := candidate_pos.distance_to(origin) * 1.35 + dist_to_click * 0.4
			candidates.append({"pos": candidate_pos, "score": score})

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["score"] < b["score"]
	)

	for entry in candidates:
		if slots.size() >= count:
			break
		var pos: Vector3 = entry["pos"]
		if _is_slot_clear(pos, slots, COVER_SLOT_SPACING * 0.85):
			slots.append(pos)

	var remaining := count - slots.size()
	for i in remaining:
		var offset_x := (float(i) - float(remaining - 1) * 0.5) * SQUAD_SPREAD
		var fallback := origin + Vector3(offset_x, 0.0, 0.0)
		fallback = _push_outside_duel_zones(fallback, duel_mids, DUEL_RING_RADIUS)
		slots.append(fallback)

	return slots


func _nearest_enemy_pos(origin: Vector3) -> Vector3:
	var best_pos := origin + Vector3(0.0, 0.0, -10.0)
	var best_dist := INF
	for e in enemies_root.get_children():
		var enemy_node := e as Node3D
		if enemy_node == null:
			continue
		if e.has_method("hurt") and e.get("alive") == true:
			var d := origin.distance_to(enemy_node.global_position)
			if d < best_dist:
				best_dist = d
				best_pos = enemy_node.global_position
	return best_pos


func _estimate_cover_half_extent(body: Node3D) -> float:
	for child in body.get_children():
		if child is CollisionShape3D:
			var shape := (child as CollisionShape3D).shape
			if shape is BoxShape3D:
				return maxf((shape as BoxShape3D).size.x, (shape as BoxShape3D).size.z) * 0.5
		elif child is MeshInstance3D:
			var mesh := (child as MeshInstance3D).mesh
			if mesh is BoxMesh:
				return maxf((mesh as BoxMesh).size.x, (mesh as BoxMesh).size.z) * 0.5
	return 1.7


func _is_slot_clear(pos: Vector3, existing: Array[Vector3], min_sep: float) -> bool:
	for p in existing:
		if p.distance_to(pos) < min_sep:
			return false
	for node in get_tree().get_nodes_in_group("cover"):
		var body := node as Node3D
		if body == null:
			continue
		var flat := body.global_position
		flat.y = 0.0
		if flat.distance_to(pos) < COVER_STANDOFF * 0.72:
			return false
	return true
