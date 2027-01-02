extends Node3D
## Battle scene controller for the Iron Rain ground skirmish.

const ENEMY_PER_WAVE := 10
const WAVE_DELAY := 5.0
const SQUAD_SPREAD := 1.6
const DUEL_RING_RADIUS := 7.0
const COVER_SEARCH_RADIUS := 7.5
const COVER_STANDOFF := 1.25
const COVER_SLOT_SPACING := 1.45

const CAM_PAN_SPEED := 18.0
const CAM_ZOOM_STEP := 2.2
const CAM_MIN_DIST := 10.0
const CAM_MAX_DIST := 58.0
const CAM_BOUNDS_X := 36.0
const CAM_BOUNDS_Z := 36.0

@export_group("Friendly Roster")
@export var target_friendly_grays: int = 14
@export var friendly_spawn_z: float = 9.5
@export var friendly_row_spacing: float = 2.0
@export var friendly_col_spacing: float = 2.1

@export_group("Allied Gold AI")
@export var commander_move_speed: float = 5.4
@export var commander_crowd_radius: float = 2.8
@export var commander_cover_clearance: float = 3.1
@export var commander_replan_interval: float = 1.1
@export var commander_stuck_threshold: float = 0.65

@export_group("Enemy Escalation")
@export var base_gray_per_wave: int = ENEMY_PER_WAVE
@export var base_gold_per_wave: int = 2
@export var gray_escalation_per_wave: int = 3
@export var gold_escalation_every_n_waves: int = 2
@export var max_gray_per_wave: int = 72
@export var max_gold_per_wave: int = 12

@export_group("Enemy AI & Spacing")
@export var gray_move_speed: float = 4.2
@export var gray_aggro_radius: float = 11.0
@export var gray_separation_radius: float = 1.9
@export var gray_separation_weight: float = 1.25
@export var gold_flank_offset: Vector3 = Vector3(4.0, 0.0, -3.5)

@onready var camera: Camera3D = $Camera3D
@onready var hud: Label = $HUD/TopLeft
@onready var soldiers_root: Node3D = $Soldiers
@onready var enemies_root: Node3D = $Enemies
@onready var enemy_scene_script: GDScript = preload("res://scripts/enemy.gd")
const BattleRoleConfigScript := preload("res://scripts/battle_role_config.gd")
@export var initiator_team: int = BattleRoleConfigScript.Team.ALLY
var battle_roles: Resource = null
@onready var commander_script: GDScript = preload("res://scripts/gold_commander.gd")

var _kills := 0
var _total_soldiers := 0
var _veterans := 0
var _wave := 0
var _wave_delay := WAVE_DELAY
var _game_over := false
var _arena_root: Node3D
var _duel_ring: MeshInstance3D

var _enemy_grays_root: Node3D
var _enemy_golds_root: Node3D
var _enemy_grays: Array[Node3D] = []
var _enemy_golds: Array[Node3D] = []

var _cmdr_replan_timer := 0.0
var _cmdr_goal := Vector3.ZERO
var _cmdr_has_goal := false
var _cmdr_last_check_pos := Vector3.ZERO
var _cmdr_flank_sign := 1.0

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
	battle_roles = BattleRoleConfigScript.new()
	battle_roles.initiator = initiator_team
	randomize()
	_ensure_enemy_tier_roots()
	_build_arena_dressing()
	_build_lighting()
	_build_duel_ring()
	_setup_nav()
	_collect_soldiers()
	_spawn_friendly_reinforcements()
	_spawn_wave()
	_build_objective_zones()
	_init_camera()
	hud.text = _build_hud()


func _ensure_enemy_tier_roots() -> void:
	_enemy_grays_root = enemies_root.get_node_or_null(^"EnemyGrays") as Node3D
	if _enemy_grays_root == null:
		_enemy_grays_root = Node3D.new()
		_enemy_grays_root.name = "EnemyGrays"
		enemies_root.add_child(_enemy_grays_root)

	_enemy_golds_root = enemies_root.get_node_or_null(^"EnemyGolds") as Node3D
	if _enemy_golds_root == null:
		_enemy_golds_root = Node3D.new()
		_enemy_golds_root.name = "EnemyGolds"
		enemies_root.add_child(_enemy_golds_root)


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
		var map_span := CAM_BOUNDS_X * 2.0
		var scale_xz := map_span / 36.0 if ground_mesh.mesh is PlaneMesh else 1.0
		if ground_mesh.mesh is BoxMesh:
			var bm := ground_mesh.mesh as BoxMesh
			bm.size = Vector3(map_span, bm.size.y, map_span)
		elif scale_xz != 1.0:
			ground_mesh.scale = Vector3(scale_xz, 1.0, scale_xz)
		var ground_body := get_node_or_null("Ground") as CollisionObject3D
		if ground_body:
			for child in ground_body.get_children():
				if child is CollisionShape3D:
					var col_shape := (child as CollisionShape3D).shape
					if col_shape is BoxShape3D:
						var bs := col_shape as BoxShape3D
						bs.size = Vector3(map_span, bs.size.y, map_span)
		var gmat := _make_mat(
			Color(0.24, 0.26, 0.30),
			0.92,
			0.08,
			Color.BLACK,
			0.0,
			"res://assets/textures/ground_albedo.png",
			"res://assets/textures/ground_normal.png",
			Vector3(0.15, 0.15, 0.15)
		)
		ground_mesh.material_override = gmat

	var strip_mat := _make_mat(Color(0.28, 0.30, 0.35), 0.7, 0.15)
	for z_pos: float in [-24.0, -12.0, 0.0, 12.0, 24.0]:
		_spawn_box(Vector3(0.0, 0.03, z_pos), Vector3(72.0, 0.04, 0.25), strip_mat, false, "")
	for x_pos: float in [-14.0, 0.0, 14.0]:
		_spawn_box(Vector3(x_pos, 0.03, 0.0), Vector3(0.25, 0.04, 72.0), strip_mat, false, "")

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

	var cover_mat := _make_mat(Color(0.30, 0.33, 0.38), 0.78, 0.2, Color.BLACK, 0.0, "res://assets/textures/cover_albedo.png", "res://assets/textures/cover_normal.png")
	var cap_mat := _make_mat(Color(0.55, 0.46, 0.20), 0.55, 0.35)
	var cover_coords: Array[Vector3] = [
		Vector3(-21.0, 0.0, -15.0),
		Vector3(-7.0, 0.0, -15.5),
		Vector3(7.0, 0.0, -15.5),
		Vector3(21.0, 0.0, -15.0),
		Vector3(-14.0, 0.0, -5.5),
		Vector3(0.0, 0.0, -6.0),
		Vector3(14.0, 0.0, -5.5),
		Vector3(-22.0, 0.0, 4.0),
		Vector3(-8.0, 0.0, 3.0),
		Vector3(8.0, 0.0, 3.0),
		Vector3(22.0, 0.0, 4.0),
		Vector3(-12.0, 0.0, 14.5),
		Vector3(0.0, 0.0, 15.0),
		Vector3(12.0, 0.0, 14.5),
	]
	for p: Vector3 in cover_coords:
		_spawn_box(p + Vector3(0.0, 0.85, 0.0), Vector3(3.4, 1.7, 1.1), cover_mat, true, "cover")
		_spawn_box(p + Vector3(0.0, 1.76, 0.0), Vector3(3.5, 0.12, 0.45), cap_mat, false, "")
		_spawn_box(p + Vector3(2.05, 0.45, 0.0), Vector3(0.75, 0.9, 1.0), cover_mat, false, "")

	_build_structures()
	var pillar_mat := _make_mat(Color(0.22, 0.24, 0.29), 0.85, 0.25)
	for i in range(-36, 40, 8):
		_spawn_box(Vector3(float(i), 1.8, -36.5), Vector3(1.8, 3.8, 1.8), pillar_mat, false, "")
		_spawn_box(Vector3(float(i), 1.4, 36.5), Vector3(1.8, 3.0, 1.8), pillar_mat, false, "")
	for z in range(-28, 32, 8):
		_spawn_box(Vector3(-37.0, 1.6, float(z)), Vector3(1.8, 3.4, 1.8), pillar_mat, false, "")
		_spawn_box(Vector3(37.0, 1.6, float(z)), Vector3(1.8, 3.4, 1.8), pillar_mat, false, "")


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
			# Validate both soldiers are valid, in tree, alive, and mutually paired
			if is_instance_valid(opp) and opp.is_inside_tree() and opp.get("alive") == true:
				# Validate mutual pairing - opponent should also be in a gold duel with this soldier
				var opp_duel_opponent := opp.get("duel_opponent") as Node3D
				if is_instance_valid(opp_duel_opponent) and opp_duel_opponent.is_inside_tree() and opp_duel_opponent == s:
					var s_node := s as Node3D
					if s_node:
						var mid: Vector3 = (s_node.global_position + opp.global_position) * 0.5
						mid.y = 0.06
						_duel_ring.global_position = mid
						_duel_ring.visible = true
						return
			# If validation fails, immediately remove the duel ring
			_duel_ring.visible = false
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


