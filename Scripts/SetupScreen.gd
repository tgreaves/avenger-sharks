extends Control

# Two-player device setup / join screen. Shown before a 2-player (human) game so
# each player can claim a device (keyboard/mouse or a gamepad) via press-to-join.
#
# Flow:
#   - Unclaimed device presses confirm -> takes the next free slot (P1 then P2).
#   - A claimed device presses back -> leaves its slot.
#   - Pressing back with no slots filled -> cancel, return to main menu. Escape does
#     this even when only gamepads have joined.
#   - Once both slots are filled, confirm/start begins the game.

signal setup_confirmed(devices)   # [p1_device, p2_device] in slot order.
signal setup_cancelled

# Device id per slot; null = unclaimed. KEYBOARD_DEVICE for keyboard/mouse,
# otherwise the gamepad's device id.
var slots = [null, null]


func _ready():
	set_process_input(false)
	Input.joy_connection_changed.connect(func(_device, _connected): _refresh())


# Reset to an empty lobby and start listening. Called by Main when the screen
# is shown.
func open():
	slots = [null, null]
	_refresh()
	set_process_input(true)


func close():
	set_process_input(false)


func _input(event):
	if _is_confirm(event):
		_handle_confirm(_device_of(event))
		get_viewport().set_input_as_handled()
	elif _is_back(event):
		_handle_back(_device_of(event))
		get_viewport().set_input_as_handled()


# A device pressed confirm: claim the next free slot, or start if both are full.
func _handle_confirm(device):
	if device in slots:
		if _both_claimed():
			setup_confirmed.emit([slots[0], slots[1]])
		return

	var free = slots.find(null)
	if free != -1:
		slots[free] = device
		_refresh()
		# Filling the last slot doesn't auto-start; players confirm once more.


# A device pressed back: leave its slot, or cancel if the lobby is empty. A keyboard
# that hasn't joined can always cancel, so Escape never does nothing.
func _handle_back(device):
	var index = slots.find(device)
	if index != -1:
		slots[index] = null
		_refresh()
	elif device == PlayerInput.KEYBOARD_DEVICE or not _any_claimed():
		setup_cancelled.emit()


func _both_claimed():
	return slots[0] != null and slots[1] != null


func _any_claimed():
	return slots[0] != null or slots[1] != null


# The device id a raw input event came from (KEYBOARD_DEVICE for keyboard/mouse).
func _device_of(event):
	if event is InputEventJoypadButton:
		return event.get_device()
	return PlayerInput.KEYBOARD_DEVICE


func _is_confirm(event):
	if event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_A:
		return true
	if event is InputEventKey and event.pressed and not event.echo:
		return event.keycode == KEY_ENTER or event.keycode == KEY_SPACE
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		return true
	return false


func _is_back(event):
	if event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_B:
		return true
	if event is InputEventKey and event.pressed and not event.echo:
		return event.keycode == KEY_ESCAPE
	return false


# Human-readable label for a claimed device. Pads that would read the same are numbered.
func _device_label(device):
	if device == PlayerInput.KEYBOARD_DEVICE:
		return "KEYBOARD + MOUSE"

	var pad_name = _pad_name(Input.get_joy_name(device), Input.get_joy_info(device))
	var same_name = Input.get_connected_joypads().filter(
		func(pad): return _pad_name(Input.get_joy_name(pad), Input.get_joy_info(pad)) == pad_name
	)
	if same_name.size() > 1:
		return pad_name + " " + str(same_name.find(device) + 1)
	return pad_name


# On Windows, Xbox-type pads all report the generic "XInput Controller"; the model is
# in raw_name. Steam Input hides the real pad behind a virtual one, so that name is no
# help to players either.
func _pad_name(joy_name: String, joy_info: Dictionary) -> String:
	for candidate in [joy_name, str(joy_info.get("raw_name", ""))]:
		var lower = candidate.strip_edges().to_lower()
		if lower != "" and not lower.begins_with("xinput") and not "virtual" in lower:
			return candidate.strip_edges().to_upper()
	return "CONTROLLER"


func _refresh():
	for i in range(2):
		var status = get_node("CanvasLayer/SlotContainer/Player" + str(i + 1) + "/Status")
		if slots[i] == null:
			status.text = "PRESS A BUTTON\nTO JOIN"
		else:
			status.text = _device_label(slots[i])

	$CanvasLayer/Hint.text = _hint_text()


# Prompt naming the actual buttons on the devices in use.
func _hint_text() -> String:
	var claimed = slots.filter(func(device): return device != null)
	if claimed.is_empty():
		# Nobody has joined yet, so cover everything that is plugged in.
		var available = Input.get_connected_joypads() + [PlayerInput.KEYBOARD_DEVICE]
		return "PRESS " + _button_names(available, "back") + " TO CANCEL"

	var prompts = []
	if _both_claimed():
		prompts.append(_button_names(claimed, "confirm") + " TO START")
	prompts.append(_button_names(claimed, "back") + " TO LEAVE")
	if not PlayerInput.KEYBOARD_DEVICE in claimed:
		prompts.append("ESC TO CANCEL")
	return "PRESS " + "   /   ".join(prompts)


# What the given devices call a button, without repeats, e.g. "A OR ENTER".
func _button_names(devices: Array, button: String) -> String:
	var names = []
	for device in devices:
		var button_name = _device_buttons(device)[button]
		if not button_name in names:
			names.append(button_name)
	return " OR ".join(names)


func _device_buttons(device) -> Dictionary:
	if device == PlayerInput.KEYBOARD_DEVICE:
		return {"confirm": "ENTER", "back": "ESC"}
	return _pad_buttons(_pad_name(Input.get_joy_name(device), Input.get_joy_info(device)))


# Godot's A / B are the bottom / right buttons, which other makers label differently.
func _pad_buttons(pad_name: String) -> Dictionary:
	for word in ["PS3", "PS4", "PS5", "PLAYSTATION", "DUALSHOCK", "DUALSENSE", "SONY"]:
		if word in pad_name:
			return {"confirm": "CROSS", "back": "CIRCLE"}
	for word in ["NINTENDO", "SWITCH", "JOY-CON"]:
		if word in pad_name:
			return {"confirm": "B", "back": "A"}
	return {"confirm": "A", "back": "B"}
