extends Node3D

var next_action = 0.0
var current_time = 0.0

# Called when the node enters the scene tree for the first time.
func _ready():
	next_action = randf_range(1.0, 10.0)


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta):
	current_time += delta
	if current_time >= next_action:
		next_action += randf_range(1.0, 10.0)
		$AnimationPlayer.play("eye_lAction")
		$AnimationPlayer2.play("eye_rAction")
