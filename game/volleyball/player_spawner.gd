extends Node
## Creates the two player nodes (volleyball_scene.gd moves them from the server state) and puts
## a random character (from characters.gd) on each.
##
## Each player gets:
##   - blink.gd       eye blink (all models)
##   - eye_blink.gd   random swap to happy eyes (only models with "debug_eyes")
##   - arm_rig.gd     physics arms that swing behind the body (built here in code)

const Characters = preload("res://characters.gd")
const BLINK_SCRIPT := preload("res://blink.gd")
const EYE_SWAP_SCRIPT := preload("res://eye_blink.gd")
const ARM_RIG_SCRIPT := preload("res://arm_rig.gd")

## Server start positions (server x -> Godot z, see volleyball_scene.gd); the server state moves them right away.
const PLAYER_1_START := Vector3(0.0, 0.5, 6.0)
const PLAYER_2_START := Vector3(0.0, 0.5, 2.0)

## TODO: skins must come from the server. Picking them here (randomly or hardcoded) means each
## client can show different skins for the same match. The server should send each player's
## skin ID (protocol change: udp_server.rs <-> volleyball_scene.gd / debug_client.rs), and later
## that ID must be tied to skins the player owns (planned microtransactions).
## Until then both clients use these fixed skins, so everyone sees the same thing.
## (Random pick, for when the server decides: Characters.instantiate_random().)
const PLAYER_1_SKIN := preload("res://character7.glb")
const PLAYER_2_SKIN := preload("res://character9.glb")

## Players face the net, then turn this much toward the camera so their faces show, not only their sides.
@export var face_camera_degrees := 30.0

@export_group("Arm physics")
@export var arm_mass := 0.2
@export var arm_spring_stiffness := 20.0


## Creates player 1 and player 2 under `parent` and returns them as [player_1, player_2].
## `camera`: the players turn slightly toward it (may be null).
func create_players(parent: Node3D, camera: Node3D) -> Array[Node3D]:
	var net_z := (PLAYER_1_START.z + PLAYER_2_START.z) / 2.0
	var players: Array[Node3D] = []
	for i in 2:
		var player := Node3D.new()
		player.name = "player_%d" % (i + 1)
		player.position = PLAYER_1_START if i == 0 else PLAYER_2_START
		parent.add_child(player)
		_spawn_character(player, PLAYER_1_SKIN if i == 0 else PLAYER_2_SKIN, net_z, camera)
		players.append(player)
	return players


func _spawn_character(player: Node3D, skin: PackedScene, net_z: float, camera: Node3D) -> void:
	# The holder carries the facing; the arm rig follows the holder (celebration spin included).
	var holder := Node3D.new()
	holder.name = "character"
	var model := Characters.instantiate(skin)
	holder.add_child(model)
	player.add_child(holder)

	# Models face +Z. Face the net first...
	var to_net := Vector3(0.0, 0.0, net_z - player.global_position.z)
	holder.global_basis = Basis.looking_at(-to_net)  # looking_at aims -Z; the model's front is +Z
	# ...then turn toward the camera (whichever way that is for this side of the net).
	if camera:
		var to_camera := camera.global_position - player.global_position
		to_camera.y = 0.0
		var turn_sign := signf(to_net.cross(to_camera).y)
		holder.rotate_y(turn_sign * deg_to_rad(face_camera_degrees))

	holder.add_child(BLINK_SCRIPT.new())
	if model.find_child("debug_eyes", true, false):
		holder.add_child(EYE_SWAP_SCRIPT.new())
	_add_arm_rig(holder)


## Builds the same rig the old static player_2 had in the scene:
##   arm_rig (arm_rig.gd, hidden)
##     joint_root   StaticBody3D at the character's center
##     body_left    RigidBody3D at the left arm,  joint_left  = 6DOF joint with angular springs
##     body_right   RigidBody3D at the right arm, joint_right = same
func _add_arm_rig(holder: Node3D) -> void:
	var arm_left := Characters.find_part(holder, Characters.ARM_LEFT_NAMES)
	var arm_right := Characters.find_part(holder, Characters.ARM_RIGHT_NAMES)
	if arm_left == null or arm_right == null:
		return

	var rig: Node3D = ARM_RIG_SCRIPT.new()
	rig.name = "arm_rig"
	rig.visible = false
	rig.arm_left = arm_left
	rig.arm_right = arm_right

	var root_body := StaticBody3D.new()
	root_body.name = "joint_root"
	root_body.add_child(_box_shape(0.75))
	rig.add_child(root_body)

	for side in [["left", arm_left], ["right", arm_right]]:
		var side_name: String = side[0]
		var arm: Node3D = side[1]

		var body := RigidBody3D.new()
		body.name = "body_" + side_name
		body.mass = arm_mass
		# The rig sits at the holder's origin, so holder-local = rig-local.
		body.position = holder.to_local(arm.global_position)
		body.add_child(_box_shape(0.2))
		rig.add_child(body)

		var joint := Generic6DOFJoint3D.new()
		joint.name = "joint_" + side_name
		joint.node_a = NodePath("../joint_root")
		joint.node_b = NodePath("../" + body.name)
		for axis in ["x", "y", "z"]:
			joint.set("angular_limit_%s/enabled" % axis, false)
			joint.set("angular_spring_%s/enabled" % axis, true)
			joint.set("angular_spring_%s/stiffness" % axis, arm_spring_stiffness)
		rig.add_child(joint)

	# Added last: arm_rig.gd's _ready() reads the arm and body transforms.
	holder.add_child(rig)


func _box_shape(size: float) -> CollisionShape3D:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3.ONE * size
	shape.shape = box
	return shape
