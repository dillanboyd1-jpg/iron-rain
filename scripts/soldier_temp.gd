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
var MovementModule = preload("res://scripts/modules/movement_module.gd")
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
