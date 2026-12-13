extends CanvasLayer

signal event_received(event: Dictionary, replay: bool)
signal pending_received(pending: Array)
signal connection_changed(state: String, reason: String)
signal pairing_view_changed(visible: bool)

const PROTOCOL_VERSION := 1
const HEARTBEAT_SECONDS := 20.0
const MAX_MISSED_PONGS := 2
const BASE_BACKOFF := 1.0
const MAX_BACKOFF := 30.0
var _payload: Dictionary = {}
var _session_token := ""
var _native
var _socket := WebSocketPeer.new()
var _http_pair: HTTPRequest
var _http_unpair: HTTPRequest
var _status: Label
var _pair_field: LineEdit
var _pair_error: Label
var _pairing_root: Control
var _manual_pairing_controls: Array[Control] = []
var _status_panel: PanelContainer
var _status_row_label: Label
var _pairing_visible := false
var _pending_payload: Dictionary = {}
var _reason := ""
var _last_event_id := ""
var _seen_ids: Dictionary = {}
var _backoff := BASE_BACKOFF
var _reconnect_at := -1.0
var _heartbeat_elapsed := 0.0
var _missed_pongs := 0
var _ping_outstanding := false
var _was_open := false
var _foreground := true
var _interfaces_check := 0.0
var _interface_signature := ""
var _release_requests: Dictionary = {}


func _ready() -> void:
	layer = 35
	_connect_native_plugin()
	_build_pairing_ui()
	_load_pairing()
	_interface_signature = _network_signature()
	if not _session_token.is_empty():
		_show_pairing_view(false)
		_connect_now()
	else:
		_show_pairing_view(true)


func _process(delta: float) -> void:
	_socket.poll()
	var state := _socket.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _was_open:
			_was_open = true
			_heartbeat_elapsed = 0.0
			_missed_pongs = 0
			_ping_outstanding = false
			_set_connection("ansluter", "WebSocket öppen, väntar på welcome")
			_socket.send_text(JSON.stringify({"type": "hello", "protocolVersion": PROTOCOL_VERSION, "lastEventId": _last_event_id if not _last_event_id.is_empty() else null}))
		while _socket.get_available_packet_count() > 0:
			_handle_frame(_socket.get_packet().get_string_from_utf8())
		_heartbeat_elapsed += delta
		if _heartbeat_elapsed >= HEARTBEAT_SECONDS:
			_heartbeat_elapsed = 0.0
			if _ping_outstanding:
				_missed_pongs += 1
				if _missed_pongs >= MAX_MISSED_PONGS:
					_drop("två heartbeat-pong saknas")
					return
			_ping_outstanding = true
			_socket.send_text(JSON.stringify({"type": "ping"}))
	elif _was_open and state != WebSocketPeer.STATE_CONNECTING:
		_was_open = false
		_schedule_reconnect("WebSocket stängd (%s)" % _socket.get_close_code())
	elif state == WebSocketPeer.STATE_CLOSED and _session_token != "" and _reconnect_at < 0.0:
		_schedule_reconnect("frånkopplad")
	if _reconnect_at >= 0.0 and Time.get_ticks_msec() / 1000.0 >= _reconnect_at:
		_connect_now()
	_interfaces_check += delta
	if _interfaces_check >= 2.0:
		_interfaces_check = 0.0
		var signature := _network_signature()
		if signature != _interface_signature:
			_interface_signature = signature
			if _foreground and not _session_token.is_empty():
				_connect_now()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_foreground = true
		if not _session_token.is_empty():
			_connect_now()
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_foreground = false


