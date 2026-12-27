extends CharacterBody4D

var device_id: int = 0
var double := false
@export var max_health := 500
var health := max_health
var boss_state := "Start"
@onready var animation_player: AnimationPlayer = $AnimationPlayer
@onready var character_body_4d_2: player = $"../CharacterBody4D2"
@onready var bullet: Node4D = $gun/bullet
var has_hit: bool = false
var nuke_pos_choosen: bool = false
var black_hole_pos_choosen: bool = false
var teleported: bool = false
@onready var lasers := get_tree().get_nodes_in_group("enemy_lasers") 
@onready var particles := get_tree().get_nodes_in_group("particle") 
@onready var nukes := get_tree().get_nodes_in_group("nuke") 
@onready var bound_one: Node4D = $teleport_range/teleport_range2
@onready var bound_two: Node4D = $teleport_range/teleport_range3
var nuke_1_pos: Vector4
var nuke_2_pos: Vector4
var nuke_3_pos: Vector4
var nuke_4_pos: Vector4
var nuke_5_pos: Vector4
@onready var black_hole: Node4D = $black_hole
var velocity: Vector4 = Vector4.ZERO
static var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity") as float
const MINION_SCENE = preload("res://minion.tscn")
var minion_cooldown := false
var minions := 0
var stop_minion_spawning := false
@onready var animation_tree: AnimationTree = $AnimationTree
@onready var state_playback = $AnimationTree.get("parameters/playback")
var next_attack
var active_minions: Array = []
var hits := 0
# Get the active node directly from your state machine graph


