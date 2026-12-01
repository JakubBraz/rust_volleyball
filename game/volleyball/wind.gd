extends Node
## Gentle wind sway for the trees (siblings named "tree_*", from volleyball_scene.blend).
## Each tree tilts a little around its own origin, which sits at the base of the trunk.
## Purely decorative, client-side only.

@export var tree_prefix := "tree_"
## Wind blows along this horizontal direction (world X/Z); trees lean mostly along it.
@export var wind_direction := Vector2(1.0, 0.3)
## Main sway amplitude in degrees.
@export var sway_degrees := 1.5
## Seconds per main sway cycle (each tree gets a slightly different one).
@export var sway_period := 4.0
## Smaller sideways wobble, as a fraction of the main sway.
@export var side_sway_ratio := 0.35

var _trees: Array[Node3D] = []
var _rest: Array[Transform3D] = []
var _phase: Array[float] = []
var _speed: Array[float] = []
var _time := 0.0


func _ready() -> void:
	for node in get_parent().get_children():
		if node is Node3D and node.name.begins_with(tree_prefix):
			_trees.append(node)
			_rest.append(node.transform)
			# Random phase and slightly different speed, so the trees don't sway in sync.
			_phase.append(randf() * TAU)
			_speed.append(randf_range(0.8, 1.2))


func _process(delta: float) -> void:
	_time += delta
	var wind := Vector3(wind_direction.x, 0.0, wind_direction.y).normalized()
	# Tilting "along the wind" means rotating around the horizontal axis perpendicular to it.
	var lean_axis := wind.cross(Vector3.UP).normalized()
	var side_axis := wind
	var amplitude := deg_to_rad(sway_degrees)

	for i in _trees.size():
		var t := _time * TAU / sway_period * _speed[i] + _phase[i]
		# Two sines at unrelated frequencies give an irregular, gusty motion.
		var lean := amplitude * (0.7 * sin(t) + 0.3 * sin(t * 2.3 + 1.7))
		var side := amplitude * side_sway_ratio * sin(t * 1.3 + 0.5)
		var sway := Basis(lean_axis, lean) * Basis(side_axis, side)
		# Rotate in the parent's space, around the tree's origin (base of the trunk).
		_trees[i].transform = Transform3D(sway * _rest[i].basis, _rest[i].origin)