func _build_pairing_ui() -> void:
	var root := Control.new()
	root.name = "PairingView"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	_pairing_root = root
	var background := ColorRect.new()
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.color = Color("f2e8d0")
	root.add_child(background)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(350, 390)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("e4d7bd")
	style.border_color = Color("596168")
	style.set_border_width_all(2)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 20
	style.content_margin_bottom = 20
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	panel.add_child(column)
	var title := Label.new()
	title.text = "WERKZ PAIRING"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_color", Color("202629"))
	title.add_theme_font_size_override("font_size", 21)
	column.add_child(title)
	_status = Label.new()
	_status.text = "Frånkopplad — skanna daemonens QR-kod"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_color_override("font_color", Color("202629"))
	_status.add_theme_font_size_override("font_size", 12)
	column.add_child(_status)
	var scan_button := Button.new()
	scan_button.text = "SCAN PAIRING QR"
	scan_button.custom_minimum_size = Vector2(0, 68)
	scan_button.add_theme_font_size_override("font_size", 18)
	scan_button.pressed.connect(_scan_qr)
	column.add_child(scan_button)
	var fallback := Label.new()
	fallback.text = "PAIRING PAYLOAD"
	fallback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fallback.add_theme_color_override("font_color", Color("4c5156"))
	fallback.add_theme_font_size_override("font_size", 10)
	column.add_child(fallback)
	_manual_pairing_controls.append(fallback)
	_pair_field = LineEdit.new()
	_pair_field.placeholder_text = "base64url pairing-payload"
	_pair_field.custom_minimum_size.y = 42
	_pair_field.add_theme_font_size_override("font_size", 12)
	column.add_child(_pair_field)
	_manual_pairing_controls.append(_pair_field)
	var paste_button := Button.new()
	paste_button.text = "KLISTRA IN FRÅN URKLIPP"
	paste_button.custom_minimum_size.y = 42
	paste_button.pressed.connect(_paste_clipboard)
	column.add_child(paste_button)
	_manual_pairing_controls.append(paste_button)
	var button := Button.new()
	button.text = "PAIR"
	button.custom_minimum_size.y = 42
	button.pressed.connect(_submit_manual_payload)
	column.add_child(button)
	_manual_pairing_controls.append(button)
	_pair_error = Label.new()
	_pair_error.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pair_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pair_error.add_theme_color_override("font_color", Color("a02020"))
	_pair_error.add_theme_font_size_override("font_size", 11)
	column.add_child(_pair_error)
	_manual_pairing_controls.append(_pair_error)
	for control in _manual_pairing_controls:
		control.visible = false
	var enter_by_hand := Button.new()
	enter_by_hand.text = "ENTER BY HAND"
	enter_by_hand.flat = true
	enter_by_hand.add_theme_color_override("font_color", Color("4c5156"))
	enter_by_hand.add_theme_font_size_override("font_size", 12)
	enter_by_hand.pressed.connect(_show_manual_pairing)
	column.add_child(enter_by_hand)
	var status_bar := PanelContainer.new()
	status_bar.position = Vector2(8, 8)
	status_bar.size = Vector2(374, 40)
	var status_style := StyleBoxFlat.new()
	status_style.bg_color = Color("e4d7bd")
	status_style.border_color = Color("596168")
	status_style.set_border_width_all(1)
	status_style.content_margin_left = 8
	status_style.content_margin_right = 8
	status_style.content_margin_top = 4
	status_style.content_margin_bottom = 4
	status_bar.add_theme_stylebox_override("panel", status_style)
	root.add_child(status_bar)
	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 6)
	status_bar.add_child(status_row)
	_status_row_label = Label.new()
	_status_row_label.text = "DAEMON"
	_status_row_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_row_label.add_theme_color_override("font_color", Color("202629"))
	_status_row_label.add_theme_font_size_override("font_size", 11)
	status_row.add_child(_status_row_label)
	if OS.is_debug_build():
		var unpair_button := Button.new()
		unpair_button.text = "UNPAIR"
		unpair_button.custom_minimum_size = Vector2(74, 30)
		unpair_button.pressed.connect(_unpair)
		status_row.add_child(unpair_button)
	_status_panel = status_bar
	_status_panel.visible = false


func _connect_native_plugin() -> void:
	if not Engine.has_singleton("WerkzHaptics"):
		return
	_native = Engine.get_singleton("WerkzHaptics")
	_native.connect("qr_scanned", _on_qr_scanned)
	_native.connect("scan_cancelled", _on_scan_cancelled)
	_native.connect("camera_denied", _on_camera_denied)
	_native.connect("manual_entry_requested", _show_manual_pairing)
	_native.connect("scanner_error", _on_scanner_error)


