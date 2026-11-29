extends Node3D

## Drifting clouds.
##
## The clouds modelled in Blender (`templates`) are hidden and only used as
## shapes. Every visible cloud is a random copy of one of them (random height,
## size and speed). A random number is scattered along the path at the start,
## then a new one appears at `spawn_z` every few seconds and is removed once it
## passes `despawn_z`. Movement is along world Z, which is screen left/right
## for the game camera.

@export var templates: Array[MeshInstance3D] = []
## One range used for both: how many clouds are in the sky at start, and how
## many seconds pass between new clouds.
@export var random_min := 5.0
@export var random_max := 10.0
@export var speed := 0.3                  ## units per second; negative = other way
@export var speed_variation := 0.25       ## each cloud gets speed * (1 ± this)
@export var spawn_z := -8.0               ## off-screen on one side
@export var despawn_z := 16.0             ## off-screen on the other side
@export var height_min := 3.2
@export var height_max := 4.8
@export var depth_jitter := 1.0           ## random offset along X (towards/away from camera)
@export var scale_min := 0.8              ## relative to the template's scale
@export var scale_max := 1.2

var _clouds: Array[Node3D] = []
var _speeds: Array[float] = []
var _template_meshes: Array[Mesh] = []
var _template_scales: Array[Vector3] = []
var _template_x := 0.0
var _spawn_timer := 0.0


func _ready() -> void:
	for t in templates:
		if t == null:
			continue
		_template_meshes.append(t.mesh)
		_template_scales.append(t.scale)
		_template_x += t.global_position.x
		t.visible = false  # templates only; every visible cloud is spawned
	if _template_meshes.is_empty():
		return
	_template_x /= _template_meshes.size()

	# A few clouds already somewhere along the path at the start.
	for i in randi_range(int(random_min), int(random_max)):
		_spawn_cloud(randf_range(spawn_z, despawn_z))
	_spawn_timer = randf_range(random_min, random_max)


func _process(delta: float) -> void:
	# Move, and drop clouds that have passed the end point.
	for i in range(_clouds.size() - 1, -1, -1):
		var cloud := _clouds[i]
		cloud.global_position.z += _speeds[i] * delta
		var past_end := cloud.global_position.z > despawn_z if speed >= 0.0 \
				else cloud.global_position.z < despawn_z
		if past_end:
			cloud.queue_free()
			_clouds.remove_at(i)
			_speeds.remove_at(i)

	if _template_meshes.is_empty():
		return
	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		_spawn_timer = randf_range(random_min, random_max)
		_spawn_cloud(spawn_z)


func _spawn_cloud(z: float) -> void:
	var i := randi() % _template_meshes.size()
	var cloud := MeshInstance3D.new()
	cloud.mesh = _template_meshes[i]
	cloud.scale = _template_scales[i] * randf_range(scale_min, scale_max)
	add_child(cloud)
	cloud.global_position = Vector3(
		_template_x + randf_range(-depth_jitter, depth_jitter),
		randf_range(height_min, height_max),
		z
	)
	_add_cloud(cloud)


func _add_cloud(cloud: Node3D) -> void:
	_clouds.append(cloud)
	_speeds.append(speed * randf_range(1.0 - speed_variation, 1.0 + speed_variation))
