extends Camera3D
class_name CameraDirector

signal transition_started(target_id: String)
signal transition_finished(target_id: String, elapsed_ms: float, max_frame_ms: float)
signal follow_state_changed(active: bool, robot_id: String)

const COLLISION_WORLD := 1
const ORBIT_SENSITIVITY := 0.006

var presets: Dictionary = {}
var current_preset_id := ""
var current_focus := Vector3.ZERO
var gestures_enabled := false
var is_transitioning := false
var camera_state := "uninitialized"
var _last_state_reason := ""
var _transition_target_id := ""
var follow_active := false
var followed_robot_id := ""
var _follow_target: Node3D
var _follow_yaw := 0.0
var _follow_pitch := 0.0
var _follow_distance := 8.0
var _follow_min_distance := 5.2
var _follow_max_distance := 13.5
var _follow_min_pitch := deg_to_rad(18.0)
var _follow_max_pitch := deg_to_rad(68.0)
var _follow_focus_height := 1.0
var _follow_smooth_time := 0.32
var _follow_position_velocity := Vector3.ZERO
var _follow_focus_velocity := Vector3.ZERO
var _tween: Tween
var _transition_started_usec := 0
var _transition_max_frame_ms := 0.0
var _last_frame_ms := 0.0


func load_presets(path := "res://content/camera_presets.json") -> bool:
	if not FileAccess.file_exists(path):
		push_error("Camera presets missing: " + path)
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or not parsed.get("presets", {}) is Dictionary:
		push_error("Camera presets must be a JSON object with a presets object: " + path)
		return false
	presets = parsed["presets"]
	for required in ["översikt", "dörr", "skrivbord", "skrivbord-soder", "arkiv-skrivbord", "arkiv-skrivbord-soder", "robot-follow"]:
		if not presets.has(required):
			push_error("Missing required camera preset: " + required)
			return false
		for key in ["position", "focus", "fov", "transition_time", "easing"]:
			if not presets[required].has(key):
				push_error("Preset %s is missing %s" % [required, key])
				return false
	for key in ["distance", "height", "angle_deg", "focus_height", "min_distance", "max_distance", "min_pitch_deg", "max_pitch_deg", "smooth_time"]:
		if not presets["robot-follow"].has(key):
			push_error("Preset robot-follow is missing %s" % key)
			return false
	return true


func activate_initial(id := "översikt") -> bool:
	if not presets.has(id):
		push_error("Unknown initial camera preset: " + id)
		return false
	var p: Dictionary = presets[id]
	current_preset_id = id
	current_focus = _vec3(p["focus"])
	fov = float(p["fov"])
	global_position = _vec3(p["position"]) if id == "översikt" else _constrain_position(current_focus, _vec3(p["position"]))
	look_at(current_focus, Vector3.UP)
	current = true
	gestures_enabled = id == "översikt"
	follow_active = false
	_follow_target = null
	_set_camera_state("overview" if id == "översikt" else "preset", "initial preset: " + id)
	return true


func capture_state() -> Dictionary:
	return {
		"position": global_position,
		"focus": current_focus,
		"fov": fov,
		"preset_id": current_preset_id,
		"gestures_enabled": gestures_enabled,
		"follow_active": follow_active,
		"follow_target": _follow_target,
		"followed_robot_id": followed_robot_id,
		"follow_yaw": _follow_yaw,
		"follow_pitch": _follow_pitch,
		"follow_distance": _follow_distance,
	}


func transition_to(id: String, reason := "preset selection") -> bool:
	if not presets.has(id):
		push_error("Unknown camera preset: " + id)
		return false
	if id != "robot-follow":
		_clear_follow_state(true)
	var p: Dictionary = presets[id]
	return await _transition_to_pose(
		id,
		_vec3(p["position"]),
		_vec3(p["focus"]),
		float(p["fov"]),
		float(p["transition_time"]),
		String(p["easing"]),
		reason,
	)