func _scan_qr() -> void:
	if _native == null:
		_set_connection("frånkopplad", "QR-skannern finns bara i iOS-bygget")
		return
	_pair_error.text = ""
	_native.scan_qr()


func _on_qr_scanned(raw_value: String) -> void:
	_process_pairing_payload(raw_value)


func _on_scan_cancelled() -> void:
	_pair_error.text = "QR-skanningen avbröts."


func _on_camera_denied() -> void:
	_pair_error.text = "Kamerabehörighet nekad. Tillåt kameraåtkomst i Inställningar."
	_show_manual_pairing()


func _on_scanner_error(message: String) -> void:
	_pair_error.text = message
	_show_manual_pairing()


func _show_manual_pairing() -> void:
	for control in _manual_pairing_controls:
		control.visible = true
	if is_instance_valid(_pair_field):
		_pair_field.grab_focus()


func _paste_clipboard() -> void:
	_pair_field.text = _clean_payload(DisplayServer.clipboard_get())
	_pair_error.text = ""


func _submit_manual_payload() -> void:
	_process_pairing_payload(_pair_field.text)


func _clean_payload(raw: String) -> String:
	var cleaned := ""
	for character in raw:
		var code := character.unicode_at(0)
		var whitespace := code <= 0x20 or code in [0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000] or (code >= 0x2000 and code <= 0x200A)
		var invisible := code in [0x00AD, 0x034F, 0x061C, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x180E, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2060, 0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF]
		if whitespace or invisible:
			continue
		cleaned += character
	return cleaned


func _process_pairing_payload(raw: String) -> void:
	var cleaned := _clean_payload(raw)
	if cleaned.is_empty():
		_pair_error.text = "Pairing-fältet är tomt."
		return
	var normalized := cleaned.replace("-", "+").replace("_", "/")
	while normalized.length() % 4 != 0:
		normalized += "="
	var bytes := Marshalls.base64_to_raw(normalized)
	if bytes.is_empty():
		_pair_error.text = "Payloaden kunde inte avkodas. Skanna daemonens WERKZ QR-kod."
		return
	var decoded := bytes.get_string_from_utf8()
	var payload: Variant = JSON.parse_string(decoded)
	if not payload is Dictionary:
		_pair_error.text = "Payloaden kunde inte avkodas som JSON."
		return
	var missing: PackedStringArray = []
	for key in ["host", "port", "token"]:
		if not payload.has(key):
			missing.append(key)
	if not missing.is_empty():
		_pair_error.text = "Pairing-payload saknar fält: %s." % ", ".join(missing)
		return
	if not payload["host"] is String or not payload["port"] is int or not payload["token"] is String:
		_pair_error.text = "Pairing-payload saknar giltiga host, port eller token-fält."
		return
	_pending_payload = payload
	_http_pair = HTTPRequest.new()
	add_child(_http_pair)
	_http_pair.request_completed.connect(_on_pair_completed)
	var url := "http://%s:%s/pair" % [str(payload.host), str(payload.port)]
	var err := _http_pair.request(url, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, JSON.stringify({"token": str(payload.token)}))
	if err != OK:
		_http_pair.queue_free()
		_http_pair = null
		_pair_error.text = "Nådde inte daemonen på %s:%s (HTTP-fel %s)." % [str(payload.host), str(payload.port), err]
		_pending_payload.clear()
	else:
		_pair_error.text = "Ansluter till daemonen på %s:%s …" % [str(payload.host), str(payload.port)]


