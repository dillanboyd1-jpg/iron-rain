extends RigidBody3D
## Inheritable 3D prism (elongated hexagonal crystal) bullet.
##
## Sibling of bullet_3d.gd: identical movement API (`fire_at()` / `activate()`),
## linear + angular velocity, one-shot damage hitbox, and a short lifetime â€” but
## rendered as a faceted prism instead of a capsule.
##
## Usage:
##     var b = preload("res://prism_bullet.gd").new()
##     get_parent().add_child(b)
##     b.global_position = muzzle_pos
##     b.fire_at(target_pos)

@export var speed: float = 40.0
@export var damage: int = 10
@export var lifetime: float = 3.0
@export var spin: float = 12.0
@export var radius: float = 0.14
@export var length: float = 0.6
@export var albedo_color: Color = Color(0.55, 0.85, 1.0, 1.0)

var _vel := Vector3.ZERO
var _active := false


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = length
	cs.shape = shape
	add_child(cs)

	var mi := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(radius * 2.0, length, radius * 2.0)
	mi.mesh = prism
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo_color
	mat.metallic = 0.6
	mat.roughness = 0.25
	mat.emission_enabled = true
	mat.emission = albedo_color
	mat.emission_energy_multiplier = 2.0
	mi.material_override = mat
	add_child(mi)

	# Glowing additive-blend trail behind the bullet (white tip -> orange tail).
	contact_monitor = true
	max_contacts_reported = 1
	body_entered.connect(_on_body_entered)
	var tracer := preload("res://bullet_tracer.gd").new()
	add_child(tracer)


func activate(dir: Vector3, spd: float = speed) -> void:
	_vel = dir.normalized() * spd
	linear_velocity = _vel
	angular_velocity = _vel.cross(Vector3.UP) * spin
	_active = true
	if is_inside_tree():
		get_tree().create_timer(lifetime).timeout.connect(queue_free)


func fire_at(target: Vector3, spd: float = speed) -> void:
	var dir := (target - global_position)
	if dir.length_squared() < 0.00001:
		dir = -global_transform.basis.z
	activate(dir, spd)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not _active:
		return
	state.linear_velocity = _vel


func _on_body_entered(body: Node3D) -> void:
	if body == self or body is RigidBody3D:
		return
	if body.has_method("hurt"):
		body.hurt(float(damage), null)
	elif body.has_method("take_damage"):
		body.take_damage(damage)
	queue_free()


func _on_area_entered(area: Area3D) -> void:
	if area.has_method("take_damage"):
		area.take_damage(damage)
	queue_free()