func follow_robot(target: Node3D, robot_id: String) -> bool:
	if target == null or not is_instance_valid(target):
		push_error("Cannot follow a missing robot: " + robot_id)
		return false
	var p: Dictionary = presets["robot-follow"]
	if not follow_active:
		_follow_yaw = deg_to_rad(float(p["angle_deg"]))
		var horizontal := float(p["distance"])
		var height := float(p["height"])
		_follow_distance = sqrt(horizontal * horizontal + height * height)
		_follow_pitch = atan2(height, horizontal)
		_follow_min_distance = float(p["min_distance"])
		_follow_max_distance = float(p["max_distance"])
		_follow_min_pitch = deg_to_rad(float(p["min_pitch_deg"]))
		_follow_max_pitch = deg_to_rad(float(p["max_pitch_deg"]))
		_follow_focus_height = float(p["focus_height"])
		_follow_smooth_time = float(p["smooth_time"])
		_follow_position_velocity = Vector3.ZERO
		_follow_focus_velocity = Vector3.ZERO
	var target_focus := target.global_position + Vector3(0.0, _follow_focus_height, 0.0)
	var target_position := _follow_position_for(target_focus)
	var ok := await _transition_to_pose(
		"robot-follow",
		target_position,
		target_focus,
		float(p["fov"]),
		float(p["transition_time"]),
		String(p["easing"]),
		"robot selected: " + robot_id,
	)
	if not ok:
		return false
	_follow_target = target
	follow_active = true
	followed_robot_id = robot_id
	_follow_position_velocity = Vector3.ZERO
	_follow_focus_velocity = Vector3.ZERO
	gestures_enabled = true
	follow_state_changed.emit(true, robot_id)
	return true


func return_to_overview(reason := "overview requested") -> bool:
	_clear_follow_state(true)
	var ok := await transition_to("översikt", reason)
	if not ok:
		return false
	_clear_follow_state(true)
	gestures_enabled = true
	return true


func restore_state(snapshot: Dictionary) -> bool:
	if snapshot.is_empty():
		push_error("Cannot restore an empty camera snapshot")
		return false
	var target: Variant = snapshot.get("follow_target")
	if bool(snapshot.get("follow_active", false)) and target is Node3D and is_instance_valid(target):
		_follow_yaw = float(snapshot["follow_yaw"])
		_follow_pitch = float(snapshot["follow_pitch"])
		_follow_distance = float(snapshot["follow_distance"])
		var preset: Dictionary = presets["robot-follow"]
		var target_focus := (target as Node3D).global_position + Vector3(0.0, _follow_focus_height, 0.0)
		var target_position := _follow_position_for(target_focus)
		var follow_ok := await _transition_to_pose(
			"robot-follow",
			target_position,
			target_focus,
			float(preset["fov"]),
			float(preset["transition_time"]),
			String(preset["easing"]),
			"restore follow camera for " + String(snapshot.get("followed_robot_id", "unknown")),
		)
		if follow_ok:
			_follow_target = target
			follow_active = true
			followed_robot_id = String(snapshot.get("followed_robot_id", ""))
			_follow_position_velocity = Vector3.ZERO
			_follow_focus_velocity = Vector3.ZERO
			gestures_enabled = true
			follow_state_changed.emit(true, followed_robot_id)
		return follow_ok
	var ok := await _transition_to_pose(
		String(snapshot.get("preset_id", "översikt")),
		snapshot["position"],
		snapshot["focus"],
		float(snapshot["fov"]),
		float(presets.get(String(snapshot.get("preset_id", "översikt")), {}).get("transition_time", 0.45)),
		String(presets.get(String(snapshot.get("preset_id", "översikt")), {}).get("easing", "cubic_in_out")),
		"restore previous camera after closing " + String(snapshot.get("preset_id", "unknown")),
	)
	var was_following := follow_active
	_clear_follow_state(false)
	gestures_enabled = bool(snapshot.get("gestures_enabled", false))
	if was_following:
		follow_state_changed.emit(false, "")
	return ok


