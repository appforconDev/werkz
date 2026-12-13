extends Camera3D
class_name CameraDirector

signal transition_started(target_id: String)
signal transition_finished(target_id: String, elapsed_ms: float, max_frame_ms: float)

const COLLISION_WORLD := 1

var presets: Dictionary = {}
var current_preset_id := ""
var current_focus := Vector3.ZERO
var gestures_enabled := false
var is_transitioning := false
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
	for required in ["översikt", "dörr", "skrivbord"]:
		if not presets.has(required):
			push_error("Missing required camera preset: " + required)
			return false
		for key in ["position", "focus", "fov", "transition_time", "easing"]:
			if not presets[required].has(key):
				push_error("Preset %s is missing %s" % [required, key])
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
	global_position = _constrain_position(current_focus, _vec3(p["position"]))
	look_at(current_focus, Vector3.UP)
	current = true
	gestures_enabled = id == "översikt"
	return true


func capture_state() -> Dictionary:
	return {
		"position": global_position,
		"focus": current_focus,
		"fov": fov,
		"preset_id": current_preset_id,
		"gestures_enabled": gestures_enabled,
	}


func transition_to(id: String) -> bool:
	if not presets.has(id):
		push_error("Unknown camera preset: " + id)
		return false
	var p: Dictionary = presets[id]
	return await _transition_to_pose(
		id,
		_vec3(p["position"]),
		_vec3(p["focus"]),
		float(p["fov"]),
		float(p["transition_time"]),
		String(p["easing"]),
	)


func restore_state(snapshot: Dictionary) -> bool:
	if snapshot.is_empty():
		push_error("Cannot restore an empty camera snapshot")
		return false
	var ok := await _transition_to_pose(
		String(snapshot.get("preset_id", "översikt")),
		snapshot["position"],
		snapshot["focus"],
		float(snapshot["fov"]),
		float(presets.get(String(snapshot.get("preset_id", "översikt")), {}).get("transition_time", 0.45)),
		String(presets.get(String(snapshot.get("preset_id", "översikt")), {}).get("easing", "cubic_in_out")),
	)
	gestures_enabled = bool(snapshot.get("gestures_enabled", false))
	return ok


func _transition_to_pose(id: String, target_position: Vector3, target_focus: Vector3, target_fov: float, duration: float, easing: String) -> bool:
	if _tween and _tween.is_running():
		_tween.kill()
	var from_position := global_position
	var from_focus := current_focus
	var from_fov := fov
	_transition_max_frame_ms = 0.0
	_transition_started_usec = Time.get_ticks_usec()
	is_transitioning = true
	gestures_enabled = false
	transition_started.emit(id)
	_tween = create_tween()
	_tween.set_trans(_transition_curve(easing))
	_tween.set_ease(Tween.EASE_IN_OUT)
	_tween.tween_method(
		func(t: float) -> void:
			_apply_pose(from_position, target_position, from_focus, target_focus, from_fov, target_fov, t),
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
	global_position = _constrain_position(target_focus, target_position)
	look_at(target_focus, Vector3.UP)
	var elapsed_ms := float(Time.get_ticks_usec() - _transition_started_usec) / 1000.0
	transition_finished.emit(id, elapsed_ms, _transition_max_frame_ms)
	return true


func _apply_pose(from_position: Vector3, target_position: Vector3, from_focus: Vector3, target_focus: Vector3, from_fov: float, target_fov: float, t: float) -> void:
	current_focus = from_focus.lerp(target_focus, t)
	global_position = _constrain_position(current_focus, from_position.lerp(target_position, t))
	fov = lerpf(from_fov, target_fov, t)
	look_at(current_focus, Vector3.UP)


func orbit_by(delta_pixels: Vector2) -> void:
	if not gestures_enabled or is_transitioning or current_preset_id != "översikt":
		return
	var offset := global_position - current_focus
	var radius := clampf(offset.length(), 5.2, 13.5)
	var yaw := atan2(offset.x, offset.z) - delta_pixels.x * 0.006
	var pitch := asin(clampf(offset.y / maxf(radius, 0.01), -1.0, 1.0)) + delta_pixels.y * 0.006
	pitch = clampf(pitch, deg_to_rad(19.0), deg_to_rad(68.0))
	_set_orbit_pose(yaw, pitch, radius)


func zoom_overview_to(distance: float) -> void:
	if not gestures_enabled or is_transitioning or current_preset_id != "översikt":
		return
	var offset := global_position - current_focus
	var radius := clampf(distance, 5.2, 13.5)
	var yaw := atan2(offset.x, offset.z)
	var pitch := asin(clampf(offset.y / maxf(offset.length(), 0.01), -1.0, 1.0))
	_set_orbit_pose(yaw, pitch, radius)


func _set_orbit_pose(yaw: float, pitch: float, radius: float) -> void:
	var horizontal := cos(pitch) * radius
	var desired := current_focus + Vector3(sin(yaw) * horizontal, sin(pitch) * radius, cos(yaw) * horizontal)
	global_position = _constrain_position(current_focus, desired)
	look_at(current_focus, Vector3.UP)


func _constrain_position(focus: Vector3, desired: Vector3) -> Vector3:
	var result := desired
	if get_world_3d() != null:
		var from := focus + Vector3(0.0, 0.24, 0.0)
		var query := PhysicsRayQueryParameters3D.create(from, desired, COLLISION_WORLD)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			result = hit["position"] + hit["normal"] * 0.38
	result.y = maxf(result.y, 0.72)
	return result


func _process(delta: float) -> void:
	_last_frame_ms = delta * 1000.0
	if is_transitioning:
		_transition_max_frame_ms = maxf(_transition_max_frame_ms, _last_frame_ms)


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