func _on_pair_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if is_instance_valid(_http_pair):
		_http_pair.queue_free()
	_http_pair = null
	if result != HTTPRequest.RESULT_SUCCESS:
		_pair_error.text = "Nådde inte daemonen på %s:%s. Kontrollera att daemonen kör och att båda enheterna är på samma nätverk." % [str(_pending_payload.get("host", "?")), str(_pending_payload.get("port", "?"))]
		_pending_payload.clear()
		return
	var reply: Variant = JSON.parse_string(body.get_string_from_utf8())
	if code != 200 or not reply is Dictionary or not reply.has("sessionToken"):
		var daemon_error := str(reply.get("error", "HTTP %s" % code)) if reply is Dictionary else "HTTP %s" % code
		if daemon_error.contains("already used"):
			_pair_error.text = "Pairing-token har redan använts. Be datorn skapa en ny QR-kod med `werkz qr`."
		elif daemon_error.contains("does not match"):
			_pair_error.text = "Pairing-token har gått ut eller hör till en annan daemon. Be datorn skapa en ny QR-kod med `werkz qr`."
		else:
			_pair_error.text = "Pairing misslyckades på %s:%s: %s" % [str(_pending_payload.get("host", "?")), str(_pending_payload.get("port", "?")), daemon_error]
		_pending_payload.clear()
		return
	var host := str(_pending_payload.get("host", ""))
	var port := int(_pending_payload.get("port", 0))
	_session_token = str(reply.sessionToken)
	_payload = {"host": host, "port": port}
	_last_event_id = ""
	_seen_ids.clear()
	if _native == null or not _native.keychain_save(host, port, _session_token, _last_event_id):
		_session_token = ""
		_payload.clear()
		_pending_payload.clear()
		_pair_error.text = "Kunde inte spara sessionen i iOS Keychain. Försök igen."
		return
	_pending_payload.clear()
	_pair_field.text = ""
	_pair_error.text = ""
	_show_pairing_view(false)
	_connect_now()


func _load_pairing() -> void:
	# S3 stored credentials in plaintext. Remove that temporary file without
	# migrating it; only a new explicit S4 pairing can create Keychain state.
	var legacy_path := ProjectSettings.globalize_path("user://daemon_pairing.json")
	if FileAccess.file_exists(legacy_path):
		DirAccess.remove_absolute(legacy_path)
	if _native == null:
		return
	var stored: Dictionary = _native.keychain_load()
	if stored.is_empty():
		return
	var host := str(stored.get("host", ""))
	var port := int(stored.get("port", 0))
	_session_token = str(stored.get("sessionToken", ""))
	_last_event_id = str(stored.get("lastEventId", ""))
	if not host.is_empty() and port > 0 and not _session_token.is_empty():
		_payload = {"host": host, "port": port}


func _persist_event_cursor() -> void:
	if _native != null and not _payload.is_empty() and not _session_token.is_empty():
		if not _native.keychain_save(str(_payload.host), int(_payload.port), _session_token, _last_event_id):
			_set_connection("ansluten", "Keychain kunde inte uppdatera senaste event-ID")


func _show_pairing_view(show: bool) -> void:
	_pairing_visible = show
	if is_instance_valid(_pairing_root):
		_pairing_root.visible = show
	if is_instance_valid(_status_panel):
		_status_panel.visible = not show
	pairing_view_changed.emit(show)


func _unpair() -> void:
	if _native == null or not _native.keychain_delete():
		_pair_error.text = "Kunde inte radera pairing-sessionen från iOS Keychain."
		return
	var host := str(_payload.get("host", ""))
	var port := int(_payload.get("port", 0))
	var token := _session_token
	if not host.is_empty() and port > 0 and not token.is_empty():
		_http_unpair = HTTPRequest.new()
		add_child(_http_unpair)
		var request := _http_unpair
		request.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
			if result != HTTPRequest.RESULT_SUCCESS or code != 200:
				_set_connection("frånkopplad", "lokalt bortparad; daemonen kunde inte bekräfta POST /unpair")
			request.queue_free()
			if _http_unpair == request:
				_http_unpair = null
		)
		var url := "http://%s:%s/unpair" % [host, port]
		var err := request.request(url, PackedStringArray(["Authorization: Bearer %s" % token]), HTTPClient.METHOD_POST)
		if err != OK:
			request.queue_free()
			_http_unpair = null
	if _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		_socket.close()
	_session_token = ""
	_payload.clear()
	_last_event_id = ""
	_seen_ids.clear()
	_reconnect_at = -1.0
	_set_connection("frånkopplad", "bortparad")
	_show_pairing_view(true)