const ALL_ATTACK_STATES = ["Teleport", "Gun", "black_hole", "laser", "particles", "melee", "nuke", "minions"]

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	animation_tree.active = true


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	if health <= 250:
		double = true
	_start_boss_phase_loop()
	var is_actually_on_floor = is_on_floor()
	if is_actually_on_floor:
		if velocity.y < 0:
			velocity.y = -0.1
			
	else:
		velocity.y -= gravity * delta
	
	$"../Label".text = str("Boss health: ", health)
	boss_state = state_playback.get_current_node()
	if !boss_state == "minions":
		clear_all_minions()
	if Input.is_action_just_pressed("test_boss_state"):
		animation_player.play("choose_phase")
	match boss_state:
			"Gun":
				$gun/bullet/AudioStreamPlayer.play()
				$gun/bullet/Trail4D.emitting = true
				$laser/AudioStreamPlayer.stop()
				$gun.visible = true
				$MeshInstance4D2.visible = true
				$laser.visible = false
				$particles.visible = false
				$nuke.visible = false
				$black_hole.visible = false
				$melee.visible = false
				$spawner.visible = false
				$teleport.visible = false
				nuke_pos_choosen = false
				black_hole_pos_choosen = false
				stop_minion_spawning = false
				minion_cooldown = false
				teleported = false
				# 1. Calculate 4D direction to player
				var current_pos: Vector4 = global_position
				var target_pos: Vector4 = character_body_4d_2.global_position
				var dir_to_player: Vector4 = (target_pos - current_pos)
				var turn_speed := 1
				
				if dir_to_player.length_squared() < 0.0001:
					return
					
				dir_to_player = dir_to_player.normalized()
				var target_forward: Vector4 = -dir_to_player # Assuming -Z is local forward
				
				# 2. Extract current forward vector from the basis (-Z axis)
				var current_forward: Vector4 = -basis.z
				
				# 3. Manually step toward the target forward using a clamped distance (no lerp, no move_toward)
				var diff: Vector4 = target_forward - current_forward
				var max_step: float = turn_speed * delta
				
				if diff.length() <= max_step:
					current_forward = target_forward
				else:
					current_forward = (current_forward + diff.normalized() * max_step).normalized()
					
				var forward_z: Vector4 = -current_forward
				
				# 4. Rebuild the orthogonal 4D basis axes around the updated forward vector
				var up_y: Vector4 = Vector4(0, 1, 0, 0)
				if abs(up_y.dot(forward_z)) > 0.99:
					up_y = Vector4(1, 0, 0, 0)
					
				up_y = (up_y - forward_z * up_y.dot(forward_z)).normalized()
				
				var right_x: Vector4 = Vector4(up_y.y * forward_z.z - up_y.z * forward_z.y, 0, 0, 0)
				if right_x.length_squared() < 0.0001:
					right_x = Vector4(1, 0, 0, 0)
				right_x = (right_x - forward_z * right_x.dot(forward_z) - up_y * right_x.dot(up_y)).normalized()
				
				var ana_w: Vector4 = Vector4(0, 0, 0, 1)
				ana_w = (ana_w - forward_z * forward_z.dot(ana_w) - up_y * up_y.dot(ana_w) - right_x * right_x.dot(ana_w)).normalized()
				
				# 5. Apply the projection basis to rotate the enemy smoothly
				basis = Projection(right_x, up_y, forward_z, ana_w)
				$".".scale = Vector4(1, 2.524, 1, 1)
				await get_tree().create_timer(1).timeout
			"laser":
				$gun/bullet/Trail4D.emitting = false
				$laser/AudioStreamPlayer.play()
				$MeshInstance4D2.visible = false
				$gun.visible = false
				$laser.visible = true
				$particles.visible = false
				$nuke.visible = false
				$black_hole.visible = false
				$melee.visible = false
				$spawner.visible = false
				$teleport.visible = false
				nuke_pos_choosen = false
				black_hole_pos_choosen = false
				stop_minion_spawning = false
				minion_cooldown = false
				teleported = false
				$".".scale = Vector4(1, 2.524, 1, 1)
				$".".global_position = Vector4(0, 1.762, 0, 0)
				$".".rotation_degrees = AABB(Vector3.ZERO, Vector3.ZERO)
			"particles":
				$gun/bullet/Trail4D.emitting = false
				$laser/AudioStreamPlayer.stop()
				$MeshInstance4D2.visible = false
				$particles.visible = true
				$gun.visible = false
				$laser.visible = false
				$nuke.visible = false
				$black_hole.visible = false
				$melee.visible = false
				$spawner.visible = false
				$teleport.visible = false
				nuke_pos_choosen = false
				black_hole_pos_choosen = false
				stop_minion_spawning = false
				minion_cooldown = false
				teleported = false
				var speed: float = 3.0
				var current_pos: Vector4 = global_position
				var target_pos: Vector4 = character_body_4d_2.global_position
				var dir_to_player: Vector4 = (target_pos - current_pos)
				
				# Lock the Y axis so the boss stays at its current height
				dir_to_player.y = 0.0
				
				if dir_to_player.length_squared() > 0.0001:
					var distance = dir_to_player.length()
					dir_to_player = dir_to_player.normalized()
					
					# Only move if it's outside the stopping distance
					if distance > 2.0:
						global_position += dir_to_player * speed * delta
				$".".scale = Vector4(1, 2.524, 1, 1)
			"nuke":
				$gun/bullet/Trail4D.emitting = false
				$laser/AudioStreamPlayer.stop()
				$MeshInstance4D2.visible = false
				$nuke.visible = true
				$gun.visible = false
				$laser.visible = false
				$particles.visible = false
				$black_hole.visible = false
				$melee.visible = false
				$spawner.visible = false
				$teleport.visible = false
				black_hole_pos_choosen = false
				teleported = false
				stop_minion_spawning = false
				minion_cooldown = false
				if !nuke_pos_choosen:
					nuke_pos_choosen = true
					
					randomize_nukes()
					$nuke/pos.global_position = nuke_1_pos
					$nuke/pos2.global_position = nuke_2_pos
					$nuke/pos3.global_position = nuke_3_pos
					$nuke/pos4.global_position = nuke_4_pos
					$nuke/pos5.global_position = nuke_5_pos
					
					
					await get_tree().create_timer(0.5).timeout
					$nuke/pos5/Explosion4D.play()
					$nuke/pos4/Explosion4D.play()
					$nuke/pos3/Explosion4D.play()
					$nuke/pos2/Explosion4D.play()
					$nuke/pos/Explosion4D.play()
					$nuke/pos5/AudioStreamPlayer.play()
					$nuke/pos4/AudioStreamPlayer.play()
					$nuke/pos3/AudioStreamPlayer.play()
					$nuke/pos2/AudioStreamPlayer.play()
					$nuke/pos/AudioStreamPlayer.play()
					await get_tree().create_timer(0.5).timeout
					nuke_pos_choosen = false
				$".".scale = Vector4(1, 2.524, 1, 1)
				$".".global_position = Vector4(0, 1.762, 0, 0)
				$".".rotation_degrees = AABB(Vector3.ZERO, Vector3.ZERO)
			"black_hole":
				$gun/bullet/Trail4D.emitting = false
				$laser/AudioStreamPlayer.stop()
				$MeshInstance4D2.visible = false
				$black_hole.visible = true
				$gun.visible = false
				$laser.visible = false
				$particles.visible = false
				$nuke.visible = false
				$melee.visible = false
				$spawner.visible = false
				$teleport.visible = false
				nuke_pos_choosen = false
				teleported = false
				stop_minion_spawning = false
				minion_cooldown = false
				if !black_hole_pos_choosen:
					black_hole_pos_choosen = true
					teleport_to_random_marker_range()
				var pull_speed: float = 8.0
				var current_pos: Vector4 = character_body_4d_2.global_position
				var target_pos: Vector4 = black_hole.global_position
				
				var dir_to_target: Vector4 = (target_pos - current_pos)
				var distance = dir_to_target.length()
				
				# Only pull if it's not already right on top of the target (prevents jitter)
				if distance > 0.1:
					dir_to_target = dir_to_target.normalized()
					character_body_4d_2.global_position += dir_to_target * pull_speed * delta
				$".".scale = Vector4(1, 2.524, 1, 1)
				$".".global_position = Vector4(0, 1.762, 0, 0)
				$".".rotation_degrees = AABB(Vector3.ZERO, Vector3.ZERO)
			"melee":
				$gun/bullet/Trail4D.emitting = false
				$laser/AudioStreamPlayer.stop()
				$MeshInstance4D2.visible = false
				$melee.visible = true
				$gun.visible = false
				$laser.visible = false
				$particles.visible = false
				$nuke.visible = false
				$black_hole.visible = false
				$spawner.visible = false
				$teleport.visible = false
				nuke_pos_choosen = false
				black_hole_pos_choosen = false
				stop_minion_spawning = false
				minion_cooldown = false
				teleported = false
				var speed: float = 3.0
				var current_pos: Vector4 = global_position
				var target_pos: Vector4 = character_body_4d_2.global_position
				var dir_to_player: Vector4 = (target_pos - current_pos)
				
				# Lock the Y axis so the boss stays at its current height
				dir_to_player.y = 0.0
				
				if dir_to_player.length_squared() > 0.0001:
					var distance = dir_to_player.length()
					dir_to_player = dir_to_player.normalized()
					
					# Only move if it's outside the stopping distance
					if distance > 2.0:
						global_position += dir_to_player * speed * delta
				var turn_speed := 1
				
				if dir_to_player.length_squared() < 0.0001:
					return
					
				dir_to_player = dir_to_player.normalized()
				var target_forward: Vector4 = -dir_to_player # Assuming -Z is local forward
				
				# 2. Extract current forward vector from the basis (-Z axis)
				var current_forward: Vector4 = -basis.z
				
				# 3. Manually step toward the target forward using a clamped distance (no lerp, no move_toward)
				var diff: Vector4 = target_forward - current_forward
				var max_step: float = turn_speed * delta
				
				if diff.length() <= max_step:
					current_forward = target_forward
				else:
					current_forward = (current_forward + diff.normalized() * max_step).normalized()
					
				var forward_z: Vector4 = -current_forward
				
				# 4. Rebuild the orthogonal 4D basis axes around the updated forward vector
				var up_y: Vector4 = Vector4(0, 1, 0, 0)
				if abs(up_y.dot(forward_z)) > 0.99:
					up_y = Vector4(1, 0, 0, 0)
				
				up_y = (up_y - forward_z * up_y.dot(forward_z)).normalized()
				
				var right_x: Vector4 = Vector4(up_y.y * forward_z.z - up_y.z * forward_z.y, 0, 0, 0)
				if right_x.length_squared() < 0.0001:
					right_x = Vector4(1, 0, 0, 0)
				right_x = (right_x - forward_z * right_x.dot(forward_z) - up_y * right_x.dot(up_y)).normalized()
				
				var ana_w: Vector4 = Vector4(0, 0, 0, 1)
				ana_w = (ana_w - forward_z * forward_z.dot(ana_w) - up_y * up_y.dot(ana_w) - right_x * right_x.dot(ana_w)).normalized()
				
				# 5. Apply the projection basis to rotate the enemy smoothly
				basis = Projection(right_x, up_y, forward_z, ana_w)
				$".".scale = Vector4(1, 2.524, 1, 1)
			"Teleport":
				$gun/bullet/Trail4D.emitting = false
				$laser/AudioStreamPlayer.stop()
				$MeshInstance4D2.visible = false
				$teleport.visible = true
				$gun.visible = false
				$laser.visible = false
				$particles.visible = false
				$nuke.visible = false
				$black_hole.visible = false
				$melee.visible = false
				$spawner.visible = false
				nuke_pos_choosen = false
				black_hole_pos_choosen = false
				stop_minion_spawning = false
				minion_cooldown = false
				if !teleported:
					teleported = true
					var teleport_position := get_random_vector4_for_teleport()
					global_position = teleport_position
					await get_tree().create_timer(1.0).timeout
					teleported = false
				$".".scale = Vector4(1, 2.524, 1, 1)
				$".".rotation_degrees = AABB(Vector3.ZERO, Vector3.ZERO)
			"minions":
				$gun/bullet/Trail4D.emitting = false
				$laser/AudioStreamPlayer.stop()
				$MeshInstance4D2.visible = false
				$spawner.visible = true
				$gun.visible = false
				$laser.visible = false
				$particles.visible = false
				$nuke.visible = false
				$black_hole.visible = false
				$melee.visible = false
				$teleport.visible = false
				nuke_pos_choosen = false
				black_hole_pos_choosen = false
				teleported = false
				#if minions == 0 and stop_minion_spawning:
					#stop_minion_spawning = false
					#animation_player.play("blank_slate_to_stop_minion_spawning")
				$".".scale = Vector4(1, 2.524, 1, 1)
				$".".global_position = Vector4(0, 1.762, 0, 0)
				$".".rotation_degrees = AABB(Vector3.ZERO, Vector3.ZERO)
				if stop_minion_spawning:
					return
				if !minion_cooldown:
					minion_cooldown = true
					spawn_minion()
					minions += 1
					await get_tree().create_timer(1.0).timeout
					minion_cooldown = false
					if minions == 10:
						stop_minion_spawning = true
					return
				
	if has_hit:
		return
	if $gun.visible:
		if character_body_4d_2 and bullet.global_position.distance_to(character_body_4d_2.global_position) < 1.5:
			if "health" in character_body_4d_2:
				if double:
					character_body_4d_2.health -= 20
				else:
					character_body_4d_2.health -= 10
				vibrate_gun_hit()
				print("ouch", character_body_4d_2.health)
				has_hit = true
				await get_tree().create_timer(1).timeout
				has_hit = false
	if $laser.visible:
		for laser in lasers:
			
			
			var laser_pos = laser.global_position
			var player_pos = character_body_4d_2.global_position
			
			# Calculate absolute distance on each axis individually
			var diff_x = abs(laser_pos.x - player_pos.x)
			var diff_y = abs(laser_pos.y - player_pos.y)
			var diff_z = abs(laser_pos.z - player_pos.z)
			var diff_w = abs(laser_pos.w - player_pos.w)
			
			# Check your custom 4D dimensions constraints
			if diff_x < 1.5 and diff_z < 1.5 and diff_y < 6.0 and diff_w < 12.0:
				if "health" in character_body_4d_2:
					if double:
						character_body_4d_2.health -= 20
					else:
						character_body_4d_2.health -= 10
					vibrate_laser_hit()
					print("ouch", character_body_4d_2.health)
					
					has_hit = true
					await get_tree().create_timer(1.0).timeout # Using your 1-second timeout here
					has_hit = false
					
	if $particles.visible:
		for particle in particles:
			
			
			var laser_pos = particle.global_position
			var player_pos = character_body_4d_2.global_position
			
			# Calculate absolute distance on each axis individually
			var diff_x = abs(laser_pos.x - player_pos.x)
			var diff_y = abs(laser_pos.y - player_pos.y)
			var diff_z = abs(laser_pos.z - player_pos.z)
			var diff_w = abs(laser_pos.w - player_pos.w)
			
			# Check your custom 4D dimensions constraints
			if diff_x < 1.5 and diff_z < 1.5 and diff_y < 1.5 and diff_w < 1.5:
				if "health" in character_body_4d_2:
					if double:
						character_body_4d_2.health -= 2
					else:
						character_body_4d_2.health -= 1
					vibrate_poison_inhale()
					print("ouch", character_body_4d_2.health)
					
					has_hit = true
					await get_tree().create_timer(0.2).timeout # Using your 1-second timeout here
					has_hit = false
	if $nuke.visible:
		for nuke in nukes:
			
			
			var nuke_pos = nuke.global_position
			var player_pos = character_body_4d_2.global_position
			
			# Calculate absolute distance on each axis individually
			var diff_x = abs(nuke_pos.x - player_pos.x)
			var diff_y = abs(nuke_pos.y - player_pos.y)
			var diff_z = abs(nuke_pos.z - player_pos.z)
			var diff_w = abs(nuke_pos.w - player_pos.w)
			
			# Check your custom 4D dimensions constraints
			if diff_x < 2 and diff_z < 2 and diff_y < 2 and diff_w < 2:
				if "health" in character_body_4d_2:
					if double:
						character_body_4d_2.health -= 40
					else:
						character_body_4d_2.health -= 20
					vibrate_nuke_hit()
					print("nuclear_ouch", character_body_4d_2.health)
					
					has_hit = true
					await get_tree().create_timer(1.0).timeout # Using your 1-second timeout here
					has_hit = false
	if $black_hole.visible:
		if character_body_4d_2 and black_hole.global_position.distance_to(character_body_4d_2.global_position) < 2:
			if "health" in character_body_4d_2:
				if double:
					character_body_4d_2.health -= 170
				else:
					character_body_4d_2.health -= 85
				vibrate_black_hole()
				print("time_bending-ouch", character_body_4d_2.health)
				has_hit = true
				await get_tree().create_timer(2.5).timeout
				has_hit = false
	if $melee.visible:
		if character_body_4d_2 and global_position.distance_to(character_body_4d_2.global_position) < 2.5:
			if "health" in character_body_4d_2:
				if double:
					character_body_4d_2.health -= 50
				else:
					character_body_4d_2.health -= 25
				vibrate_sword_hit()
				print("slashing-ouch", character_body_4d_2.health)
				has_hit = true
				await get_tree().create_timer(1).timeout
				has_hit = false
	if $teleport.visible:
		if character_body_4d_2 and global_position.distance_to(character_body_4d_2.global_position) < 2:
			if "health" in character_body_4d_2:
				if double:
					character_body_4d_2.health -= 50
				else:
					character_body_4d_2.health -= 25
				vibrate_warp()
				print("surprising-ouch", character_body_4d_2.health)
				has_hit = true
				await get_tree().create_timer(1).timeout
				has_hit = false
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


