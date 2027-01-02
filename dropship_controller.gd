extends Node

# Dropship spawner/controller
# This script handles spawning of dropships with configurable payloads
# and spawn offsets to prevent unit overlap

# Configuration for different ship types and their payloads
var ship_types = {
	"standard": {
		"name": "Standard Dropship",
		"payload": [
			{"type": "gold", "count": 3},
			{"type": "gray", "count": 2}
		],
		"spawn_offset": Vector3(0, 0, 0)
	},
	"heavy": {
		"name": "Heavy Dropship",
		"payload": [
			{"type": "gold", "count": 5},
			{"type": "gray", "count": 3}
		],
		"spawn_offset": Vector3(2, 0, 2)
	},
	"light": {
		"name": "Light Dropship",
		"payload": [
			{"type": "gold", "count": 2},
			{"type": "gray", "count": 1}
		],
		"spawn_offset": Vector3(-1, 0, -1)
	}
}

# Spawn points for dropships
var spawn_points = []

# Reference to the ground battle scene
var ground_battle_scene = preload("res://ground_battle.tscn")

func _ready():
	# Initialize spawn points from the scene or configuration
	initialize_spawn_points()
	
	# Start spawning process (this would be called by a timer)
	# spawn_ship("standard")

func initialize_spawn_points():
	# This function should initialize spawn point positions
	# For now, we'll set up some basic points
	spawn_points = [
		Vector3(0, 0, 0),
		Vector3(10, 0, 0),
		Vector3(0, 0, 10),
		Vector3(10, 0, 10)
	]

func spawn_ship(ship_type_name):
	# Get the ship configuration
	var ship_config = ship_types[ship_type_name]
	if not ship_config:
		print("Unknown ship type: " + ship_type_name)
		return
	
	# Get a random spawn point
	var spawn_point = get_random_spawn_point()
	
	# Apply the ship-specific spawn offset to the base position
	var adjusted_spawn_point = spawn_point + ship_config.spawn_offset
	
	# Create the dropship instance
	var dropship_instance = create_dropship(adjusted_spawn_point, ship_config)
	
	# Spawn units in the payload with offsets
	spawn_payload(dropship_instance, ship_config.payload, adjusted_spawn_point)

func create_dropship(position, config):
	# Create the dropship node at the specified position
	var dropship = Node.new()
	dropship.name = "Dropship_" + config.name
	dropship.position = position
	
	# Add to scene tree (in real implementation, this would be a proper scene)
	add_child(dropship)
	
	return dropship

func spawn_payload(dropship, payload, base_position):
	# Spawn each unit in the payload with proper offsets
	var offset_index = 0
	var max_offset = 3.0  # Maximum offset distance to prevent overlap
	
	for unit_entry in payload:
		var unit_type = unit_entry.type
		var count = unit_entry.count
		
		for i in range(count):
			# Calculate spawn position with offset
			var offset = calculate_spawn_offset(offset_index, max_offset)
			var spawn_position = base_position + offset
			
			# Spawn the unit based on type
			if unit_type == "gold":
				spawn_gold_unit(spawn_position)
			elif unit_type == "gray":
				spawn_gray_unit(spawn_position)
			
			offset_index += 1

func calculate_spawn_offset(index, max_distance):
	# Calculate small XZ spawn offsets to prevent units from overlapping
	var offset = Vector3(0, 0, 0)
	
	# Create a pattern of offsets in XZ plane
	var angle = index * 0.5  # Angle for spiral pattern
	var radius = (index % 4) * 0.5  # Radius to spread out
	
	offset.x = sin(angle) * radius
	offset.z = cos(angle) * radius
	
	# Ensure offset is within maximum distance
	if offset.length() > max_distance:
		offset = offset.normalized() * max_distance
	
	return offset

func spawn_gold_unit(position):
	# Spawn a gold unit at the given position
	var gold_unit = preload("res://gold_commander.tscn").instantiate()
	gold_unit.position = position
	get_tree().current_scene.add_child(gold_unit)
	print("Spawned Gold unit at: " + str(position))

func spawn_gray_unit(position):
	# Spawn a gray unit at the given position
	var gray_unit = preload("res://soldier.tscn").instantiate()
	gray_unit.position = position
	get_tree().current_scene.add_child(gray_unit)
	print("Spawned Gray unit at: " + str(position))

func get_random_spawn_point():
	# Return a random spawn point from our configured points
	if spawn_points.size() > 0:
		return spawn_points[randi() % spawn_points.size()]
	else:
		return Vector3(0, 0, 0)

# Function to update ship types (can be called to change payloads)
func update_ship_type(ship_type_name, new_payload):
	# Update the payload for a specific ship type
	if ship_types.has(ship_type_name):
		ship_types[ship_type_name].payload = new_payload
		print("Updated ship type: " + ship_type_name)
	else:
		print("Unknown ship type: " + ship_type_name)

# Function to add a new ship type
func add_ship_type(ship_type_name, payload, spawn_offset = Vector3(0, 0, 0)):
	ship_types[ship_type_name] = {
		"name": ship_type_name,
		"payload": payload,
		"spawn_offset": spawn_offset
	}
	print("Added new ship type: " + ship_type_name)