extends CharacterBody3D
## Friendly Gold Commander unit.
## Owns 1v1 Peerless Gold duel locking, halo ring visuals, and melee charges.

const ARRIVE_DIST := 0.55
const COMMANDER_CHARGE_RANGE := 5.0
const GOLD_DUEL_LOCK_DIST := 4.5
const GOLD_DUEL_MELEE_DIST := 2.2

@export var role: int = 1  # 1 = Gold Commander (matches battle.gd duel ring check)
@export var max_hp: float = 200.0
@export var base_damage: float = 24.0
@export var base_fire_rate: float = 1.7
@export var base_range: float = 20.0
@export var move_speed: float = 6.5

signal died(soldier: Node3D)
signal promoted(soldier: Node3D)

var hp: float = 200.0
var kills: int = 0
var alive: bool = true
var move_target: Vector3 = Vector3.ZERO
var target: Node3D = null
var rally_target: Node3D = null
var in_gold_duel: bool = false
var duel_opponent: Node3D = null

var _agent: NavigationAgent3D
var _body: MeshInstance3D
var _cone: MeshInstance3D
var _halo: MeshInstance3D
var _fire_timer: float = 0.0
var _moving: bool = false
var _base_color: Color = Color(0.95, 0.76, 0.22)
var _stuck_timer: float = 0.0
var _last_pos: Vector3 = Vector3.ZERO
var _detour_dir: float = 1.0
var _detour_hold_timer: float = 0.0
var _detour_steer: Vector3 = Vector3.ZERO
var _progress_timer: float = 0.0
var _progress_anchor: Vector3 = Vector3.ZERO

func _ready() -> void:
	hp = max_hp
	collision_layer = 2
	collision_mask = 1 | 2
	_build_node()
	_progress_anchor = global_position
	add_to_group("soldier")
	add_to_group("gold_commander")


func _build_node() -> void:
	_body = MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.52
	capsule.height = 1.85
	_body.mesh = capsule
	_body.position = Vector3(0.0, capsule.height * 0.65, 0.0)
	var body_mat := _make_material(_base_color)
	body_mat.metallic = 0.6
	body_mat.roughness = 0.35
	_body.material_override = body_mat
	add_child(_body)

	var col := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = capsule.radius
	shape.height = capsule.height
	col.shape = shape
	col.position = _body.position
	add_child(col)

	_agent = NavigationAgent3D.new()
	_agent.radius = 0.55
	_agent.height = 1.7
	_agent.max_speed = move_speed
	_agent.avoidance_enabled = false
	add_child(_agent)

	_cone = MeshInstance3D.new()
	var cone := PrismMesh.new()
	cone.size = Vector3(0.28, 0.28, 1.05)
	_cone.mesh = cone
	_cone.position = Vector3(0.0, _body.position.y + 0.35, 0.0)
	_cone.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_cone.material_override = _make_material(Color(1.0, 0.92, 0.5))
	_cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_cone)

	_halo = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.85
	torus.outer_radius = 1.05
	_halo.mesh = torus
	_halo.position = Vector3(0.0, 0.08, 0.0)
	var halo_mat := _make_material(Color(1.0, 0.8, 0.2))
	halo_mat.emission_enabled = true
	halo_mat.emission = Color(1.0, 0.75, 0.15)
	halo_mat.emission_energy_multiplier = 1.2
	_halo.material_override = halo_mat
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_halo)


