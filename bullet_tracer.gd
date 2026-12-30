extends Node3D
## IronRain -- 3D bullet tracer (a glowing trail segment behind a bullet).
##
## Attach this as a CHILD of any bullet node (bullet_3d.gd / prism_bullet.gd).
## Because that bullet family never rotates (it always travels along +Z), the
## trail is a fixed local segment and is built ONCE in _ready -- no per-frame
## work. As a child it follows the bullet automatically and is freed with it.
##
## Godot 4.8 API (verified via runtime probe in this build):
##   ImmediateMesh uses the surface_* family (NOT begin/add_vertex/end):
##     surface_begin(primitive, material)   -- material is REQUIRED (2 args)
##     surface_set_color(color)
##     surface_add_vertex(Vector3)
##     surface_end()
##
## Note: Godot 3D lines are 1px wide (no true line width in the standard
## renderer). The "glow" comes from an unshaded, additive-blended material.

## Length of the trail segment, in world units (extends behind the bullet).
@export var tracer_length: float = 1.0

## Trail color (the emissive/bright tint of the line at the TAIL, i.e. the
## far end behind the bullet).
@export var tracer_color: Color = Color(1.0, 0.55, 0.15, 1.0)

## Color of the line at the TIP (right at the bullet). White/hot by default so
## the trail reads as a white -> orange gradient along its length.
@export var tip_color: Color = Color(1.0, 0.95, 0.85, 1.0)

## Extra brightness multiplier applied on top of tracer_color (keep >= 0).
## 1.0 = normal, 2.0 = twice as bright (beyond white is clamped by the engine).
@export_range(0.0, 4.0) var brightness: float = 1.0

## If true, the line ignores depth testing (draws through obstacles). Leave
## false for a realistic tracer that is occluded by walls.
@export var no_depth_test: bool = false

var _line: MeshInstance3D = null
var _mat: StandardMaterial3D = null


func _ready() -> void:
	_mat = _make_material()
	_line = MeshInstance3D.new()
	_line.mesh = _build_line()
	_line.material_override = _mat
	add_child(_line)


## Unshaded, additive-blended line material: bright flat color, no lighting.
func _make_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(1.0, 1.0, 1.0)  # per-vertex colors drive the gradient
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.no_depth_test = no_depth_test
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## Build the trail as a single LINES surface (origin -> behind the bullet).
func _build_line() -> ImmediateMesh:
	var im := ImmediateMesh.new()
	# surface_begin(primitive, material) -- material is required in this build.
	im.surface_begin(Mesh.PRIMITIVE_LINES, _mat)
	# Gradient along the trail: white/hot at the tip (z=0) -> orange behind.
	im.surface_set_color(tip_color * brightness)
	im.surface_add_vertex(Vector3(0.0, 0.0, 0.0))
	im.surface_set_color(tracer_color * brightness)
	im.surface_add_vertex(Vector3(0.0, 0.0, -tracer_length))
	im.surface_end()
	return im