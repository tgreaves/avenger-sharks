class_name PlayerInput
extends RefCounted

# Per-player input abstraction for couch co-op.
#
# Two modes, matching the two gameplay modes:
#
#   ANY       - 1-player mode. Delegates to the global Input.* calls, which
#               honour the project's "device":-1 action bindings, so
#               keyboard/mouse AND any controller all drive the one player
#               simultaneously (the original single-player behaviour).
#
#   SPECIFIC  - 2-player mode. Only input events from the assigned device_id
#               count. Godot's global Input.is_action_pressed() cannot filter
#               by device, so this mode tracks action state itself from
#               per-event device information fed via feed_event() (call it from
#               the owner's _input()).
#
# Keyboard/mouse events report device 0, so a keyboard player uses the
# KEYBOARD_DEVICE sentinel to stay distinct from gamepad 0.
#
# Validated for ANY and keyboard+gamepad SPECIFIC via the input spike.
# Two-gamepad SPECIFIC and SPECIFIC-mode just_pressed edge detection are
# pending a hardware play-test.

enum Mode { ANY, SPECIFIC }

const KEYBOARD_DEVICE := -100

# Every action this wrapper can report on.
const TRACKED_ACTIONS := [
	"left", "right", "up", "down",
	"shoot_left", "shoot_right", "shoot_up", "shoot_down",
	"shark_fire", "shark_fire_mouse", "fish_frenzy", "secondary_ability"
]

var mode: int = Mode.ANY
var device_id: int = -1

# SPECIFIC-mode tracked state.
var _sources := {}  # action -> {input source: its state}
var _strength := {}
var _raw_strength := {}  # Before any deadzone, for stick vectors.
var _pressed := {}
var _just_pressed := {}


func _init(input_mode: int = Mode.ANY, id: int = -1):
	mode = input_mode
	device_id = id
	reset()


# Whether this player owns the mouse (used for mouse aiming/firing). In ANY
# mode the single player owns it; in SPECIFIC only the keyboard player does.
func uses_mouse() -> bool:
	return mode == Mode.ANY or device_id == KEYBOARD_DEVICE


func _event_is_mine(event: InputEvent) -> bool:
	var is_keyboard_or_mouse = (
		event is InputEventKey or event is InputEventMouseButton or event is InputEventMouseMotion
	)
	if is_keyboard_or_mouse:
		return device_id == KEYBOARD_DEVICE
	# Joypad event.
	return event.get_device() == device_id


# Call from the owner's _input(event). No-op in ANY mode.
func feed_event(event: InputEvent) -> void:
	if mode != Mode.SPECIFIC:
		return
	if not _event_is_mine(event):
		return

	# Held-key repeats carry no new information.
	if event.is_echo():
		return

	var source = _event_source(event)
	for a in TRACKED_ACTIONS:
		if event.is_action(a):
			# Remember each stick axis / button / key separately, so that stick jitter
			# can't cancel a held D-pad direction on the same action.
			_sources[a][source] = {
				"strength": event.get_action_strength(a),
				"raw": _raw_strength_of(event, a),
				"pressed": event.is_action_pressed(a)
			}
			_combine_sources(a)


func _event_source(event: InputEvent) -> String:
	if event is InputEventJoypadMotion:
		return "axis%d" % event.axis
	if event is InputEventJoypadButton:
		return "pad%d" % event.button_index
	if event is InputEventMouseButton:
		return "mouse%d" % event.button_index
	if event is InputEventKey:
		return "key%d" % event.physical_keycode
	return "other"


# How far an input is pushed toward an action (0-1), before any deadzone.
func _raw_strength_of(event: InputEvent, action: String) -> float:
	if event is InputEventJoypadMotion:
		for binding in InputMap.action_get_events(action):
			if binding is InputEventJoypadMotion and binding.axis == event.axis:
				return clamp(event.axis_value * sign(binding.axis_value), 0.0, 1.0)
		return 0.0
	return 1.0 if event.is_pressed() else 0.0


func _combine_sources(action: String) -> void:
	var was_pressed = _pressed[action]
	_strength[action] = 0.0
	_raw_strength[action] = 0.0
	_pressed[action] = false
	for state in _sources[action].values():
		_strength[action] = max(_strength[action], state["strength"])
		_raw_strength[action] = max(_raw_strength[action], state["raw"])
		_pressed[action] = _pressed[action] or state["pressed"]
	if _pressed[action] and not was_pressed:
		_just_pressed[action] = true


# Forget everything held. Releases made while the game is paused are never seen, so
# without this a direction let go of during a pause would stay held.
func reset() -> void:
	for a in TRACKED_ACTIONS:
		_sources[a] = {}
		_strength[a] = 0.0
		_raw_strength[a] = 0.0
		_pressed[a] = false
		_just_pressed[a] = false


# Per-frame update hook. Empty for device input (state comes from feed_event);
# AI input overrides this to recompute its intent from the game world.
func update(_owner, _delta) -> void:
	pass


func get_move_vector() -> Vector2:
	if mode == Mode.ANY:
		return Input.get_vector("left", "right", "up", "down")
	return _specific_vector("left", "right", "up", "down")


func get_aim_vector() -> Vector2:
	if mode == Mode.ANY:
		return Input.get_vector("shoot_left", "shoot_right", "shoot_up", "shoot_down")
	return _specific_vector("shoot_left", "shoot_right", "shoot_up", "shoot_down")


# SPECIFIC-mode equivalent of Input.get_vector(): one circular deadzone on the raw
# stick position. Applying the deadzone to each axis separately would slow diagonals
# and snap shallow angles to the nearest axis.
func _specific_vector(neg_x: String, pos_x: String, neg_y: String, pos_y: String) -> Vector2:
	var v = Vector2(
		_raw_strength[pos_x] - _raw_strength[neg_x], _raw_strength[pos_y] - _raw_strength[neg_y]
	)
	var deadzone = (
		(
			InputMap.action_get_deadzone(neg_x)
			+ InputMap.action_get_deadzone(pos_x)
			+ InputMap.action_get_deadzone(neg_y)
			+ InputMap.action_get_deadzone(pos_y)
		)
		/ 4.0
	)
	var length = v.length()
	if length <= deadzone:
		return Vector2.ZERO
	if length > 1.0:
		return v / length
	return v * inverse_lerp(deadzone, 1.0, length) / length


func get_strength(action: String) -> float:
	if mode == Mode.ANY:
		return Input.get_action_strength(action)
	return _strength.get(action, 0.0)


func is_pressed(action: String) -> bool:
	if mode == Mode.ANY:
		return Input.is_action_pressed(action)
	return _pressed.get(action, false)


# Clear any pending edge-triggered "just pressed" flags. Needed because some
# actions (e.g. shark_fire) aren't read every frame during gameplay, so their
# SPECIFIC-mode flag can go stale and fire spuriously the next time it IS read
# (e.g. auto-confirming the upgrade screen). Call when entering a screen that
# reads a normally-unread action.
func clear_just_pressed() -> void:
	for a in TRACKED_ACTIONS:
		_just_pressed[a] = false


# Edge-triggered. In SPECIFIC mode the flag is consumed on read, so this must be
# called at most once per frame per action (matching Input.is_action_just_pressed
# usage).
func is_just_pressed(action: String) -> bool:
	if mode == Mode.ANY:
		return Input.is_action_just_pressed(action)
	if _just_pressed.get(action, false):
		_just_pressed[action] = false
		return true
	return false
