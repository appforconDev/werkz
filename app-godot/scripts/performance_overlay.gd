extends CanvasLayer

const SAFE_AREA_SCRIPT := preload("res://scripts/safe_area.gd")
const WINDOW_SECONDS := 5.0

var _samples: Array[float] = []
var _sample_sum := 0.0
var _mode := "overview"
var _mode_frames := {"overview": 0, "transition": 0}
var _mode_time := {"overview": 0.0, "transition": 0.0}
var _transition_max_ms := 0.0
var _engine_first_frame_ms := -1.0
var _refresh := 0.0
var _label: Label
var _follow_active := false
var _followed_robot_id := ""


func _ready() -> void:
	visible = OS.is_debug_build()
	if not OS.is_debug_build():
		return
	layer = 30
	var safe = SAFE_AREA_SCRIPT.new()
	safe.name = "DebugOverlaySafeArea"
	safe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(safe)
	var frame := Control.new()
	frame.name = "DebugOverlayFrame"
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	safe.add_child(frame)
	var panel := PanelContainer.new()
	panel.name = "DebugMetricsPanel"
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	panel.offset_left = 8
	panel.offset_right = 278
	panel.offset_top = 8
	panel.offset_bottom = 150
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(panel)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.10, 0.11, 0.88)
	style.set_corner_radius_all(4)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	panel.add_theme_stylebox_override("panel", style)
	_label = Label.new()
	_label.add_theme_color_override("font_color", Color(0.95, 0.93, 0.86))
	_label.add_theme_font_size_override("font_size", 12)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(_label)


func set_mode(mode: String) -> void:
	_mode = mode if _mode_frames.has(mode) else "overview"


func set_engine_first_frame_ms(value: float) -> void:
	_engine_first_frame_ms = value


func record_transition_max(value: float) -> void:
	_transition_max_ms = maxf(_transition_max_ms, value)


func set_follow_state(active: bool, robot_id: String) -> void:
	_follow_active = active
	_followed_robot_id = robot_id


func _process(delta: float) -> void:
	if not OS.is_debug_build() or _label == null:
		return
	_samples.append(delta)
	_sample_sum += delta
	while _sample_sum > WINDOW_SECONDS and _samples.size() > 1:
		_sample_sum -= _samples.pop_front()
	_mode_frames[_mode] = int(_mode_frames[_mode]) + 1
	_mode_time[_mode] = float(_mode_time[_mode]) + delta
	_refresh += delta
	if _refresh < 0.25:
		return
	_refresh = 0.0
	var sorted := _samples.duplicate()
	sorted.sort()
	var p95 := 0.0
	if not sorted.is_empty():
		var idx := clampi(int(ceil(float(sorted.size()) * 0.95)) - 1, 0, sorted.size() - 1)
		p95 = sorted[idx] * 1000.0
	var average_fps := float(_samples.size()) / maxf(_sample_sum, 0.0001)
	var static_mib := float(Performance.get_monitor(Performance.Monitor.MEMORY_STATIC)) / (1024.0 * 1024.0)
	var overview_fps := _fps_for("overview")
	var transition_fps := _fps_for("transition")
	var engine_first_frame := "pending" if _engine_first_frame_ms < 0.0 else "%.0f ms" % _engine_first_frame_ms
	var follow_status := "ACTIVE · " + _followed_robot_id if _follow_active else "INACTIVE"
	_label.text = "FPS %.1f (5s avg)\np95 %.1f ms | static %.1f MiB\noverview %.1f | transition %.1f FPS\ntransition max %.1f ms | engine first frame %s\nfollow %s" % [
		average_fps, p95, static_mib, overview_fps, transition_fps, _transition_max_ms, engine_first_frame, follow_status,
	]


func toggle_overlay() -> void:
	if OS.is_debug_build():
		visible = not visible


func _fps_for(mode: String) -> float:
	return float(_mode_frames[mode]) / maxf(float(_mode_time[mode]), 0.001)
