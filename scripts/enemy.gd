extends CharacterBody3D
## Red enemy shooter with wall line-of-sight checks, stray-shot friendly fire,
## and Peerless Gold melee terror reactions!

signal died(enemy: Node3D)

const GOLD_FEAR_RADIUS := 5.5
const GOLD_DUEL_EXCLUSION := 7.0
const GOLD_DUEL_LOCK_DIST := 4.5
const GOLD_DUEL_MELEE_DIST := 2.2

var max_hp: float = 45.0
var hp: float = 45.0
var alive: bool = true
var damage: float = 6.0
var range: float = 22.0
var fire_rate: float = 0.8   # shots per second
var move_speed: float = 3.5

var _body: MeshInstance3D
var _cone: MeshInstance3D
var _base_color: Color = Color(0.85, 0.22, 0.18)
var _fire_timer: float = 0.0
var _terrified: bool = false
@export var is_gold: bool = false
var in_gold_duel: bool = false
var duel_opponent: Node3D = null
var _cleave_timer: float = 0.0
var _halo: MeshInstance3D
var _agent: NavigationAgent3D
var _stuck_timer: float = 0.0
var _last_pos: Vector3 = Vector3.ZERO
var _detour_dir: float = 1.0
var _detour_hold_timer: float = 0.0
var _detour_steer: Vector3 = Vector3.ZERO
var _progress_timer: float = 0.0
var _progress_anchor: Vector3 = Vector3.ZERO

func _ready() -> void:
	if is_gold:
		max_hp = 160.0
		move_speed = 6.5
		_base_color = Color(0.85, 0.28, 0.18)  # crimson-gold
	hp = max_hp
	collision_layer = 2
	collision_mask = 1 | 2

	if is_gold:
		_agent = NavigationAgent3D.new()
		_agent.radius = 0.65
		_agent.height = 1.9
		_agent.max_speed = move_speed
		_agent.avoidance_enabled = false
		add_child(_agent)

	var scale := 1.35 if is_gold else 1.0
	var radius := 0.45 * scale
	var height := 1.5 * scale

	_body = MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = radius
	capsule.height = height
	_body.mesh = capsule
	_body.position = Vector3(0.0, height * 0.65, 0.0)
	var body_mat := _mat(_base_color)
	if is_gold:
		body_mat.metallic = 0.7
		body_mat.roughness = 0.3
	_body.material_override = body_mat
	add_child(_body)

	var col := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = height
	col.shape = shape
	col.position = _body.position
	add_child(col)

	_cone = MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(0.25, 1.0, 0.25) * scale
	_cone.mesh = prism
	_cone.position = Vector3(0.0, height * 0.9, 0.0)
	_cone.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_cone.material_override = _mat(Color(0.95, 0.35, 0.3))
	_cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_cone)

	# Enemy Gold Commander: glowing crimson command ring (mirrors the player's gold ring)
	if is_gold:
		_halo = MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = 0.85 * scale
		torus.outer_radius = 1.05 * scale
		_halo.mesh = torus
		_halo.position = Vector3(0.0, 0.08, 0.0)
		var halo_mat := _mat(Color(1.0, 0.25, 0.15))
		halo_mat.emission_enabled = true
		halo_mat.emission = Color(1.0, 0.2, 0.1)
		halo_mat.emission_energy_multiplier = 1.4
		_halo.material_override = halo_mat
		_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_halo)

	add_to_group("enemy")


func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.8
	return m


