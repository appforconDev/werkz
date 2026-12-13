extends Node3D

const CAMERA_SCRIPT := preload("res://scripts/camera_director.gd")
const METRICS_SCRIPT := preload("res://scripts/performance_overlay.gd")
const SAFE_AREA_SCRIPT := preload("res://scripts/safe_area.gd")
const REQUISITION_CARD_SCRIPT := preload("res://scripts/requisition_card.gd")
const DAEMON_CLIENT_SCRIPT := preload("res://scripts/daemon_client.gd")
const WORLD_LAYOUT_PATH := "res://content/world_layout.json"
const COLLISION_WORLD := 1
const COLLISION_WALLS := 4
const INTERACTABLE_MASK := 2
const DRAG_TAP_LIMIT := 9.0

var camera: CameraDirector
var metrics: CanvasLayer
var _touch_positions: Dictionary = {}
var _input_touch_positions: Dictionary = {}
var _input_touch_origins: Dictionary = {}
var _input_touch_moved := false
var _input_multi_touch := false
var _touch_start := Vector2.ZERO
var _touch_moved := false
var _multi_touch := false
var _pinch_start_distance := 0.0
var _pinch_start_camera_distance := 0.0
var _layout: Dictionary = {}
var _robots: Array[Dictionary] = []
var _robot_nodes: Dictionary = {}
var _robot_names: Dictionary = {}
var _worker_robot_ids: Dictionary = {}
var _waypoint_positions: Dictionary = {}
var _waypoint_neighbors: Dictionary = {}
var _desk_arrivals: Dictionary = {}
var _geometry_instances: Array[GeometryInstance3D] = []
var _first_visible_instance_ids: Dictionary = {}
var _wall_fades: Dictionary = {}
var _form_canvas: CanvasLayer
var _form_panel: PanelContainer
var _form_title: Label
var _form_line: LineEdit
var _form_close: Button
var _form_active := false
var _form_closing := false
var _camera_snapshot: Dictionary = {}
var _focused_object := ""
var _build_stamp := "B? · unstamped"
var _start_usec := 0
var _follow_badge_layer: CanvasLayer
var _follow_badge: PanelContainer
var _follow_badge_label: Label
var _camera_tuning_panel: PanelContainer
var _camera_tuning_controls: Dictionary = {}
var _camera_tuning_active := false
var _two_touch_centroid := Vector2.ZERO
var _decision_card_active := false
var _gestures_before_decision_card := false
var _decision_card: Node
var _daemon_client: Node
var _pending_card_queue: Array[Dictionary] = []
var _queued_decision_ids: Dictionary = {}


func _init() -> void:
	_start_usec = Time.get_ticks_usec()


func _ready() -> void:
	if not _load_world_layout():
		return
	_create_world()
	camera = CAMERA_SCRIPT.new()
	camera.name = "CameraDirector"
	add_child(camera)
	_cache_geometry_instances()
	if not camera.load_presets():
		return
	if not camera.activate_initial("översikt"):
		return
	camera.transition_started.connect(_on_camera_transition_started)
	camera.transition_finished.connect(_on_camera_transition_finished)
	camera.follow_state_changed.connect(_on_follow_state_changed)
	_create_form_ui()
	_create_follow_badge()
	_load_build_stamp()
	metrics = METRICS_SCRIPT.new()
	metrics.tuning_requested.connect(_open_camera_tuning)
	metrics.overlay_visibility_changed.connect(_on_debug_overlay_visibility_changed)
	add_child(metrics)
	_create_camera_tuning_ui()
	_decision_card = REQUISITION_CARD_SCRIPT.new()
	_decision_card.name = "RequisitionCard"
	_decision_card.active_changed.connect(_on_decision_card_active_changed)
	_decision_card.decision_swiped.connect(_on_decision_swiped)
	add_child(_decision_card)
	_daemon_client = DAEMON_CLIENT_SCRIPT.new()
	_daemon_client.name = "DaemonClient"
	_daemon_client.event_received.connect(_on_daemon_event)
	_daemon_client.pending_received.connect(_on_pending_snapshot)
	_daemon_client.pairing_view_changed.connect(_on_pairing_view_changed)
	add_child(_daemon_client)
	await get_tree().process_frame
	if is_instance_valid(metrics):
		metrics.set_engine_first_frame_ms(float(Time.get_ticks_usec() - _start_usec) / 1000.0)


func _process(delta: float) -> void:
	_update_wall_fades(delta)
	for i in range(_robots.size()):
		_advance_robot(i, delta)
	if OS.is_debug_build():
		var newly_visible := _newly_visible_geometry()
		if delta * 1000.0 > 33.0:
			print("[FrameSpikeScene] frame=%d delta_ms=%.2f camera_state=%s preset=%s transition=%s follow=%s target=%s new_on_screen=%s" % [Engine.get_process_frames(), delta * 1000.0, camera.camera_state if is_instance_valid(camera) else "uninitialized", camera.current_preset_id if is_instance_valid(camera) else "", camera.is_transitioning if is_instance_valid(camera) else false, camera.follow_active if is_instance_valid(camera) else false, camera.followed_robot_id if is_instance_valid(camera) else "", newly_visible])


func _input(event: InputEvent) -> void:
	if _decision_card_active or _form_active or _form_closing or _camera_tuning_active or camera == null or camera.is_transitioning or not _camera_allows_world_taps():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_input_touch_positions[event.index] = event.position
			_input_touch_origins[event.index] = event.position
			if _input_touch_positions.size() == 1:
				_input_touch_moved = false
			elif _input_touch_positions.size() >= 2:
				_input_multi_touch = true
			return
		var is_tap := _input_touch_positions.size() == 1 and not _input_touch_moved and not _input_multi_touch
		_input_touch_positions.erase(event.index)
		_input_touch_origins.erase(event.index)
		if _input_touch_positions.is_empty():
			if is_tap and _find_gui_consumer(get_tree().root, event.position) == null:
				_touch_positions.erase(event.index)
				_multi_touch = false
				_pick_interactable(event.position, OS.is_debug_build())
			_pinch_start_distance = 0.0
			_input_multi_touch = false
	elif event is InputEventScreenDrag and _input_touch_positions.has(event.index):
		_input_touch_positions[event.index] = event.position
		var origin: Vector2 = _input_touch_origins[event.index]
		if event.position.distance_to(origin) > DRAG_TAP_LIMIT:
			_input_touch_moved = true


