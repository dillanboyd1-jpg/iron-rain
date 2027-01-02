extends CharacterBody3D
## Gray Legionnaire infantry unit.
## Handles cover-hugging, line-of-sight checks, suppression dashes,
## veterancy promotions, and Glory Code duel exclusion backpedaling.

const ARRIVE_DIST := 0.55
const VETERAN_KILLS := 3
const VET_DAMAGE := 1.5
const VET_FIRE_RATE := 1.4
const VET_RANGE := 1.15
const GOLD_DUEL_EXCLUSION := 7.0

@export var role: int = 0  # 0 = Gray Legionnaire
@export var max_hp: float = 60.0
@export var base_damage: float = 8.0
@export var base_fire_rate: float = 1.6
@export var base_range: float = 20.0
@export var move_speed: float = 6.5

signal died(soldier: Node3D)
signal promoted(soldier: Node3D)

var hp: float = 60.0
var kills: int = 0
var is_veteran: bool = false
var alive: bool = true
var move_target: Vector3 = Vector3.ZERO
var target: Node3D = null
var rally_target: Node3D = null
var in_gold_duel: bool = false  # Always false for Grays; kept for battle.gd compatibility

var _agent: NavigationAgent3D
var _body: MeshInstance3D
var _cone: MeshInstance3D
var _fire_timer: float = 0.0
var _under_fire_timer: float = 0.0
var _moving: bool = false
var _base_color: Color = Color(0.42, 0.45, 0.50)
var _bound_mode: String = "hold"
var _manual_order_timer: float = 0.0
var _manual_move_active: bool = false  # New flag to track manual move state

# Preload modules
var CombatModule = preload("res://scripts/modules/combat_module.gd")

func _ready() -> void:
	kills = 0
	is_veteran = false
	hp = max_hp
	collision_layer = 2
	collision_mask = 1 | 2
	_build_node()
	add_to_group("soldier")


func _build_node() -> void:
	_body = MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.42
	capsule.height = 1.45
	_body.mesh = capsule
	_body.position = Vector3(0.0, capsule.height * 0.65, 0.0)
	_body.material_override = _make_material(_base_color)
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
	cone.size = Vector3(0.22, 0.22, 0.9)
	_cone.mesh = cone
	_cone.position = Vector3(0.0, _body.position.y + 0.35, 0.0)
	_cone.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_cone.material_override = _make_material(Color(0.85, 0.88, 0.92))
	_cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_cone)


