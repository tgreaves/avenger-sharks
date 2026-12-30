extends Camera2D

# Shared camera for 1 or 2 players.
#
# Follows the midpoint of all living players and zooms to fit their bounding box
# (plus a margin), capped at a maximum zoom-out for readability. In 1-player the
# single player is the midpoint and the box is a point, so it rests at the
# default zoom — behaving like the old player-mounted camera.
#
# With the CAMERA MODE option set to ARENA it instead holds the whole arena on screen.
#
# `main` supplies the player list (get_players) and living-state. Screen shake is
# owned here so it is shared across both players.

var main
var shake_amount := 0.0
var _base_offset := Vector2.ZERO

# When true, follow/zoom logic is suspended (e.g. during the wave-1 intro tween
# that drives zoom directly, matching the old behaviour).
var manual_control := false


func _ready():
	main = get_parent()
	# Start inactive so the Intro / menu scenes keep their own cameras. Gameplay
	# calls activate() when a wave begins.
	enabled = false


func activate():
	enabled = true
	make_current()


func is_arena_mode() -> bool:
	var mode = Storage.config.get_value("config", "camera_mode", constants.CAMERA_MODE_FOLLOW)
	return mode == constants.CAMERA_MODE_ARENA


# Snap to where a wave starts (no glide or zoom left over from the last wave).
func start_wave(follow_position: Vector2):
	manual_control = false
	# The limits stop the view passing the arena's edges, but the whole arena is
	# a slightly different shape from the screen, so they must be off to fit it all in.
	limit_enabled = not is_arena_mode()
	if is_arena_mode():
		_frame_arena()
	else:
		global_position = follow_position
		zoom = Vector2.ONE * constants.CAMERA_DEFAULT_ZOOM


func _frame_arena():
	var arena = constants.CAMERA_ARENA_RECT
	var viewport = get_viewport_rect().size
	var fit = min(viewport.x / arena.size.x, viewport.y / arena.size.y)
	zoom = Vector2.ONE * fit
	# Sit the arena on the bottom of the screen: the spare height goes behind the
	# scores, and the sharks swim in from properly off-screen.
	global_position = Vector2(arena.get_center().x, arena.end.y - viewport.y / fit / 2.0)


func deactivate():
	enabled = false


# Lock the camera static, framing a fixed point at default zoom (used for the
# confined boss-arena fight). Suspends the follow/zoom logic.
func lock_static(center: Vector2):
	manual_control = true
	limit_enabled = true
	global_position = center
	zoom = Vector2(constants.CAMERA_DEFAULT_ZOOM, constants.CAMERA_DEFAULT_ZOOM)


func _process(delta):
	if not enabled:
		return

	if not manual_control and not is_arena_mode():
		_follow_players(delta)

	_apply_shake()


func _follow_players(delta):
	var players = _living_players()

	if players.is_empty():
		return

	# Target position = midpoint of living players.
	var midpoint = Vector2.ZERO
	for p in players:
		midpoint += p.global_position
	midpoint /= players.size()

	# Target zoom = fit the players' bounding box plus a margin, capped.
	# Not during the swim-in: the sharks enter in single file, and fitting that brief
	# vertical gap would zoom out and straight back in.
	var target_zoom = constants.CAMERA_DEFAULT_ZOOM
	if not main.any_shark_swimming_in():
		target_zoom = _fit_zoom(players)

	# While players are swimming in at wave start they move faster than the lerp
	# can follow, which would let them rise into the wave-start text. Track them
	# rigidly (no lag) until they have settled into normal play.
	var following_settled = false
	for p in players:
		if p.is_player_alive():
			following_settled = true
			break

	var pos_weight = 1.0
	if following_settled:
		pos_weight = clamp(constants.CAMERA_POSITION_LERP * delta, 0.0, 1.0)
	var zoom_weight = clamp(constants.CAMERA_ZOOM_LERP * delta, 0.0, 1.0)

	global_position = global_position.lerp(midpoint, pos_weight)
	zoom = zoom.lerp(Vector2(target_zoom, target_zoom), zoom_weight)


func _fit_zoom(players) -> float:
	if players.size() < 2:
		return constants.CAMERA_DEFAULT_ZOOM

	# Bounding box of the players.
	var min_p = players[0].global_position
	var max_p = players[0].global_position
	for p in players:
		min_p = min_p.min(p.global_position)
		max_p = max_p.max(p.global_position)

	var span = (max_p - min_p) + Vector2.ONE * (constants.CAMERA_PLAYER_MARGIN * 2.0)
	var viewport = get_viewport_rect().size

	# Zoom that fits both axes (smaller zoom = more zoomed out).
	var zoom_x = viewport.x / span.x
	var zoom_y = viewport.y / span.y
	var fit = min(zoom_x, zoom_y)

	# Never zoom in past default, never zoom out past the cap.
	return clamp(fit, constants.CAMERA_MIN_ZOOM, constants.CAMERA_DEFAULT_ZOOM)


func _living_players() -> Array:
	var visible_players := []
	for p in main.get_players():
		if p.visible:
			visible_players.append(p)
	# Fall back to all players if none are visible (e.g. between states), so the
	# camera never freezes on nothing.
	if visible_players.is_empty():
		return main.get_players()
	return visible_players


# --- Screen shake (shared) ---


func shake(amount: float):
	shake_amount = amount


func shake_reset():
	shake_amount = 0.0


func _apply_shake():
	if shake_amount > 0.0:
		offset = _base_offset + Vector2(
			randf_range(-1.0, 1.0) * shake_amount, randf_range(-1.0, 1.0) * shake_amount
		)
	else:
		offset = _base_offset