func _physics_process(delta: float) -> void:
	if not alive:
		return
	_fire_timer -= delta

	# Enemy Gold Commander: duel lock + navmesh charge + LOS-gated cleave
	if is_gold:
		_cleave_timer -= delta
		if in_gold_duel:
			if not is_instance_valid(duel_opponent) or not duel_opponent.is_inside_tree() or not duel_opponent.get("alive"):
				clear_gold_duel()

		if not in_gold_duel:
			for s in get_tree().get_nodes_in_group("soldier"):
				if s and s.is_inside_tree() and s.alive and not s.is_queued_for_deletion():
					if s.get("role") == 1 and s.get("in_gold_duel") != true:
						if global_position.distance_to(s.global_position) <= GOLD_DUEL_LOCK_DIST and _has_line_of_sight(s):
							in_gold_duel = true
							duel_opponent = s
							s.in_gold_duel = true
							s.duel_opponent = self
							break

		var target: Node3D = null
		if in_gold_duel and is_instance_valid(duel_opponent):
			target = duel_opponent
		else:
			var commander_dist := INF
			var fallback_soldier: Node3D = null
			var fallback_dist := INF
			for s in get_tree().get_nodes_in_group("soldier"):
				if s and s.is_inside_tree() and s.alive and not s.is_queued_for_deletion():
					var d := global_position.distance_to(s.global_position)
					if s.get("role") == 1:
						if d < commander_dist:
							commander_dist = d
							target = s
					elif d < fallback_dist:
						fallback_dist = d
						fallback_soldier = s
			if target == null:
				target = fallback_soldier

		if target:
			var to_target: Vector3 = target.global_position - global_position
			to_target.y = 0.0
			var dist: float = to_target.length()
			var has_los: bool = _has_line_of_sight(target)
			if in_gold_duel and dist <= GOLD_DUEL_MELEE_DIST and has_los:
				velocity = Vector3(0.0, velocity.y, 0.0)
			elif dist > 0.05:
				var move_dest: Vector3 = target.global_position
				if _agent and _agent.is_inside_tree():
					_agent.target_position = target.global_position
					if not _agent.is_navigation_finished():
						var next_pt: Vector3 = _agent.get_next_path_position()
						if next_pt != Vector3.INF:
							move_dest = next_pt
				var dir: Vector3 = move_dest - global_position
				dir.y = 0.0
				var _vy: float = velocity.y
				velocity = dir.normalized() * move_speed if dir.length() > 0.05 else Vector3.ZERO
				velocity.y = _vy
			else:
				velocity = Vector3(0.0, velocity.y, 0.0)

			if in_gold_duel and dist <= GOLD_DUEL_MELEE_DIST and has_los:
				_detour_hold_timer = 0.0
				_progress_timer = 0.0
				_progress_anchor = global_position
				velocity = Vector3(0.0, velocity.y, 0.0)
			elif has_los:
				_detour_hold_timer = 0.0
				_progress_timer = 0.0
				_progress_anchor = global_position
			else:
				# Direct aggressive charge toward target (no runaway sideways detour)
				_detour_hold_timer = 0.0
				if dist > 0.05:
					var charge_dir: Vector3 = to_target.normalized()
					var _vy_c: float = velocity.y
					velocity = charge_dir * move_speed
					velocity.y = _vy_c
			if to_target.length() > 0.001:
				rotation_degrees.y = rad_to_deg(atan2(to_target.x, to_target.z))
		else:
			var to_center: Vector3 = Vector3(-global_position.x, 0.0, -global_position.z)
			if to_center.length() > 2.0:
				var _vy_0: float = velocity.y
				velocity = to_center.normalized() * move_speed
				velocity.y = _vy_0
			else:
				velocity = Vector3(0.0, velocity.y, 0.0)

		_apply_gravity(delta)
		move_and_slide()
		if is_gold:
			_clamp_gold_to_arena()
		_try_cleave()
		return

	# Glory Code exclusion zone for regular red shooters: step back and hold fire
	var duel_midpoint := _get_active_duel_midpoint_within(GOLD_DUEL_EXCLUSION)
	if duel_midpoint != Vector3.INF:
		var away := global_position - duel_midpoint
		away.y = 0.0
		if away.length() < 0.05:
			away = Vector3(1.0, 0.0, 0.0)
		else:
			away = away.normalized()
		var _vy: float = velocity.y
		velocity = away * move_speed
		velocity.y = _vy
		_apply_gravity(delta)
		move_and_slide()
		if is_gold:
			_clamp_gold_to_arena()
		rotation_degrees.y = rad_to_deg(atan2(away.x, away.z))
		return

	# 1. Check for nearby Gold Commander (Peerless Terror)
	var nearest_gold: Node3D = null
	var gold_dist := INF
	for s in get_tree().get_nodes_in_group("soldier"):
		if s and s.is_inside_tree() and s.alive and s.get("role") == 1: # 1 = COMMANDER
			var gd := global_position.distance_to(s.global_position)
			if gd < gold_dist:
				gold_dist = gd
				nearest_gold = s

	_terrified = nearest_gold != null and gold_dist <= GOLD_FEAR_RADIUS
	if _body:
		var mat := _body.get_material_override()
		mat.albedo_color = Color(0.55, 0.2, 0.75) if _terrified else _base_color

	# Backpedal away from the Gold when terrified!
	if _terrified and nearest_gold:
		var flee_dir := (global_position - nearest_gold.global_position)
		flee_dir.y = 0.0
		if flee_dir.length() > 0.05:
			var _vy: float = velocity.y
			velocity = flee_dir.normalized() * move_speed
			velocity.y = _vy
			_apply_gravity(delta)
			move_and_slide()
			if is_gold:
				_clamp_gold_to_arena()
	else:
		velocity = Vector3(0.0, velocity.y, 0.0)
	var prey: Node3D = null
	var best_d := INF
	for s in get_tree().get_nodes_in_group("soldier"):
		if s and s.is_inside_tree() and s.alive and not s.is_queued_for_deletion():
			if s.get("in_gold_duel") == true:
				continue
			var d := global_position.distance_to(s.global_position)
			if d <= range and _has_line_of_sight(s) and d < best_d:
				best_d = d
				prey = s

	if prey:
		rotation_degrees.y = rad_to_deg(atan2((prey.global_position - global_position).x,
			(prey.global_position - global_position).z))
		var effective_rate := fire_rate * (0.5 if _terrified else 1.0)
		if _fire_timer <= 0.0:
			_fire_timer = 1.0 / effective_rate
			_fire_shot(prey)


