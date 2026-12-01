extends Node
## Spawns a random fan model on every spawn marker (Marker3D named "fan_spawn*")
## that is a sibling of this node. Purely decorative, client-side only.
## After a point (on_point_scored), the crowd may do a Mexican wave along the stands.

const FAN_MODELS: Array[PackedScene] = [
	preload("res://character5.glb"),
	preload("res://character7.glb"),
	preload("res://character8.glb"),
	preload("res://character9.glb"),
	preload("res://character10.glb"),
]
const FAN_SCRIPT := preload("res://fan.gd")

## Markers sit at the fan's feet; the models' origin is in their middle (models are 1 unit tall).
const MODEL_HALF_HEIGHT := 0.5

@export var spawn_prefix := "fan_spawn"
## Turn applied to every fan so it faces the pitch (positive = to the left, seen from above).
@export var facing_yaw_degrees := 90.0
## Each fan gets an extra random turn within +/- this many degrees, so they don't all face the pitch exactly.
@export var facing_jitter_degrees := 30.0
## Chance (0..1) that a seat stays empty, rolled separately for every spawn point.
@export_range(0.0, 1.0) var empty_seat_chance := 0.15

@export_group("Mexican wave")
## Chance (0..1) that a scored point starts a wave.
@export_range(0.0, 1.0) var wave_chance := 0.3
## How fast the wave travels along the stands, in units per second.
@export var wave_speed := 5.0
## Extra random delay per fan (seconds), so the wave front isn't perfectly straight.
@export var wave_jitter := 0.08

var _fans: Array[Node3D] = []


func _ready() -> void:
	# Siblings may not be fully set up yet while the scene is still entering the tree.
	_spawn_fans.call_deferred()


func _spawn_fans() -> void:
	for node in get_parent().get_children():
		if node is Marker3D and node.name.begins_with(spawn_prefix):
			if randf() < empty_seat_chance:
				continue
			var model: Node3D = FAN_MODELS.pick_random().instantiate()
			_hide_debug_parts(model)
			# The fan node animates the model (blink, jump, arms); the model is its child.
			var fan: Node3D = FAN_SCRIPT.new()
			fan.add_child(model)
			fan.position = Vector3(0, MODEL_HALF_HEIGHT, 0)
			var jitter := randf_range(-facing_jitter_degrees, facing_jitter_degrees)
			fan.rotation.y = deg_to_rad(facing_yaw_degrees + jitter)
			# Child of the marker: it inherits the marker's position and rotation,
			# so rotate a marker in the editor to change which way its fan faces.
			# Added last, so fan.gd's _ready() already sees the model and its start position.
			node.add_child(fan)
			_fans.append(fan)


## Called by volleyball_scene.gd whenever a player scores.
func on_point_scored() -> void:
	if _fans.is_empty() or randf() >= wave_chance:
		return
	# The stands run along Godot Z (the length of the court). The wave sweeps along Z,
	# from one end or the other at random; fans in the same column (any row) go together.
	var from_low_z := randf() < 0.5
	var min_z := INF
	var max_z := -INF
	for fan in _fans:
		min_z = minf(min_z, fan.global_position.z)
		max_z = maxf(max_z, fan.global_position.z)
	for fan in _fans:
		var z := fan.global_position.z
		var distance := (z - min_z) if from_low_z else (max_z - z)
		fan.start_wave_jump(distance / wave_speed + randf_range(0.0, wave_jitter))


func _hide_debug_parts(fan: Node) -> void:
	# Fan models have helper parts (e.g. a "debug" capsule) whose names start with "debug".
	# find_children searches recursively; "debug*" is a wildcard pattern.
	for debug_part in fan.find_children("debug*", "Node3D", true, false):
		debug_part.visible = false
