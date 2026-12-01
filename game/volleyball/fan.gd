extends Node3D
## Procedural animation for one spectator. The fan model (.glb instance) is a child of this node.
##
## - Blink: blink.gd, added as a child.
## - Jump: every few seconds (random), the fan jumps (hand-made gravity, no physics engine) and
##   swings "arm_left" / "arm_right" up and back down around the character's center while in the air.
##
## - Mexican wave: fan_spawner.gd calls start_wave_jump(delay) once per wave pass; after each delay
##   the fan does a big jump with arms fully up. Random jumps are paused while a wave jump is pending.
## - Look around: every few seconds (random), the fan turns smoothly to a random angle inside
##   look_yaw_min..look_yaw_max (set by fan_spawner.gd: the same range its starting angle came from),
##   and sometimes back to where it started.
##
## All parts are looked up by name under the model's "root" node.

const Characters = preload("res://characters.gd")
const BLINK_SCRIPT := preload("res://blink.gd")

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

@export_group("Look around")
@export var look_interval_min := 3.0   ## seconds between turns (min)
@export var look_interval_max := 10.0  ## seconds between turns (max)
@export var look_turn_time_min := 0.4  ## how long one turn takes (min)
@export var look_turn_time_max := 1.0  ## (max)
@export_range(0.0, 1.0) var look_back_chance := 0.4  ## chance a turn goes back to the starting angle

## Allowed yaw range in radians (set by fan_spawner.gd before the fan enters the tree).
## Left equal, the fan only looks around within its starting angle (no turning).
var look_yaw_min := 0.0
var look_yaw_max := 0.0

var _arm_left: Node3D
var _arm_right: Node3D
var _arm_left_rest: Transform3D
var _arm_right_rest: Transform3D

var _base_y := 0.0

var _jump_wait := 0.0
var _jumping := false
var _height := 0.0
var _velocity := 0.0
var _air_time := 0.0
var _jump_elapsed := 0.0
var _arm_swing := 0.0  # radians, chosen per jump
var _wave_delays: Array[float] = []  # seconds until each pending wave jump, soonest first

var _home_yaw := 0.0
var _look_wait := 0.0
var _look_from := 0.0
var _look_to := 0.0
var _look_time := -1.0  # < 0 = not turning
var _look_duration := 1.0


func _ready() -> void:
	_base_y = position.y

	add_child(BLINK_SCRIPT.new())

	# Not every model uses the same arm names (character10 has "arm_r").
	_arm_left = Characters.find_part(self, Characters.ARM_LEFT_NAMES)
	_arm_right = Characters.find_part(self, Characters.ARM_RIGHT_NAMES)
	if _arm_left:
		_arm_left_rest = _arm_left.transform
	if _arm_right:
		_arm_right_rest = _arm_right.transform

	_home_yaw = rotation.y
	if look_yaw_min == look_yaw_max:
		look_yaw_min = _home_yaw
		look_yaw_max = _home_yaw

	# Random start so the crowd isn't in sync.
	_jump_wait = randf_range(0.0, jump_interval_max)
	_look_wait = randf_range(0.0, look_interval_max)


func _process(delta: float) -> void:
	_update_jump(delta)
	_update_look(delta)


func _update_look(delta: float) -> void:
	if _look_time < 0.0:
		_look_wait -= delta
		if _look_wait > 0.0:
			return
		# Start a turn: back home sometimes, otherwise anywhere in the allowed range.
		_look_from = rotation.y
		_look_to = _home_yaw if randf() < look_back_chance else randf_range(look_yaw_min, look_yaw_max)
		_look_duration = randf_range(look_turn_time_min, look_turn_time_max)
		_look_time = 0.0

	_look_time += delta
	var progress := clampf(_look_time / _look_duration, 0.0, 1.0)
	# smoothstep: starts and stops gently, like turning a head.
	rotation.y = lerpf(_look_from, _look_to, smoothstep(0.0, 1.0, progress))
	if progress >= 1.0:
		_look_time = -1.0
		_look_wait = randf_range(look_interval_min, look_interval_max)


## Queue a wave jump after `delay` seconds (called by fan_spawner.gd, once per wave pass).
func start_wave_jump(delay: float) -> void:
	_wave_delays.append(delay)
	_wave_delays.sort()


func _update_jump(delta: float) -> void:
	if not _wave_delays.is_empty():
		for i in _wave_delays.size():
			_wave_delays[i] -= delta
		if _wave_delays[0] < 0.0:
			_wave_delays.pop_front()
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