func _unhandled_input(event: InputEvent) -> void:
	if _decision_card_active or _form_active or _form_closing or _camera_tuning_active or camera == null or camera.is_transitioning:
		return
	if event is InputEventScreenTouch:
		_handle_screen_touch(event)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event)
	elif event is InputEventMouseButton:
		_handle_mouse_button(event)
	elif event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		camera.orbit_by(event.relative)


func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	if event.pressed:
		_touch_positions[event.index] = event.position
		if _touch_positions.size() == 1:
			_touch_start = event.position
			_touch_moved = false
		elif _touch_positions.size() == 2:
			_multi_touch = true
			var points: Array = _touch_positions.values()
			_pinch_start_distance = (points[0] as Vector2).distance_to(points[1] as Vector2)
			_pinch_start_camera_distance = camera.global_position.distance_to(camera.current_focus)
			_two_touch_centroid = ((points[0] as Vector2) + (points[1] as Vector2)) * 0.5
		elif _touch_positions.size() == 3 and OS.is_debug_build() and is_instance_valid(metrics):
			_multi_touch = true
			metrics.toggle_overlay()
		elif _touch_positions.size() > 3:
			_multi_touch = true
		get_viewport().set_input_as_handled()
		return
	_touch_positions.erase(event.index)
	if _touch_positions.is_empty():
		_multi_touch = false
		_pinch_start_distance = 0.0
	get_viewport().set_input_as_handled()


func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	if not _touch_positions.has(event.index):
		return
	_touch_positions[event.index] = event.position
	if _touch_positions.size() == 1:
		if event.position.distance_to(_touch_start) > DRAG_TAP_LIMIT:
			_touch_moved = true
			camera.orbit_by(event.relative)
	elif _touch_positions.size() == 2:
		_multi_touch = true
		_touch_moved = true
		var points: Array = _touch_positions.values()
		var distance := (points[0] as Vector2).distance_to(points[1] as Vector2)
		var centroid := ((points[0] as Vector2) + (points[1] as Vector2)) * 0.5
		camera.pan_overview_by(centroid - _two_touch_centroid, get_viewport().get_visible_rect().size.y)
		_two_touch_centroid = centroid
		if distance > 1.0 and _pinch_start_distance > 1.0:
			camera.zoom_overview_to(_pinch_start_camera_distance * _pinch_start_distance / distance)
	get_viewport().set_input_as_handled()


func _handle_mouse_button(event: InputEventMouseButton) -> void:
	if event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_pick_interactable(event.position)
	elif event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
		camera.zoom_overview_to(camera.global_position.distance_to(camera.current_focus) * 0.92)
	elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
		camera.zoom_overview_to(camera.global_position.distance_to(camera.current_focus) * 1.08)
	get_viewport().set_input_as_handled()


func _camera_allows_world_taps() -> bool:
	return camera.current_preset_id == "översikt" or (camera.follow_active and camera.current_preset_id == "robot-follow")


func _cache_geometry_instances() -> void:
	_geometry_instances.clear()
	for node in find_children("*", "GeometryInstance3D", true, false):
		if node is GeometryInstance3D:
			_geometry_instances.append(node as GeometryInstance3D)


func _newly_visible_geometry() -> Array[String]:
	var newly_visible: Array[String] = []
	if not is_instance_valid(camera):
		return newly_visible
	var rect := get_viewport().get_visible_rect().grow(48.0)
	for instance in _geometry_instances:
		if not is_instance_valid(instance) or not instance.is_visible_in_tree():
			continue
		var center := instance.global_transform.origin
		if camera.is_position_behind(center):
			continue
		if not rect.has_point(camera.unproject_position(center)):
			continue
		var instance_id := instance.get_instance_id()
		if _first_visible_instance_ids.has(instance_id):
			continue
		_first_visible_instance_ids[instance_id] = true
		var material_name := _geometry_material_name(instance)
		var event := "%s material=%s" % [String(instance.get_path()), material_name]
		newly_visible.append(event)
		if OS.is_debug_build():
			print("[SceneFirstVisible] frame=%d node=%s material=%s" % [Engine.get_process_frames(), instance.get_path(), material_name])
	return newly_visible


func _geometry_material_name(instance: GeometryInstance3D) -> String:
	var material: Material = instance.material_override
	if material == null and instance is MeshInstance3D:
		var mesh_instance := instance as MeshInstance3D
		if mesh_instance.mesh != null and mesh_instance.mesh.get_surface_count() > 0:
			material = mesh_instance.mesh.surface_get_material(0)
	if material == null:
		return "none"
	return material.resource_path if not material.resource_path.is_empty() else "%s#%d" % [material.get_class(), material.get_instance_id()]


