extends RigidBody3D
## Inheritable 3D capsule bullet.
##
## Fire it toward a target with `fire_at()`, or set `direction` + `speed` and
## call `activate()`. It has linear + angular velocity, a short lifetime, and a
## one-shot damage hitbox. Subclass to customize visuals, damage, or behaviour.
##
## Usage:
##     var b = preload("res://bullet_3d.gd").new()
##     get_parent().add_child(b)
##     b.global_position = muzzle_pos
##     b.fire_at(target_pos)
##
## Or set it as the script on a scene and call `fire_at()` at runtime.

@export var speed: float = 40.0
@export var damage: int = 10
@export var lifetime: float = 3.0
@export var spin: float = 12.0
@export var radius: float = 0.12
@export var length: float = 0.5
@export var albedo_color: Color = Color(1.0, 0.75, 0.2, 1.0)

var _vel := Vector3.ZERO
var _active := false


func _ready() -> void:
	# A RigidBody3D needs a CollisionShape3D to register with the physics server.
	var cs := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = length
	cs.shape = shape
	add_child(cs)

	var mi := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = radius
	capsule.height = length
	mi.mesh = capsule
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo_color
	mat.emission_enabled = true
	mat.emission = albedo_color
	mat.emission_energy_multiplier = 1.5
	mi.material_override = mat
	add_child(mi)

	# Glowing additive-blend trail behind the bullet (white tip -> orange tail).
	contact_monitor = true
	max_contacts_reported = 1
	body_entered.connect(_on_body_entered)
	var tracer := preload("res://bullet_tracer.gd").new()
	add_child(tracer)


## Set the travel direction (unit-ized) and speed, then start moving.
func activate(dir: Vector3, spd: float = speed) -> void:
	_vel = dir.normalized() * spd
	linear_velocity = _vel
	angular_velocity = _vel.cross(Vector3.UP) * spin
	_active = true
	if is_inside_tree():
		get_tree().create_timer(lifetime).timeout.connect(queue_free)


## Convenience: aim from the current position toward `target`.
func fire_at(target: Vector3, spd: float = speed) -> void:
	var dir := (target - global_position)
	if dir.length_squared() < 0.00001:
		dir = -global_transform.basis.z
	activate(dir, spd)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not _active:
		return
	state.linear_velocity = _vel


## One-shot damage on contact; free on the first hit.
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