func _spawn_building(
	origin: Vector3,
	size: Vector3,
	wall_mat: Material,
	roof_mat: Material,
	yaw_deg: float = 0.0
) -> void:
	var root := Node3D.new()
	root.name = "Structure_%d_%d" % [int(round(origin.x)), int(round(origin.z))]
	root.position = origin
	root.rotation_degrees = Vector3(0.0, yaw_deg, 0.0)
	add_child(root)

	var wall_h := maxf(2.4, size.y - 0.6)
	var wall_t := 0.9
	var half_x := size.x * 0.5
	var half_z := size.z * 0.5

	# Four perimeter walls with a recessed doorway gap on the front (-Z) face
	var front_seg_w := maxf(1.5, (size.x - 3.2) * 0.5)
	for side in [-1.0, 1.0]:
		var fw := StaticBody3D.new()
		fw.add_to_group("cover")
		var f_mesh := MeshInstance3D.new()
		var f_box := BoxMesh.new()
		f_box.size = Vector3(front_seg_w, wall_h, wall_t)
		f_mesh.mesh = f_box
		f_mesh.material_override = wall_mat
		fw.add_child(f_mesh)
		var f_col := CollisionShape3D.new()
		var f_shape := BoxShape3D.new()
		f_shape.size = f_box.size
		f_col.shape = f_shape
		fw.add_child(f_col)
		fw.position = Vector3(side * (front_seg_w * 0.5 + 1.6), wall_h * 0.5, -half_z + wall_t * 0.5)
		root.add_child(fw)

	# Rear wall
	var rw := StaticBody3D.new()
	rw.add_to_group("cover")
	var r_mesh := MeshInstance3D.new()
	var r_box := BoxMesh.new()
	r_box.size = Vector3(size.x, wall_h, wall_t)
	r_mesh.mesh = r_box
	r_mesh.material_override = wall_mat
	rw.add_child(r_mesh)
	var r_col := CollisionShape3D.new()
	var r_shape := BoxShape3D.new()
	r_shape.size = r_box.size
	r_col.shape = r_shape
	rw.add_child(r_col)
	rw.position = Vector3(0.0, wall_h * 0.5, half_z - wall_t * 0.5)
	root.add_child(rw)

	# Side walls
	for side in [-1.0, 1.0]:
		var sw := StaticBody3D.new()
		sw.add_to_group("cover")
		var s_mesh := MeshInstance3D.new()
		var s_box := BoxMesh.new()
		s_box.size = Vector3(wall_t, wall_h, maxf(1.5, size.z - wall_t * 2.0))
		s_mesh.mesh = s_box
		s_mesh.material_override = wall_mat
		sw.add_child(s_mesh)
		var s_col = CollisionShape3D.new()
		var s_shape := BoxShape3D.new()
		s_shape.size = s_box.size
		s_col.shape = s_shape
		sw.add_child(s_col)
		sw.position = Vector3(side * (half_x - wall_t * 0.5), wall_h * 0.5, 0.0)
		root.add_child(sw)

	# Overhanging roof slab + parapet lip
	var roof := MeshInstance3D.new()
	var r_slab := BoxMesh.new()
	r_slab.size = Vector3(size.x + 0.8, 0.55, size.z + 0.8)
	roof.mesh = r_slab
	roof.material_override = roof_mat
	roof.position = Vector3(0.0, wall_h + 0.28, 0.0)
	root.add_child(roof)

	# Rooftop antenna mast
	var mast_mat := _make_mat(Color(0.45, 0.48, 0.54), 0.45, 0.85)
	var mast := MeshInstance3D.new()
	var mast_mesh := CylinderMesh.new()
	mast_mesh.top_radius = 0.05
	mast_mesh.bottom_radius = 0.12
	mast_mesh.height = 3.2
	mast.mesh = mast_mesh
	mast.material_override = mast_mat
	mast.position = Vector3(half_x * 0.45, wall_h + 0.55 + 1.6, -half_z * 0.35)
	root.add_child(mast)

	# Emissive aviation/command beacon (avoids extra dynamic light cost)
	var beacon_mat := _make_mat(
		Color(1.0, 0.38, 0.12),
		0.25,
		0.1,
		Color(1.0, 0.35, 0.08),
		2.4
	)
	var beacon := MeshInstance3D.new()
	var beacon_mesh := SphereMesh.new()
	beacon_mesh.radius = 0.28
	beacon_mesh.height = 0.56
	beacon.mesh = beacon_mesh
	beacon.material_override = beacon_mat
	beacon.position = Vector3(half_x * 0.45, wall_h + 0.55 + 3.35, -half_z * 0.35)
	root.add_child(beacon)