func _pick_interactable(screen_position: Vector2, warn_on_miss := false) -> void:
	var from := camera.project_ray_origin(screen_position)
	var to := from + camera.project_ray_normal(screen_position) * 80.0
	var query := PhysicsRayQueryParameters3D.create(from, to, INTERACTABLE_MASK)
	query.collide_with_areas = true
	query.collide_with_bodies = false
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		if camera.follow_active and camera.current_preset_id == "robot-follow":
			if OS.is_debug_build():
				print("[WorldTap] frame=%d raycast=empty action=overview position=%s" % [Engine.get_process_frames(), screen_position])
			camera.return_to_overview("empty floor tap")
			return
		if warn_on_miss and OS.is_debug_build():
			var consumer := _find_gui_consumer(get_tree().root, screen_position)
			var consumer_path := String(consumer.get_path()) if consumer != null else "none (raycast ran in main.gd _input before GUI dispatch)"
			push_warning("World tap raycast missed at %s. GUI consumer: %s. Ray mask=%d, areas=%s." % [screen_position, consumer_path, INTERACTABLE_MASK, query.collide_with_areas])
		return
	var collider: Object = hit.get("collider")
	if not collider is CollisionObject3D or not collider.has_meta("focus_id"):
		return
	var focus_id := String(collider.get_meta("focus_id"))
	if OS.is_debug_build():
		print("[WorldTap] frame=%d collider=%s focus_id=%s focus_type=%s" % [Engine.get_process_frames(), collider.get_path(), focus_id, String(collider.get_meta("focus_type", "function"))])
	if String(collider.get_meta("focus_type", "function")) == "robot":
		_focus_robot(focus_id)
	else:
		_open_function(focus_id)


func _focus_robot(robot_id: String) -> void:
	if not _robot_nodes.has(robot_id):
		push_error("Interactable references unknown robot: " + robot_id)
		return
	var robot: Node3D = _robot_nodes[robot_id]
	await camera.follow_robot(robot, robot_id)



func _find_gui_consumer(node: Node, screen_position: Vector2) -> Control:
	var children := node.get_children()
	for i in range(children.size() - 1, -1, -1):
		var found := _find_gui_consumer(children[i], screen_position)
		if found != null:
			return found
	if node is Control:
		var control := node as Control
		if control.is_visible_in_tree() and control.mouse_filter != Control.MOUSE_FILTER_IGNORE and control.get_global_rect().has_point(screen_position):
			return control
	return null


func _open_function(id: String) -> void:
	if _form_active or _form_closing or not camera.presets.has(id):
		push_error("No camera preset/function registered for interactable: " + id)
		return
	_camera_snapshot = camera.capture_state()
	_focused_object = id
	camera.gestures_enabled = false
	if not await camera.transition_to(id):
		push_error("Camera failed to reach focus preset: " + id)
		return
	_form_title.text = "FORM — " + id.to_upper()
	_form_line.text = ""
	_form_active = true
	_form_panel.visible = true
	_form_panel.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(_form_panel, "modulate:a", 1.0, 0.20).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	await tween.finished


func _close_function() -> void:
	if not _form_active or _form_closing:
		return
	_form_closing = true
	var tween := create_tween()
	tween.tween_property(_form_panel, "modulate:a", 0.0, 0.18).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	await tween.finished
	_form_panel.visible = false
	_form_active = false
	_form_closing = false
	if not await camera.restore_state(_camera_snapshot):
		push_error("Camera restore failed after closing function: " + _focused_object)
	_camera_snapshot.clear()
	_focused_object = ""


func _load_world_layout() -> bool:
	if not FileAccess.file_exists(WORLD_LAYOUT_PATH):
		push_error("World layout missing: " + WORLD_LAYOUT_PATH)
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(WORLD_LAYOUT_PATH))
	if not parsed is Dictionary or not parsed.has("rooms") or not parsed.has("walls") or not parsed.has("robots") or not parsed.has("navigation"):
		push_error("World layout is missing rooms, walls, navigation or robots: " + WORLD_LAYOUT_PATH)
		return false
	_layout = parsed
	return true


func _vec3(value: Array) -> Vector3:
	if value.size() != 3:
		push_error("Layout vector must contain exactly three numbers")
		return Vector3.ZERO
	return Vector3(float(value[0]), float(value[1]), float(value[2]))


func _create_world() -> void:
	var environment := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("56616a")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b8aa91")
	env.ambient_light_energy = 0.52
	environment.environment = env
	add_child(environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -22.0, 0.0)
	sun.light_energy = 1.1
	add_child(sun)
	var floor: Dictionary = _layout["floor"]
	_add_box("WorldFloor", _vec3(floor["size"]), _vec3(floor["position"]), Color(String(floor["color"])), true)
	for wall_value in _layout["walls"]:
		var wall: Dictionary = wall_value
		_create_wall(wall)
	_add_room_sign("WORKSHOP", Vector3(-2.0, 2.15, -5.78), Vector3(3.2, 0.72, 0.10))
	_add_room_sign("ARCHIVE", Vector3(6.0, 2.15, -5.78), Vector3(3.6, 0.72, 0.10))
	_create_door(_layout["door"])
	for desk_value in _layout["desks"]:
		_create_desk(desk_value)
	_build_waypoint_graph(_layout["navigation"])
	for robot_value in _layout["robots"]:
		_create_robot(robot_value)
	_draw_waypoint_graph()


func _create_wall(config: Dictionary) -> void:
	var wall_id := String(config["id"])
	var size := _vec3(config["size"])
	var position := _vec3(config["position"])
	var color := Color(String(config["color"]))
	var body := StaticBody3D.new()
	body.name = wall_id
	body.collision_layer = COLLISION_WALLS
	body.collision_mask = 0
	body.position = position
	body.set_meta("wall_id", wall_id)
	body.set_meta("wall_fade_active", false)
	body.set_meta("wall_fade_alpha", 1.0)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.roughness = 0.92
	mesh.material_override = material
	body.add_child(mesh)
	add_child(body)
	_wall_fades[wall_id] = {
		"body": body,
		"mesh": mesh,
		"material": material,
		"color": color,
		"alpha": 1.0,
		"candidate_seconds": 0.0,
		"clear_seconds": 0.0,
		"active": false,
	}


