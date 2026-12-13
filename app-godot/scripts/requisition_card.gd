extends CanvasLayer

signal active_changed(active: bool)
signal decision_swiped(decision_id: String, decision: String)

const FIXTURE_PATH := "res://content/requisition_fixture.json"
const STAMP_AUDIO := preload("res://assets/sfx/stamp.wav")
const ENTER_MS := 240
const SPRING_BACK_MS := 340
const FLY_OFF_MS := 260
const STAMP_MS := 1150
const REDUCED_STAMP_MS := 420
const STAMP_AFTER_FLY_MS := 200
const COMMIT_FRACTION := 0.26
const FLICK_VELOCITY := 900.0
const PREVIEW_START := 44.0
const MAX_ANGLE := 0.30

const CREAM := Color("f2e8d0")
const MANILA := Color("e6d2a6")
const CARBON := Color("d9d2c0")
const STEEL := Color("7b8086")
const GUNMETAL := Color("4c5156")
const MACHINE := Color("2e3134")
const OIL := Color("1a1c1e")
const STAMP_RED := Color("b22222")
const APPROVAL_GREEN := Color("2e7d46")

var reduced_effects := false
var _fixture: Dictionary = {}
var _card_active := false
var _committing := false
var _decision := ""
var _requisition_index := -1
var _drag := Vector2.ZERO
var _grip := Vector2.ZERO
var _card_size := Vector2(366.0, 488.0)
var _base_position := Vector2(12.0, 40.0)
var _touch_index := -1
var _last_position := Vector2.ZERO
var _last_drag_usec := 0
var _velocity_x := 0.0
var _velocity_positions: Array[Vector2] = []
var _velocity_times_usec: Array[int] = []
var _preview_progress := 0.0
var _fly_elapsed := 0.0
var _stamp_wait := 0.0
var _stamp_elapsed := -1.0
var _stamp_duration := STAMP_MS
var _fly_target := Vector2.ZERO
var _enter_tween: Tween
var _spring_tween: Tween
var _fly_tween: Tween
var _root: Control
var _card: Panel
var _header_label: Label
var _req_label: Label
var _chips: HFlowContainer
var _diff_lines: VBoxContainer
var _preview_tint: ColorRect
var _preview_label: Label
var _stamp_panel: Panel
var _stamp_label: Label
var _next_button: Button
var _audio: AudioStreamPlayer
var _mono_font: SystemFont
var _mono_bold_font: SystemFont
var _active_decision_id := ""
var _release_waiting := false
var _release_error := ""
var _test_card_enabled := false


func _ready() -> void:
	layer = 40
	var file := FileAccess.open(FIXTURE_PATH, FileAccess.READ)
	if file == null:
		push_error("Requisition fixture is missing: " + FIXTURE_PATH)
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary or not parsed.has("diff_lines"):
		push_error("Requisition fixture must contain diff_lines: " + FIXTURE_PATH)
		return
	_fixture = parsed
	_mono_font = SystemFont.new()
	_mono_font.font_names = PackedStringArray(["Menlo", "SFMono-Regular", "Courier"])
	_mono_bold_font = SystemFont.new()
	_mono_bold_font.font_names = PackedStringArray(["Menlo", "SFMono-Bold", "Courier-Bold"])
	_mono_bold_font.font_weight = 700
	for arg in OS.get_cmdline_user_args():
		if arg == "--reduced-effects":
			reduced_effects = true
	_base_position.y = maxf(140.0, _safe_top_logical() + 8.0)
	if OS.is_debug_build():
		_base_position.y = maxf(_base_position.y, 166.0) # Keep the live performance overlay unobstructed.
	_create_ui()
	_next_button.visible = OS.is_debug_build()


func _safe_top_logical() -> float:
	if not OS.has_feature("mobile"):
		return 0.0
	var screen := Vector2(DisplayServer.screen_get_size())
	var viewport_size := get_viewport().get_visible_rect().size
	if screen.y <= 0.0:
		return 0.0
	return DisplayServer.get_display_safe_area().position.y * viewport_size.y / screen.y


