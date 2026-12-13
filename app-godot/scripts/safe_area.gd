class_name SafeArea
extends MarginContainer
## Keeps children inside the platform safe area plus 16 px design padding.
## Desktop can simulate insets with --sim-safe-area=top,bottom,left,right (logical units).

const PAD_H := 16
const PAD_V := 8

var sim_insets := Vector4(-1, -1, -1, -1)
var current_insets := Vector4.ZERO  # top, bottom, left, right in logical units


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--sim-safe-area="):
			var parts := arg.trim_prefix("--sim-safe-area=").split(",")
			if parts.size() == 4:
				sim_insets = Vector4(float(parts[0]), float(parts[1]), float(parts[2]), float(parts[3]))
	get_viewport().size_changed.connect(_update)
	_update()


func _update() -> void:
	current_insets = _insets_logical()
	add_theme_constant_override("margin_top", int(current_insets.x) + PAD_V)
	add_theme_constant_override("margin_bottom", int(current_insets.y) + PAD_V)
	add_theme_constant_override("margin_left", int(current_insets.z) + PAD_H)
	add_theme_constant_override("margin_right", int(current_insets.w) + PAD_H)


func _insets_logical() -> Vector4:
	if sim_insets.x >= 0:
		return sim_insets
	if not OS.has_feature("mobile"):
		return Vector4.ZERO
	var safe := DisplayServer.get_display_safe_area()
	var screen := Vector2(DisplayServer.screen_get_size())
	var vp := get_viewport().get_visible_rect().size
	if screen.x <= 0 or screen.y <= 0:
		return Vector4.ZERO
	var sx := vp.x / screen.x
	var sy := vp.y / screen.y
	return Vector4(
		safe.position.y * sy,
		(screen.y - safe.end.y) * sy,
		safe.position.x * sx,
		(screen.x - safe.end.x) * sx)
