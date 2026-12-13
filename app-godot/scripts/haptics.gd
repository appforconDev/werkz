extends Node

const SINGLETON_NAME := "WerkzHaptics"
var _native


func _ready() -> void:
	if Engine.has_singleton(SINGLETON_NAME):
		_native = Engine.get_singleton(SINGLETON_NAME)
	else:
		push_warning("[Haptics] Native iOS plugin is unavailable; haptics are silent (no vibration fallback).")


func available() -> bool:
	return _native != null


func prepare_impact(style: String) -> void:
	if _native != null:
		_native.prepare_impact(style)


func prepare_selection() -> void:
	if _native != null:
		_native.prepare_selection()


func impact(style: String) -> void:
	if _native != null:
		_native.impact(style)


func selection() -> void:
	if _native != null:
		_native.selection()


func notify(kind: String) -> void:
	if _native != null:
		_native.notify(kind)