func get_random_vector4() -> Vector4:
	var pos_a = bound_one.global_position
	var pos_b = bound_two.global_position
	var player_pos = character_body_4d_2.global_position
	
	# Generate a random position within 6 units of the player on all axes
	var target_pos = Vector4(
		randf_range(player_pos.x - 6.0, player_pos.x + 6.0),
		randf_range(player_pos.y - 6.0, player_pos.y + 6.0),
		randf_range(player_pos.z - 6.0, player_pos.z + 6.0),
		randf_range(player_pos.w - 6.0, player_pos.w + 6.0)
	)
	
	# Clamp the position so it never goes outside your Marker arena bounds
	target_pos.x = clamp(target_pos.x, min(pos_a.x, pos_b.x), max(pos_a.x, pos_b.x))
	target_pos.y = clamp(target_pos.y, min(pos_a.y, pos_b.y), max(pos_a.y, pos_b.y))
	target_pos.z = clamp(target_pos.z, min(pos_a.z, pos_b.z), max(pos_a.z, pos_b.z))
	target_pos.w = clamp(target_pos.w, min(pos_a.w, pos_b.w), max(pos_a.w, pos_b.w))
	
	return target_pos

func get_random_vector4_for_teleport() -> Vector4:
	var pos_a = bound_one.global_position
	var pos_b = bound_two.global_position
	var player_pos = character_body_4d_2.global_position
	
	# Generate a random position within 6 units of the player on all axes
	var target_pos = Vector4(
		randf_range(player_pos.x - 3, player_pos.x + 3),
		randf_range(player_pos.y - 3, player_pos.y + 3),
		randf_range(player_pos.z - 3, player_pos.z + 3),
		randf_range(player_pos.w - 3, player_pos.w + 3)
	)
	
	# Clamp the position so it never goes outside your Marker arena bounds
	target_pos.x = clamp(target_pos.x, min(pos_a.x, pos_b.x), max(pos_a.x, pos_b.x))
	target_pos.y = clamp(target_pos.y, min(pos_a.y, pos_b.y), max(pos_a.y, pos_b.y))
	target_pos.z = clamp(target_pos.z, min(pos_a.z, pos_b.z), max(pos_a.z, pos_b.z))
	target_pos.w = clamp(target_pos.w, min(pos_a.w, pos_b.w), max(pos_a.w, pos_b.w))
	
	return target_pos

