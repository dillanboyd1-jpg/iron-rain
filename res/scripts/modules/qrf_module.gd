extends RefCounted

# Determines if QRF (Quick Response Force) should be triggered based on ally survival ratio
static func should_trigger_qrf(alive_allies: int, baseline_allies: int, threshold: float = 0.5) -> bool:
	if baseline_allies <= 0:
		return false
	
	var survival_ratio = float(alive_allies) / float(baseline_allies)
	return survival_ratio <= threshold

# Generates spawn offsets for units in a grid/circle pattern to prevent overlap
static func get_spawn_offsets(count: int, spacing: float = 1.5) -> Array[Vector3]:
	if count <= 0:
		return []
	
	if count == 1:
		return [Vector3.ZERO]
	
	var offsets = []
	
	# For small counts, use a circular pattern
	if count <= 4:
		# Circle pattern
		for i in range(count):
			var angle = (i * 2 * PI) / count
			var x = cos(angle) * spacing
			var z = sin(angle) * spacing
			offsets.append(Vector3(x, 0, z))
	else:
		# Grid pattern for larger counts
		var cols = ceil(sqrt(count))
		var rows = ceil(float(count) / float(cols))
		
		# Center the grid
		var start_x = -(cols - 1) * spacing * 0.5
		var start_z = -(rows - 1) * spacing * 0.5
		
		var index = 0
		for row in range(rows):
			for col in range(cols):
				if index >= count:
					break
				
				var x = start_x + col * spacing
				var z = start_z + row * spacing
				offsets.append(Vector3(x, 0, z))
				index += 1
	
	return offsets