func _update_wall_fades(delta: float) -> void:
	if not is_instance_valid(camera) or _wall_fades.is_empty():
		return
	var candidates: Dictionary = {}
	var query_segments: Array = []
	if camera.current_preset_id == "översikt" and not camera.is_transitioning:
		for room_value in _layout["rooms"]:
			var room: Dictionary = room_value
			var center := _vec3(room["center"])
			var camera_side := camera.global_position - center
			camera_side.y = 0.0
			if camera_side.length_squared() > 0.001:
				camera_side = camera_side.normalized()
			var half_extents: Array = room["half_extents"]
			var sample_distance := minf(float(half_extents[0]) / maxf(absf(camera_side.x), 0.001), float(half_extents[1]) / maxf(absf(camera_side.z), 0.001)) - 0.8
			var near_edge_sample := center + camera_side * maxf(0.5, sample_distance) + Vector3(0.0, 0.2, 0.0)
			query_segments.append([near_edge_sample, camera.global_position])
	else:
		query_segments.append(camera.wall_fade_segment())
	for segment_value in query_segments:
		var segment: Array = segment_value
		var query := PhysicsRayQueryParameters3D.create(segment[0], segment[1], COLLISION_WALLS)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			continue
		var collider: Object = hit.get("collider")
		if collider is Node and collider.has_meta("wall_id"):
			candidates[String(collider.get_meta("wall_id"))] = true
	var wall_limits: Dictionary = camera.camera_limits["walls"]
	var hysteresis := float(wall_limits["hysteresis_seconds"])
	var fade_duration := maxf(0.01, float(wall_limits["fade_duration"]))
	var faded_alpha := float(wall_limits["fade_opacity"])
	for wall_id_value in _wall_fades.keys():
		var wall_id := String(wall_id_value)
		var state: Dictionary = _wall_fades[wall_id]
		var body: StaticBody3D = state["body"]
		var candidate := candidates.has(wall_id)
		if candidate:
			state["candidate_seconds"] = float(state["candidate_seconds"]) + delta
			state["clear_seconds"] = 0.0
			if not bool(state["active"]) and float(state["candidate_seconds"]) >= hysteresis:
				state["active"] = true
				if OS.is_debug_build():
					print("[WallFade] ACTIVE frame=%d wall=%s opacity=%.2f" % [Engine.get_process_frames(), wall_id, faded_alpha])
		else:
			state["candidate_seconds"] = 0.0
			state["clear_seconds"] = float(state["clear_seconds"]) + delta
			if bool(state["active"]) and float(state["clear_seconds"]) >= hysteresis:
				state["active"] = false
				if OS.is_debug_build():
					print("[WallFade] RELEASED frame=%d wall=%s" % [Engine.get_process_frames(), wall_id])
		var target_alpha := faded_alpha if bool(state["active"]) else 1.0
		var alpha_speed := absf(1.0 - faded_alpha) / fade_duration
		state["alpha"] = move_toward(float(state["alpha"]), target_alpha, alpha_speed * delta)
		var color: Color = state["color"]
		(state["material"] as StandardMaterial3D).albedo_color = Color(color.r, color.g, color.b, float(state["alpha"]))
		body.set_meta("wall_fade_active", bool(state["active"]))
		body.set_meta("wall_fade_alpha", float(state["alpha"]))
		_wall_fades[wall_id] = state


func _build_waypoint_graph(config: Dictionary) -> void:
	_waypoint_positions.clear()
	_waypoint_neighbors.clear()
	_desk_arrivals = config.get("desk_arrivals", {})
	for room_value in config.get("rooms", []):
		var room: Dictionary = room_value
		for node_value in room.get("nodes", []):
			var waypoint: Dictionary = node_value
			var waypoint_id := String(waypoint["id"])
			_waypoint_positions[waypoint_id] = _vec3(waypoint["position"])
			_waypoint_neighbors[waypoint_id] = []
		for edge in room.get("edges", []):
			_add_waypoint_edge(String(edge[0]), String(edge[1]))
	for edge in config.get("connections", []):
		_add_waypoint_edge(String(edge[0]), String(edge[1]))


func _add_waypoint_edge(from_id: String, to_id: String) -> void:
	if not _waypoint_neighbors.has(from_id) or not _waypoint_neighbors.has(to_id):
		push_error("Waypoint edge references unknown node: %s -> %s" % [from_id, to_id])
		return
	var from_neighbors: Array = _waypoint_neighbors[from_id]
	var to_neighbors: Array = _waypoint_neighbors[to_id]
	if not from_neighbors.has(to_id):
		from_neighbors.append(to_id)
	if not to_neighbors.has(from_id):
		to_neighbors.append(from_id)


func _shortest_waypoint_path(start_id: String, destination_id: String) -> Array[String]:
	var route: Array[String] = []
	if not _waypoint_positions.has(start_id) or not _waypoint_positions.has(destination_id):
		push_error("Unknown waypoint route endpoint: %s -> %s" % [start_id, destination_id])
		return route
	var queue: Array[String] = [start_id]
	var previous: Dictionary = {start_id: ""}
	while not queue.is_empty():
		var current_id: String = queue.pop_front()
		if current_id == destination_id:
			break
		for neighbor_value in _waypoint_neighbors[current_id]:
			var neighbor_id := String(neighbor_value)
			if previous.has(neighbor_id):
				continue
			previous[neighbor_id] = current_id
			queue.append(neighbor_id)
	if not previous.has(destination_id):
		push_error("No waypoint route from %s to %s" % [start_id, destination_id])
		return route
	var current := destination_id
	while not current.is_empty():
		route.push_front(current)
		current = String(previous[current])
	return route


func _draw_waypoint_graph() -> void:
	if not OS.is_debug_build():
		return
	var config: Dictionary = _layout["navigation"]
	var mesh := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.35, 0.94, 0.68, 0.88)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, material)
	for room_value in config.get("rooms", []):
		for edge in room_value.get("edges", []):
			_add_waypoint_line(mesh, String(edge[0]), String(edge[1]))
	for edge in config.get("connections", []):
		_add_waypoint_line(mesh, String(edge[0]), String(edge[1]))
	mesh.surface_end()
	var lines := MeshInstance3D.new()
	lines.name = "DebugWaypointGraph"
	lines.mesh = mesh
	add_child(lines)