func clear_gold_duel() -> void:
	var opp := duel_opponent
	in_gold_duel = false
	duel_opponent = null
	if is_instance_valid(opp) and opp.get("duel_opponent") == self:
		opp.in_gold_duel = false
		opp.duel_opponent = null


func _get_active_duel_midpoint_within(radius: float) -> Vector3:
	for e in get_tree().get_nodes_in_group("enemy"):
		if e and e.is_inside_tree() and e.alive and e.get("is_gold") == true and e.get("in_gold_duel") == true:
			# Check if the enemy node itself is valid before accessing its properties
			if not is_instance_valid(e):
				continue
			var opp: Node3D = e.get("duel_opponent")
			if opp == null or not is_instance_valid(opp) or opp.is_queued_for_deletion() or not opp.is_inside_tree():
				continue
			# Guard the duel_opponent before casting or using it
			var mid: Vector3 = (e.global_position + opp.global_position) * 0.5
			mid.y = 0.0
			if global_position.distance_to(mid) <= radius:
				return mid
	return Vector3.INF


func _has_line_of_sight(target_node: Node3D) -> bool:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3(0.0, 1.1, 0.0)
	var to := target_node.global_position + Vector3(0.0, 1.1, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1) # Layer 1 = cover walls
	return space.intersect_ray(query).is_empty()


func _fire_shot(prey: Node3D) -> void:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3(0.0, 1.1, 0.0)
	var aim_pos := prey.global_position + Vector3(0.0, 1.1, 0.0)

	if _terrified:
		aim_pos += Vector3(randf_range(-2.2, 2.2), 0.0, randf_range(-2.2, 2.2))

	var dir := (aim_pos - from).normalized()
	var end_pos := from + dir * range
	var query := PhysicsRayQueryParameters3D.create(from, end_pos, 1 | 2)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)

	if not hit.is_empty():
		var collider: Object = hit.collider
		_tracer(hit.position)
		if collider and collider.has_method("hurt"):
			var hit_dmg := damage * (0.4 if _terrified else 1.0)
			collider.hurt(hit_dmg, self)
	else:
		_tracer(end_pos)


func _tracer(to: Vector3) -> void:
	var from := global_position + Vector3(0.0, 1.2, 0.0)
	var line := MeshInstance3D.new()
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	mesh.surface_set_color(Color(0.9, 0.25, 0.2))
	mesh.surface_add_vertex(from)
	mesh.surface_add_vertex(to)
	mesh.surface_end()
	line.mesh = mesh
	line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var host := get_tree().current_scene
	if host == null:
		host = get_tree().root
	host.add_child(line)
	var t := get_tree().create_tween()
	t.tween_property(line, "transparency", 1.0, 0.12)
	t.tween_callback(line.queue_free)


