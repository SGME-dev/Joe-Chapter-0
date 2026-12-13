@tool
extends EditorScript

func _run() -> void:
	var root := get_scene()
	var sunset := Sunset4D.new()
	sunset.name = "Sunset4D"
	root.add_child(sunset)
	sunset.owner = root
