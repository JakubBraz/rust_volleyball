# On-screen touch controls: left / right in the bottom-left corner, jump in the bottom-right.
#
# Each TouchScreenButton presses the same input actions as the keyboard (ui_left, ui_right,
# ui_up), so volleyball_scene.gd's _handle_input() works unchanged, including its deliberate
# left/right swap. TouchScreenButton supports multi-touch (hold a direction and jump).
#
# Shown only on devices with a touchscreen (phones, tablets, touch laptops), on web and native.
# To test on desktop, run with: godot --path . -- --touch
# (forces the buttons visible and lets the mouse act as a finger).
extends CanvasLayer

const TEXTURE_SIZE := 256.0          # size of the PNGs in res://ui/touch/
const BUTTON_FRACTION := 0.2         # button size as a fraction of the shorter screen side
const MARGIN_FRACTION := 0.25        # gap between buttons / screen edge, relative to button size

var _left: TouchScreenButton
var _right: TouchScreenButton
var _jump: TouchScreenButton


func _ready() -> void:
	layer = 10  # draw above everything else (FPS counter etc.)

	var forced := "--touch" in OS.get_cmdline_user_args()
	if forced:
		Input.emulate_touch_from_mouse = true

	_left = _make_button("ui_left", "left", forced)
	_right = _make_button("ui_right", "right", forced)
	_jump = _make_button("ui_up", "jump", forced)
	# Lets a finger slide from one arrow to the other without lifting it.
	_left.passby_press = true
	_right.passby_press = true

	get_viewport().size_changed.connect(_layout)
	_layout()


func _make_button(action: String, image: String, forced: bool) -> TouchScreenButton:
	var button := TouchScreenButton.new()
	button.action = action
	button.texture_normal = load("res://ui/touch/touch_%s.png" % image)
	button.texture_pressed = load("res://ui/touch/touch_%s_pressed.png" % image)
	# Without a shape, the hit area is the texture's rectangle.
	button.visibility_mode = TouchScreenButton.VISIBILITY_ALWAYS if forced \
		else TouchScreenButton.VISIBILITY_TOUCHSCREEN_ONLY
	add_child(button)
	return button


func _layout() -> void:
	# The project has no stretch mode, so the viewport is in real screen pixels.
	# Size buttons relative to the screen so they're usable on both phones and tablets.
	var screen := get_viewport().get_visible_rect().size
	var size := minf(screen.x, screen.y) * BUTTON_FRACTION
	var margin := size * MARGIN_FRACTION
	var scale_factor := Vector2.ONE * (size / TEXTURE_SIZE)
	var y := screen.y - margin - size

	for button in [_left, _right, _jump]:
		button.scale = scale_factor
	_left.position = Vector2(margin, y)
	_right.position = Vector2(margin * 2.0 + size, y)
	_jump.position = Vector2(screen.x - margin - size, y)