func _connect_now() -> void:
	if _payload.is_empty() or _session_token.is_empty():
		return
	_reconnect_at = -1.0
	if _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		_socket.close()
	_was_open = false
	_socket = WebSocketPeer.new()
	var url := "ws://%s:%s/ws?token=%s" % [str(_payload.host), str(_payload.port), str(_session_token).uri_encode()]
	var err := _socket.connect_to_url(url)
	if err != OK:
		_schedule_reconnect("WebSocket connect-fel %s" % err)
	else:
		_set_connection("ansluter", "försöker ansluta till %s:%s" % [str(_payload.host), str(_payload.port)])


func _handle_frame(text: String) -> void:
	var msg: Variant = JSON.parse_string(text)
	if not msg is Dictionary:
		return
	match str(msg.get("type", "")):
		"welcome":
			_backoff = BASE_BACKOFF
			_set_connection("ansluten", "daemon online")
			pending_received.emit(msg.get("pending", []))
		"event":
			var event: Dictionary = msg.get("event", {})
			var id := str(event.get("eventId", ""))
			if id.is_empty() or _seen_ids.has(id):
				return
			_seen_ids[id] = true
			_last_event_id = id
			while _seen_ids.size() > 512:
				_seen_ids.erase(_seen_ids.keys()[0])
			_persist_event_cursor()
			event_received.emit(event, msg.get("replay", false) == true)
		"pong":
			_ping_outstanding = false
			_missed_pongs = 0
			_backoff = BASE_BACKOFF
		"released":
			var request: HTTPRequest = _release_requests.get(str(msg.get("decisionId", "")))
			if is_instance_valid(request):
				request.queue_free()
		"error":
			_schedule_reconnect("daemon error: %s" % str(msg.get("message", "unknown")))


func release_decision(decision_id: String, decision: String, card: Node) -> void:
	var request := HTTPRequest.new()
	add_child(request)
	_release_requests[decision_id] = request
	request.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		_release_requests.erase(decision_id)
		request.queue_free()
		var ok := result == HTTPRequest.RESULT_SUCCESS and code == 200
		var reply: Variant = JSON.parse_string(body.get_string_from_utf8()) if not body.is_empty() else null
		if ok and is_instance_valid(card):
			card.release_confirmed(decision_id)
		elif is_instance_valid(card):
			card.release_failed(decision_id, str(reply.get("error", "HTTP %s" % code)) if reply is Dictionary else "daemonen kan inte nås")
	)
	var query := "id=%s&decision=%s" % [decision_id.uri_encode(), decision.uri_encode()]
	var url := "http://%s:%s/release?%s" % [str(_payload.host), str(_payload.port), query]
	var err := request.request(url, PackedStringArray(["Authorization: Bearer %s" % _session_token]), HTTPClient.METHOD_GET)
	if err != OK:
		_release_requests.erase(decision_id)
		request.queue_free()
		if is_instance_valid(card):
			card.release_failed(decision_id, "HTTP-fel %s" % err)


func _drop(reason: String) -> void:
	_socket.close()
	_was_open = false
	_schedule_reconnect(reason)


func _schedule_reconnect(reason: String) -> void:
	if _session_token.is_empty():
		_set_connection("frånkopplad", reason)
		return
	var jitter := randf_range(0.7, 1.3)
	_reconnect_at = Time.get_ticks_msec() / 1000.0 + _backoff * jitter
	_backoff = minf(_backoff * 2.0, MAX_BACKOFF)
	_set_connection("frånkopplad", "%s; återförsök om %.1f s" % [reason, maxf(0.0, _reconnect_at - Time.get_ticks_msec() / 1000.0)])


func _set_connection(state: String, reason: String) -> void:
	_reason = reason
	if is_instance_valid(_status):
		_status.text = "%s — %s" % [state.capitalize(), reason]
	if is_instance_valid(_status_row_label):
		_status_row_label.text = "%s — %s" % [state.capitalize(), reason]
	connection_changed.emit(state, reason)


func _network_signature() -> String:
	var addresses: PackedStringArray = []
	for iface in IP.get_local_interfaces():
		for address in iface.get("addresses", []):
			addresses.append(str(address))
	addresses.sort()
	return ",".join(addresses)
