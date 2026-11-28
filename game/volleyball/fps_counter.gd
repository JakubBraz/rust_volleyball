extends CanvasLayer

## Small FPS readout in the top-left corner of the screen.

var _label := Label.new()


func _ready() -> void:
	layer = 100  # draw above any other UI
	_label.position = Vector2(8, 8)
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	add_child(_label)


func _process(_delta: float) -> void:
	_label.text = "FPS: %d" % Engine.get_frames_per_second()
