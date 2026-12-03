# Iris transition: a black circle closes in on a 3D node (the local player's character),
# then opens again. Used to hide the snap of the ball and players back to their start
# positions when a game restarts. Added from volleyball_scene.gd.
# The circle follows the target every frame, so it stays on the character while it moves.
# A new call takes over from the current radius, so close/open can interrupt each other.
extends CanvasLayer

const IRIS_SHADER := """
shader_type canvas_item;
uniform vec2 center = vec2(0.5);   // in UV (0..1)
uniform float radius = 2.0;        // in screen heights
uniform float aspect = 1.0;        // width / height
void fragment() {
	vec2 d = (UV - center) * vec2(aspect, 1.0);
	float outside = smoothstep(radius, radius + 0.01, length(d));
	COLOR = vec4(0.0, 0.0, 0.0, outside);
}
"""

## Radius of the small circle around the character, held for a moment before closing fully.
const SMALL_RADIUS := 0.08
## Radius at which the screen is fully black (slightly negative to hide the soft edge too).
const CLOSED_RADIUS := -0.02

var _iris := ColorRect.new()
var _material := ShaderMaterial.new()
var _tween: Tween
var _target: Node3D


func _ready() -> void:
	layer = 100  # above everything else, including the touch controls
	_iris.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Never swallow clicks/touches meant for the touch buttons or the game.
	_iris.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := Shader.new()
	shader.code = IRIS_SHADER
	_material.shader = shader
	_material.set_shader_parameter("radius", _full_radius())
	_iris.material = _material
	_iris.visible = false
	add_child(_iris)


func _process(_delta: float) -> void:
	if not _iris.visible:
		return
	var size := get_viewport().get_visible_rect().size
	_material.set_shader_parameter("aspect", size.x / size.y)
	var camera := get_viewport().get_camera_3d()
	if is_instance_valid(_target) and camera and not camera.is_position_behind(_target.global_position):
		_material.set_shader_parameter("center", camera.unproject_position(_target.global_position) / size)
	else:
		_material.set_shader_parameter("center", Vector2(0.5, 0.5))


## Closes the circle on target until the screen is black, taking `duration` seconds in total.
func iris_close(target: Node3D, duration: float) -> void:
	_start(target)
	_tween.tween_property(_material, "shader_parameter/radius", SMALL_RADIUS, duration * 0.65) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_interval(duration * 0.2)  # brief hold on the small circle around the character
	_tween.tween_property(_material, "shader_parameter/radius", CLOSED_RADIUS, duration * 0.15)


## Opens the circle from target until the screen is clear again.
func iris_open(target: Node3D, duration: float) -> void:
	_start(target)
	_tween.tween_property(_material, "shader_parameter/radius", _full_radius(), duration) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_callback(func(): _iris.visible = false)


func _start(target: Node3D) -> void:
	if _tween:
		_tween.kill()
	_target = target
	_iris.visible = true
	_process(0.0)  # place the circle before the first frame is drawn
	_tween = create_tween()


## Big enough to clear the farthest screen corner from any center.
func _full_radius() -> float:
	var size := get_viewport().get_visible_rect().size
	var aspect := size.x / size.y
	return sqrt(aspect * aspect + 1.0)