func _add_waypoint_line(mesh: ImmediateMesh, from_id: String, to_id: String) -> void:
	if not _waypoint_positions.has(from_id) or not _waypoint_positions.has(to_id):
		return
	mesh.surface_add_vertex(_waypoint_positions[from_id] + Vector3.UP * 0.08)
	mesh.surface_add_vertex(_waypoint_positions[to_id] + Vector3.UP * 0.08)


func _add_room_sign(text_value: String, position: Vector3, size: Vector3) -> void:
	var sign := MeshInstance3D.new()
	sign.name = text_value.capitalize() + "Sign"
	var sign_mesh := BoxMesh.new()
	sign_mesh.size = size
	sign.mesh = sign_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("374148")
	material.roughness = 0.88
	sign.material_override = material
	sign.position = position
	add_child(sign)
	var label := Label3D.new()
	label.text = text_value
	label.font_size = 48
	label.pixel_size = 0.01
	label.outline_size = 5
	label.modulate = Color("e4d7bd")
	label.position = position + Vector3(0.0, 0.0, 0.061)
	add_child(label)


func _create_door(config: Dictionary) -> void:
	var visual := Node3D.new()
	visual.name = "Door"
	visual.position = _vec3(config["position"])
	add_child(visual)
	_add_mesh_box(visual, Vector3(1.55, 2.28, 0.14), Vector3.ZERO, Color("86563f"))
	var knob := MeshInstance3D.new()
	var knob_mesh := SphereMesh.new()
	knob_mesh.radius = 0.07
	knob_mesh.height = 0.14
	knob.mesh = knob_mesh
	var brass := StandardMaterial3D.new()
	brass.albedo_color = Color("d0a54b")
	knob.material_override = brass
	knob.position = Vector3(0.55, 0.0, -0.09)
	visual.add_child(knob)
	_add_interactable("DoorTarget", "dörr", _vec3(config["interaction_position"]), _vec3(config["interaction_size"]))


func _create_desk(config: Dictionary) -> void:
	var id := String(config["id"])
	var p := _vec3(config["position"])
	var color := Color(String(config["color"]))
	_add_box(id + "Top", Vector3(2.4, 0.14, 1.25), p, color, true)
	_add_box(id + "LeftLeg", Vector3(0.14, 0.78, 0.14), p + Vector3(-0.95, -0.46, 0.0), Color("40484d"), true)
	_add_box(id + "RightLeg", Vector3(0.14, 0.78, 0.14), p + Vector3(0.95, -0.46, 0.0), Color("40484d"), true)
	_add_interactable(id + "Target", String(config["target"]), p + Vector3(0.0, 0.06, 0.0), Vector3(2.6, 1.5, 1.55))


func _add_box(id: String, size: Vector3, position: Vector3, color: Color, solid: bool) -> void:
	if solid:
		var body := StaticBody3D.new()
		body.name = id
		body.collision_layer = COLLISION_WORLD
		body.collision_mask = 0
		body.position = position
		var shape := CollisionShape3D.new()
		var box_shape := BoxShape3D.new()
		box_shape.size = size
		shape.shape = box_shape
		body.add_child(shape)
		_add_mesh_box(body, size, Vector3.ZERO, color)
		add_child(body)
	else:
		var visual := Node3D.new()
		visual.name = id
		visual.position = position
		_add_mesh_box(visual, size, Vector3.ZERO, color)
		add_child(visual)


func _add_mesh_box(parent: Node3D, size: Vector3, position: Vector3, color: Color) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.92
	mesh_instance.material_override = material
	mesh_instance.position = position
	parent.add_child(mesh_instance)
	return mesh_instance


func _add_interactable(id: String, focus_id: String, position: Vector3, size: Vector3, focus_type := "function", parent: Node3D = null) -> Area3D:
	var area := Area3D.new()
	area.name = id
	area.collision_layer = INTERACTABLE_MASK
	area.collision_mask = 0
	area.set_meta("focus_id", focus_id)
	area.set_meta("focus_type", focus_type)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	area.add_child(shape)
	area.position = position
	var owner := self if parent == null else parent
	owner.add_child(area)
	return area


func _create_robot(config: Dictionary) -> void:
	var robot_id := String(config["id"])
	var start_desk := String(config["start_desk"])
	var destination_desk := String(config["destination_desk"])
	var start_node := String(_desk_arrivals.get(start_desk, ""))
	var destination_node := String(_desk_arrivals.get(destination_desk, ""))
	var route_ids := _shortest_waypoint_path(start_node, destination_node)
	var path: Array[Vector3] = []
	for waypoint_id in route_ids:
		path.append(_waypoint_positions[waypoint_id])
	if path.size() < 2:
		push_error("Robot route needs at least two graph nodes: " + robot_id)
		return
	var root := Node3D.new()
	root.name = "Robot_" + robot_id
	root.position = path[0]
	add_child(root)
	_robot_nodes[robot_id] = root
	_robot_names[robot_id] = String(config["name"])
	_add_interactable("RobotTarget_" + robot_id, robot_id, Vector3(0.0, 0.8, 0.0), Vector3(1.0, 1.8, 1.0), "robot", root)
	var body := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.30
	capsule.height = 1.16
	body.mesh = capsule
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(String(config["body_color"]))
	steel.metallic = 0.25
	steel.roughness = 0.68
	body.material_override = steel
	body.position.y = 0.63
	root.add_child(body)
	var head := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.245
	sphere.height = 0.49
	head.mesh = sphere
	var face := StandardMaterial3D.new()
	face.albedo_color = Color(String(config["head_color"]))
	face.roughness = 0.75
	head.material_override = face
	head.position.y = 1.35
	root.add_child(head)
	var eye := MeshInstance3D.new()
	var eye_mesh := BoxMesh.new()
	eye_mesh.size = Vector3(0.18, 0.055, 0.035)
	eye.mesh = eye_mesh
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color("253139")
	eye.material_override = dark
	eye.position = Vector3(0.0, 1.36, -0.232)
	root.add_child(eye)
	var legs: Array[MeshInstance3D] = []
	for side in [-1.0, 1.0]:
		var leg := MeshInstance3D.new()
		var leg_mesh := CapsuleMesh.new()
		leg_mesh.radius = 0.095
		leg_mesh.height = 0.50
		leg.mesh = leg_mesh
		leg.material_override = steel
		leg.position = Vector3(side * 0.14, 0.24, 0.0)
		root.add_child(leg)
		legs.append(leg)
	_robots.append({
		"id": robot_id,
		"root": root,
		"body": body,
		"legs": legs,
		"path": path,
		"waypoint": 0,
		"direction": 1,
		"speed": float(config["speed"]),
		"pause_seconds": float(config["pause_seconds"]),
		"wait": float(config["initial_delay"]),
		"phase": 0.0,
		"start_desk": start_desk,
		"destination_desk": destination_desk,
		"worker_state": "idle",
	})


