extends Camera3D
class_name CameraDirector

signal transition_started(target_id: String)
signal transition_finished(target_id: String, elapsed_ms: float, max_frame_ms: float)
signal follow_state_changed(active: bool, robot_id: String)
signal camera_limit_changed(section: String, key: String, value: float)

const COLLISION_WALLS := 4
const ORBIT_SENSITIVITY := 0.006

var presets: Dictionary = {}
var camera_limits: Dictionary = {}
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
var _follow_focus_height := 1.0
var _follow_smooth_time := 0.32
var _follow_position_velocity := Vector3.ZERO
var _follow_focus_velocity := Vector3.ZERO
var _overview_pan := Vector2.ZERO
var _overview_yaw_offset_deg := 0.0
var _overview_tilt_deg := 52.0
var _overview_distance := 56.0
var _wall_clamp_active := false
var _wall_clamp_id := ""
var _tween: Tween
var _transition_started_usec := 0
var _transition_max_frame_ms := 0.0
var _last_frame_ms := 0.0


func load_presets(path := "res://content/camera_presets.json") -> bool:
	if not FileAccess.file_exists(path):
		push_error("Camera presets missing: " + path)
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or not parsed.get("presets", {}) is Dictionary or not parsed.get("camera_limits", {}) is Dictionary:
		push_error("Camera preset file must contain presets and camera_limits objects: " + path)
		return false
	presets = parsed["presets"]
	camera_limits = parsed["camera_limits"]
	for required in ["översikt", "dörr", "skrivbord", "skrivbord-soder", "arkiv-skrivbord", "arkiv-skrivbord-soder", "robot-follow"]:
		if not presets.has(required):
			push_error("Missing required camera preset: " + required)
			return false
		for key in ["position", "focus", "fov", "transition_time", "easing"]:
			if not presets[required].has(key):
				push_error("Preset %s is missing %s" % [required, key])
				return false
	for group in ["overview", "follow", "walls", "debug_ranges"]:
		if not camera_limits.has(group) or not camera_limits[group] is Dictionary:
			push_error("Camera limits are missing group %s" % group)
			return false
	for key in ["base_yaw_deg", "yaw_limit_deg", "min_tilt_deg", "max_tilt_deg", "default_tilt_deg", "min_distance", "max_distance", "default_distance", "pan_extent_x", "pan_extent_z"]:
		if not camera_limits["overview"].has(key):
			push_error("Overview camera limits are missing %s" % key)
			return false
	for key in ["min_distance", "max_distance", "default_horizontal_distance", "default_height", "default_yaw_deg", "focus_height", "smooth_time"]:
		if not camera_limits["follow"].has(key):
			push_error("Follow camera limits are missing %s" % key)
			return false
	for key in ["fade_opacity", "fade_duration", "hysteresis_seconds", "collision_release_opacity"]:
		if not camera_limits["walls"].has(key):
			push_error("Wall fade settings are missing %s" % key)
			return false
	for key in ["overview.min_tilt_deg", "overview.max_tilt_deg", "overview.default_tilt_deg", "overview.yaw_limit_deg", "overview.min_distance", "overview.max_distance", "overview.default_distance", "overview.pan_extent_x", "overview.pan_extent_z", "follow.min_distance", "follow.max_distance", "walls.fade_opacity", "walls.fade_duration", "walls.hysteresis_seconds", "walls.collision_release_opacity"]:
		if not camera_limits["debug_ranges"].has(key) or not camera_limits["debug_ranges"][key] is Array or camera_limits["debug_ranges"][key].size() != 3:
			push_error("Camera tuning range is missing or malformed: " + key)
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
	if id == "översikt":
		_reset_overview_values()
		_apply_overview_pose()
	else:
		global_position = _constrain_position(current_focus, _vec3(p["position"]))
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


