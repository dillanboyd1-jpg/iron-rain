extends RefCounted

# Calculates the distance between two 3D vectors
static func distance(a: Vector3, b: Vector3, ignore_y: bool = true) -> float:
	if ignore_y:
		return a.move_toward(b, 1.0).distance_to(b.move_toward(a, 1.0))
	else:
		return a.distance_to(b)

# Returns the normalized direction from 'from' to 'to', or Vector3.ZERO if the distance is too small
static func safe_direction(from: Vector3, to: Vector3, ignore_y: bool = true) -> Vector3:
	var direction = to - from
	if ignore_y:
		direction.y = 0.0
	
	var length_squared = direction.length_squared()
	if length_squared < 0.01:
		return Vector3.ZERO
	
	return direction.normalized()

# Gets navigation direction for a unit, with fallback if no valid path
static func get_nav_direction(unit: Node3D, agent: NavigationAgent3D, fallback_target: Vector3, ignore_y: bool = true) -> Vector3:
	if not agent.is_path_valid():
		return safe_direction(unit.position, fallback_target, ignore_y)
	
	var next_path_position = agent.get_next_path_position()
	if ignore_y:
		next_path_position.y = unit.position.y
	
	return safe_direction(unit.position, next_path_position, ignore_y)

# Determines if a unit should arrive at its target position
static func should_arrive(current_pos: Vector3, target_pos: Vector3, arrive_dist: float, ignore_y: bool = true) -> bool:
	if ignore_y:
		var current = Vector3(current_pos.x, 0.0, current_pos.z)
		var target = Vector3(target_pos.x, 0.0, target_pos.z)
		return current.distance_to(target) <= arrive_dist
	else:
		return current_pos.distance_to(target_pos) <= arrive_dist