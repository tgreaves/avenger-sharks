extends CharacterBody2D

enum { THROWING, EXPLODING }

var state = "THROWING"
# The player that threw this grenade, for score attribution. Set by the spawner.
var owner_player = null
# Hits this explosion has landed on the boss (see BOSS_GRENADE_MAX_HITS).
var boss_hits = 0


func _ready():
	state = THROWING

	$AnimatedSprite2DExplosion.visible = false
	$CollisionShape2DExplosion.disabled = true
	$AnimatedSprite2D.play()

	# Up in the air... and down again...
	var tween = get_tree().create_tween()
	tween.tween_property(self, "scale", Vector2(10, 10), 0.25)
	tween.tween_property(self, "scale", Vector2(10, 10), 0.10)
	tween.tween_property(self, "scale", Vector2(2, 2), 0.25)

	$GrenadeFuseTimer.start()


func _physics_process(_delta):
	move_and_slide()

	match state:
		THROWING:
			if $GrenadeFuseTimer.time_left == 0:
				state = EXPLODING
				velocity = Vector2(0, 0)
				set_collision_mask_value(3, true)  # Allow enemy damage.
				$CollisionShape2D.disabled = true
				$CollisionShape2DExplosion.disabled = false
				$AnimatedSprite2D.visible = false
				$AnimatedSprite2DExplosion.visible = true
				$AnimatedSprite2DExplosion.play()
				$AudioStreamPlayerExplosion.play()
				$GrenadeExplosionTimer.start()
		EXPLODING:
			if $GrenadeExplosionTimer.time_left == 0:
				queue_free()

			# Has explosion caught an enemy?
			# Note: this damages every frame, so hits on a boss are capped.
			for i in get_slide_collision_count():
				var collision = get_slide_collision(i)

				if collision.get_collider() is TileMapLayer:
					break

				if collision.get_collider().name == "ExitDoor":
					break

				if collision.get_collider().name.contains("Artillery"):
					break

				# Only damage things that can take damage; ignore other bodies on
				# the shared layer (ExitLocation, markers, boss-room exit door).
				var collider = collision.get_collider()
				if collider == get_parent().boss:
					if boss_hits >= constants.BOSS_GRENADE_MAX_HITS:
						continue
					boss_hits += 1
				if collider.has_method("death"):
					collider.death("PLAYER-SHOT", owner_player)