func set_camera_limit(section: String, key: String, value: float) -> void:
	if not camera_limits.has(section) or not camera_limits[section].has(key):
		push_error("Unknown camera limit: %s.%s" % [section, key])
		return
	var group: Dictionary = camera_limits[section]
	group[key] = value
	if section == "overview":
		if key == "min_tilt_deg":
			group["max_tilt_deg"] = maxf(float(group["max_tilt_deg"]), value)
		if key == "max_tilt_deg":
			group["min_tilt_deg"] = minf(float(group["min_tilt_deg"]), value)
		if key == "min_distance":
			group["max_distance"] = maxf(float(group["max_distance"]), value)
		if key == "max_distance":
			group["min_distance"] = minf(float(group["min_distance"]), value)
		group["default_tilt_deg"] = clampf(float(group["default_tilt_deg"]), float(group["min_tilt_deg"]), float(group["max_tilt_deg"]))
		group["default_distance"] = clampf(float(group["default_distance"]), float(group["min_distance"]), float(group["max_distance"]))
		_overview_tilt_deg = clampf(_overview_tilt_deg, float(group["min_tilt_deg"]), float(group["max_tilt_deg"]))
		_follow_pitch = clampf(_follow_pitch, deg_to_rad(float(group["min_tilt_deg"])), deg_to_rad(float(group["max_tilt_deg"])))
		_overview_distance = clampf(_overview_distance, float(group["min_distance"]), float(group["max_distance"]))
		if key == "default_tilt_deg":
			_overview_tilt_deg = float(group["default_tilt_deg"])
		if key == "default_distance":
			_overview_distance = float(group["default_distance"])
		_overview_pan.x = clampf(_overview_pan.x, -float(group["pan_extent_x"]), float(group["pan_extent_x"]))
		_overview_pan.y = clampf(_overview_pan.y, -float(group["pan_extent_z"]), float(group["pan_extent_z"]))
		if current_preset_id == "översikt" and not is_transitioning:
			_apply_overview_pose()
	if section == "follow":
		_follow_distance = clampf(_follow_distance, float(group["min_distance"]), float(group["max_distance"]))
		_follow_min_distance = float(group["min_distance"])
		_follow_max_distance = float(group["max_distance"])
		_follow_smooth_time = float(group["smooth_time"])
	camera_limit_changed.emit(section, key, float(group[key]))