func _build_structures() -> void:
	var wall_mat := _make_mat(
		Color(0.28, 0.30, 0.34),
		0.84,
		0.18,
		Color.BLACK,
		0.0,
		"res://assets/textures/cover_albedo.png",
		"res://assets/textures/cover_normal.png",
		Vector3(0.22, 0.22, 0.22)
	)
	var roof_mat := _make_mat(
		Color(0.19, 0.21, 0.25),
		0.90,
		0.25,
		Color.BLACK,
		0.0,
		"res://assets/textures/ground_albedo.png",
		"res://assets/textures/ground_normal.png",
		Vector3(0.18, 0.18, 0.18)
	)

	# Corner & flank command bunkers outside the core 36x36 combat lanes
	_spawn_building(Vector3(-45.0, 0.0, -43.0), Vector3(11.0, 7.5, 9.0), wall_mat, roof_mat, 18.0)
	_spawn_building(Vector3(45.0, 0.0, -43.0), Vector3(12.0, 8.5, 9.5), wall_mat, roof_mat, -22.0)
	_spawn_building(Vector3(-46.0, 0.0, 42.0), Vector3(10.5, 6.2, 8.5), wall_mat, roof_mat, -12.0)
	_spawn_building(Vector3(46.0, 0.0, 42.0), Vector3(13.0, 7.0, 10.0), wall_mat, roof_mat, 14.0)
	_spawn_building(Vector3(0.0, 0.0, -49.0), Vector3(16.0, 9.5, 8.0), wall_mat, roof_mat, 0.0)
	_spawn_building(Vector3(-51.0, 0.0, 0.0), Vector3(8.5, 6.8, 14.0), wall_mat, roof_mat, 0.0)
	_spawn_building(Vector3(51.0, 0.0, 0.0), Vector3(8.5, 6.8, 14.0), wall_mat, roof_mat, 0.0)

