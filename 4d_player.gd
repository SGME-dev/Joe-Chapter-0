extends CharacterBody4D

class_name player

var device_id: int = 0
@onready var camera: Camera4D = $Camera_Controller/Camera_Target/Camera4D
@onready var camera_2: Camera4D = $Camera_Controller/Camera_Target/Camera4D2
var camera_pitch: float = 0.0
@export var use_ground_view: = false
var RUN := true
var SPEED = 7.25
var JUMP_VELOCITY = 10
@export var vision_distance: float = 20.0
@export var max_health: int = 100
var health: float = 100
var sens: float = 0.0025
@export var attack_range: float = 3
var hit := false
var console_sens := 0.04
# Manual velocity declaration
var velocity: Vector4 = Vector4.ZERO

var cam_yaw: float = 0.0
var cam_pitch: float = 0.0
var movement: bool = true

@onready var pivot: Node4D = $Camera_Controller
# Ensure this matches your scene tree exactly
@onready var cam: Node4D = $Camera_Controller/Camera_Target
@onready var mesh: Node4D = $human

var direction: Vector4

static var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity") as float

func _ready() -> void:
	if $Camera_Controller/Camera_Target/Camera4D.current == true:
		$human.visible = false
		$MeshInstance4D.visible = false
	if $Camera_Controller/Camera_Target/Camera4D2.current == true:
		$human.visible = true
		$MeshInstance4D.visible = true
	


func _physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("vibrate"):
		Input.start_joy_vibration(0, 0.5, 0.8, 1.0)
	# Read the right analog stick axes directly (Device 0 is the main player controller)
	var right_x = Input.get_joy_axis(0, JOY_AXIS_RIGHT_X)
	
	# Apply a small deadzone so the camera doesn't drift when you let go of the stick
	var deadzone = 0.15
	
	if abs(right_x) > deadzone:
		# Scale by delta and sens so it feels smooth and matches your mouse speed
		_rotate_cam_yaw(right_x * console_sens * delta * 60.0)
	
	if Input.is_action_just_pressed("hit"):
		perform_attack_check()
	if Dialogic.VAR.playing == true:
		movement = false
	else:
		movement = true
	if not movement:
		return
	
	var is_actually_on_floor = is_on_floor()
	var horizontal_speed: float = Vector3(velocity.x, velocity.z, velocity.w).length()
	
	
	
	
	
	
	$Label.text = str("FPS: " + str(Engine.get_frames_per_second()))
	$Label2.text = str("health: ", health)
	
	# 1. Manual Ground Check (More reliable for 4D)
	
	
	
	if is_actually_on_floor:
		if velocity.y < 0:
			velocity.y = -0.1
			$human/body1/AnimationPlayer.stop()
			$human/body2/AnimationPlayer.stop()
	else:
		velocity.y -= gravity * delta
		
	if Input.is_action_just_pressed("ground_view"):
		use_ground_view = not use_ground_view
		_set_camera_basis_from_angle()
	
	if horizontal_speed >= 7.24 and horizontal_speed <= 11:
		
		$human/body1/AnimationPlayer.play("walk")
		$human/body2/AnimationPlayer.play("walk")
	elif horizontal_speed >= 12:
		$human/body1/AnimationPlayer.play("run")
		$human/body2/AnimationPlayer.play("run")
	if horizontal_speed == 0:
		$human/body1/AnimationPlayer.play("idle")
		$human/body2/AnimationPlayer.play("idle")
	
	# 2. Jump Input
	if Input.is_action_just_pressed("ui_accept"):
		
		if is_actually_on_floor or abs(velocity.y) < 0.2:
			velocity.y = JUMP_VELOCITY
			vibrate_jump()
			position.y += 0.05 
			

	if RUN == true:
		if Input.is_action_just_pressed("RUN"):
				if is_multiplayer_authority():
					if SPEED == 7.25:
						SPEED = 14.5
						return
					if SPEED == 14.5:
						SPEED = 7.25
						return
	
	#3. Camera Switching
	if Input.is_action_just_pressed("First_Person"):
		if $Camera_Controller/Camera_Target/Camera4D.current == true:
			$Camera_Controller/Camera_Target/Camera4D.current = false
			$Camera_Controller/Camera_Target/Camera4D2.current = true
			$human.visible = true
			$MeshInstance4D.visible = true
			return
		if $Camera_Controller/Camera_Target/Camera4D2.current == true:
			$Camera_Controller/Camera_Target/Camera4D2.current = false
			$Camera_Controller/Camera_Target/Camera4D.current = true
			$human.visible = false
			$MeshInstance4D.visible = false
			return
	
	# 4. Movement Logic
	var input_dir: Vector2 = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var input_w: float = Input.get_axis("move_kata", "move_ana")
	
	var move_vec = Vector3(input_dir.x, 0, input_dir.y).rotated(Vector3.UP, -cam_yaw)
	direction = Vector4(move_vec.x, 0.0, move_vec.z, input_w)
	
	if input_dir != Vector2(0,0):
			mesh.rotation_degrees.position.y = pivot.rotation_degrees.position.y + 90 -rad_to_deg(input_dir.angle())
	
	if direction.length() > 0.001:
		direction = direction.normalized()
		velocity.x = direction.x * SPEED
		velocity.z = direction.z * SPEED
		velocity.w = direction.w * SPEED
		if is_actually_on_floor:
			if RUN == false:
				$human/body1/AnimationPlayer.play("walk")
				$human/body2/AnimationPlayer.play("walk")
			else:
				$human/body1/AnimationPlayer.play("run")
				$human/body2/AnimationPlayer.play("run")
	else:
		velocity.x = move_toward(velocity.x, 0, SPEED * delta * 10)
		velocity.z = move_toward(velocity.z, 0, SPEED * delta * 10)
		velocity.w = move_toward(velocity.w, 0, SPEED * delta * 10)
		if is_actually_on_floor:
			$human/body1/AnimationPlayer.play("idle")
			$human/body2/AnimationPlayer.play("idle")
	
	# 5. EXECUTE MOVEMENT
	var motion = velocity * delta
	var collision = move_and_collide(motion)
	
	if collision == null:
		position += motion
	else:
		var travel = collision.get_travel() if collision.has_method("get_travel") else Vector4.ZERO
		var normal = collision.get_normal()
		
		
		position += travel
		
		
		
		var dot = velocity.x * normal.x + velocity.y * normal.y + velocity.z * normal.z + velocity.w * normal.w
		
		
		if dot < 0:
			velocity = velocity - (normal * dot)
			
			
			position += (normal * 0.001)
	
	