func _advance_robot(index: int, delta: float) -> void:
	var robot: Dictionary = _robots[index]
	var root: Node3D = robot["root"]
	var path: Array[Vector3] = robot["path"]
	var phase := float(robot["phase"]) + delta * float(robot["speed"]) * 5.2
	robot["phase"] = phase
	var wait := maxf(0.0, float(robot["wait"]) - delta)
	robot["wait"] = wait
	var legs: Array = robot["legs"]
	var moving := wait <= 0.0
	if moving:
		var waypoint := int(robot["waypoint"])
		var direction := int(robot["direction"])
		var target_index := waypoint + direction
		var target: Vector3 = path[target_index]
		var distance := root.position.distance_to(target)
		if distance <= float(robot["speed"]) * delta + 0.025:
			root.position = target
			waypoint = target_index
			robot["waypoint"] = waypoint
			if waypoint == path.size() - 1 or waypoint == 0:
				if String(robot.get("worker_state", "idle")) == "working":
					robot["wait"] = 999999.0
				else:
					robot["direction"] = -direction
					robot["wait"] = float(robot["pause_seconds"])
			moving = false
		else:
			root.position = root.position.move_toward(target, float(robot["speed"]) * delta)
		var heading := Vector2(target.x - root.position.x, target.z - root.position.z)
		if heading.length_squared() > 0.0001:
			var yaw := atan2(-heading.x, -heading.y)
			root.rotation.y = lerp_angle(root.rotation.y, yaw, 1.0 - exp(-7.0 * delta))
	root.position.y = absf(sin(phase)) * (0.045 if moving else 0.008)
	for leg_index in range(legs.size()):
		var leg: MeshInstance3D = legs[leg_index]
		leg.rotation.x = sin(phase + float(leg_index) * PI) * (0.48 if moving else 0.035)
	_robots[index] = robot


func _create_form_ui() -> void:
	_form_canvas = CanvasLayer.new()
	_form_canvas.name = "FunctionFormLayer"
	_form_canvas.layer = 10
	add_child(_form_canvas)
	var safe = SAFE_AREA_SCRIPT.new()
	safe.name = "SafeArea"
	_form_canvas.add_child(safe)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	safe.add_child(center)
	_form_panel = PanelContainer.new()
	_form_panel.custom_minimum_size = Vector2(310.0, 210.0)
	_form_panel.visible = false
	_form_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color("e4d7bd")
	panel_style.border_color = Color("596168")
	panel_style.set_border_width_all(2)
	panel_style.set_corner_radius_all(3)
	panel_style.content_margin_left = 18
	panel_style.content_margin_right = 18
	panel_style.content_margin_top = 14
	panel_style.content_margin_bottom = 14
	_form_panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(_form_panel)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 12)
	_form_panel.add_child(column)
	_form_title = Label.new()
	_form_title.text = "FORM"
	_form_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_form_title.add_theme_color_override("font_color", Color("252c30"))
	_form_title.add_theme_font_size_override("font_size", 22)
	column.add_child(_form_title)
	var field_label := Label.new()
	field_label.text = "NOTE / DIRECTIVE"
	field_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	field_label.add_theme_color_override("font_color", Color("454c4e"))
	field_label.add_theme_font_size_override("font_size", 13)
	column.add_child(field_label)
	_form_line = LineEdit.new()
	_form_line.placeholder_text = "Enter a short note"
	_form_line.custom_minimum_size.y = 46
	_form_line.add_theme_color_override("font_color", Color("202629"))
	column.add_child(_form_line)
	var footer := HBoxContainer.new()
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(footer)
	_form_close = Button.new()
	_form_close.text = "Stäng"
	_form_close.custom_minimum_size = Vector2(104.0, 46.0)
	_form_close.pressed.connect(_close_function)
	footer.add_child(_form_close)
	var stamp := Label.new()
	stamp.name = "BuildStamp"
	stamp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stamp.add_theme_color_override("font_color", Color("586168"))
	stamp.add_theme_font_size_override("font_size", 11)
	column.add_child(stamp)
	_build_stamp_label = stamp