func _make_mat(
	col: Color,
	roughness: float,
	metallic: float,
	emission: Color = Color.BLACK,
	emission_energy: float = 0.0,
	albedo_path: String = "",
	normal_path: String = "",
	uv_scale: Vector3 = Vector3(0.35, 0.35, 0.35)
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = roughness
	mat.metallic = metallic
	if albedo_path != "" and ResourceLoader.exists(albedo_path):
		var tex := load(albedo_path) as Texture2D
		if tex != null:
			mat.albedo_texture = tex
			mat.uv1_triplanar = true
			mat.uv1_world_triplanar = true
			mat.uv1_scale = uv_scale
	if normal_path != "" and ResourceLoader.exists(normal_path):
		var ntex := load(normal_path) as Texture2D
		if ntex != null:
			mat.normal_enabled = true
			mat.normal_texture = ntex
			mat.uv1_triplanar = true
			mat.uv1_world_triplanar = true
			mat.uv1_scale = uv_scale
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
	nm.cell_size = 0.5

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


func _spawn_friendly_reinforcements() -> void:
	var gray_template: Node3D = null
	var current_grays := 0
	for s in soldiers_root.get_children():
		if s.has_method("get_label") and s.get("role") != 1:
			current_grays += 1
			if gray_template == null and s is Node3D:
				gray_template = s as Node3D

	if gray_template == null:
		return

	var needed := maxi(0, target_friendly_grays - current_grays)
	var cols := 6
	for i in range(needed):
		var clone := gray_template.duplicate() as Node3D
		if clone == null:
			continue
		clone.name = "FriendlyReinforcement_%d" % (i + 1)
		var row := int(i / cols)
		var col := i % cols
		var x_offset := (float(col) - float(cols - 1) * 0.5) * friendly_col_spacing
		var z_pos := get_team_spawn_z(BattleRoleConfigScript.Team.ALLY) + float(row) * friendly_row_spacing
		clone.position = _clamp_to_arena_bounds(Vector3(x_offset, 0.0, z_pos))
		soldiers_root.add_child(clone)
		_total_soldiers += 1
		if clone.has_signal("died"):
			clone.died.connect(_on_soldier_died)
		if clone.has_signal("promoted"):
			clone.promoted.connect(_on_soldier_promoted)


	if soldiers_root != null:
		for child in soldiers_root.get_children():
			if child != null and is_instance_valid(child) and child.get("kills") == null:
				pass
func _get_allied_commander() -> Node3D:
	for s in soldiers_root.get_children():
		var s_node := s as Node3D
		if s_node != null and s_node.is_inside_tree() and s.get("alive") == true and s.get("role") == 1:
			return s_node
	return null


func _compute_commander_escape_goal(cmdr: Node3D) -> Vector3:
	var pos := cmdr.global_position; pos.y = 0.0
	var threat := _nearest_enemy_pos(pos); var to_enemy := threat - pos; to_enemy.y = 0.0
	if to_enemy.length_squared() < 0.001: to_enemy = Vector3(0.0, 0.0, -1.0)
	var fwd := to_enemy.normalized(); var right := Vector3.UP.cross(fwd).normalized(); _cmdr_flank_sign *= -1.0
	var engage_dist := 6.0
	var candidates: Array[Vector3] = [threat - fwd * engage_dist + right * (_cmdr_flank_sign * 4.5), threat - fwd * engage_dist + right * (-_cmdr_flank_sign * 4.5), threat + right * (_cmdr_flank_sign * 6.0), threat - fwd * 4.0]
	var duel_mids := _get_active_duel_midpoints()
	var best_goal := _clamp_to_arena_bounds(candidates[0])
	var best_score := -INF
	for c in candidates:
		var clamped := c
		clamped.x = clampf(clamped.x, -CAM_BOUNDS_X + 3.0, CAM_BOUNDS_X - 3.0); clamped.z = clampf(clamped.z, -CAM_BOUNDS_Z + 3.0, CAM_BOUNDS_Z - 3.0)
		var d_err := absf(clamped.distance_to(threat) - engage_dist)
		var score := -d_err * 0.8
		for mid in duel_mids:
			var m := mid; m.y = clamped.y
			if clamped.distance_to(m) < DUEL_RING_RADIUS + 1.5:
				score -= 50.0
		for mid in duel_mids:
			var m := mid; m.y = clamped.y
			if clamped.distance_to(m) < DUEL_RING_RADIUS + 1.5:
				score -= 50.0
		if score > best_score: best_score = score; best_goal = clamped
	return best_goal

func _step_allied_commander_autonomous(delta: float) -> void:
	var cmdr := _get_allied_commander()
	if cmdr == null or cmdr.get("in_gold_duel") == true: return
	var pos := cmdr.global_position; pos.y = 0.0
	_cmdr_replan_timer -= delta
	var _cur_dist := pos.distance_to(_nearest_enemy_pos(pos))
	var _prev_dist := _cmdr_last_check_pos.distance_to(_nearest_enemy_pos(_cmdr_last_check_pos))
	var _obj_goal := _get_next_contested_objective_pos()
	if not _cmdr_has_goal or _cmdr_replan_timer <= 0.0 or _cmdr_goal.distance_to(_obj_goal) > 9.0: _cmdr_goal = _compute_commander_objective_goal(cmdr, _obj_goal); _cmdr_has_goal = true; _cmdr_last_check_pos = pos; _cmdr_replan_timer = commander_replan_interval
	var to_goal := _cmdr_goal - pos; to_goal.y = 0.0
	var vel := to_goal.normalized() * commander_move_speed if to_goal.length() > 0.8 else Vector3.ZERO
	if cmdr is CharacterBody3D:
		var body := cmdr as CharacterBody3D; body.velocity = Vector3(vel.x, body.velocity.y, vel.z); body.move_and_slide()
		var ap := body.global_position; ap.x = clampf(ap.x, -CAM_BOUNDS_X + 2.5, CAM_BOUNDS_X - 2.5); ap.z = clampf(ap.z, -CAM_BOUNDS_Z + 2.5, CAM_BOUNDS_Z - 2.5); body.global_position = ap
	else: cmdr.global_position = _clamp_to_arena_bounds(pos + vel * delta)

func _physics_process(delta: float) -> void:
	_prune_enemy_lists()
	_step_allied_commander_autonomous(delta)
	_step_enemy_grays_autonomous(delta)


func _prune_enemy_lists() -> void:
	var next_grays: Array[Node3D] = []
	for e in _enemy_grays:
		if is_instance_valid(e) and e.is_inside_tree() and e.get("alive") == true:
			next_grays.append(e)
	_enemy_grays = next_grays

	var next_golds: Array[Node3D] = []
	for e in _enemy_golds:
		if is_instance_valid(e) and e.is_inside_tree() and e.get("alive") == true:
			next_golds.append(e)
	_enemy_golds = next_golds


func _find_friendly_anchor(from_pos: Vector3) -> Node3D:
	var best: Node3D = null
	var best_d := INF
	for s in soldiers_root.get_children():
		var s_node := s as Node3D
		if s_node == null or not s_node.is_inside_tree() or s.get("alive") != true:
			continue
		var d := from_pos.distance_to(s_node.global_position)
		if d < best_d:
			best_d = d
			best = s_node
	return best


var _gray_cover_slots: Dictionary = {}
var _gray_cover_timers: Dictionary = {}

func _collect_gray_cover_anchors(obj_pos: Vector3) -> Array[Vector3]:
	var anchors: Array[Vector3] = []
	for grp in [&"cover", &"cover_nodes"]:
		for n in get_tree().get_nodes_in_group(grp):
			var node3d := n as Node3D
			if node3d != null and node3d.is_inside_tree():
				var ap := node3d.global_position
				ap.y = 0.0
				anchors.append(_clamp_to_arena_bounds(ap))
	if anchors.size() < 6:
		var offsets := [
			Vector3(-6.0, 0.0, 4.0), Vector3(6.0, 0.0, 4.0),
			Vector3(-10.0, 0.0, 0.0), Vector3(10.0, 0.0, 0.0),
			Vector3(-5.0, 0.0, -5.0), Vector3(5.0, 0.0, -5.0),
			Vector3(0.0, 0.0, 7.0), Vector3(0.0, 0.0, -7.0),
		]
		for off in offsets:
			anchors.append(_clamp_to_arena_bounds(obj_pos + off))
	return anchors

func _pick_cover_for_gray(gray: Node3D, pos: Vector3, obj_pos: Vector3, threat_pos: Vector3, anchors: Array[Vector3], claimed: Dictionary) -> Vector3:
	var best_pos := pos
	var best_score := -999999.0
	var duel_mids := _get_active_duel_midpoints()
	for cand in anchors:
		var slot := _push_outside_duel_zones(_clamp_to_arena_bounds(cand), duel_mids, DUEL_RING_RADIUS + 1.0)
		var key := "%d_%d" % [int(round(slot.x * 0.5)), int(round(slot.z * 0.5))]
		var claim_penalty := 18.0 if claimed.has(key) else 0.0
		var dist_gray := pos.distance_to(slot)
		var dist_obj := slot.distance_to(obj_pos)
		var dist_threat := slot.distance_to(threat_pos)
		# Reward bounding toward objective & staying near cover; penalize open exposure & hops
		var open_penalty := maxf(0.0, 8.0 - dist_threat) * 1.4 if dist_threat < 4.5 else 0.0
		var hop_penalty := absf(dist_gray - 7.5) * 0.45
		var score := -(dist_obj * 1.35) - claim_penalty - open_penalty - hop_penalty
		if score > best_score:
			best_score = score
			best_pos = slot
	var final_key := "%d_%d" % [int(round(best_pos.x * 0.5)), int(round(best_pos.z * 0.5))]
	claimed[final_key] = true
	return best_pos

func _step_enemy_grays_autonomous(delta: float) -> void:
	if _enemy_grays.is_empty():
		return
	var obj_pos := _get_next_contested_objective_pos()
	var anchors := _collect_gray_cover_anchors(obj_pos)
	var claimed: Dictionary = {}
	var r_sq := gray_separation_radius * gray_separation_radius

	for i in range(_enemy_grays.size()):
		var gray := _enemy_grays[i]
		if gray == null or not is_instance_valid(gray) or not gray.is_inside_tree():
			continue
		if gray.get("alive") == false or gray.get("in_gold_duel") == true:
			continue
		var _mo: Variant = gray.get("_manual_order_timer")
		if (_mo is float or _mo is int) and float(_mo) > 0.0:
			continue

		var id := gray.get_instance_id()
		var pos := gray.global_position
		var flat_pos := Vector3(pos.x, 0.0, pos.z)
		var threat_pos := _nearest_enemy_pos(flat_pos)
		var _raw_t = _gray_cover_timers.get(id, 0.0)
		var timer := (float(_raw_t) if (_raw_t is int or _raw_t is float) else 0.0) - delta

		var goal: Vector3 = _gray_cover_slots.get(id, flat_pos)
		if timer <= 0.0 or flat_pos.distance_to(goal) < 1.35 or not _gray_cover_slots.has(id):
			goal = _pick_cover_for_gray(gray, flat_pos, obj_pos, threat_pos, anchors, claimed)
			_gray_cover_slots[id] = goal
			_gray_cover_timers[id] = randf_range(1.6, 3.0)
		else:
			var slot_key := "%d_%d" % [int(round(goal.x * 0.5)), int(round(goal.z * 0.5))]
			claimed[slot_key] = true

		var to_goal := goal - flat_pos
		to_goal.y = 0.0
		var sep := Vector3.ZERO
		for j in range(_enemy_grays.size()):
			if i == j:
				continue
			var other := _enemy_grays[j]
			if other == null or not is_instance_valid(other) or not other.is_inside_tree():
				continue
			var diff := flat_pos - Vector3(other.global_position.x, 0.0, other.global_position.z)
			var d_sq := diff.length_squared()
			if d_sq > 0.0001 and d_sq < r_sq:
				sep += diff.normalized() * (1.0 - sqrt(d_sq) / maxf(0.1, gray_separation_radius))

		var desired := Vector3.ZERO
		if to_goal.length() > 0.85:
			desired = to_goal.normalized() * gray_move_speed + sep * 1.4
		else:
			desired = sep * 0.6

		if gray.has_method(&"set_bound_order"):
			gray.call(&"set_bound_order", goal, "cover")
		elif gray is CharacterBody3D:
			var cb := gray as CharacterBody3D
			cb.velocity = Vector3(desired.x, cb.velocity.y, desired.z)
			cb.move_and_slide()

func _process(delta: float) -> void:
	_bound_timer -= delta
	if _bound_timer <= 0.0:
		_bound_timer = 1.6
		_update_gray_bounding()
	_update_camera(delta)
	_update_duel_ring()
	if _game_over:
		return
	_update_objective_zones(delta)
	_wave_delay -= delta
	if _wave_delay <= 0.0 and _enemies_alive() == 0:
		_spawn_wave()
		_wave_delay = WAVE_DELAY
	_tick_role_waves(delta)
	hud.text = _build_hud()


func _clamp_camera_target() -> void:
	_cam_target.x = clampf(_cam_target.x, -CAM_BOUNDS_X, CAM_BOUNDS_X)
	_cam_target.z = clampf(_cam_target.z, -CAM_BOUNDS_Z, CAM_BOUNDS_Z)


func _enemies_alive() -> int:
	_prune_enemy_lists()
	var n := _enemy_grays.size() + _enemy_golds.size()
	for e in enemies_root.get_children():
		if e == _enemy_grays_root or e == _enemy_golds_root:
			continue
		if e.get("alive") == true:
			n += 1
	return n


func _spawn_wave() -> void:
	_wave += 1
	_ensure_commander_alive()
	_ensure_enemy_tier_roots()

	var gray_total := mini(
		max_gray_per_wave,
		maxi(1, base_gray_per_wave + (_wave - 1) * gray_escalation_per_wave)
	)
	var lane_centers := [-14.0, 0.0, 14.0]
	var cols_per_lane := 4
	for i in range(gray_total):
		var e = enemy_scene_script.new()
		e.name = "EnemyGray_W%d_%d" % [_wave, i + 1]
		e.is_gold = false
		var lane_idx := i % lane_centers.size()
		var slot_in_lane := int(i / lane_centers.size())
		var row := int(slot_in_lane / cols_per_lane)
		var col := slot_in_lane % cols_per_lane
		var lane_offset_x := (float(col) - float(cols_per_lane - 1) * 0.5) * 2.4
		var spread_x := float(lane_centers[lane_idx]) + lane_offset_x
		var z_pos := get_team_spawn_z(BattleRoleConfigScript.Team.ENEMY) - float(row) * 2.4 - randf_range(-0.8, 0.8)
		e.position = _clamp_to_arena_bounds(Vector3(spread_x, 0.0, z_pos))
		e.remove_from_group(&"enemy_golds")
		e.add_to_group(&"enemy_grays")
		_enemy_grays_root.add_child(e)
		_enemy_grays.append(e)
		e.died.connect(_on_enemy_died)

	var bonus_golds := 0
	if gold_escalation_every_n_waves > 0:
		bonus_golds = int((_wave - 1) / gold_escalation_every_n_waves)
	var gold_total := mini(max_gold_per_wave, maxi(1, base_gold_per_wave + bonus_golds))

	for g_idx in range(gold_total):
		var gold = enemy_scene_script.new()
		gold.name = "EnemyGold_W%d_%d" % [_wave, g_idx + 1]
		gold.is_gold = true
		var side := -1.0 if (g_idx % 2 == 0) else 1.0
		var ring_step := float(int(g_idx / 2) + 1)
		var flank_pos := Vector3(side * gold_flank_offset.x * ring_step, 0.0, -12.5 + gold_flank_offset.z * 0.35 * (ring_step - 1.0))
		gold.position = _clamp_to_arena_bounds(flank_pos)
		gold.remove_from_group(&"enemy_grays")
		gold.add_to_group(&"enemy_golds")
		_enemy_golds_root.add_child(gold)
		_enemy_golds.append(gold)
		gold.died.connect(_on_enemy_died)


func _ensure_commander_alive() -> void:
	for s in soldiers_root.get_children():
		if s.get("alive") == true and s.get("role") == 1:
			return
	var cmdr: CharacterBody3D = commander_script.new()
	cmdr.name = "Commander"
	cmdr.position = Vector3(0.0, 0.0, get_team_spawn_z(BattleRoleConfigScript.Team.ALLY) * 0.25)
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
	var keep_y := pos.y
	var out := _clamp_to_arena_bounds(pos)
	for mid in duel_mids:
		var offset := out - mid
		offset.y = 0.0
		var d := offset.length()
		if d < min_radius:
			var dir := Vector3(1.0, 0.0, 0.0) if d < 0.05 else offset.normalized()
			out = _clamp_to_arena_bounds(mid + dir * (min_radius + 0.5))
	out.y = keep_y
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
		if false:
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
	for e in _enemy_grays:
		enemies.append(e)
	for e in _enemy_golds:
		enemies.append(e)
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
		var obj_pos := _get_next_contested_objective_pos()
		var anchors := _collect_gray_cover_anchors(obj_pos)
		var flat_pos := Vector3(g.global_position.x, 0.0, g.global_position.z)
		var threat_pos := _nearest_enemy_pos(flat_pos)
		var ally_claimed: Dictionary = {}
		var cover_slot := _pick_cover_for_gray(g, flat_pos, obj_pos, threat_pos, anchors, ally_claimed)
		if team == _active_bound_team and dist > 5.5:
			var step_dest := _push_outside_duel_zones(flat_pos.lerp(cover_slot, 0.65), duel_mids, DUEL_RING_RADIUS + 1.0)
			step_dest.y = g.global_position.y
			g.call("set_bound_order", step_dest, "bound")
		else:
			var hold_cover := _push_outside_duel_zones(cover_slot, duel_mids, DUEL_RING_RADIUS + 1.0)
			hold_cover.y = g.global_position.y
			g.call("set_bound_order", hold_cover, "cover")


func _on_enemy_died(_e: Node3D) -> void:
	_kills += 1
	_enemy_grays = _enemy_grays.filter(func(n): return n != null and is_instance_valid(n) and n.get("alive") == true)
	_enemy_golds = _enemy_golds.filter(func(n): return n != null and is_instance_valid(n) and n.get("alive") == true)
	if _enemies_alive() == 0 and not _game_over and _all_objectives_allied():
		_game_over = true
		hud.text += "\n\n  [ VICTORY - " + get_role_outcome_label(true) + " ]"
	
	# Ensure duel ring cleanup happens immediately before node is freed
	_update_duel_ring()


func _on_soldier_died(_s: Node3D) -> void:
	if _soldiers_alive() == 0:
		_game_over = true
		hud.text += "\n\n  [ DEFEAT - " + get_role_outcome_label(false) + " ]"
	
	# Ensure duel ring cleanup happens immediately when a soldier dies
	_update_duel_ring()
	
	# Ensure duel ring cleanup happens immediately when a soldier dies
	_update_duel_ring()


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
	return ("Iron Rain - Ground Skirmish (Wave %d)\n" % _wave
		+ "  Kills: %d    Veterans: %d    Soldiers: %d/%d    Hostiles: %d (Grays: %d / Golds: %d)\n" % [
			_kills, _veterans, _soldiers_alive(), _total_soldiers,
			_enemies_alive(), _enemy_grays.size(), _enemy_golds.size()
		]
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
	for e in _enemy_grays:
		if e.has_method("hurt") and e.get("alive") == true:
			var d := centroid.distance_to(e.global_position)
			if d < best_d:
				best_d = d
				target = e
	for e in _enemy_golds:
		if e.has_method("hurt") and e.get("alive") == true:
			var d := centroid.distance_to(e.global_position)
			if d < best_d:
				best_d = d
				target = e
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
		if s.get("role") == 1:
			continue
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
	var best_gold_dist := INF
	var has_gold := false
	for e in _enemy_golds:
		if e != null and is_instance_valid(e) and e.has_method("hurt") and e.get("alive") == true:
			var d := origin.distance_to(e.global_position)
			if d < best_gold_dist: best_gold_dist = d; best_pos = e.global_position; has_gold = true
	if has_gold: return best_pos
	var best_gray_dist := INF
	for e in _enemy_grays:
		if e != null and is_instance_valid(e) and e.has_method("hurt") and e.get("alive") == true:
			var d := origin.distance_to(e.global_position)
			if d < best_gray_dist: best_gray_dist = d; best_pos = e.global_position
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

func get_team_spawn_z(team: int) -> float:
	if battle_roles == null:
		return 24.0 if team == BattleRoleConfigScript.Team.ALLY else -18.0
	return battle_roles.get_spawn_z(team)


func get_team_stance(team: int) -> String:
	if battle_roles == null:
		return "attacker" if team == BattleRoleConfigScript.Team.ALLY else "defender"
	return battle_roles.get_stance_name(team)

func _is_within_defend_radius(pos: Vector3) -> bool:
	if battle_roles == null:
		return true
	var obj: Vector3 = battle_roles.get(&"objective_pos")
	var rad: float = float(battle_roles.get(&"defend_radius"))
	return pos.distance_to(obj) <= rad


func get_team_order_mode(team: int) -> String:
	return "bound" if get_team_stance(team) == "attacker" else "hold"

func get_role_outcome_label(is_victory: bool) -> String:
	var stance := get_team_stance(BattleRoleConfigScript.Team.ALLY)
	if is_victory:
		return "ASSAULT COMPLETE - objective cleared" if stance == "attacker" else "DEFENSE HELD - hostiles repelled"
	return "ASSAULT FAILED - legion wiped" if stance == "attacker" else "DEFENSE BREACHED - line collapsed"

var _attacker_wave_timer := 35.0
var _defender_respawn_cd := 0.0
var _objective_zones: Array[Dictionary] = []
const OBJ_CAPTURE_RADIUS := 6.5
var _objective_index := 0
var _defender_start_count := 0
var _last_stand_active := false

func _get_attacker_team() -> int:
	if battle_roles != null and battle_roles.has_method(&"is_attacker"):
		return BattleRoleConfigScript.Team.ALLY if battle_roles.call(&"is_attacker", BattleRoleConfigScript.Team.ALLY) else BattleRoleConfigScript.Team.ENEMY
	return BattleRoleConfigScript.Team.ALLY

func _get_defender_team() -> int:
	return BattleRoleConfigScript.Team.ENEMY if _get_attacker_team() == BattleRoleConfigScript.Team.ALLY else BattleRoleConfigScript.Team.ALLY

func _get_objective_chain() -> Array[Vector3]:
	var base_obj: Vector3 = battle_roles.get(&"objective_pos") if battle_roles != null else Vector3.ZERO
	var z_def := get_team_spawn_z(_get_defender_team())
	var dir := 1.0 if z_def > base_obj.z else -1.0
	return [base_obj, _clamp_to_arena_bounds(base_obj + Vector3(0.0, 0.0, dir * 10.0)), _clamp_to_arena_bounds(base_obj + Vector3(0.0, 0.0, dir * 20.0))]

func _get_active_objective_pos() -> Vector3:
	var chain := _get_objective_chain()
	return chain[mini(_objective_index, chain.size() - 1)]

func _team_alive_count(team: int) -> int:
	return _soldiers_alive() if team == BattleRoleConfigScript.Team.ALLY else _enemies_alive()

func _order_defenders_to(target: Vector3, mode: String) -> void:
	var def_team := _get_defender_team()
	var pool := soldiers_root.get_children() if def_team == BattleRoleConfigScript.Team.ALLY else (_enemy_grays_root.get_children() + _enemy_golds_root.get_children())
	for unit in pool:
		if unit != null and unit.has_method(&"set_bound_order"):
			unit.call(&"set_bound_order", target, mode)

func _tick_role_waves(delta: float) -> void:
	if _game_over:
		return
	var chain := _get_objective_chain()
	var def_team := _get_defender_team()
	var atk_team := _get_attacker_team()
	var active_obj := _get_active_objective_pos()
	if _defender_start_count <= 0:
		_defender_start_count = maxi(1, _team_alive_count(def_team))
	var def_alive := _team_alive_count(def_team)
	var atk_alive := _team_alive_count(atk_team)
	if not _last_stand_active and atk_alive >= maxi(6, def_alive * 2):
		if _objective_index + 1 < chain.size():
			_objective_index += 1
			active_obj = _get_active_objective_pos()
			_defender_start_count = maxi(1, _team_alive_count(def_team))
			_order_defenders_to(active_obj, "bound")
			return
		else:
			_last_stand_active = true
			_order_defenders_to(active_obj, "hold")
			return
	if _defender_respawn_cd > 0.0:
		_defender_respawn_cd -= delta
	var threshold := float(_defender_start_count) * 0.4
	if float(def_alive) < threshold and _defender_respawn_cd <= 0.0:
		_defender_respawn_cd = 12.0
		_spawn_defender_edge_wave(def_team)
	_attacker_wave_timer -= delta
	if _attacker_wave_timer <= 0.0:
		_attacker_wave_timer = randf_range(15.0, 30.0)
		_spawn_attacker_drop_ship_wave(atk_team)
	if _last_stand_active:
		return

func _spawn_defender_edge_wave(team: int) -> void:
	var obj: Vector3 = _get_active_objective_pos()
	var z_edge := get_team_spawn_z(team)
	var dir_z := 1.0 if z_edge < obj.z else -1.0
	var count := 4
	for i in range(count):
		var x := lerpf(-22.0, 22.0, float(i) / maxf(1.0, float(count - 1)))
		var spawn_pos := _push_outside_duel_zones(_clamp_to_arena_bounds(Vector3(x, 0.0, z_edge + dir_z * 2.0)), _get_active_duel_midpoints(), 6.0)
		if team == BattleRoleConfigScript.Team.ALLY:
			_spawn_friendly_reinforcements()
		else:
			var e = enemy_scene_script.new()
			e.name = "DefenderEdge_%d_%d" % [_wave, i + 1]
			e.is_gold = false
			e.position = spawn_pos
			e.remove_from_group(&"enemy_golds")
			e.add_to_group(&"enemy_grays")
			_enemy_grays_root.add_child(e)
			if e.has_method(&"set_bound_order"):
				e.call(&"set_bound_order", obj, "hold")

func _spawn_attacker_drop_ship_wave(team: int) -> void:
	var obj: Vector3 = _get_active_objective_pos()
	var z_spawn := get_team_spawn_z(team)
	var push_dir := -1.0 if z_spawn > obj.z else 1.0
	var ship_count := randi_range(1, 3)
	for s_idx in range(ship_count):
		var spread_x := (0.0 if ship_count == 1 else lerpf(-16.0, 16.0, float(s_idx) / float(ship_count - 1))) + randf_range(-2.5, 2.5)
		var drop_z := z_spawn + push_dir * randf_range(2.5, 5.5)
		var drop_center := _push_outside_duel_zones(_clamp_to_arena_bounds(Vector3(spread_x, 0.0, drop_z)), _get_active_duel_midpoints(), 6.0)
		var ship := Node3D.new()
		ship.name = "AttackerDropShip_%d_%d" % [_wave, s_idx + 1]
		var hull := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(6.5, 1.6, 9.5)
		hull.mesh = box
		ship.add_child(hull)
		ship.global_position = drop_center + Vector3(0.0, 22.0, 0.0)
		add_child(ship)
		var tween := create_tween()
		tween.tween_property(ship, "global_position:y", drop_center.y + 4.5, 1.35 + float(s_idx) * 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_callback(_deploy_drop_ship.bind(ship, team, drop_center, obj))

func _deploy_drop_ship(ship: Node3D, team: int, drop_center: Vector3, obj: Vector3) -> void:
	if not is_instance_valid(ship):
		return
	var duel_mids := _get_active_duel_midpoints()
	if team == BattleRoleConfigScript.Team.ALLY:
		# Spawn 1 allied Gold + 4 allied Grays at the drop zone
		var gold_pos := _push_outside_duel_zones(_clamp_to_arena_bounds(drop_center + Vector3(0.0, 0.0, -1.2)), duel_mids, 6.0)
		if commander_script != null:
			var ag: CharacterBody3D = commander_script.new()
			ag.name = "AlliedDropGold_%d_%d" % [_wave, randi() % 10000]
			ag.position = gold_pos
			soldiers_root.add_child(ag)
			if ag.has_signal(&"died") and not ag.died.is_connected(_on_soldier_died):
				ag.died.connect(_on_soldier_died)
			if ag.has_signal(&"promoted") and not ag.promoted.is_connected(_on_soldier_promoted):
				ag.promoted.connect(_on_soldier_promoted)
		var gray_template: Node3D = null
		for s in soldiers_root.get_children():
			if s.has_method("get_label") and s.get("role") != 1 and s is Node3D:
				gray_template = s as Node3D
				break
		if gray_template != null:
			for i in range(4):
				var offset := Vector3((float(i) - 1.5) * 2.6, 0.0, randf_range(0.5, 2.5))
				var land_pos := _push_outside_duel_zones(_clamp_to_arena_bounds(drop_center + offset), duel_mids, 6.0)
				var clone := gray_template.duplicate() as Node3D
				if clone == null:
					continue
				clone.name = "AlliedDropGray_%d_%d_%d" % [_wave, i + 1, randi() % 10000]
				clone.position = land_pos
				soldiers_root.add_child(clone)
				_total_soldiers += 1
				if clone.has_signal(&"died") and not clone.died.is_connected(_on_soldier_died):
					clone.died.connect(_on_soldier_died)
				if clone.has_signal(&"promoted") and not clone.promoted.is_connected(_on_soldier_promoted):
					clone.promoted.connect(_on_soldier_promoted)
				if clone.has_method(&"set_bound_order"):
					clone.call(&"set_bound_order", obj, "bound")
	else:
		var gold_pos := _push_outside_duel_zones(_clamp_to_arena_bounds(drop_center + Vector3(0.0, 0.0, -1.2)), duel_mids, 6.0)
		if enemy_scene_script != null:
			var g = enemy_scene_script.new()
			g.name = "DropPodGold_%d_%d" % [_wave, randi() % 10000]
			g.is_gold = true
			g.in_gold_duel = false
			g.duel_opponent = null
			g.position = gold_pos
			g.remove_from_group(&"enemy_grays")
			g.add_to_group(&"enemy_golds")
			if _enemy_golds_root != null:
				_enemy_golds_root.add_child(g)
			else:
				add_child(g)
			if g not in _enemy_golds:
				_enemy_golds.append(g)
			if g.has_signal(&"died") and not g.died.is_connected(_on_enemy_died):
				g.died.connect(_on_enemy_died)
			if g.has_method(&"set_bound_order"):
				g.call(&"set_bound_order", obj, "bound")
		for i in range(4):
			var offset := Vector3((float(i) - 1.5) * 2.6, 0.0, randf_range(0.5, 2.5))
			var land_pos := _push_outside_duel_zones(_clamp_to_arena_bounds(drop_center + offset), duel_mids, 6.0)
			if enemy_scene_script != null:
				var e = enemy_scene_script.new()
				e.name = "DropPodTrooper_%d_%d_%d" % [_wave, i + 1, randi() % 10000]
				e.is_gold = false
				e.in_gold_duel = false
				e.duel_opponent = null
				e.position = land_pos
				e.remove_from_group(&"enemy_golds")
				e.add_to_group(&"enemy_grays")
				if _enemy_grays_root != null:
					_enemy_grays_root.add_child(e)
				else:
					add_child(e)
				if e not in _enemy_grays:
					_enemy_grays.append(e)
				if e.has_signal(&"died") and not e.died.is_connected(_on_enemy_died):
					e.died.connect(_on_enemy_died)
				if e.has_method(&"set_bound_order"):
					e.call(&"set_bound_order", obj, "bound")
	var liftoff := create_tween()
	liftoff.tween_property(ship, "global_position:y", drop_center.y + 36.0, 1.1)
	liftoff.tween_callback(ship.queue_free)

func _build_objective_zones() -> void:
	for z in _objective_zones:
		var root := z.get("root") as Node3D
		if is_instance_valid(root): root.queue_free()
	_objective_zones.clear()
	var chain := _get_objective_chain()
	var labels := ["OBJ A", "OBJ B", "OBJ C"]
	for i in range(chain.size()):
		var pos: Vector3 = chain[i]
		var root := Node3D.new(); root.name = "ObjectiveZone_%s" % labels[i]; root.position = Vector3(pos.x, 0.0, pos.z); add_child(root)
		var ring_mat: StandardMaterial3D = _make_mat(Color(0.85, 0.88, 0.95, 0.72), 0.25, 0.35, Color(0.75, 0.82, 0.95), 1.2)
		var disc_mat: StandardMaterial3D = _make_mat(Color(0.85, 0.88, 0.95, 0.14), 0.2, 0.4, Color(0.6, 0.7, 0.85), 0.5)
		var flag_mat: StandardMaterial3D = _make_mat(Color(0.85, 0.88, 0.95, 0.95), 0.2, 0.3, Color(0.75, 0.82, 0.95), 1.6)
		var ring := MeshInstance3D.new(); var torus := TorusMesh.new(); torus.inner_radius = OBJ_CAPTURE_RADIUS - 0.28; torus.outer_radius = OBJ_CAPTURE_RADIUS + 0.28; ring.mesh = torus; ring.material_override = ring_mat; ring.position = Vector3(0.0, 0.08, 0.0); ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; root.add_child(ring)
		var disc := MeshInstance3D.new(); var cyl := CylinderMesh.new(); cyl.top_radius = OBJ_CAPTURE_RADIUS - 0.2; cyl.bottom_radius = OBJ_CAPTURE_RADIUS - 0.2; cyl.height = 0.05; disc.mesh = cyl; disc.material_override = disc_mat; disc.position = Vector3(0.0, 0.03, 0.0); disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; root.add_child(disc)
		var pole := MeshInstance3D.new(); var pole_mesh := CylinderMesh.new(); pole_mesh.top_radius = 0.12; pole_mesh.bottom_radius = 0.16; pole_mesh.height = 7.5; pole.mesh = pole_mesh; pole.material_override = _make_mat(Color(0.75, 0.78, 0.82), 0.7, 0.35); pole.position = Vector3(0.0, 3.75, 0.0); root.add_child(pole)
		var banner := MeshInstance3D.new(); var banner_mesh := BoxMesh.new(); banner_mesh.size = Vector3(2.4, 1.25, 0.16); banner.mesh = banner_mesh; banner.material_override = flag_mat; banner.position = Vector3(1.25, 6.6, 0.0); root.add_child(banner)
		var tag := Label3D.new(); tag.text = "%s [NEUTRAL]" % labels[i]; tag.position = Vector3(0.0, 8.3, 0.0); tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED; tag.font_size = 48; tag.outline_size = 8; root.add_child(tag)
		_objective_zones.append({"id": labels[i], "pos": Vector3(pos.x, 0.0, pos.z), "root": root, "ring_mat": ring_mat, "disc_mat": disc_mat, "flag_mat": flag_mat, "banner": banner, "tag": tag, "progress": (-1.0 if i == 0 else 0.0), "owner": ("ENEMY" if i == 0 else "NEUTRAL")})
	_update_objective_visuals()

func _update_objective_zones(delta: float) -> void:
	if _objective_zones.is_empty(): return
	var allies := 0; var enemies := 0
	for z in _objective_zones:
		var center: Vector3 = z["pos"]; var ally_n := 0; var enemy_n := 0
		if soldiers_root != null:
			for s in soldiers_root.get_children():
				if s != null and is_instance_valid(s) and s.is_inside_tree() and s.get("alive") == true:
					var sp: Vector3 = s.global_position; sp.y = 0.0
					if sp.distance_to(center) <= OBJ_CAPTURE_RADIUS: ally_n += 1
		for e in _enemy_grays:
			if e != null and is_instance_valid(e) and e.is_inside_tree() and e.get("alive") == true:
				var ep: Vector3 = e.global_position; ep.y = 0.0
				if ep.distance_to(center) <= OBJ_CAPTURE_RADIUS: enemy_n += 1
		for e in _enemy_golds:
			if e != null and is_instance_valid(e) and e.is_inside_tree() and e.get("alive") == true:
				var ep: Vector3 = e.global_position; ep.y = 0.0
				if ep.distance_to(center) <= OBJ_CAPTURE_RADIUS: enemy_n += 2
		var prog := clampf(float(z["progress"]) + (delta * 0.14 * float(mini(4, ally_n - enemy_n)) if ally_n > enemy_n else (-delta * 0.14 * float(mini(4, enemy_n - ally_n)) if enemy_n > ally_n else 0.0)), -1.0, 1.0)
		z["progress"] = prog
		z["owner"] = ("ALLY" if prog >= 0.65 else ("ENEMY" if prog <= -0.65 else "NEUTRAL"))
		if z["owner"] == "ALLY": allies += 1
		elif z["owner"] == "ENEMY": enemies += 1
	_update_objective_visuals()
	if _objective_index < _objective_zones.size() and _objective_zones[_objective_index]["owner"] == "ALLY" and _objective_index + 1 < _objective_zones.size(): _objective_index += 1; _order_defenders_to(_get_active_objective_pos(), "bound")
	if allies == _objective_zones.size() and enemies == 0 and not _game_over: _game_over = true; hud.text += "

  [ OBJECTIVES SECURED - " + get_role_outcome_label(true) + " ]"

func _update_objective_visuals() -> void:
	for i in range(_objective_zones.size()):
		var z: Dictionary = _objective_zones[i]; var owner: String = z["owner"]; var prog := float(z["progress"])
		var col := (Color(0.22, 0.78, 1.0) if owner == "ALLY" else (Color(1.0, 0.24, 0.24) if owner == "ENEMY" else Color(0.92, 0.86, 0.45)))
		var em := (Color(0.15, 0.68, 1.0) if owner == "ALLY" else (Color(1.0, 0.16, 0.16) if owner == "ENEMY" else Color(0.85, 0.72, 0.25)))
		var ring_mat := z["ring_mat"] as StandardMaterial3D; var disc_mat := z["disc_mat"] as StandardMaterial3D; var flag_mat := z["flag_mat"] as StandardMaterial3D; var banner := z["banner"] as MeshInstance3D; var tag := z["tag"] as Label3D
		if ring_mat != null: ring_mat.albedo_color = Color(col.r, col.g, col.b, 0.78); ring_mat.emission = em
		if disc_mat != null: disc_mat.albedo_color = Color(col.r, col.g, col.b, 0.16); disc_mat.emission = em
		if flag_mat != null: flag_mat.albedo_color = Color(col.r, col.g, col.b, 0.96); flag_mat.emission = em
		if banner != null: banner.position.y = lerpf(2.2, 6.8, clampf((prog + 1.0) * 0.5, 0.0, 1.0))
		if tag != null: tag.text = "%s%s [%s %d%%]" % [z["id"], (" *" if i == _objective_index else ""), owner, int(round(absf(prog) * 100.0))]; tag.modulate = col

func _all_objectives_allied() -> bool:
	if _objective_zones.is_empty():
		return true
	for z in _objective_zones:
		if z.get("owner", "NEUTRAL") != "ALLY":
			return false
	return true

func _get_next_contested_objective_pos() -> Vector3:
	for z in _objective_zones:
		if z.get("owner", "NEUTRAL") != "ALLY":
			return z.get("pos", Vector3(0.0, 0.0, 4.0))
	return _get_active_objective_pos()

func _compute_commander_objective_goal(cmdr: Node3D, obj_pos: Vector3) -> Vector3:
	var pos := cmdr.global_position
	pos.y = 0.0
	var target := Vector3(obj_pos.x, 0.0, obj_pos.z)
	var to_obj := target - pos
	if to_obj.length() > 4.5:
		target = pos + to_obj.normalized() * minf(to_obj.length(), 10.0)
	var duel_mids := _get_active_duel_midpoints()
	target = _push_outside_duel_zones(target, duel_mids, DUEL_RING_RADIUS + 1.5)
	target.x = clampf(target.x, -CAM_BOUNDS_X + 4.5, CAM_BOUNDS_X - 4.5)
	target.z = clampf(target.z, -CAM_BOUNDS_Z + 4.5, CAM_BOUNDS_Z - 4.5)
	return target
