extends RefCounted

# Checks if there is a clear line of sight between unit and target
static func has_line_of_sight(unit: Node3D, target: Node3D, height_offset: float = 1.1, mask: int = 1) -> bool:
	if not unit or not unit.is_inside_tree():
		return false
	if not target or not target.is_inside_tree():
		return false
	
	var unit_position = unit.position + Vector3(0, height_offset, 0)
	var target_position = target.position + Vector3(0, height_offset, 0)
	
	var space_state = unit.get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(unit_position, target_position)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.collision_mask = mask
	
	var result = space_state.intersect_ray(query)
	return result.is_empty()

# Acquires the best enemy from a list of candidates based on certain criteria
static func acquire_best_enemy(unit: Node3D, candidates: Array, skip_gold_duels: bool = true) -> Node3D:
	if not unit or not unit.is_inside_tree():
		return null
	
	if candidates.is_empty():
		return null
	
	var best_candidate = null
	var best_score = -1.0
	
	for candidate in candidates:
		if not candidate or not candidate.is_inside_tree():
			continue
		
		if skip_gold_duels and candidate.has_method("is_gold_duel"):
			if candidate.is_gold_duel():
				continue
		
		# Simple scoring system - could be expanded based on game requirements
		var distance = unit.position.distance_to(candidate.position)
		var score = 1.0 / (distance + 0.1)  # Avoid division by zero, inverse distance
		
		if score > best_score:
			best_score = score
			best_candidate = candidate
	
	return best_candidate

# Gets the midpoint of active duels within a certain radius
static func get_active_duel_midpoint_within(unit: Node3D, soldiers: Array, radius: float) -> Vector3:
	if not unit or not unit.is_inside_tree():
		return Vector3.ZERO
	
	if soldiers.is_empty():
		return Vector3.ZERO
	
	var valid_duels = []
	var unit_position = unit.position
	
	for soldier in soldiers:
		if not soldier or not soldier.is_inside_tree():
			continue
		
		if soldier.has_method("is_active_duel") and soldier.is_active_duel():
			if unit_position.distance_to(soldier.position) <= radius:
				valid_duels.append(soldier)
	
	if valid_duels.is_empty():
		return Vector3.ZERO
	
	var midpoint = Vector3.ZERO
	for duel in valid_duels:
		midpoint += duel.position
	
	midpoint /= valid_duels.size()
	return midpoint

# Gets the count of alive entities in an array, filtered by team if specified
static func get_alive_count(entities: Array, team_filter: int = -1) -> int:
	if entities.is_empty():
		return 0
	
	var count = 0
	
	for entity in entities:
		if not entity or not entity.is_inside_tree():
			continue
		
		# Check if entity has alive property
		if entity.has_method("is_alive"):
			if entity.is_alive():
				if team_filter == -1 or entity.team == team_filter:
					count += 1
		elif entity.has_property("alive"):
			if entity.alive == true:
				if team_filter == -1 or entity.team == team_filter:
					count += 1
		else:
			# If no alive property exists, count it as alive (assuming it's valid)
			count += 1
	
	return count