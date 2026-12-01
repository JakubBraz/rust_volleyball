extends Node
## Eye blink for one character (fan or player). Add as a child of the node holding the model:
## every few seconds (random), the "eye*" parts under the parent are squashed vertically and opened again.

@export var interval_min := 2.0  ## seconds between blinks (min)
@export var interval_max := 6.0  ## seconds between blinks (max)
@export var duration := 0.15     ## close + open, seconds
@export var squash := 0.1        ## vertical eye scale when fully closed

var _eyes: Array[Node3D] = []
var _eye_rest_bases: Array[Basis] = []
var _wait := 0.0
var _time := -1.0  # < 0 = not blinking


func _ready() -> void:
	for eye in get_parent().find_children("eye*", "Node3D", true, false):
		_eyes.append(eye)
		_eye_rest_bases.append(eye.basis)
	# Random start so characters don't blink in sync.
	_wait = randf_range(0.0, interval_max)


func _process(delta: float) -> void:
	if _time < 0.0:
		_wait -= delta
		if _wait > 0.0:
			return
		_time = 0.0

	_time += delta
	var progress := _time / duration
	if progress >= 1.0:
		progress = 1.0
		_time = -1.0
		_wait = randf_range(interval_min, interval_max)

	# 1 -> squash -> 1 over the blink.
	var amount := lerpf(1.0, squash, sin(PI * progress))
	# Scale along the character's vertical axis (the parent's Y), not the eye's own Y:
	# the eye meshes are rotated differently in each model.
	var squash_basis := Basis.from_scale(Vector3(1.0, amount, 1.0))
	for i in _eyes.size():
		_eyes[i].basis = squash_basis * _eye_rest_bases[i]