func _transition_to_pose(id: String, target_position: Vector3, target_focus: Vector3, target_fov: float, duration: float, easing: String, reason: String) -> bool:
	if _tween and _tween.is_running():
		_tween.kill()
	var from_position := global_position
	var from_focus := current_focus
	var from_fov := fov
	if camera_state == "follow":
		_clear_follow_state(true)
	_set_camera_state("transition", "%s -> %s (%s)" % [camera_state, id, reason])
	_transition_max_frame_ms = 0.0
	_transition_started_usec = Time.get_ticks_usec()
	_transition_target_id = id
	is_transitioning = true
	gestures_enabled = false
	transition_started.emit(id)
	_tween = create_tween()
	_tween.set_trans(_transition_curve(easing))
	_tween.set_ease(Tween.EASE_IN_OUT)
	_tween.tween_method(
		func(t: float) -> void:
			_apply_pose(from_position, target_position, from_focus, target_focus, from_fov, target_fov, t, id != "översikt", id == "översikt"),
		0.0,
		1.0,
		maxf(0.01, duration),
	)
	await _tween.finished
	if not is_inside_tree():
		return false
	is_transitioning = false
	current_preset_id = id
	current_focus = target_focus
	global_position = target_position if id == "översikt" else _constrain_position(target_focus, target_position)
	look_at(target_focus, Vector3.UP)
	_set_camera_state("follow" if id == "robot-follow" else ("overview" if id == "översikt" else "preset"), "transition complete: " + id)
	var elapsed_ms := float(Time.get_ticks_usec() - _transition_started_usec) / 1000.0
	transition_finished.emit(id, elapsed_ms, _transition_max_frame_ms)
	return true


func _apply_pose(from_position: Vector3, target_position: Vector3, from_focus: Vector3, target_focus: Vector3, from_fov: float, target_fov: float, t: float, constrain_to_world: bool, arc_to_overview: bool) -> void:
	current_focus = from_focus.lerp(target_focus, t)
	var interpolated_position := from_position.lerp(target_position, t)
	if arc_to_overview:
		interpolated_position.y += 14.0 * sin(PI * t)
	global_position = _constrain_position(current_focus, interpolated_position) if constrain_to_world else interpolated_position
	fov = lerpf(from_fov, target_fov, t)
	look_at(current_focus, Vector3.UP)


func orbit_by(delta_pixels: Vector2) -> void:
	if not gestures_enabled or is_transitioning:
		return
	if current_preset_id == "översikt":
		var offset := global_position - current_focus
		var radius := clampf(offset.length(), 20.0, 50.0)
		var yaw := atan2(offset.x, offset.z) - delta_pixels.x * ORBIT_SENSITIVITY
		var pitch := asin(clampf(offset.y / maxf(radius, 0.01), -1.0, 1.0)) + delta_pixels.y * ORBIT_SENSITIVITY
		pitch = clampf(pitch, deg_to_rad(19.0), deg_to_rad(68.0))
		_set_orbit_pose(yaw, pitch, radius)
	elif follow_active and current_preset_id == "robot-follow":
		_follow_yaw -= delta_pixels.x * ORBIT_SENSITIVITY
		_follow_pitch = clampf(_follow_pitch + delta_pixels.y * ORBIT_SENSITIVITY, _follow_min_pitch, _follow_max_pitch)


func zoom_overview_to(distance: float) -> void:
	if not gestures_enabled or is_transitioning:
		return
	if current_preset_id == "översikt":
		var offset := global_position - current_focus
		var radius := clampf(distance, 20.0, 50.0)
		var yaw := atan2(offset.x, offset.z)
		var pitch := asin(clampf(offset.y / maxf(offset.length(), 0.01), -1.0, 1.0))
		_set_orbit_pose(yaw, pitch, radius)
	elif follow_active and current_preset_id == "robot-follow":
		_follow_distance = clampf(distance, _follow_min_distance, _follow_max_distance)


func _set_orbit_pose(yaw: float, pitch: float, radius: float) -> void:
	var horizontal := cos(pitch) * radius
	var desired := current_focus + Vector3(sin(yaw) * horizontal, sin(pitch) * radius, cos(yaw) * horizontal)
	global_position = _constrain_position(current_focus, desired)
	look_at(current_focus, Vector3.UP)