func _create_follow_badge() -> void:
	_follow_badge_layer = CanvasLayer.new()
	_follow_badge_layer.name = "RobotFollowNameplateLayer"
	_follow_badge_layer.layer = 8
	add_child(_follow_badge_layer)
	var safe = SAFE_AREA_SCRIPT.new()
	safe.name = "FollowNameplateSafeArea"
	safe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_follow_badge_layer.add_child(safe)
	var frame := Control.new()
	frame.name = "FollowNameplateFrame"
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	safe.add_child(frame)
	_follow_badge = PanelContainer.new()
	_follow_badge.name = "FollowNameplate"
	_follow_badge.anchor_left = 1.0
	_follow_badge.anchor_right = 1.0
	_follow_badge.anchor_top = 0.0
	_follow_badge.anchor_bottom = 0.0
	_follow_badge.offset_left = -270.0
	_follow_badge.offset_right = -8.0
	_follow_badge.offset_top = 160.0
	_follow_badge.offset_bottom = 208.0
	_follow_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_follow_badge.visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.085, 0.095, 0.96)
	style.border_color = Color("d4aa68")
	style.set_border_width_all(2)
	style.set_corner_radius_all(3)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	_follow_badge.add_theme_stylebox_override("panel", style)
	frame.add_child(_follow_badge)
	var badge_row := HBoxContainer.new()
	badge_row.add_theme_constant_override("separation", 8)
	badge_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_follow_badge.add_child(badge_row)
	_follow_badge_label = Label.new()
	_follow_badge_label.name = "FollowedRobotName"
	_follow_badge_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_follow_badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_follow_badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_follow_badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_follow_badge_label.add_theme_color_override("font_color", Color("fff3d3"))
	_follow_badge_label.add_theme_font_size_override("font_size", 13)
	badge_row.add_child(_follow_badge_label)
	var overview_button := Button.new()
	overview_button.name = "OverviewButton"
	overview_button.text = "OVERVIEW"
	overview_button.custom_minimum_size = Vector2(92.0, 36.0)
	overview_button.add_theme_font_size_override("font_size", 11)
	overview_button.pressed.connect(_return_to_overview_button)
	badge_row.add_child(overview_button)


func _return_to_overview_button() -> void:
	if is_instance_valid(camera) and not camera.is_transitioning:
		camera.return_to_overview("overview button")


