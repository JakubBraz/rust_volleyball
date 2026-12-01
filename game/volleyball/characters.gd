extends RefCounted
## Shared character pool and helpers for the fans (fan_spawner.gd) and the players
## (player_spawner.gd). Use it as: const Characters = preload("res://characters.gd")
##
## Every model is 1 unit tall with its origin in the middle, faces +Z, and has parts named:
##   eye*        eyes (blink by squashing)          debug*   helper meshes, hidden at spawn
##   arm_left / arm_right (or arm_l / arm_r)        debug_eyes   optional "happy" eyes (eye_blink.gd)

const MODELS: Array[PackedScene] = [
	preload("res://character5.glb"),
	preload("res://character7.glb"),
	preload("res://character8.glb"),
	preload("res://character9.glb"),
	preload("res://character10.glb"),
	preload("res://character11.glb"),
]

const ARM_LEFT_NAMES: Array[String] = ["arm_left", "arm_l"]
const ARM_RIGHT_NAMES: Array[String] = ["arm_right", "arm_r"]


## A random model from the pool, with its debug parts already hidden.
static func instantiate_random() -> Node3D:
	return instantiate(MODELS.pick_random())


## The given model (from MODELS or any other character .glb), with its debug parts already hidden.
static func instantiate(scene: PackedScene) -> Node3D:
	var model: Node3D = scene.instantiate()
	hide_debug_parts(model)
	return model


## Hides every part whose name starts with "debug" (find_children is recursive, "debug*" a wildcard).
static func hide_debug_parts(model: Node) -> void:
	for debug_part in model.find_children("debug*", "Node3D", true, false):
		debug_part.visible = false


## The first part (searched recursively under `node`) matching one of `names`, or null with a warning.
static func find_part(node: Node, names: Array[String]) -> Node3D:
	for part_name in names:
		var part := node.find_child(part_name, true, false) as Node3D
		if part:
			return part
	push_warning("characters.gd: none of %s found under %s" % [names, node.get_path()])
	return null
