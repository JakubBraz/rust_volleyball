extends Camera3D

## Debug orbit camera.
##
## At startup it copies `source_camera` (the game camera) exactly, and the game
## camera stays active. Keys: 1 = game camera, 2 = this debug camera.
## While the debug camera is active: mouse wheel zooms, left-drag orbits
## around a pivot point.

@export var source_camera: Camera3D
## The pivot is the point on the camera's view line closest to this point
## (default: centre of the court), so the start view doesn't change.
@export var focus_hint := Vector3(0, 1, 4)
@export var orbit_sensitivity := 0.005  ## radians per pixel dragged
@export var zoom_step := 1.1            ## distance factor per wheel notch
@export var min_distance := 1.0
@export var max_distance := 80.0

var _pivot: Vector3
var _distance: float
var _yaw: float
var _pitch: float


func _ready() -> void:
	if source_camera:
		global_transform = source_camera.global_transform
		fov = source_camera.fov
		near = source_camera.near
		far = source_camera.far
		projection = source_camera.projection
		size = source_camera.size
		source_camera.make_current()

	# Pivot = closest point on the forward ray to focus_hint.
	var forward := -global_basis.z
	var t := maxf(forward.dot(focus_hint - global_position), min_distance)
	_pivot = global_position + forward * t
	_distance = t

	var offset := global_position - _pivot
	_yaw = atan2(offset.x, offset.z)
	_pitch = asin(clampf(offset.y / _distance, -1.0, 1.0))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_1, KEY_KP_1:
				if source_camera:
					source_camera.make_current()
			KEY_2, KEY_KP_2:
				make_current()
		return

	if not current:
		return

	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(_distance / zoom_step, min_distance)
			_update_transform()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(_distance * zoom_step, max_distance)
			_update_transform()
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_yaw -= event.relative.x * orbit_sensitivity
		_pitch = clampf(_pitch + event.relative.y * orbit_sensitivity, deg_to_rad(-89), deg_to_rad(89))
		_update_transform()


func _update_transform() -> void:
	var offset := Vector3(
		cos(_pitch) * sin(_yaw),
		sin(_pitch),
		cos(_pitch) * cos(_yaw)
	) * _distance
	global_position = _pivot + offset
	look_at(_pivot, Vector3.UP)