func _create_camera_tuning_ui() -> void:
	var tuning_layer := CanvasLayer.new()
	tuning_layer.name = "CameraTuningLayer"
	tuning_layer.layer = 32
	add_child(tuning_layer)
	var safe = SAFE_AREA_SCRIPT.new()
	safe.name = "CameraTuningSafeArea"
	tuning_layer.add_child(safe)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	safe.add_child(center)
	_camera_tuning_panel = PanelContainer.new()
	_camera_tuning_panel.name = "CameraTuningPanel"
	_camera_tuning_panel.custom_minimum_size = Vector2(340.0, 620.0)
	_camera_tuning_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_camera_tuning_panel.visible = false
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color("20292d")
	panel_style.border_color = Color("d4aa68")
	panel_style.set_border_width_all(2)
	panel_style.set_corner_radius_all(5)
	panel_style.content_margin_left = 12
	panel_style.content_margin_right = 12
	panel_style.content_margin_top = 10
	panel_style.content_margin_bottom = 10
	_camera_tuning_panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(_camera_tuning_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	_camera_tuning_panel.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "CAMERA TUNING"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_color_override("font_color", Color("fff3d3"))
	title.add_theme_font_size_override("font_size", 18)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(title)
	var close := Button.new()
	close.text = "CLOSE"
	close.pressed.connect(_close_camera_tuning)
	header.add_child(close)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var sliders := VBoxContainer.new()
	sliders.add_theme_constant_override("separation", 8)
	scroll.add_child(sliders)
	_add_camera_limit_slider(sliders, "Overview tilt minimum", "overview", "min_tilt_deg", "°")
	_add_camera_limit_slider(sliders, "Overview tilt maximum", "overview", "max_tilt_deg", "°")
	_add_camera_limit_slider(sliders, "Overview default tilt", "overview", "default_tilt_deg", "°")
	_add_camera_limit_slider(sliders, "Overview yaw limit", "overview", "yaw_limit_deg", "°")
	_add_camera_limit_slider(sliders, "Overview zoom minimum", "overview", "min_distance", " m")
	_add_camera_limit_slider(sliders, "Overview zoom maximum", "overview", "max_distance", " m")
	_add_camera_limit_slider(sliders, "Overview default zoom", "overview", "default_distance", " m")
	_add_camera_limit_slider(sliders, "Overview pan X", "overview", "pan_extent_x", " m")
	_add_camera_limit_slider(sliders, "Overview pan Z", "overview", "pan_extent_z", " m")
	_add_camera_limit_slider(sliders, "Follow zoom minimum", "follow", "min_distance", " m")
	_add_camera_limit_slider(sliders, "Follow zoom maximum", "follow", "max_distance", " m")
	_add_camera_limit_slider(sliders, "Wall faded opacity", "walls", "fade_opacity", "")
	_add_camera_limit_slider(sliders, "Release collision at opacity", "walls", "collision_release_opacity", "")
	_add_camera_limit_slider(sliders, "Wall fade time", "walls", "fade_duration", " s")
	_add_camera_limit_slider(sliders, "Wall hysteresis", "walls", "hysteresis_seconds", " s")
	_refresh_camera_tuning_values()


func _add_camera_limit_slider(parent: VBoxContainer, title: String, section: String, key: String, suffix: String) -> void:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	parent.add_child(row)
	var id := section + "." + key
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", Color("eee7d7"))
	label.add_theme_font_size_override("font_size", 12)
	row.add_child(label)
	var slider := HSlider.new()
	var range_values: Array = camera.camera_limits["debug_ranges"][id]
	slider.min_value = float(range_values[0])
	slider.max_value = float(range_values[1])
	slider.step = float(range_values[2])
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(slider)
	_camera_tuning_controls[id] = {"title": title, "suffix": suffix, "label": label, "slider": slider, "section": section, "key": key}
	slider.value_changed.connect(func(value: float) -> void:
		camera.set_camera_limit(section, key, value)
		_refresh_camera_tuning_values()
	)


func _refresh_camera_tuning_values() -> void:
	for control_value in _camera_tuning_controls.values():
		var control: Dictionary = control_value
		var section := String(control["section"])
		var key := String(control["key"])
		var value := float(camera.camera_limits[section][key])
		var label: Label = control["label"]
		label.text = "%s  %.2f%s" % [String(control["title"]), value, String(control["suffix"])]
		var slider: HSlider = control["slider"]
		if not is_equal_approx(slider.value, value):
			slider.value = value


func _open_camera_tuning() -> void:
	if not OS.is_debug_build() or not is_instance_valid(_camera_tuning_panel):
		return
	_clear_touch_tracking()
	_refresh_camera_tuning_values()
	_camera_tuning_active = true
	_camera_tuning_panel.visible = true


func _close_camera_tuning() -> void:
	_clear_touch_tracking()
	_camera_tuning_active = false
	if is_instance_valid(_camera_tuning_panel):
		_camera_tuning_panel.visible = false


func _clear_touch_tracking() -> void:
	_touch_positions.clear()
	_input_touch_positions.clear()
	_input_touch_origins.clear()
	_input_touch_moved = false
	_input_multi_touch = false
	_touch_moved = false
	_multi_touch = false
	_pinch_start_distance = 0.0


func _on_debug_overlay_visibility_changed(_visible: bool) -> void:
	_clear_touch_tracking()


func _on_decision_card_active_changed(active: bool) -> void:
	if active == _decision_card_active:
		return
	_decision_card_active = active
	_clear_touch_tracking()
	if active:
		_gestures_before_decision_card = camera.gestures_enabled
		camera.gestures_enabled = false
		metrics.set_mode("card")
	else:
		camera.gestures_enabled = _gestures_before_decision_card
		metrics.set_mode("overview")
		_show_next_pending_card()


func _on_daemon_event(event: Dictionary, replay: bool) -> void:
	var event_type := str(event.get("eventType", ""))
	var worker_id := str(event.get("workerId", ""))
	var state := ""
	match event_type:
		"worker.dispatched": state = "walking"
		"task.started", "decision.requested": state = "working"
		"job.completed", "job.failed", "decision.approved", "decision.denied": state = "maintenance"
	if state != "" and not worker_id.is_empty() and worker_id != "null":
		_set_worker_state(worker_id, state)
	# Replay is history: restore worker state but never raise a live card/overlay.
	if replay:
		return
	if event_type == "decision.requested":
		var decision: Dictionary = event.get("payload", {}).duplicate(true)
		decision["workerId"] = worker_id
		_queue_decision(decision)


func _set_worker_state(worker_id: String, state: String) -> void:
	var robot_id := String(_worker_robot_ids.get(worker_id, ""))
	if robot_id.is_empty():
		var configs: Array = _layout.get("robots", [])
		if configs.is_empty():
			return
		var config: Dictionary = configs[_worker_robot_ids.size() % configs.size()].duplicate(true)
		config["id"] = worker_id
		config["name"] = "CC / " + worker_id
		config["initial_delay"] = 0.0
		_create_robot(config)
		robot_id = worker_id
		_worker_robot_ids[worker_id] = robot_id
	for i in range(_robots.size()):
		var robot: Dictionary = _robots[i]
		if String(robot["id"]) != robot_id:
			continue
		robot["worker_state"] = state
		if state == "walking":
			robot["direction"] = 1
			robot["wait"] = 0.0
		elif state == "working":
			var path: Array = robot["path"]
			if int(robot["waypoint"]) >= path.size() - 1:
				robot["wait"] = 999999.0
			else:
				robot["direction"] = 1
				robot["wait"] = 0.0
		elif state == "maintenance":
			robot["wait"] = 999999.0
		_robots[i] = robot
		return


func _on_pending_snapshot(pending: Array) -> void:
	for item in pending:
		if item is Dictionary:
			_queue_decision(item)


func _queue_decision(decision: Dictionary) -> void:
	var id := str(decision.get("decisionId", ""))
	if id.is_empty() or _queued_decision_ids.has(id):
		return
	_queued_decision_ids[id] = true
	_pending_card_queue.append(decision)
	_show_next_pending_card()


func _show_next_pending_card() -> void:
	if _pending_card_queue.is_empty() or _decision_card_active or not is_instance_valid(_decision_card):
		return
	_decision_card.show_decision(_pending_card_queue.pop_front())


func _on_decision_swiped(decision_id: String, decision: String) -> void:
	_daemon_client.release_decision(decision_id, decision, _decision_card)


func _on_pairing_view_changed(pairing_visible: bool) -> void:
	if is_instance_valid(metrics):
		metrics.visible = OS.is_debug_build() and not pairing_visible


func _on_follow_state_changed(active: bool, robot_id: String) -> void:
	_update_follow_indicators(active, robot_id)


func _update_follow_indicators(active: bool, robot_id: String) -> void:
	var display_name := String(_robot_names.get(robot_id, robot_id)) if active else ""
	if is_instance_valid(metrics):
		metrics.set_follow_state(active, display_name)
	if is_instance_valid(_follow_badge):
		_follow_badge.visible = active
		_follow_badge_label.text = display_name


var _build_stamp_label: Label


func _load_build_stamp() -> void:
	if not FileAccess.file_exists("res://build_stamp.json"):
		if OS.has_feature("editor"):
			_build_stamp = "EDITOR · unstamped"
			if is_instance_valid(_build_stamp_label):
				_build_stamp_label.text = "BUILD " + _build_stamp
			return
		push_error("Build stamp missing in exported app. Build with app-godot/tool/device-install.sh")
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://build_stamp.json"))
	if not parsed is Dictionary or not parsed.has("stamp"):
		push_error("Build stamp JSON is malformed")
		return
	_build_stamp = String(parsed["stamp"])
	if is_instance_valid(_build_stamp_label):
		_build_stamp_label.text = "BUILD " + _build_stamp


func _on_camera_transition_started(target_id: String) -> void:
	if is_instance_valid(metrics):
		metrics.set_mode("transition")
	if target_id != "robot-follow":
		_update_follow_indicators(false, "")


func _on_camera_transition_finished(_target_id: String, _elapsed_ms: float, max_frame_ms: float) -> void:
	if is_instance_valid(metrics):
		metrics.record_transition_max(max_frame_ms)
		metrics.set_mode("overview")
	_update_follow_indicators(camera.follow_active and camera.current_preset_id == "robot-follow", camera.followed_robot_id)