func _make_material(col: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.75
	return mat


func _stop_horizontal_velocity() -> void:
	velocity.x = 0.0
	velocity.z = 0.0


func clear_manual_order() -> void:
	_manual_move_active = false
	_manual_order_timer = 0.0
	rally_target = null
	_stop_horizontal_velocity()


func _physics_process(delta: float) -> void:
	if not alive:
		return
	_manual_order_timer = maxf(0.0, _manual_order_timer - delta)
	_fire_timer -= delta
	_under_fire_timer = maxf(0.0, _under_fire_timer - delta)

	# Glory Code: step back and hold fire inside an active Gold duel zone
	var duel_midpoint: Vector3 = CombatModule.get_active_duel_midpoint_within(self, get_tree().get_nodes_in_group("soldier"), GOLD_DUEL_EXCLUSION)
	if duel_midpoint != Vector3.ZERO:
		var away: Vector3 = global_position - duel_midpoint
		away.y = 0.0
		# Safe normalization to prevent zero vector issues
		if away.length_squared() < 0.01:
			away = Vector3(1.0, 0.0, 0.0)
		else:
			away = away.normalized()
		velocity = away * move_speed
		move_and_slide()
		# y preserved for multi-floor stairs & roofs
		rotation_degrees.y = rad_to_deg(atan2(away.x, away.z))
		return

	if is_instance_valid(rally_target) and rally_target.is_inside_tree() and rally_target.get("alive") == true:
		target = rally_target
	elif is_instance_valid(target) and (not target.is_inside_tree() or target.get("alive") != true):
		target = null

	if not is_instance_valid(rally_target) and (not is_instance_valid(target) or not CombatModule.has_line_of_sight(self, target)):
		var visible_enemy := _acquire_enemy()
		if visible_enemy:
			target = visible_enemy

	# Defilade auto-cover when exposed
	if not _moving and is_instance_valid(target) and CombatModule.has_line_of_sight(self, target) and not _manual_move_active and _manual_order_timer <= 0.0:
		var auto_cover := _find_nearest_personal_cover(target.global_position)
		if auto_cover != Vector3.INF and global_position.distance_to(auto_cover) > 0.9:
			set_move_target(auto_cover)

	# Proactive pre-combat cover
	if not _moving and (not is_instance_valid(target) or global_position.distance_to(target.global_position) > base_range) and not _manual_move_active and _manual_order_timer <= 0.0:
		var threat := _find_nearest_visible_threat(35.0)
		if threat:
			var proactive_cover := _find_nearest_personal_cover(threat.global_position)
			if proactive_cover != Vector3.INF and global_position.distance_to(proactive_cover) > 0.9:
				set_move_target(proactive_cover)

	# Auto-advance when out of range or blocked
	if not _moving and not is_instance_valid(rally_target) and is_instance_valid(target) and target.get("alive") == true and not _manual_move_active and _manual_order_timer <= 0.0:
		var dist_to_target := global_position.distance_to(target.global_position)
		if dist_to_target > base_range or not CombatModule.has_line_of_sight(self, target):
			var cover := _find_nearest_personal_cover(target.global_position)
			if cover != Vector3.INF and cover.distance_to(target.global_position) < dist_to_target and global_position.distance_to(cover) >= 1.5:
				set_move_target(cover)
			else:
				var dir := target.global_position - global_position
				dir.y = 0.0
				# Safe normalization to prevent zero vector issues
				if dir.length_squared() < 0.01:
					velocity = Vector3.ZERO
					return
				else:
					dir = dir.normalized()
				var stop_dist := minf(dist_to_target, base_range)
				var step := maxf(0.0, minf(1.5, stop_dist - 0.5))
				if step > 0.0:
					var advance := global_position + dir * step
					advance.y = 0.0
					set_move_target(advance)

	if _moving:
		_move()
	else:
		_stop_horizontal_velocity()

	if is_instance_valid(target) and alive and target.get("in_gold_duel") != true:
		_try_fire()


func _get_active_duel_midpoint_within(radius: float) -> Vector3:
	for s in get_tree().get_nodes_in_group("soldier"):
		if s and s.is_inside_tree() and s.get("alive") == true and s.get("role") == 1 and s.get("in_gold_duel") == true:
			var opp := s.get("duel_opponent") as Node3D
			if is_instance_valid(opp) and opp.is_inside_tree():
				var mid: Vector3 = (s.global_position + opp.global_position) * 0.5
				mid.y = 0.0
				if global_position.distance_to(mid) <= radius:
					return mid
	return Vector3.INF


func _find_nearest_personal_cover(threat_pos: Vector3) -> Vector3:
	var best_slot := Vector3.INF
	var best_dist := 14.0
	var covers := get_tree().get_nodes_in_group("cover")
	if covers.is_empty():
		for node in get_tree().current_scene.find_children("*", "StaticBody3D", true, false):
			if "ground" not in node.name.to_lower() and "floor" not in node.name.to_lower():
				covers.append(node)

	var space := get_world_3d().direct_space_state
	for c: Node3D in covers:
		var away := c.global_position - threat_pos
		away.y = 0.0
		# Safe normalization to prevent zero vector issues
		if away.length_squared() < 0.01:
			continue
		else:
			away = away.normalized()
		var side := Vector3(-away.z, 0.0, away.x)
		var personal_offset := (float(get_index() % 3) - 1.0) * 1.15
		for offset: float in [1.4, 1.8, 2.2]:
			var candidate := c.global_position + away * offset + side * personal_offset
			candidate.y = 0.0
			var from := candidate + Vector3(0.0, 1.1, 0.0)
			var to := threat_pos + Vector3(0.0, 1.1, 0.0)
			# Optimized raycast - check if we have a valid space state before casting
			if space == null:
				continue
			var query := PhysicsRayQueryParameters3D.create(from, to, 1)
			var result := space.intersect_ray(query)
			# Skip if there's no intersection (we found a clear spot)
			if not result.is_empty():
				continue
			var d := global_position.distance_to(candidate)
			if d < best_dist:
				best_dist = d
				best_slot = candidate
	return best_slot


func _find_nearest_visible_threat(max_dist: float) -> Node3D:
	var nearest: Node3D = null
	var best_d := INF
	for e in get_tree().get_nodes_in_group("enemy"):
		if e and e.is_inside_tree() and e.get("alive") == true and not e.is_queued_for_deletion():
			var d := global_position.distance_to(e.global_position)
			if d <= max_dist and d < best_d and _has_line_of_sight(e):
				best_d = d
				nearest = e
	return nearest


func _move() -> void:
	# Check arrival using horizontal XZ distance instead of 3D distance
	var pos_xz := Vector2(global_position.x, global_position.z)
	var target_xz := Vector2(move_target.x, move_target.z)
	if pos_xz.distance_to(target_xz) <= ARRIVE_DIST:
		_moving = false
		_manual_move_active = false  # Clear manual move flag on arrival
		_stop_horizontal_velocity()
		return

	var dest := move_target
	if _agent and _agent.is_inside_tree() and not _agent.is_navigation_finished():
		var next := _agent.get_next_path_position()
		if next != Vector3.INF:
			dest = next

	var dir := dest - global_position
	dir.y = 0.0
	# Safe normalization to prevent zero vector issues
	if dir.length_squared() < 0.01:
		_moving = false
		_manual_move_active = false  # Clear manual move flag on zero direction
		_stop_horizontal_velocity()
		return
	else:
		dir = dir.normalized()

	var current_speed := move_speed * (1.25 if _under_fire_timer > 0.0 else 1.0)
	velocity = dir * current_speed
	move_and_slide()
	# y preserved for multi-floor stairs & roofs
	rotation_degrees.y = rad_to_deg(atan2(dir.x, dir.z))


func _has_line_of_sight(enemy: Node3D) -> bool:
	if enemy == null or not enemy.is_inside_tree():
		return false
	
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
		
	var from := global_position + Vector3(0.0, 1.1, 0.0)
	var to := enemy.global_position + Vector3(0.0, 1.1, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	return space.intersect_ray(query).is_empty()


func _try_fire() -> void:
	if _fire_timer > 0.0:
		return
	var range_now := base_range * (VET_RANGE if is_veteran else 1.0)
	if global_position.distance_to(target.global_position) > range_now:
		return
	if not _has_line_of_sight(target):
		return
	_fire_timer = 1.0 / (base_fire_rate * (VET_FIRE_RATE if is_veteran else 1.0))
	var dmg := base_damage * (VET_DAMAGE if is_veteran else 1.0)
	if target.has_method("hurt"):
		target.hurt(dmg, self)
		_spawn_tracer(target.global_position + Vector3(0, 1.2, 0))
	_look_at(target.global_position)


func _acquire_enemy() -> Node3D:
	var best_visible: Node3D = null
	var best_visible_d := INF
	var fallback: Node3D = null
	var fallback_d := INF
	for node in get_tree().get_nodes_in_group("enemy"):
		if node and node.is_inside_tree() and node.get("alive") == true and not node.is_queued_for_deletion():
			if node.get("in_gold_duel") == true:
				continue
			var d := global_position.distance_to(node.global_position)
			if _has_line_of_sight(node) and d < best_visible_d:
				best_visible_d = d
				best_visible = node
			elif d < fallback_d:
				fallback_d = d
				fallback = node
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
	_under_fire_timer = 2.0
	_flash()
	if hp <= 0.0:
		die(from)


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
	if from is Node3D and from.is_inside_tree() and from.has_method("_record_kill"):
		from._record_kill()
	died.emit(self)
	queue_free()


func _record_kill() -> void:
	kills += 1
	if not is_veteran and kills >= VETERAN_KILLS:
		_apply_upgrade()
		promoted.emit(self)


func _apply_upgrade() -> void:
	is_veteran = true
	if _body:
		var mat := _body.get_material_override()
		if mat != null:
			mat = mat.duplicate() as StandardMaterial3D
			_body.material_override = mat
			mat.albedo_color = Color(0.28, 0.32, 0.38)
			mat.rim_enabled = true
			mat.rim = 0.8
	if _cone:
		var visor_mat := _make_material(Color(0.2, 0.9, 1.0))
		visor_mat.emission_enabled = true
		visor_mat.emission = Color(0.2, 0.85, 1.0)
		visor_mat.emission_energy_multiplier = 1.4
		_cone.material_override = visor_mat


func set_move_target(p: Vector3) -> void:
	move_target = p
	_moving = true
	if _agent and _agent.is_inside_tree():
		_agent.target_position = p


func get_label() -> String:
	return "Veteran" if is_veteran else "Legionnaire"

func set_bound_order(dest: Vector3, mode: String = "cover") -> void:
	# Guard against manual move orders
	if _manual_move_active:
		return
	if _manual_order_timer > 0.0 or in_gold_duel:
		return
	_bound_mode = mode
	if mode == "bound" and dest != Vector3.INF:
		set_move_target(dest)


func issue_manual_move(dest: Vector3, lock_seconds: float = 2.5) -> void:
	_manual_order_timer = lock_seconds
	_manual_move_active = true  # Set manual move flag
	_bound_mode = "hold"
	set_move_target(dest)

# === IRON_RAIN_SOLDIER_ROOF_RALLY_V1 ===
func issue_rally_order(dest: Vector3, new_target: Node3D, lock_seconds: float = 3.0) -> void:
	_manual_order_timer = lock_seconds
	_manual_move_active = true  # Set manual move flag
	_bound_mode = "hold"
	rally_target = new_target
	target = new_target
	set_move_target(dest)
