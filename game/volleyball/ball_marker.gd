extends MeshInstance3D
## Landing marker: a circle on the ground straight below the ball (ball_marker.gdshader).
## It replaces the ball's real shadow (volleyball_scene.gd turns that off), because the sun
## shadow falls at an angle and doesn't show where the ball will come down.
## The lower the ball, the smaller and darker the marker.

## The ball to follow (volleyball_scene.gd sets it).
var target: Node3D

@export var ground_y := 0.03          ## just above the court surface (top at y ≈ 0.015)
@export var ball_radius := 0.25       ## ball height = this means it's on the ground
@export var high_y := 5.0             ## at and above this height the marker stops changing
@export var size_low := 0.55          ## marker diameter with the ball on the ground
@export var size_high := 1.1          ## ... and with the ball at high_y
@export var opacity_low := 1.0
@export var opacity_high := 0.65      ## never fully fades: it's there to read the landing spot

var _material := ShaderMaterial.new()


func _init() -> void:
	# In _init, not _ready: style_switcher.gd styles meshes as soon as they enter the tree.
	add_to_group(&"no_style")  # no outline / toon shading on the marker


func _ready() -> void:
	var plane := PlaneMesh.new()  # flat on the ground, facing up
	plane.size = Vector2.ONE
	mesh = plane
	_material.shader = preload("res://ball_marker.gdshader")
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _process(_delta: float) -> void:
	if target == null:
		return
	visible = target.is_visible_in_tree()
	var ball_pos := target.global_position
	global_position = Vector3(ball_pos.x, ground_y, ball_pos.z)

	var t := clampf(inverse_lerp(ball_radius, high_y, ball_pos.y), 0.0, 1.0)
	var size := lerpf(size_low, size_high, t)
	scale = Vector3(size, 1.0, size)
	_material.set_shader_parameter("opacity", lerpf(opacity_low, opacity_high, t))
