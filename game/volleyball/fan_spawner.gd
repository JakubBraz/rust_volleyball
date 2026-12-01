extends Node
## Spawns a random fan model on every spawn marker (Marker3D named "fan_spawn*")
## that is a sibling of this node. Purely decorative, client-side only.
## After a point (on_point_scored), the crowd may do a Mexican wave along the stands.

## Models come from the shared pool in characters.gd (same as the players).
const Characters = preload("res://characters.gd")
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
## How many times the wave crosses the stands; each pass goes the opposite way.
@export var wave_passes := 2
## Pause at each end before the wave comes back (seconds). With ~0.8 s the fans at the
## ends land from their first jump before the return pass starts.
@export var wave_turnaround_pause := 0.8

var _fans: Array[Node3D] = []


func _ready() -> void:
	# Siblings may not be fully set up yet while the scene is still entering the tree.
	_spawn_fans.call_deferred()


func _spawn_fans() -> void:
	for node in get_parent().get_children():
		if node is Marker3D and node.name.begins_with(spawn_prefix):
			if randf() < empty_seat_chance:
				continue
			var model := Characters.instantiate_random()
			# The fan node animates the model (blink, jump, arms); the model is its child.
			var fan: Node3D = FAN_SCRIPT.new()
			fan.add_child(model)
			fan.position = Vector3(0, MODEL_HALF_HEIGHT, 0)
			var jitter := randf_range(-facing_jitter_degrees, facing_jitter_degrees)
			fan.rotation.y = deg_to_rad(facing_yaw_degrees + jitter)
			# Looking around stays inside the same range the starting angle was picked from.
			fan.look_yaw_min = deg_to_rad(facing_yaw_degrees - facing_jitter_degrees)
			fan.look_yaw_max = deg_to_rad(facing_yaw_degrees + facing_jitter_degrees)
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
	# It then bounces back and forth: wave_passes crossings, alternating direction.
	var first_from_low_z := randf() < 0.5
	var min_z := INF
	var max_z := -INF
	for fan in _fans:
		min_z = minf(min_z, fan.global_position.z)
		max_z = maxf(max_z, fan.global_position.z)
	var pass_time := (max_z - min_z) / wave_speed + wave_turnaround_pause
	for pass_index in wave_passes:
		var from_low_z := first_from_low_z != (pass_index % 2 == 1)
		var pass_start := pass_index * pass_time
		for fan in _fans:
			var z := fan.global_position.z
			var distance := (z - min_z) if from_low_z else (max_z - z)
			fan.start_wave_jump(pass_start + distance / wave_speed + randf_range(0.0, wave_jitter))