func randomize_nukes() -> void:
	nuke_1_pos = get_random_vector4()
	nuke_2_pos = get_random_vector4()
	nuke_3_pos = get_random_vector4()
	nuke_4_pos = get_random_vector4()
	nuke_5_pos = get_random_vector4()

func teleport_to_random_marker_range() -> void:
	var pos_a = bound_one.global_position
	var pos_b = bound_two.global_position
	
	# Pick a random 4D position strictly between the two nodes
	black_hole.global_position = Vector4(
		randf_range(min(pos_a.x, pos_b.x), max(pos_a.x, pos_b.x)),
		randf_range(min(pos_a.y, pos_b.y), max(pos_a.y, pos_b.y)),
		randf_range(min(pos_a.z, pos_b.z), max(pos_a.z, pos_b.z)),
		randf_range(min(pos_a.w, pos_b.w), max(pos_a.w, pos_b.w))
	)

func spawn_minion() -> void:
	var minion_scene = MINION_SCENE.instantiate()
	add_child(minion_scene)
	minion_scene.global_position = $spawner/spawnerpos/MeshInstance4D7.global_position
	
	# Add this new minion to our tracking list
	active_minions.append(minion_scene)

func _start_boss_phase_loop() -> void:
	if hits == 10:
		hits = 0
		state_playback.travel("next_phase")
		# 2. Pick a random attack state from your array
		next_attack = ALL_ATTACK_STATES.pick_random()
		
		# Optional brief pause or immediate transition to the chosen attack
		state_playback.travel(next_attack)
		print("Boss State: ",boss_state)
		print("Next attack: ", next_attack)
		# Wait 30 seconds
		