func _follow_position_for(focus: Vector3) -> Vector3:
	var horizontal := cos(_follow_pitch) * _follow_distance
	var offset := Vector3(sin(_follow_yaw) * horizontal, sin(_follow_pitch) * _follow_distance, cos(_follow_yaw) * horizontal)
	return _constrain_position(focus, focus + offset)


func _smooth_damp_vector(current_value: Vector3, target_value: Vector3, velocity: Vector3, smooth_time: float, delta: float) -> Array[Vector3]:
	var omega := 2.0 / maxf(0.01, smooth_time)
	var x := omega * delta
	var decay := 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var change := current_value - target_value
	var temp := (velocity + omega * change) * delta
	var new_velocity := (velocity - omega * temp) * decay
	var result := target_value + (change + temp) * decay
	return [result, new_velocity]


func _clear_follow_state(emit_signal := false) -> void:
	var was_following := follow_active
	follow_active = false
	_follow_target = null
	followed_robot_id = ""
	_follow_position_velocity = Vector3.ZERO
	_follow_focus_velocity = Vector3.ZERO
	if emit_signal and was_following:
		follow_state_changed.emit(false, "")


func _set_camera_state(next_state: String, reason: String) -> void:
	var previous_state := camera_state
	if previous_state == next_state and _last_state_reason == reason:
		return
	camera_state = next_state
	_last_state_reason = reason
	if OS.is_debug_build():
		print("[CameraState] from=%s to=%s reason=%s frame=%d position=%s focus=%s" % [previous_state, next_state, reason, Engine.get_process_frames(), global_position, current_focus])


func _constrain_position(focus: Vector3, desired: Vector3) -> Vector3:
	var result := desired
	if get_world_3d() != null:
		var from := focus + Vector3(0.0, 0.24, 0.0)
		var query := PhysicsRayQueryParameters3D.create(from, desired, COLLISION_WORLD)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			result = hit["position"] + hit["normal"] * 0.62
	result.y = maxf(result.y, 0.72)
	return result


func _process(delta: float) -> void:
	_last_frame_ms = delta * 1000.0
	if _last_frame_ms > 33.0 and OS.is_debug_build():
		print("[FrameSpike] frame=%d delta_ms=%.2f state=%s preset=%s transition=%s transition_target=%s follow=%s target=%s reason=%s position=%s focus=%s" % [Engine.get_process_frames(), _last_frame_ms, camera_state, current_preset_id, is_transitioning, _transition_target_id, follow_active, followed_robot_id, _last_state_reason, global_position, current_focus])
	if camera_state == "transition" or is_transitioning:
		_transition_max_frame_ms = maxf(_transition_max_frame_ms, _last_frame_ms)
		return
	if camera_state != "follow" or not follow_active or current_preset_id != "robot-follow":
		return
	if not is_instance_valid(_follow_target):
		push_warning("Follow target disappeared; returning camera to overview")
		_clear_follow_state(true)
		return_to_overview("follow target disappeared")
		return
	var target_focus := _follow_target.global_position + Vector3(0.0, _follow_focus_height, 0.0)
	var desired_position := _follow_position_for(target_focus)
	var next_position := _smooth_damp_vector(global_position, desired_position, _follow_position_velocity, _follow_smooth_time, delta)
	global_position = _constrain_position(target_focus, next_position[0])
	_follow_position_velocity = next_position[1]
	var next_focus := _smooth_damp_vector(current_focus, target_focus, _follow_focus_velocity, _follow_smooth_time, delta)
	current_focus = next_focus[0]
	_follow_focus_velocity = next_focus[1]
	look_at(current_focus, Vector3.UP)


func _transition_curve(value: String) -> Tween.TransitionType:
	match value:
		"sine_in_out": return Tween.TRANS_SINE
		"quadratic_in_out": return Tween.TRANS_QUAD
		"linear": return Tween.TRANS_LINEAR
		_: return Tween.TRANS_CUBIC


func _vec3(value: Array) -> Vector3:
	if value.size() != 3:
		push_error("Camera vector must contain exactly three numbers")
		return Vector3.ZERO
	return Vector3(float(value[0]), float(value[1]), float(value[2]))
