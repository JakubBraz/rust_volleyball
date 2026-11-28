extends Node3D

## Physics-driven arms for a character (same idea as joint_root_1.gd).
##
## Children (set up in the scene):
##   joint_root   StaticBody3D, teleported every frame to follow the character
##   joint_left   Generic6DOFJoint3D  joint_root <-> body_left  (angular springs)
##   body_left    RigidBody3D, swings around joint_root
##   joint_right  Generic6DOFJoint3D  joint_root <-> body_right
##   body_right   RigidBody3D
##
## Place this node as a child of the character and position the bodies where
## the arms are. At startup the rig detaches from the parent's transform
## (top_level), so moving the character doesn't teleport the rigid bodies;
## only joint_root follows, and the springs drag the arms along with a lag.
## Each frame the arm meshes are put on their bodies, keeping the offset they
## had at startup (so their modelled rotation and scale stay as they were).

@export var arm_left: Node3D
@export var arm_right: Node3D

@onready var _root: StaticBody3D = $joint_root
@onready var _body_left: RigidBody3D = $body_left
@onready var _body_right: RigidBody3D = $body_right

var _target: Node3D
var _root_offset: Transform3D      # joint_root relative to the character
var _arm_left_offset: Transform3D  # arm mesh relative to its body
var _arm_right_offset: Transform3D
var _last_target_transform: Transform3D


func _ready() -> void:
	_target = get_parent() as Node3D
	_root_offset = _target.global_transform.affine_inverse() * _root.global_transform
	if arm_left:
		_arm_left_offset = _body_left.global_transform.affine_inverse() * arm_left.global_transform
	if arm_right:
		_arm_right_offset = _body_right.global_transform.affine_inverse() * arm_right.global_transform
	_last_target_transform = _target.global_transform
	# Keeps the current global transform, so nothing jumps.
	top_level = true


func _process(_delta: float) -> void:
	var target_transform := _target.global_transform

	# Wake the bodies when the character moves, or they may stay asleep.
	if target_transform != _last_target_transform:
		_body_left.sleeping = false
		_body_right.sleeping = false
		_last_target_transform = target_transform

	_root.global_transform = target_transform * _root_offset

	if arm_left:
		arm_left.global_transform = _body_left.global_transform * _arm_left_offset
	if arm_right:
		arm_right.global_transform = _body_right.global_transform * _arm_right_offset