func clear_all_minions() -> void:
	for minion_scene in active_minions:
		if is_instance_valid(minion_scene):
			minion_scene.queue_free()
	
	# Clear out the array list so it's empty again
	active_minions.clear()
	
	# Reset your minion counter flags if needed
	minions = 0
	stop_minion_spawning = false
	minion_cooldown = false

func vibrate_gun_hit() -> void:
	Input.start_joy_vibration(device_id, 0.8, 0.9, 0.15)

# 3. Getting hit by a laser (High-pitched, searing buzz)
func vibrate_laser_hit() -> void:
	Input.start_joy_vibration(device_id, 1.0, 0.1, 0.25)

# 4. Breathing in poisonous particles (Irregular, sputtering coughs)
func vibrate_poison_inhale() -> void:
	for i in range(4):
		Input.start_joy_vibration(device_id, 0.5, 0.2, 0.08)
		await get_tree().create_timer(0.18).timeout

# 5. Getting hit by a nuke (Massive initial shockwave followed by a fading rumble)
func vibrate_nuke_hit() -> void:
	Input.start_joy_vibration(device_id, 1.0, 1.0, 0.6)
	await get_tree().create_timer(0.6).timeout
	
	var tween = create_tween()
	tween.tween_method(_set_rumble, 1.0, 0.0, 2.0)

