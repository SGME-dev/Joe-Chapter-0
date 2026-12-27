extends Node
## Demo: a burst of laser bolts every second, in a different colour each time.

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.01, 0.012, 0.03))
	var camera := Camera4D.new()
	camera.position = Vector4(0, 0, 11, 0)
	camera.rendering_engine_name = "Cross-section"
	add_child(camera)
	camera.make_current()

	var timer := Timer.new()
	timer.wait_time = 1.4
	timer.autostart = true
	timer.timeout.connect(_fire)
	add_child(timer)
	_fire()


func _fire() -> void:
	var lasers := LaserParticles4D.new()
	lasers.color_tail = Color.from_hsv(randf(), 0.95, 1.0)
	lasers.color_head = Color.WHITE.lerp(lasers.color_tail, 0.25)
	add_child(lasers)