func transition_to(id: String, reason := "preset selection") -> bool:
	if not presets.has(id):
		push_error("Unknown camera preset: " + id)
		return false
	if id != "robot-follow":
		_clear_follow_state(true)
	var p: Dictionary = presets[id]
	var target_focus := _vec3(p["focus"])
	var target_position := _vec3(p["position"])
	if id == "översikt":
		_reset_overview_values()
		target_focus = _overview_home_focus()
		target_position = _overview_position(target_focus)
	return await _transition_to_pose(
		id,
		target_position,
		target_focus,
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
	var follow_limits: Dictionary = camera_limits["follow"]
	var overview_limits: Dictionary = camera_limits["overview"]
	if not follow_active:
		_follow_yaw = deg_to_rad(float(follow_limits["default_yaw_deg"]))
		var horizontal := float(follow_limits["default_horizontal_distance"])
		var height := float(follow_limits["default_height"])
		_follow_distance = sqrt(horizontal * horizontal + height * height)
		_follow_pitch = clampf(atan2(height, horizontal), deg_to_rad(float(overview_limits["min_tilt_deg"])), deg_to_rad(float(overview_limits["max_tilt_deg"])))
		_follow_min_distance = float(follow_limits["min_distance"])
		_follow_max_distance = float(follow_limits["max_distance"])
		_follow_focus_height = float(follow_limits["focus_height"])
		_follow_smooth_time = float(follow_limits["smooth_time"])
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
		var limits: Dictionary = camera_limits["overview"]
		var yaw_limit := float(limits["yaw_limit_deg"])
		_overview_yaw_offset_deg = clampf(_overview_yaw_offset_deg - rad_to_deg(delta_pixels.x * ORBIT_SENSITIVITY), -yaw_limit, yaw_limit)
		_overview_tilt_deg = clampf(_overview_tilt_deg + rad_to_deg(delta_pixels.y * ORBIT_SENSITIVITY), float(limits["min_tilt_deg"]), float(limits["max_tilt_deg"]))
		_apply_overview_pose()
	elif follow_active and current_preset_id == "robot-follow":
		_follow_yaw -= delta_pixels.x * ORBIT_SENSITIVITY
		var overview_limits: Dictionary = camera_limits["overview"]
		_follow_pitch = clampf(_follow_pitch + delta_pixels.y * ORBIT_SENSITIVITY, deg_to_rad(float(overview_limits["min_tilt_deg"])), deg_to_rad(float(overview_limits["max_tilt_deg"])))


func zoom_overview_to(distance: float) -> void:
	if not gestures_enabled or is_transitioning:
		return
	if current_preset_id == "översikt":
		var limits: Dictionary = camera_limits["overview"]
		_overview_distance = clampf(distance, float(limits["min_distance"]), float(limits["max_distance"]))
		_apply_overview_pose()
	elif follow_active and current_preset_id == "robot-follow":
		_follow_distance = clampf(distance, _follow_min_distance, _follow_max_distance)


func pan_overview_by(delta_pixels: Vector2, viewport_height: float) -> void:
	if not gestures_enabled or is_transitioning or current_preset_id != "översikt" or viewport_height <= 0.0:
		return
	var yaw := deg_to_rad(float(camera_limits["overview"]["base_yaw_deg"]) + _overview_yaw_offset_deg)
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var forward := Vector3(sin(yaw), 0.0, cos(yaw))
	var world_per_pixel := 2.0 * _overview_distance * tan(deg_to_rad(fov * 0.5)) / viewport_height
	var world_delta := right * (-delta_pixels.x * world_per_pixel) + forward * (delta_pixels.y * world_per_pixel)
	var limits: Dictionary = camera_limits["overview"]
	var pan_extent := Vector2(float(limits["pan_extent_x"]), float(limits["pan_extent_z"]))
	_overview_pan.x = clampf(_overview_pan.x + world_delta.x, -pan_extent.x, pan_extent.x)
	_overview_pan.y = clampf(_overview_pan.y + world_delta.z, -pan_extent.y, pan_extent.y)
	_apply_overview_pose()


func _reset_overview_values() -> void:
	var limits: Dictionary = camera_limits["overview"]
	_overview_pan = Vector2.ZERO
	_overview_yaw_offset_deg = 0.0
	_overview_tilt_deg = float(limits["default_tilt_deg"])
	_overview_distance = float(limits["default_distance"])


func _overview_home_focus() -> Vector3:
	return _vec3(presets["översikt"]["focus"])


func _overview_position(focus: Vector3) -> Vector3:
	var limits: Dictionary = camera_limits["overview"]
	var yaw := deg_to_rad(float(limits["base_yaw_deg"]) + _overview_yaw_offset_deg)
	var tilt := deg_to_rad(_overview_tilt_deg)
	var horizontal := cos(tilt) * _overview_distance
	var offset := Vector3(sin(yaw) * horizontal, sin(tilt) * _overview_distance, cos(yaw) * horizontal)
	return focus + offset


func _apply_overview_pose() -> void:
	current_focus = _overview_home_focus() + Vector3(_overview_pan.x, 0.0, _overview_pan.y)
	global_position = _overview_position(current_focus)
	look_at(current_focus, Vector3.UP)


func _follow_position_for(focus: Vector3) -> Vector3:
	return _constrain_position(focus, _follow_position_unconstrained(focus))


func _follow_position_unconstrained(focus: Vector3) -> Vector3:
	var horizontal := cos(_follow_pitch) * _follow_distance
	var offset := Vector3(sin(_follow_yaw) * horizontal, sin(_follow_pitch) * _follow_distance, cos(_follow_yaw) * horizontal)
	return focus + offset


func wall_fade_segment() -> Array[Vector3]:
	if camera_state == "follow" and is_instance_valid(_follow_target):
		var focus := _follow_target.global_position + Vector3(0.0, _follow_focus_height, 0.0)
		return [focus, _follow_position_unconstrained(focus)]
	return [current_focus, global_position]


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
		var query := PhysicsRayQueryParameters3D.create(from, desired, COLLISION_WALLS)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var collider: Object = hit.get("collider")
			var wall_id := String(collider.get_meta("wall_id", "unknown")) if collider is Node else "unknown"
			var faded_alpha := float(collider.get_meta("wall_fade_alpha", 1.0)) if collider is Node else 1.0
			var fade_limit := float(camera_limits.get("walls", {}).get("collision_release_opacity", 0.30))
			if faded_alpha > fade_limit:
				result = hit["position"] + hit["normal"] * 0.62
				_set_wall_clamp_state(true, wall_id)
			else:
				_set_wall_clamp_state(false, wall_id)
		else:
			_set_wall_clamp_state(false, "")
	result.y = maxf(result.y, 0.72)
	return result


func _set_wall_clamp_state(active: bool, wall_id: String) -> void:
	if active == _wall_clamp_active and (not active or wall_id == _wall_clamp_id):
		return
	var previous_id := _wall_clamp_id
	_wall_clamp_active = active
	_wall_clamp_id = wall_id if active else ""
	if OS.is_debug_build():
		print("[WallClamp] %s frame=%d wall=%s previous=%s state=%s position=%s" % ["ACTIVE" if active else "RELEASED", Engine.get_process_frames(), _wall_clamp_id if active else wall_id, previous_id, camera_state, global_position])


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