# 6. Getting sucked by a black hole (Escalating pull that builds to a violent peak)
func vibrate_black_hole() -> void:
	var tween = create_tween()
	tween.tween_method(_set_escalating_rumble, 0.0, 1.0, 2.5)
	await tween.finished
	Input.stop_joy_vibration(device_id)

# 7. Getting attacked by a sword (Heavy metallic impact followed by a sharp sting)
func vibrate_sword_hit() -> void:
	Input.start_joy_vibration(device_id, 0.3, 0.9, 0.1)
	await get_tree().create_timer(0.1).timeout
	Input.start_joy_vibration(device_id, 0.9, 0.2, 0.15)

# 8. Warping (Rising hum that snaps off at the teleport)
func vibrate_warp() -> void:
	var tween = create_tween()
	tween.tween_method(_set_high_freq_ramp, 0.1, 0.9, 0.8)
	await tween.finished
	Input.start_joy_vibration(device_id, 0.5, 0.8, 0.1)

# 9. Getting tickled (Rapid, light, erratic flutters)
func vibrate_tickle() -> void:
	for i in range(10):
		var rand_weak = randf_range(0.15, 0.4)
		Input.start_joy_vibration(device_id, rand_weak, 0.0, 0.04)
		await get_tree().create_timer(randf_range(0.05, 0.1)).timeout



# Helper functions for smooth transitions
func _set_rumble(intensity: float) -> void:
	Input.start_joy_vibration(device_id, intensity * 0.7, intensity, 0.1)

func _set_escalating_rumble(progress: float) -> void:
	# Starts with heavy gravity pull, adds intense high-frequency tearing near the end
	var strong = progress
	var weak = pow(progress, 2)
	Input.start_joy_vibration(device_id, weak, strong, 0.1)

func _set_high_freq_ramp(intensity: float) -> void:
	Input.start_joy_vibration(device_id, intensity, intensity * 0.3, 0.1)