func _make_material(col: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.75
	return mat


func _physics_process(delta: float) -> void:
	if not alive:
		return
	_fire_timer -= delta

	if in_gold_duel:
		if not is_instance_valid(duel_opponent) or not duel_opponent.is_inside_tree() or duel_opponent.get("alive") != true:
			_clear_gold_duel()

	if not in_gold_duel:
		for e in get_tree().get_nodes_in_group("enemy"):
			if e and e.is_inside_tree() and e.get("alive") == true and not e.is_queued_for_deletion():
				if e.get("is_gold") == true and e.get("in_gold_duel") != true:
					if global_position.distance_to(e.global_position) <= GOLD_DUEL_LOCK_DIST and _has_line_of_sight(e):
						in_gold_duel = true
						duel_opponent = e
						e.in_gold_duel = true
						e.duel_opponent = self
						target = e
						break

	if in_gold_duel and is_instance_valid(duel_opponent):
		target = duel_opponent
		var to_opp := duel_opponent.global_position - global_position
		to_opp.y = 0.0
		var dist := to_opp.length()
		var has_los := _has_line_of_sight(duel_opponent)
		if dist <= GOLD_DUEL_MELEE_DIST and has_los:
			_reset_detour_state()
			_moving = false
			velocity = Vector3.ZERO
		else:
			if _detour_hold_timer > 0.0:
				_detour_hold_timer -= delta
				velocity = _detour_steer * move_speed
				move_and_slide()
				global_position.y = 0.0
				_look_at(global_position + _detour_steer)
			else:
				if has_los:
					_reset_detour_state()
				else:
					_update_progress_detour(delta, duel_opponent)
				if _detour_hold_timer <= 0.0:
					set_move_target(duel_opponent.global_position)
					_move()
		_look_at(duel_opponent.global_position)
		if dist <= 3.2 and has_los:
			_try_fire()
		return

	if is_instance_valid(rally_target) and rally_target.is_inside_tree() and rally_target.get("alive") == true:
		target = rally_target
	elif is_instance_valid(target) and (not target.is_inside_tree() or target.get("alive") != true):
		target = null

	if not is_instance_valid(target) or not _has_line_of_sight(target):
		var acquired := _acquire_enemy()
		if acquired:
			target = acquired

	if is_instance_valid(target) and _detour_hold_timer <= 0.0 and not _moving:
		var dist := global_position.distance_to(target.global_position)
		if dist > COMMANDER_CHARGE_RANGE:
			var to_enemy := target.global_position - global_position
			to_enemy.y = 0.0
			if to_enemy.length() > 0.05:
				to_enemy = to_enemy.normalized()
				var dest := target.global_position - to_enemy * COMMANDER_CHARGE_RANGE
				dest.y = 0.0
				set_move_target(dest)

	if _detour_hold_timer > 0.0:
		_detour_hold_timer -= delta
		velocity = _detour_steer * move_speed
		move_and_slide()
		global_position.y = 0.0
		_look_at(global_position + _detour_steer)
	elif _moving:
		_move()
		if is_instance_valid(target):
			if _has_line_of_sight(target):
				_reset_detour_state()
			else:
				_update_progress_detour(delta, target)
	else:
		_reset_detour_state()
		velocity = Vector3.ZERO

	if is_instance_valid(target) and alive and target.get("in_gold_duel") != true:
		_try_fire()


func _reset_detour_state() -> void:
	_detour_hold_timer = 0.0
	_stuck_timer = 0.0
	_progress_timer = 0.0
	_progress_anchor = global_position
	_last_pos = global_position


func _clear_gold_duel() -> void:
	in_gold_duel = false
	duel_opponent = null
	# Clear any retreat/backpedal velocity
	velocity = Vector3.ZERO
	_reset_detour_state()


func _update_progress_detour(delta: float, goal_node: Node3D) -> void:
	if not is_instance_valid(goal_node):
		return
	_progress_timer += delta
	if _progress_timer >= 0.5:
		var moved := global_position.distance_to(_progress_anchor)
		_progress_anchor = global_position
		_progress_timer = 0.0
		if moved < 0.75:
			var to_goal := goal_node.global_position - global_position
			to_goal.y = 0.0
			if to_goal.length() > 0.05:
				_detour_steer = _compute_gold_detour(to_goal.normalized())
				_detour_hold_timer = 0.6
				_moving = false


func clear_gold_duel() -> void:
	var opp := duel_opponent
	in_gold_duel = false
	duel_opponent = null
	if is_instance_valid(opp) and opp.get("duel_opponent") == self:
		opp.in_gold_duel = false
		opp.duel_opponent = null


func _move() -> void:
	if global_position.distance_to(move_target) <= ARRIVE_DIST:
		_moving = false
		velocity = Vector3.ZERO
		return

	var dest := move_target
	if _agent and _agent.is_inside_tree() and not _agent.is_navigation_finished():
		var next := _agent.get_next_path_position()
		if next != Vector3.INF:
			dest = next

	var dir := dest - global_position
	dir.y = 0.0
	if dir.length() < 0.05:
		velocity = Vector3.ZERO
		return
	dir = dir.normalized()

	velocity = dir * move_speed
	move_and_slide()
	global_position.y = 0.0
	rotation_degrees.y = rad_to_deg(atan2(dir.x, dir.z))


func _try_fire() -> void:
	if _fire_timer > 0.0:
		return
	if not in_gold_duel and global_position.distance_to(target.global_position) > base_range:
		return
	if not in_gold_duel and not _has_line_of_sight(target):
		return
	_fire_timer = 1.0 / base_fire_rate
	if target.has_method("hurt"):
		target.hurt(base_damage, self)
		_spawn_tracer(target.global_position + Vector3(0, 1.2, 0))
	_look_at(target.global_position)


func _acquire_enemy() -> Node3D:
	var best_gold: Node3D = null
	var best_gold_d := INF
	var best_visible: Node3D = null
	var best_visible_d := INF
	var fallback: Node3D = null
	var fallback_d := INF

	for node in get_tree().get_nodes_in_group("enemy"):
		if node and node.is_inside_tree() and node.get("alive") == true and not node.is_queued_for_deletion():
			if node.get("in_gold_duel") == true:
				continue
			var d := global_position.distance_to(node.global_position)
			if node.get("is_gold") == true and d < best_gold_d:
				best_gold_d = d
				best_gold = node
			if _has_line_of_sight(node) and d < best_visible_d:
				best_visible_d = d
				best_visible = node
			elif d < fallback_d:
				fallback_d = d
				fallback = node

	if best_gold:
		return best_gold
	return best_visible if best_visible else fallback


func _look_at(p: Vector3) -> void:
	var dir := p - (global_position + Vector3(0.0, 1.2, 0.0))
	rotation_degrees.y = rad_to_deg(atan2(dir.x, dir.z))


func _spawn_tracer(to: Vector3) -> void:
	var from := global_position + Vector3(0.0, 1.2, 0.0)
	var line := MeshInstance3D.new()
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	mesh.surface_set_color(Color(1.0, 0.85, 0.4))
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


func hurt(amount: float, from: Node3D) -> void:
	if not alive:
		return
	hp -= amount
	_flash()
	if hp <= 0.0:
		die(from)


func _exit_tree() -> void:
	_clear_gold_duel()


func _flash() -> void:
	if _body:
		var t := get_tree().create_tween()
		var c := _base_color.lerp(Color.WHITE, 0.6)
		t.tween_property(_body.get_material_override(), "albedo_color", c, 0.03)
		t.tween_property(_body.get_material_override(), "albedo_color", _base_color, 0.12)


func die(from: Node3D) -> void:
	if not alive:
		return
	alive = false
	hp = 0.0
	_clear_gold_duel()
	if from is Node3D and from.is_inside_tree() and from.has_method("_record_kill"):
		from._record_kill()
	died.emit(self)
	queue_free()


func _record_kill() -> void:
	kills += 1


func set_move_target(p: Vector3) -> void:
	move_target = p
	_moving = true
	if _agent and _agent.is_inside_tree():
		_agent.target_position = p


func get_label() -> String:
	return "Gold"


func _has_line_of_sight(target_node: Node3D) -> bool:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3(0.0, 1.1, 0.0)
	var to := target_node.global_position + Vector3(0.0, 1.1, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1) # Layer 1 = cover walls
	return space.intersect_ray(query).is_empty()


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
