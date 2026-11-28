extends Node3D

## Random face change: every few seconds, swap the visibility of the normal
## and happy eyes. The new look stays until the next swap.

@export var min_interval := 3.0   ## seconds between swaps (min)
@export var max_interval := 20.0  ## seconds between swaps (max)

var _eyes: Node3D
var _eyes_happy: Node3D


func _ready() -> void:
	# The eye meshes live under "root" in the imported .glb, so search recursively.
	_eyes = find_child("eyes", true, false) as Node3D
	_eyes_happy = find_child("eyes_happy", true, false) as Node3D
	if _eyes == null or _eyes_happy == null:
		push_warning("eye_blink.gd: 'eyes' or 'eyes_happy' not found under %s" % name)
		return
	_swap_loop()


func _swap_loop() -> void:
	while is_inside_tree():
		await get_tree().create_timer(randf_range(min_interval, max_interval)).timeout
		_swap()


func _swap() -> void:
	_eyes.visible = not _eyes.visible
	_eyes_happy.visible = not _eyes_happy.visible
