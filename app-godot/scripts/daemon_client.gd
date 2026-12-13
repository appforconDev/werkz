extends CanvasLayer

signal event_received(event: Dictionary, replay: bool)
signal pending_received(pending: Array)
signal connection_changed(state: String, reason: String)

const STORE_PATH := "user://daemon_pairing.json"
const PROTOCOL_VERSION := 1
const HEARTBEAT_SECONDS := 20.0
const MAX_MISSED_PONGS := 2
const BASE_BACKOFF := 1.0
const MAX_BACKOFF := 30.0
const WARNING := "DEBUG ONLY: pairing credentials are stored in user:// without Keychain protection. Temporary S3 storage; replace with QR + Keychain in S4."

var _payload: Dictionary = {}
var _session_token := ""
var _socket := WebSocketPeer.new()
var _http_pair: HTTPRequest
var _status: Label
var _pair_field: LineEdit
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
	layer = 20
	_build_pairing_ui()
	_load_pairing()
	_interface_signature = _network_signature()
	if not _session_token.is_empty():
		_connect_now()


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
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var panel := PanelContainer.new()
	panel.position = Vector2(8, 8)
	panel.size = Vector2(374, 92 if not OS.is_debug_build() else 130)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("e4d7bd")
	style.border_color = Color("596168")
	style.set_border_width_all(1)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 5
	style.content_margin_bottom = 5
	panel.add_theme_stylebox_override("panel", style)
	root.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 3)
	panel.add_child(column)
	_status = Label.new()
	_status.text = "Frånkopplad — klistra in pairing-payload"
	_status.add_theme_color_override("font_color", Color("202629"))
	_status.add_theme_font_size_override("font_size", 11)
	column.add_child(_status)
	_pair_field = LineEdit.new()
	_pair_field.placeholder_text = "Pairing-payload (base64url)"
	_pair_field.custom_minimum_size.y = 31
	_pair_field.add_theme_font_size_override("font_size", 11)
	column.add_child(_pair_field)
	var button := Button.new()
	button.text = "PAIR / ANSLUT"
	button.custom_minimum_size.y = 30
	button.pressed.connect(_pair)
	column.add_child(button)
	if OS.is_debug_build():
		var warning := Label.new()
		warning.text = WARNING
		warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		warning.add_theme_color_override("font_color", Color("a02020"))
		warning.add_theme_font_size_override("font_size", 9)
		column.add_child(warning)


func _pair() -> void:
	var raw := _pair_field.text.strip_edges()
	var normalized := raw.replace("-", "+").replace("_", "/")
	while normalized.length() % 4 != 0:
		normalized += "="
	var decoded := Marshalls.base64_to_raw(normalized).get_string_from_utf8()
	var payload: Variant = JSON.parse_string(decoded)
	if not payload is Dictionary or not payload.has("host") or not payload.has("port") or not payload.has("token"):
		_set_connection("frånkopplad", "ogiltig pairing-payload")
		return
	_payload = payload
	_http_pair = HTTPRequest.new()
	add_child(_http_pair)
	_http_pair.request_completed.connect(_on_pair_completed)
	var url := "http://%s:%s/pair" % [str(payload.host), str(payload.port)]
	var err := _http_pair.request(url, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, JSON.stringify({"token": str(payload.token)}))
	if err != OK:
		_set_connection("frånkopplad", "pair HTTP-fel %s" % err)
	else:
		_set_connection("ansluter", "pairar med daemon")


func _on_pair_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS:
		_set_connection("frånkopplad", "daemonen kan inte nås")
		return
	var reply: Variant = JSON.parse_string(body.get_string_from_utf8())
	if code != 200 or not reply is Dictionary or not reply.has("sessionToken"):
		_set_connection("frånkopplad", "pair avvisades (HTTP %s)" % code)
		return
	_session_token = str(reply.sessionToken)
	_last_event_id = ""
	_seen_ids.clear()
	_save_pairing()
	_connect_now()


func _load_pairing() -> void:
	if not FileAccess.file_exists(STORE_PATH):
		return
	var file := FileAccess.open(STORE_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if parsed is Dictionary:
		_payload = parsed.get("payload", {})
		_session_token = str(parsed.get("sessionToken", ""))
		_last_event_id = str(parsed.get("lastEventId", ""))
		_seen_ids = parsed.get("seenEventIds", {})
		if not _payload.is_empty():
			_pair_field.text = "Pairing sparad för %s:%s" % [str(_payload.get("host", "")), str(_payload.get("port", ""))]


func _save_pairing() -> void:
	# TODO(S4): replace this plaintext user:// file with Keychain-backed storage.
	# Temporary and unsafe: the pairing token and session token are credentials.
	var file := FileAccess.open(STORE_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"payload": _payload, "sessionToken": _session_token, "lastEventId": _last_event_id, "seenEventIds": _seen_ids}))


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
			_save_pairing()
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
	connection_changed.emit(state, reason)


func _network_signature() -> String:
	var addresses: PackedStringArray = []
	for iface in IP.get_local_interfaces():
		for address in iface.get("addresses", []):
			addresses.append(str(address))
	addresses.sort()
	return ",".join(addresses)
