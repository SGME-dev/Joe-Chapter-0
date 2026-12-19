extends Node
## Demo: a new explosion every couple of seconds.

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.015, 0.018, 0.035))
	var camera := Camera4D.new()
	camera.position = Vector4(0, 0, 7, 0)
	camera.rendering_engine_name = "Cross-section"
	add_child(camera)
	camera.make_current()

	var timer := Timer.new()
	timer.wait_time = 2.2
	timer.autostart = true
	timer.timeout.connect(_explode)
	add_child(timer)
	_explode()


func _explode() -> void:
	add_child(Explosion4D.new())