func _input(event: InputEvent) -> void:
	
	
	
	if event.is_action_pressed("show_mouse"):
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if event is InputEventJoypadMotion:
		# Axis 2 is usually Right Stick Horizontal (X), Axis 3 is Right Stick Vertical (Y)
		# Check your specific controller mappings in Project Settings -> Input Map
		if event.axis == JOY_AXIS_RIGHT_X:
			if abs(event.axis_value) > 0.1: # Deadzone
				_rotate_cam_yaw(event.axis_value * sens * 0.5)
		
	
	
	
	
	var is_valid_motion = event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED
	var is_valid_drag = event is InputEventScreenDrag and event.index == 0
	
	if is_valid_motion or is_valid_drag:
		_rotate_cam_yaw(-event.relative.x * sens)
		_apply_camera_pitch(-event.relative.y * sens)



func _rotate_cam_yaw(amount: float) -> void:
	cam_yaw += amount
	_update_camera_basis()

func _apply_camera_pitch(delta_pitch: float) -> void:
	cam_pitch = clamp(cam_pitch + delta_pitch, deg_to_rad(-30), deg_to_rad(60))
	_update_camera_basis()




func _update_camera_basis() -> void:
	
	pivot.basis.x = Vector4(1, 0, 0, 0)
	pivot.basis.y = Vector4(0, 1, 0, 0)
	pivot.basis.z = Vector4(0, 0, 1, 0)
	pivot.basis.w = Vector4(0, 0, 0, 1)
	
	
	var cy = cos(cam_yaw)
	var sy = sin(cam_yaw)
	
	# 3. Apply Yaw to Pivot (Camera)
	pivot.basis.x = Vector4(cy, 0, sy, 0)
	pivot.basis.z = Vector4(-sy, 0, cy, 0)
	
	
	
	
	
	
	

func _set_camera_basis_from_angle() -> void :
	if use_ground_view:
		$Camera_Controller/Camera_Target/Camera4D.rotation = AABB(Vector3.ZERO, Vector3(0, PI * -0.5, 0))
		$Camera_Controller/Camera_Target/Camera4D2.rotation = AABB(Vector3.ZERO, Vector3(0, PI * -0.5, 0))
		$human/body1.visible = false
		$human/body2.visible = true
		$MeshInstance4D.visible = true
		$Camera_Controller/Camera_Target/Camera4D.scale = Vector4(1, 1, 1, 1)
		$Camera_Controller/Camera_Target/Camera4D2.scale = Vector4(1, 1, 1, 1)
	else:
		$Camera_Controller/Camera_Target/Camera4D.rotation = AABB(Vector3.ZERO, Vector3.ZERO)
		$Camera_Controller/Camera_Target/Camera4D2.rotation = AABB(Vector3.ZERO, Vector3.ZERO)
		$human/body1.visible = true
		$human/body2.visible = false
		$MeshInstance4D.visible = false
		$Camera_Controller/Camera_Target/Camera4D.scale = Vector4(2.494, 1, 2.494, 1)
		$Camera_Controller/Camera_Target/Camera4D2.scale = Vector4(2.494, 1, 2.494, 1)


func _on_area_4d_body_exited_area(body: PhysicsBody4D) -> void:
	pass # Replace with function body.


func perform_attack_check() -> void:
	for target in get_tree().get_nodes_in_group("enemy"):
		if is_instance_valid(target):
			var distance = global_position.distance_to(target.global_position)
			if distance <= attack_range:
				if "health" in target and !hit:
					target.health -= 1
				if "hits" in target and !hit:
					target.hits += 1
				vibrate_sword_attack()
	
	
	hit = true
	await get_tree().create_timer(0.1).timeout
	hit = false

func vibrate_land(impact_strength: float = 0.5) -> void:
	# Clamp impact_strength between 0.0 (soft hop) and 1.0 (heavy fall)
	var strength = clamp(impact_strength, 0.0, 1.0)
	Input.start_joy_vibration(device_id, strength * 0.2, strength * 0.7, 0.09)

# 1. Attacking with a sword (Crisp, quick whoosh and follow-through)
func vibrate_sword_attack() -> void:
	Input.start_joy_vibration(device_id, 0.4, 0.1, 0.12)

func vibrate_jump() -> void:
	Input.start_joy_vibration(device_id, 0.25, 0.1, 0.06)

func _set_rumble(intensity: float) -> void:
	Input.start_joy_vibration(device_id, intensity * 0.7, intensity, 0.1)

func _set_escalating_rumble(progress: float) -> void:
	# Starts with heavy gravity pull, adds intense high-frequency tearing near the end
	var strong = progress
	var weak = pow(progress, 2)
	Input.start_joy_vibration(device_id, weak, strong, 0.1)

func _set_high_freq_ramp(intensity: float) -> void:
	Input.start_joy_vibration(device_id, intensity, intensity * 0.3, 0.1)