func _try_cleave() -> void:
	if _cleave_timer > 0.0:
		return
	var victim: Node3D = null
	var vd := INF
	for s in get_tree().get_nodes_in_group("soldier"):
		if s and s.is_inside_tree() and s.alive:
			if in_gold_duel and s != duel_opponent:
				continue
			var d := global_position.distance_to(s.global_position)
			if d <= 2.6 and d < vd and _has_line_of_sight(s):
				vd = d
				victim = s
	if victim:
		_cleave_timer = 0.9
		_cleave_tracer(victim)
		if victim.has_method("hurt"):
			victim.hurt(28.0, self)


func _cleave_tracer(victim: Node3D) -> void:
	var from := global_position + Vector3(0.0, 1.2, 0.0)
	var to := victim.global_position + Vector3(0.0, 1.2, 0.0)
	var line := MeshInstance3D.new()
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	mesh.surface_set_color(Color(1.0, 0.3, 0.15))
	mesh.surface_add_vertex(from)
	mesh.surface_add_vertex(to)
	mesh.surface_end()
	line.mesh = mesh
	line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var host := get_tree().current_scene
	if host == null:
		host = get_tree().root
	host.add_child(line)
	var t := get_tree().create_tween()
	t.tween_property(line, "transparency", 1.0, 0.15)
	t.tween_callback(line.queue_free)


func hurt(amount: float, from: Node3D) -> void:
	if not alive:
		return
	hp -= amount
	if _body:
		var c := _base_color.lerp(Color.WHITE, 0.6)
		var t := get_tree().create_tween()
		t.tween_property(_body.get_material_override(), "albedo_color", c, 0.03)
		t.tween_property(_body.get_material_override(), "albedo_color", _base_color, 0.12)
	if hp <= 0.0:
		die(from)


func die(from: Node3D) -> void:
	if not alive:
		return
	alive = false
	clear_gold_duel()
	if from is Node3D and from.is_inside_tree() and from.has_method("_record_kill"):
		from._record_kill()
	died.emit(self)
	queue_free()

func _compute_gold_detour(fwd: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var origin := global_position + Vector3(0.0, 0.9, 0.0)
	var right := Vector3(-fwd.z, 0.0, fwd.x)

	var left_dir := (fwd * 0.45 - right * 0.9).normalized()
	var right_dir := (fwd * 0.45 + right * 0.9).normalized()

	var hit_left := not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + left_dir * 4.2, 1)).is_empty()
	var hit_right := not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + right_dir * 4.2, 1)).is_empty()

	if hit_left and not hit_right:
		_detour_dir = 1.0
	elif hit_right and not hit_left:
		_detour_dir = -1.0

	return (fwd * 0.4 + right * _detour_dir * 0.92).normalized()

# === IRON_RAIN_ENEMY_ROOF_PURSUIT_V1 ===
# Vertical position clamps removed so pursued targets on slabs/roofs remain reachable.

# === IRON_RAIN_PRESERVE_VY_3D_V1 ===
func _apply_gravity(delta: float) -> void:
	if is_on_floor():
		if velocity.y < 0.0:
			velocity.y = 0.0
		return
	var g: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	velocity.y = maxf(velocity.y - g * delta, -35.0)

# === IRON_RAIN_GOLD_BOUNDS_HARD_V2 ===
func _clamp_gold_to_arena() -> void:
	var max_xz: float = 36.0
	var pos: Vector3 = global_position
	var hit_edge: bool = false
	if absf(pos.x) > max_xz:
		pos.x = clampf(pos.x, -max_xz, max_xz)
		hit_edge = true
	if absf(pos.z) > max_xz:
		pos.z = clampf(pos.z, -max_xz, max_xz)
		hit_edge = true
	if pos.y < -4.0:
		pos.y = 0.5
		hit_edge = true
	if hit_edge:
		var inward: Vector3 = Vector3(-pos.x, 0.0, -pos.z)
		if inward.length_squared() > 0.001:
			inward = inward.normalized()
		else:
			inward = Vector3(0.0, 0.0, -1.0)
		global_position = pos + inward * 1.25
		velocity = inward * (move_speed * 0.65)
		_detour_steer = inward
		_detour_hold_timer = 0.85
		_progress_timer = 0.0
		_progress_anchor = global_position
