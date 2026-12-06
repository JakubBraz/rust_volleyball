extends Node
## Visual styles, switched live with P (Shift+P goes back). Add as a child of the scene root.
##
## A style combines up to three parts:
##   toon     cartoon shading on every mesh (toon.gd / toon.gdshader)
##   outline  black outline on every mesh, as its material_overlay (outline.gdshader)
##   post     a full-screen shader over the 3D view (post_*.gdshader). It sits below the UI
##            layers, so the score board text is restyled but the FPS counter, touch buttons
##            and screen transition are not.
## Meshes added later (players, fans, drifting clouds) get the current style as they appear.

const Toon = preload("res://toon.gd")
const OUTLINE_SHADER := preload("res://outline.gdshader")

const STYLES: Array[Dictionary] = [
	{"name": "Original"},
	{"name": "Comic", "toon": true, "outline": 2.5},
	{"name": "Pop-art halftone", "outline": 3.5, "post": preload("res://post_halftone.gdshader")},
	{"name": "Retro pixel", "post": preload("res://post_pixel.gdshader")},
	{"name": "Neon", "post": preload("res://post_neon.gdshader")},
	{"name": "Pencil sketch", "outline": 2.0, "post": preload("res://post_sketch.gdshader")},
]

@export var start_style := 0

var _index := -1
var _outline_material := ShaderMaterial.new()
var _post_rect := ColorRect.new()
var _post_material := ShaderMaterial.new()
var _label := Label.new()
var _label_tween: Tween


func _ready() -> void:
	_outline_material.shader = OUTLINE_SHADER

	var post_layer := CanvasLayer.new()
	post_layer.layer = -1  # drawn right after the 3D view, before every UI layer
	_post_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_post_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_post_rect.material = _post_material
	post_layer.add_child(_post_rect)
	add_child(post_layer)

	var label_layer := CanvasLayer.new()
	label_layer.layer = 50
	_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.position.y = 16.0
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 28)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 8)
	_label.modulate.a = 0.0
	label_layer.add_child(_label)
	add_child(label_layer)

	get_tree().node_added.connect(_on_node_added)
	_set_style(start_style, false)


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.physical_keycode == KEY_P:
		var step := -1 if key.shift_pressed else 1
		_set_style(posmod(_index + step, STYLES.size()), true)
		get_viewport().set_input_as_handled()


func _set_style(index: int, announce: bool) -> void:
	_index = index
	var style: Dictionary = STYLES[index]
	_outline_material.set_shader_parameter("width", style.get("outline", 0.0))
	var post: Shader = style.get("post")
	_post_material.shader = post
	_post_rect.visible = post != null
	for node in get_tree().root.find_children("*", "MeshInstance3D", true, false):
		_style_mesh(node)
	if announce:
		_show_label("%s   (%d/%d, P to change)" % [style.name, index + 1, STYLES.size()])


func _on_node_added(node: Node) -> void:
	if node is MeshInstance3D:
		_style_mesh(node)


func _style_mesh(mesh_instance: MeshInstance3D) -> void:
	if mesh_instance.is_in_group(&"no_style"):
		return
	var style: Dictionary = STYLES[_index]
	if style.get("toon", false):
		Toon.apply(mesh_instance)
	else:
		Toon.remove(mesh_instance)
	if style.has("outline"):
		if mesh_instance.material_overlay == null:
			mesh_instance.material_overlay = _outline_material
	elif mesh_instance.material_overlay == _outline_material:
		mesh_instance.material_overlay = null


func _show_label(text: String) -> void:
	_label.text = text
	if _label_tween:
		_label_tween.kill()
	_label.modulate.a = 1.0
	_label_tween = create_tween()
	_label_tween.tween_interval(1.5)
	_label_tween.tween_property(_label, "modulate:a", 0.0, 0.5)