func _create_ui() -> void:
	_root = Control.new()
	_root.name = "RequisitionCardLayer"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_card = Panel.new()
	_card.name = "RequisitionDocument"
	_card.position = _base_position
	_card.size = _card_size
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.pivot_offset = Vector2(_card_size.x * 0.5, _card_size.y * 0.5)
	_card.add_theme_stylebox_override("panel", _panel_style(CREAM, GUNMETAL, 3, 0, 0, 0, 0))
	_root.add_child(_card)

	var content := VBoxContainer.new()
	content.position = Vector2(3.0, 3.0)
	content.size = _card_size - Vector2(6.0, 6.0)
	content.add_theme_constant_override("separation", 0)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.add_child(content)

	var header_shell := PanelContainer.new()
	header_shell.custom_minimum_size = Vector2(0, 58)
	header_shell.add_theme_stylebox_override("panel", _panel_style(MANILA, MANILA, 0, 14, 14, 8, 8))
	content.add_child(header_shell)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	header_shell.add_child(header)
	var mark := _label("W", 22, MACHINE, true)
	mark.custom_minimum_size.x = 24
	header.add_child(mark)
	var headings := VBoxContainer.new()
	headings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	headings.add_theme_constant_override("separation", 0)
	header.add_child(headings)
	_req_label = _label("REQUISITION R-0184", 15, MACHINE, true)
	headings.add_child(_req_label)
	var department := _label("DEPARTMENT OF AGENT OPERATIONS", 8, GUNMETAL)
	department.add_theme_constant_override("outline_size", 0)
	headings.add_child(department)

	var body_margin := MarginContainer.new()
	body_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_margin.add_theme_constant_override("margin_left", 14)
	body_margin.add_theme_constant_override("margin_right", 14)
	body_margin.add_theme_constant_override("margin_top", 12)
	body_margin.add_theme_constant_override("margin_bottom", 10)
	content.add_child(body_margin)
	var body := VBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	body_margin.add_child(body)
	_chips = HFlowContainer.new()
	_chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chips.add_theme_constant_override("h_separation", 7)
	_chips.add_theme_constant_override("v_separation", 6)
	body.add_child(_chips)

	var diff := PanelContainer.new()
	diff.custom_minimum_size = Vector2(0, 224)
	diff.size_flags_vertical = Control.SIZE_EXPAND_FILL
	diff.add_theme_stylebox_override("panel", _panel_style(CARBON, STEEL, 1, 10, 10, 8, 8))
	body.add_child(diff)
	_diff_lines = VBoxContainer.new()
	_diff_lines.add_theme_constant_override("separation", 7)
	diff.add_child(_diff_lines)

	var hints := HBoxContainer.new()
	hints.custom_minimum_size.y = 22
	hints.add_theme_constant_override("separation", 4)
	body.add_child(hints)
	var deny := _label("‹ SWIPE — DENIED", 10, STAMP_RED, true)
	deny.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hints.add_child(deny)
	var approve := _label("APPROVED — SWIPE ›", 10, APPROVAL_GREEN, true)
	approve.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	approve.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hints.add_child(approve)

	_preview_tint = ColorRect.new()
	_preview_tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_tint.color = Color.TRANSPARENT
	_card.add_child(_preview_tint)
	_preview_label = _label("", 30, STAMP_RED, true)
	_preview_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_preview_label.position = Vector2(-110, -28)
	_preview_label.size = Vector2(220, 56)
	_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_preview_label.rotation = -0.22
	_preview_label.add_theme_color_override("font_color", STAMP_RED)
	_preview_label.add_theme_color_override("font_outline_color", STAMP_RED)
	_preview_label.add_theme_constant_override("outline_size", 3)
	_preview_label.visible = false
	_preview_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.add_child(_preview_label)

	_stamp_panel = Panel.new()
	_stamp_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_stamp_panel.size = Vector2(316, 94)
	_stamp_panel.position = Vector2(-158, -47)
	_stamp_panel.pivot_offset = _stamp_panel.size * 0.5
	_stamp_panel.rotation = -0.22
	_stamp_panel.visible = false
	_stamp_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stamp_panel.add_theme_stylebox_override("panel", _panel_style(Color(0, 0, 0, 0), STAMP_RED, 5, 22, 22, 10, 10))
	_root.add_child(_stamp_panel)
	_stamp_label = _label("APPROVED", 34, STAMP_RED, true)
	_stamp_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stamp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stamp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_stamp_panel.add_child(_stamp_label)
	_stamp_panel.modulate.a = 0.0

	_next_button = Button.new()
	_next_button.name = "SendNextTestCard"
	_next_button.text = "SEND TEST CARD"
	_next_button.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_next_button.offset_left = 18
	_next_button.offset_right = -18
	_next_button.offset_top = -66
	_next_button.offset_bottom = -18
	_next_button.visible = false
	_next_button.pressed.connect(show_test_card)
	_next_button.add_theme_stylebox_override("normal", _button_style())
	_next_button.add_theme_stylebox_override("hover", _button_style())
	_next_button.add_theme_stylebox_override("pressed", _button_style())
	_next_button.add_theme_color_override("font_color", CREAM)
	_next_button.add_theme_font_size_override("font_size", 13)
	_next_button.add_theme_font_override("font", _mono_bold_font)
	_root.add_child(_next_button)

	_audio = AudioStreamPlayer.new()
	_audio.stream = STAMP_AUDIO
	_audio.volume_db = -2.0
	add_child(_audio)
	_rebuild_fixture_content()


