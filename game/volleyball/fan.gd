extends Node3D
## Procedural animation for one spectator. The fan model (.glb instance) is a child of this node.
##
## - Blink: every few seconds (random), the "eyes*" parts are squashed vertically and opened again.
## - Jump: every few seconds (random), the fan jumps (hand-made gravity, no physics engine) and
##   swings "arm_left" / "arm_right" up and back down around the character's center while in the air.
##
## - Mexican wave: fan_spawner.gd calls start_wave_jump(delay); after the delay the fan does
##   a big jump with arms fully up. Random jumps are paused while a wave jump is pending.
##
## All parts are looked up by name under the model's "root" node.

@export_group("Blink")
@export var blink_interval_min := 2.0  ## seconds between blinks (min)
@export var blink_interval_max := 6.0  ## seconds between blinks (max)
@export var blink_duration := 0.15     ## close + open, seconds
@export var blink_squash := 0.1        ## vertical eye scale when fully closed

@export_group("Jump")
@export var jump_interval_min := 2.0   ## seconds between jumps (min)
@export var jump_interval_max := 8.0   ## seconds between jumps (max)
@export var jump_height_min := 0.2
@export var jump_height_max := 0.75
@export var gravity := 9.8
@export var arm_swing_min_degrees := 60.0  ## how far the arms go up at the top of the jump (min)
@export var arm_swing_max_degrees := 120.0 ## (max)

@export_group("Mexican wave")
@export var wave_jump_height := 0.6
@export var wave_arm_swing_degrees := 150.0

var _eyes: Array[Node3D] = []
var _eye_rest_bases: Array[Basis] = []
var _arm_left: Node3D
var _arm_right: Node3D
var _arm_left_rest: Transform3D
var _arm_right_rest: Transform3D

var _base_y := 0.0

var _blink_wait := 0.0
var _blink_time := -1.0  # < 0 = not blinking

var _jump_wait := 0.0
var _jumping := false
var _height := 0.0
var _velocity := 0.0
var _air_time := 0.0
var _jump_elapsed := 0.0
var _arm_swing := 0.0  # radians, chosen per jump
var _wave_delay := -1.0  # seconds until the wave jump; < 0 = no wave pending


func _ready() -> void:
	_base_y = position.y

	for eye in find_children("eyes*", "Node3D", true, false):
		_eyes.append(eye)
		_eye_rest_bases.append(eye.basis)

	# Not every model uses the same arm names (character10 has "arm_r").
	_arm_left = _find_part(["arm_left", "arm_l"])
	_arm_right = _find_part(["arm_right", "arm_r"])
	if _arm_left:
		_arm_left_rest = _arm_left.transform
	if _arm_right:
		_arm_right_rest = _arm_right.transform

	# Random start so the crowd isn't in sync.
	_blink_wait = randf_range(0.0, blink_interval_max)
	_jump_wait = randf_range(0.0, jump_interval_max)


func _find_part(names: Array[String]) -> Node3D:
	for part_name in names:
		var part := find_child(part_name, true, false) as Node3D
		if part:
			return part
	push_warning("fan.gd: none of %s found in %s" % [names, get_child(0).scene_file_path])
	return null


func _process(delta: float) -> void:
	_update_blink(delta)
	_update_jump(delta)


func _update_blink(delta: float) -> void:
	if _blink_time < 0.0:
		_blink_wait -= delta
		if _blink_wait > 0.0:
			return
		_blink_time = 0.0

	_blink_time += delta
	var progress := _blink_time / blink_duration
	if progress >= 1.0:
		progress = 1.0
		_blink_time = -1.0
		_blink_wait = randf_range(blink_interval_min, blink_interval_max)

	# 1 -> blink_squash -> 1 over the blink.
	var squash := lerpf(1.0, blink_squash, sin(PI * progress))
	# Scale along the character's vertical axis (the parent's Y), not the eye's own Y:
	# the eye meshes are rotated differently in each model.
	var squash_basis := Basis.from_scale(Vector3(1.0, squash, 1.0))
	for i in _eyes.size():
		_eyes[i].basis = squash_basis * _eye_rest_bases[i]


## Do a wave jump after `delay` seconds (called by fan_spawner.gd).
func start_wave_jump(delay: float) -> void:
	_wave_delay = delay


func _update_jump(delta: float) -> void:
	if _wave_delay >= 0.0:
		_wave_delay -= delta
		if _wave_delay < 0.0:
			# Starts even mid-air, so the wave never skips a fan that was already jumping.
			_start_jump(true)
		elif not _jumping:
			return  # Waiting for the wave: no random jumps in the meantime.

	if not _jumping:
		_jump_wait -= delta
		if _jump_wait > 0.0:
			return
		_start_jump()

	_jump_elapsed += delta
	_velocity -= gravity * delta
	_height += _velocity * delta
	if _height <= 0.0:
		_height = 0.0
		_jumping = false
		_jump_wait = randf_range(jump_interval_min, jump_interval_max)

	position.y = _base_y + _height

	# Arms go up and come back down together with the jump.
	var progress := clampf(_jump_elapsed / _air_time, 0.0, 1.0) if _jumping else 1.0
	var angle := _arm_swing * sin(PI * progress)
	_pose_arm(_arm_left, _arm_left_rest, angle)
	_pose_arm(_arm_right, _arm_right_rest, -angle)


func _start_jump(wave := false) -> void:
	var height := wave_jump_height if wave else randf_range(jump_height_min, jump_height_max)
	_velocity = sqrt(2.0 * gravity * height)
	_air_time = 2.0 * _velocity / gravity
	_jump_elapsed = 0.0
	var swing := wave_arm_swing_degrees if wave else randf_range(arm_swing_min_degrees, arm_swing_max_degrees)
	_arm_swing = deg_to_rad(swing)
	_jumping = true


func _pose_arm(arm: Node3D, rest: Transform3D, angle: float) -> void:
	if arm == null:
		return
	# Rotate around the character's center (origin of "root", the arm's parent) about +Z
	# (the way the face looks), so a positive angle lifts the +X arm.
	arm.transform = Transform3D(Basis(Vector3.BACK, angle), Vector3.ZERO) * rest