func _label(text_value: String, font_size: int, color: Color, bold := false) -> Label:
	var label := Label.new()
	label.text = text_value
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_override("font", _mono_bold_font if bold else _mono_font)
	return label


func _panel_style(bg: Color, border: Color, border_width: int, left: int, right: int, top: int, bottom: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.content_margin_left = left
	style.content_margin_right = right
	style.content_margin_top = top
	style.content_margin_bottom = bottom
	return style


func _button_style() -> StyleBoxFlat:
	var style := _panel_style(MACHINE, GUNMETAL, 2, 12, 12, 8, 8)
	style.set_corner_radius_all(3)
	return style


func _rebuild_fixture_content() -> void:
	_req_label.text = "REQUISITION %s" % String(_fixture.get("requisition_no", "R-0184"))
	for child in _chips.get_children():
		child.queue_free()
	_add_chip("WORKER", String(_fixture["worker"]), GUNMETAL)
	_add_chip("CLASS", String(_fixture["decision_class"]), GUNMETAL)
	_add_chip("FLAG", String(_fixture["flag"]), STAMP_RED)
	_add_chip("LINES", str(_fixture["diff_lines"].size()), GUNMETAL)
	_add_chip("SUBJECT", String(_fixture["tool"]), GUNMETAL)
	for child in _diff_lines.get_children():
		child.queue_free()
	for line_value in _fixture["diff_lines"]:
		var line: Dictionary = line_value
		var color := GUNMETAL
		match String(line["kind"]):
			"remove": color = STAMP_RED
			"add": color = APPROVAL_GREEN
			"context": color = STEEL
		var label := _label(String(line["text"]), 11, color)
		label.custom_minimum_size.y = 21
		_diff_lines.add_child(label)


func _add_chip(key: String, value: String, color: Color) -> void:
	var chip := PanelContainer.new()
	chip.add_theme_stylebox_override("panel", _panel_style(CARBON, color, 1, 7, 7, 3, 3))
	var label := _label("%s: %s" % [key, value], 9, color, true)
	chip.add_child(label)
	_chips.add_child(chip)


func _show_new_card() -> void:
	if not _test_card_enabled:
		return
	_requisition_index += 1
	_rebuild_fixture_content()
	_committing = false
	_decision = ""
	_drag = Vector2.ZERO
	_preview_progress = 0.0
	_card.position = _base_position + Vector2(0.0, get_viewport().get_visible_rect().size.y)
	_card.rotation = 0.0
	_card.scale = Vector2.ONE
	_card.modulate.a = 1.0
	_card.visible = true
	_stamp_panel.visible = false
	_stamp_panel.modulate.a = 0.0
	_next_button.visible = false
	_card_active = true
	_test_card_enabled = false
	_active_decision_id = "test-%d" % _requisition_index
	active_changed.emit(true)
	if _enter_tween != null and _enter_tween.is_running():
		_enter_tween.kill()
	_enter_tween = create_tween()
	_enter_tween.tween_method(_set_enter_progress, 0.0, 1.0, float(ENTER_MS) / 1000.0)


func _set_enter_progress(value: float) -> void:
	_card.position = _base_position + Vector2(0.0, (1.0 - value) * get_viewport().get_visible_rect().size.y)


func _input(event: InputEvent) -> void:
	if not _card_active or _committing:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if _touch_index != -1:
				return
			if not _card.get_global_rect().has_point(event.position):
				return
			_touch_index = event.index
			_begin_drag(event.position)
			get_viewport().set_input_as_handled()
		else:
			if event.index != _touch_index:
				return
			_finish_drag(event.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and event.index == _touch_index:
		_update_drag(event.position, event.relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and _card.get_global_rect().has_point(event.position):
			_touch_index = 0
			_begin_drag(event.position)
		elif not event.pressed and _touch_index == 0:
			_finish_drag(event.position)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _touch_index == 0 and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_update_drag(event.position, event.relative)
		get_viewport().set_input_as_handled()


func _begin_drag(position: Vector2) -> void:
	Haptics.prepare_selection()
	Haptics.prepare_impact("heavy")
	if _spring_tween != null and _spring_tween.is_running():
		_spring_tween.kill()
	_grip = position - _card.position
	_last_position = position
	_last_drag_usec = Time.get_ticks_usec()
	_velocity_x = 0.0
	_velocity_positions.clear()
	_velocity_times_usec.clear()
	_record_velocity_sample(position, _last_drag_usec)


func _update_drag(position: Vector2, relative: Vector2) -> void:
	_drag += relative
	var now := Time.get_ticks_usec()
	_record_velocity_sample(position, now)
	_velocity_x = _estimate_velocity_x(now)
	_last_position = position
	_last_drag_usec = now
	_apply_drag()
	var threshold := _card_size.x * COMMIT_FRACTION
	_preview_progress = clampf((absf(_drag.x) - PREVIEW_START) / maxf(threshold - PREVIEW_START, 1.0), 0.0, 1.0)
	_update_preview()
	if absf(_drag.x) > threshold:
		# Flutter calls selectionClick on every drag update beyond the threshold.
		Haptics.selection()


func _finish_drag(position: Vector2) -> void:
	var now := Time.get_ticks_usec()
	if position != _last_position:
		_record_velocity_sample(position, now)
		_velocity_x = _estimate_velocity_x(now)
	elif _velocity_times_usec.is_empty() or now - _velocity_times_usec.back() > 100000:
		_velocity_x = 0.0
	_touch_index = -1
	var threshold := _card_size.x * COMMIT_FRACTION
	var past := absf(_drag.x) > threshold
	var flick := absf(_velocity_x) > FLICK_VELOCITY
	if past or flick:
		var direction := 1.0 if ( (_velocity_x if flick else _drag.x) >= 0.0) else -1.0
		_commit("allow" if direction > 0.0 else "deny")
	else:
		_spring_back()


func _record_velocity_sample(position: Vector2, time_usec: int) -> void:
	_velocity_positions.append(position)
	_velocity_times_usec.append(time_usec)
	while _velocity_times_usec.size() > 2 and time_usec - _velocity_times_usec[0] > 100000:
		_velocity_times_usec.pop_front()
		_velocity_positions.pop_front()


func _estimate_velocity_x(now_usec: int) -> float:
	if _velocity_times_usec.size() < 2 or now_usec - _velocity_times_usec.back() > 100000:
		return 0.0
	var elapsed := float(_velocity_times_usec.back() - _velocity_times_usec.front()) / 1000000.0
	if elapsed <= 0.0001:
		return 0.0
	return (_velocity_positions.back().x - _velocity_positions.front().x) / elapsed


func _apply_drag() -> void:
	_card.position = _base_position + _drag
	_card.rotation = (_drag.x / maxf(_card_size.x, 1.0)) * MAX_ANGLE
	_card.pivot_offset = _grip


func _spring_back() -> void:
	var from := _drag
	if _spring_tween != null and _spring_tween.is_running():
		_spring_tween.kill()
	_spring_tween = create_tween()
	_spring_tween.tween_method(func(t: float) -> void:
		_drag = from.lerp(Vector2.ZERO, _elastic_out(t))
		_apply_drag()
	, 0.0, 1.0, float(SPRING_BACK_MS) / 1000.0)
	_spring_tween.finished.connect(func() -> void:
		_drag = Vector2.ZERO
		_card.rotation = 0.0
		_card.position = _base_position
		_preview_progress = 0.0
		_update_preview()
	)


func _commit(decision: String) -> void:
	_committing = true
	_decision = decision
	_touch_index = -1
	_release_waiting = true
	_release_error = ""
	decision_swiped.emit(_active_decision_id, decision)
	_stamp_label.text = "SENDING…"
	_stamp_label.add_theme_color_override("font_color", MACHINE)
	_stamp_panel.add_theme_stylebox_override("panel", _panel_style(Color(0, 0, 0, 0), MACHINE, 3, 22, 22, 10, 10))
	return


func release_confirmed(decision_id: String) -> void:
	if decision_id != _active_decision_id or not _release_waiting:
		return
	_release_waiting = false
	_start_commit_animation()


func release_failed(decision_id: String, reason: String) -> void:
	if decision_id != _active_decision_id:
		return
	_release_waiting = false
	_committing = false
	_decision = ""
	_release_error = reason
	_stamp_label.text = "RETRY: " + reason
	_stamp_label.add_theme_color_override("font_color", STAMP_RED)
	_stamp_panel.visible = true
	_stamp_panel.modulate.a = 1.0
	_stamp_panel.scale = Vector2.ONE
	_card.position = _base_position
	_card.rotation = 0.0
	_drag = Vector2.ZERO
	_card.visible = true
	_card_active = true
	active_changed.emit(true)


func _start_commit_animation() -> void:
	if _fly_tween != null and _fly_tween.is_running():
		_fly_tween.kill()
	var color: Color = APPROVAL_GREEN if _decision == "allow" else STAMP_RED
	_stamp_label.text = "APPROVED" if _decision == "allow" else "DENIED"
	_stamp_label.add_theme_color_override("font_color", color)
	_stamp_panel.add_theme_stylebox_override("panel", _panel_style(Color(0, 0, 0, 0), color, 5, 22, 22, 10, 10))
	Haptics.impact("heavy")
	_audio.stop()
	_audio.play()
	if reduced_effects:
		_stamp_duration = REDUCED_STAMP_MS
		_start_stamp()
		return
	_fly_target = Vector2((1.6 * _card_size.x) * (1.0 if _drag.x >= 0.0 else -1.0), _drag.y)
	var from := _drag
	_fly_tween = create_tween()
	_fly_tween.tween_method(func(t: float) -> void:
		_drag = from.lerp(_fly_target, _cubic_bezier(t, 0.42, 0.0, 1.0, 1.0))
		_apply_drag()
	, 0.0, 1.0, float(FLY_OFF_MS) / 1000.0)
	_fly_tween.finished.connect(func() -> void:
		_card.visible = false
	)
	_stamp_wait = float(STAMP_AFTER_FLY_MS) / 1000.0


func _start_stamp() -> void:
	_stamp_elapsed = 0.0
	_stamp_panel.visible = true
	_stamp_panel.scale = Vector2(2.6, 2.6)
	_stamp_panel.modulate.a = 0.0


func _process(delta: float) -> void:
	if _stamp_wait > 0.0:
		_stamp_wait = maxf(0.0, _stamp_wait - delta)
		if _stamp_wait == 0.0:
			_stamp_duration = STAMP_MS
			_start_stamp()
	if _stamp_elapsed < 0.0:
		return
	_stamp_elapsed += delta
	var t := clampf(_stamp_elapsed / (float(_stamp_duration) / 1000.0), 0.0, 1.0)
	var scale := 1.0
	var alpha := 1.0
	if t < 0.26:
		var p := _cubic_bezier(t / 0.26, 0.175, 0.885, 0.32, 1.275)
		scale = 2.6 - 1.6 * p
		alpha = clampf(t / 0.26, 0.0, 1.0)
	elif t < 0.78:
		scale = 1.0
		alpha = 1.0
	else:
		scale = 1.0
		alpha = clampf(1.0 - (t - 0.78) / 0.22, 0.0, 1.0)
	_stamp_panel.scale = Vector2.ONE * scale
	_stamp_panel.modulate.a = alpha
	if t >= 1.0:
		_stamp_elapsed = -1.0
		_stamp_panel.visible = false
		_card.visible = false
		_card_active = false
		_committing = false
		active_changed.emit(false)
		_next_button.visible = OS.is_debug_build() and not _card_active


func show_decision(decision: Dictionary) -> void:
	if _card_active:
		return
	var id := str(decision.get("decisionId", ""))
	if id.is_empty():
		return
	_active_decision_id = id
	_requisition_index += 1
	var diff_lines: Array = []
	for line in decision.get("diffCore", []):
		if line is Dictionary:
			var sign := str(line.get("sign", " "))
			diff_lines.append({"kind": "add" if sign == "+" else ("remove" if sign == "-" else "context"), "text": "%s%s" % [sign, str(line.get("text", ""))]})
	if diff_lines.is_empty():
		diff_lines.append({"kind": "context", "text": "(no diff — command decision)"})
	_fixture = {
		"requisition_no": _requisition_number(id),
		"worker": str(decision.get("workerId", "WORKER")),
		"decision_class": str(decision.get("decisionClass", "unknown")).to_upper(),
		"flag": str(decision.get("destructiveCategory", "REVERSIBLE")),
		"tool": str(decision.get("toolCategory", "Tool")),
		"diff_lines": diff_lines,
	}
	_rebuild_fixture_content()
	_release_waiting = false
	_release_error = ""
	_committing = false
	_decision = ""
	_drag = Vector2.ZERO
	_preview_progress = 0.0
	_card.position = _base_position + Vector2(0.0, get_viewport().get_visible_rect().size.y)
	_card.rotation = 0.0
	_card.modulate.a = 1.0
	_card.visible = true
	_stamp_panel.visible = false
	_stamp_panel.modulate.a = 0.0
	_next_button.visible = false
	_card_active = true
	active_changed.emit(true)
	_enter_tween = create_tween()
	_enter_tween.tween_method(_set_enter_progress, 0.0, 1.0, float(ENTER_MS) / 1000.0)


func _requisition_number(decision_id: String) -> String:
	var tail := decision_id.replace("-", "")
	if tail.is_empty():
		return "00-A"
	var number := tail.right(3).hex_to_int() % 100
	var letter := char(65 + (tail.unicode_at(0) % 26))
	return "%02d-%s" % [number, letter]


func show_test_card() -> void:
	if _card_active:
		return
	_test_card_enabled = true
	_show_new_card()


func _update_preview() -> void:
	if _preview_progress <= 0.0:
		_preview_tint.color = Color.TRANSPARENT
		_preview_label.visible = false
		return
	var approving := _drag.x > 0.0
	var color: Color = APPROVAL_GREEN if approving else STAMP_RED
	_preview_tint.color = Color(color.r, color.g, color.b, _preview_progress * 0.45)
	_preview_label.text = "APPROVED" if approving else "DENIED"
	_preview_label.add_theme_color_override("font_color", Color(color.r, color.g, color.b, _preview_progress))
	_preview_label.visible = true


func _elastic_out(t: float) -> float:
	if t == 0.0 or t == 1.0:
		return t
	var period := 0.4
	return pow(2.0, -10.0 * t) * sin((t - period / 4.0) * TAU / period) + 1.0


func _cubic_bezier(x: float, x1: float, y1: float, x2: float, y2: float) -> float:
	var target := clampf(x, 0.0, 1.0)
	var low := 0.0
	var high := 1.0
	var u := target
	for _i in range(16):
		var bx := _bezier_component(u, x1, x2)
		if absf(bx - target) < 0.0001:
			break
		if bx < target:
			low = u
		else:
			high = u
		u = (low + high) * 0.5
	return _bezier_component(u, y1, y2)


func _bezier_component(t: float, p1: float, p2: float) -> float:
	var inverse := 1.0 - t
	return 3.0 * inverse * inverse * t * p1 + 3.0 * inverse * t * t * p2 + t * t * t
