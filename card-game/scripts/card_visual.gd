extends Control
class_name CardVisual

var card: Card
var face_down: bool = false
var hover_enabled: bool = true
var dragging: bool = false

const RANK_INCREASED_COLOR := Color(0.4, 1.0, 0.45)
const RANK_DECREASED_COLOR := Color(1.0, 0.4, 0.4)
const LOCKED_COLOR := Color(0.5, 0.5, 0.5)
const MATCH_OUTLINE_COLOR := Color(0.45, 0.9, 1.0)
const COLORLESS_SUIT_TINT := Color(0.35, 0.35, 0.38, 0.75)
const CARD_BACK := preload("res://sprites/card_backside.png")
const CARD_FACE_SIZE := Vector2(60, 90)
const SHINE_SHADER := preload("res://shaders/card_shine.gdshader")
const BACK_ICON_DARK := 0.42
const BACK_ICON_LIGHT := 0.62

static var _gray_cache := {}

# --- Hover FX (driven externally) ---
@export var hover_scale: float = 1.4
@export var hover_z_index: int = 15
@export var hover_anim_time: float = 0.12
@export var drag_z_index: int = 50
@export var float_anim_time: float = 0.35
@export var deal_anim_time: float = 0.4

var _base_scale: Vector2
var _base_z: int
var _tween: Tween
var _hover_active: bool = false

var juice_follow: bool = false
var home_position: Vector2 = Vector2.ZERO
var home_rotation: float = 0.0
var _drag_target: Vector2 = Vector2.ZERO
var _last_position: Vector2 = Vector2.ZERO
var _smooth_rotation: float = 0.0
var _hover_t: float = 0.0
var _squash: float = 0.0
var _squash_velocity: float = 0.0
var _deny_t: float = -1.0
var _z_restore_pending: bool = false
var _phase: float = randf() * TAU
var _time: float = 0.0
var _shown_rank: int = -1000
var _shine: TextureRect
var float_on_table := false
var _table_float := false
var _float_offset := 0.0

func _ready() -> void:
	set_process(juice_follow)

func setup(data: Card, _face_down: bool) -> void:
	card = data
	face_down = _face_down

	card.values_changed.connect(update_visuals)
	card.removed.connect(destroy)
	if not CardManager.trump_chosen.is_connected(_on_trump_chosen):
		CardManager.trump_chosen.connect(_on_trump_chosen)
	if not CardManager.trump_cleared.is_connected(_refresh_shine):
		CardManager.trump_cleared.connect(_refresh_shine)

	update_layout()

	if not face_down:
		update_visuals()

func update_layout():
	_base_z = z_index
	if _hover_active:
		z_index = drag_z_index if dragging else hover_z_index
		return
	if not juice_follow:
		_base_scale = scale

func add_table_shadow() -> void:
	TableShadow.add_to($Background)

func set_playable(playable: bool) -> void:
	$PlayableOutline.visible = playable

func set_locked(locked: bool) -> void:
	modulate = LOCKED_COLOR if locked else Color.WHITE

func set_match_highlight(active: bool) -> void:
	var outline := get_node_or_null("MatchOutline")
	if not active:
		if outline != null:
			outline.queue_free()
		return
	if outline == null:
		outline = $PlayableOutline.duplicate()
		outline.name = "MatchOutline"
		outline.material = outline.material.duplicate()
		outline.material.set_shader_parameter("outline_color", MATCH_OUTLINE_COLOR)
		add_child(outline)
	outline.visible = true

func set_winner(active: bool) -> void:
	var outline := get_node_or_null("WinnerOutline")
	if not active:
		if outline != null:
			outline.queue_free()
		return
	if outline == null:
		outline = $PlayableOutline.duplicate()
		outline.name = "WinnerOutline"
		outline.modulate = Color(1.0, 0.85, 0.2)
		add_child(outline)
	outline.visible = true
	var rest := scale
	var pulse := create_tween()
	pulse.tween_property(self, "scale", rest * CardJuice.WIN_POP_SCALE, CardJuice.WIN_POP_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	pulse.tween_property(self, "scale", rest, CardJuice.WIN_SETTLE_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

func destroy():
	queue_free()

func update_visuals():
	if face_down:
		return

	$RankLabel.text = str(card.rank)
	$RankLabel2.text = str(card.rank)

	$SuitIcon.texture = suit_to_texture(card)
	$SuitIcon2.texture = suit_to_texture(card)

	update_rank_color($RankLabel)
	update_rank_color($RankLabel2)
	update_effect_badge()
	update_stamp_badge()
	_pop_rank_change()
	_refresh_shine()

func update_effect_badge() -> void:
	var badge := get_node_or_null("EffectBadge") as EffectBadge
	if not card.has_effect():
		if badge != null:
			badge.queue_free()
		return
	if badge == null:
		badge = EffectBadge.create(card.effect)
		add_child(badge)
		var back := get_node_or_null("Back")
		if back != null:
			move_child(badge, back.get_index())
	else:
		badge.set_effect(card.effect)
	badge.set_ring(CardStamp.color(card.stamp) if card.has_stamp() else Color.TRANSPARENT)
	badge.position = ((CARD_FACE_SIZE - badge.size) * 0.5).round()

func update_stamp_badge() -> void:
	var tint := COLORLESS_SUIT_TINT if card.is_colorless() else Color.WHITE
	$SuitIcon.modulate = tint
	$SuitIcon2.modulate = tint
	var badge := get_node_or_null("StampBadge") as StampBadge
	if not card.has_stamp() or card.has_effect():
		if badge != null:
			badge.queue_free()
		return
	if badge == null:
		badge = StampBadge.create(card.stamp)
		add_child(badge)
		var back := get_node_or_null("Back")
		if back != null:
			move_child(badge, back.get_index())
	else:
		badge.set_stamp(card.stamp)
	badge.position = ((CARD_FACE_SIZE - badge.size) * 0.5).round()

func update_rank_color(label: Label) -> void:
	if (card.copying and not card.copy_lowered()) or (not card.copying and card.rank > card.base_rank):
		label.add_theme_color_override("font_color", RANK_INCREASED_COLOR)
	elif card.copy_lowered() or card.rank < card.base_rank:
		label.add_theme_color_override("font_color", RANK_DECREASED_COLOR)
	else:
		label.remove_theme_color_override("font_color")

func _pop_rank_change() -> void:
	if _shown_rank != -1000 and _shown_rank != card.rank and is_visible_in_tree():
		var diff := card.rank - _shown_rank
		var text := ("+%d" % diff) if diff > 0 else str(diff)
		var color := RANK_INCREASED_COLOR if diff > 0 or (card.copying and not card.copy_lowered()) else RANK_DECREASED_COLOR
		CardJuice.number_pop(get_parent(), get_global_transform() * Vector2(size.x * 0.5, 0.0), text, color)
		Sfx.play_rank_pop(diff)
		punch(CardJuice.RANK_POP_SQUASH)
	_shown_rank = card.rank

func _on_trump_chosen(_suit: Card.Suit) -> void:
	_refresh_shine()

func _refresh_shine() -> void:
	var wanted := CardJuice.ENABLED and card != null and not face_down and card.is_trump
	if wanted and _shine == null:
		var shine_material := ShaderMaterial.new()
		shine_material.shader = SHINE_SHADER
		shine_material.set_shader_parameter("time_offset", _phase)
		shine_material.set_shader_parameter("interval", CardJuice.SHINE_INTERVAL)
		shine_material.set_shader_parameter("sweep_time", CardJuice.SHINE_SWEEP_TIME)
		shine_material.set_shader_parameter("strength", CardJuice.SHINE_STRENGTH)
		_shine = TextureRect.new()
		_shine.name = "Shine"
		_shine.texture = $Background.texture
		_shine.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_shine.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_shine.stretch_mode = TextureRect.STRETCH_SCALE
		_shine.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_shine.material = shine_material
		add_child(_shine)
		_shine.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if _shine != null:
		_shine.visible = wanted

func suit_to_texture(card : Card) -> Texture2D:
	match card.suit:
		Card.Suit.DIAMONDS:
			return preload("res://sprites/suit_Karo.png")
		Card.Suit.HEARTS:
			return preload("res://sprites/suit_Herz.png")
		Card.Suit.SPADES:
			return preload("res://sprites/suit_Pik.png")
		Card.Suit.CLUBS:
			return preload("res://sprites/suit_Kreuz.png")
		Card.Suit.ALK:
			return preload("res://sprites/suit_Alk.png")
		Card.Suit.SMOKE:
			return preload("res://sprites/suit_Smoke.png")
		_:
			return null

func hover_enter() -> void:
	if face_down or not hover_enabled:
		return

	_hover_active = true
	_z_restore_pending = false
	z_index = hover_z_index
	BuffTooltip.show_for(self)

	if juice_follow:
		return

	_kill_tween()
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_SINE)
	_tween.set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "scale", _base_scale * hover_scale, hover_anim_time)


func hover_exit() -> void:
	BuffTooltip.hide_for(self)
	if face_down or not hover_enabled:
		return

	if juice_follow:
		_hover_active = false
		_z_restore_pending = true
		return

	_kill_tween()
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_SINE)
	_tween.set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "scale", _base_scale, hover_anim_time)

	_tween.finished.connect(func ():
		if is_instance_valid(self):
			_hover_active = false
			scale = _base_scale
			z_index = _base_z
	)


func begin_drag() -> void:
	dragging = true
	_hover_active = true
	z_index = drag_z_index
	_drag_target = position
	punch(CardJuice.PICKUP_SQUASH)


func drag_to(target: Vector2) -> void:
	_drag_target = target
	if not juice_follow:
		position = target


func end_drag() -> void:
	dragging = false
	z_index = hover_z_index
	hover_exit()


func float_in_from(from: Transform2D) -> void:
	var target_position := position
	var target_scale := scale
	var target_z := z_index

	hover_enabled = false
	z_index = drag_z_index
	scale = from.get_scale()
	pivot_offset = size * 0.5
	rotation = from.get_rotation()
	global_position = from.origin

	_kill_tween()
	_tween = create_tween()
	_tween.set_parallel()
	_tween.set_trans(Tween.TRANS_CUBIC)
	_tween.set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "position", target_position, float_anim_time)
	_tween.tween_property(self, "rotation", 0.0, float_anim_time)
	_tween.tween_property(self, "scale", target_scale, float_anim_time)
	_tween.finished.connect(_on_float_finished.bind(target_z, false))


func deal_from(from: Transform2D, reveal: bool) -> void:
	var target_position := position
	var target_scale := scale
	var target_rotation := rotation
	var target_z := z_index
	var start_scale := from.get_scale()

	hover_enabled = false
	z_index = drag_z_index
	scale = start_scale
	global_position = from.origin
	if CardJuice.ENABLED:
		rotation = target_rotation + deg_to_rad(randf_range(-CardJuice.DEAL_SPIN_DEG, CardJuice.DEAL_SPIN_DEG))

	_kill_tween()
	_tween = create_tween()
	_tween.set_parallel()
	_tween.set_trans(Tween.TRANS_CUBIC)
	_tween.set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "position", target_position, deal_anim_time)
	_tween.tween_property(self, "rotation", target_rotation, deal_anim_time)
	_tween.tween_method(_deal_step.bind(start_scale, target_scale, reveal), 0.0, 1.0, deal_anim_time)
	_tween.finished.connect(_on_float_finished.bind(target_z))


func fly_off_top(top: float, delay: float, duration: float) -> void:
	stop_table_float()
	hover_enabled = false
	var target := global_position
	target.y = top - size.y * scale.y * 2.0 - 40.0
	var spin := deg_to_rad(randf_range(-20.0, 20.0))

	_kill_tween()
	_tween = create_tween()
	_tween.set_parallel()
	_tween.set_trans(Tween.TRANS_CUBIC)
	_tween.set_ease(Tween.EASE_IN)
	_tween.tween_property(self, "global_position", target, duration).set_delay(delay)
	_tween.tween_property(self, "rotation", rotation + spin, duration).set_delay(delay)
	_tween.chain().tween_callback(queue_free)


func collect_to(gather_center: Vector2, pile_center: Vector2, pile_scale: Vector2, gather_time: float, flip_time: float, fly_time: float) -> void:
	stop_table_float()
	hover_enabled = false
	pivot_offset = size * 0.5
	var flat_scale := scale.x

	_kill_tween()
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_CUBIC)
	_tween.set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "global_position", gather_center - size * 0.5, gather_time)
	_tween.parallel().tween_property(self, "rotation", 0.0, gather_time)
	_tween.tween_property(self, "scale:x", 0.0, flip_time * 0.5).set_ease(Tween.EASE_IN)
	_tween.tween_callback(show_back)
	_tween.tween_property(self, "scale:x", flat_scale, flip_time * 0.5)
	_tween.tween_property(self, "global_position", pile_center - size * 0.5, fly_time).set_ease(Tween.EASE_IN_OUT)
	_tween.parallel().tween_property(self, "scale", pile_scale, fly_time).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_callback(queue_free)


func show_back(show_suit: bool = false) -> void:
	face_down = true
	set_winner(false)
	_refresh_shine()
	if has_node("Back"):
		return
	var back := TextureRect.new()
	back.name = "Back"
	back.texture = CARD_BACK
	back.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	back.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	back.stretch_mode = TextureRect.STRETCH_SCALE
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	if show_suit and card != null:
		var suit := suit_to_texture(card)
		if suit == null:
			return
		var back_pixel := CARD_FACE_SIZE.x / CARD_BACK.get_width()
		var icon := TextureRect.new()
		icon.name = "BackSuit"
		icon.texture = _gray_texture(suit)
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.size = suit.get_size() * back_pixel
		icon.position = ((CARD_BACK.get_size() - suit.get_size()) * 0.5).floor() * back_pixel
		back.add_child(icon)


static func _gray_texture(source: Texture2D) -> Texture2D:
	if _gray_cache.has(source):
		return _gray_cache[source]
	var image := source.get_image()
	image.convert(Image.FORMAT_RGBA8)
	for y in image.get_height():
		for x in image.get_width():
			var c := image.get_pixel(x, y)
			var v := lerpf(BACK_ICON_DARK, BACK_ICON_LIGHT, c.get_luminance())
			image.set_pixel(x, y, Color(v, v, v, c.a))
	_gray_cache[source] = ImageTexture.create_from_image(image)
	return _gray_cache[source]


func flip_face_up(duration: float) -> void:
	pivot_offset = size * 0.5
	var flat_scale := scale.x
	_kill_tween()
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_SINE)
	_tween.tween_property(self, "scale:x", 0.0, duration * 0.5).set_ease(Tween.EASE_IN)
	_tween.tween_callback(show_front)
	_tween.tween_property(self, "scale:x", flat_scale, duration * 0.5).set_ease(Tween.EASE_OUT)


func show_front() -> void:
	face_down = false
	var back := get_node_or_null("Back")
	if back != null:
		back.free()
	update_visuals()


func shake_and_dim(dim_color: Color) -> void:
	var start := position
	_kill_tween()
	_tween = create_tween()
	for offset in [8.0, -8.0, 6.0, -6.0, 3.0, 0.0]:
		_tween.tween_property(self, "position:x", start.x + offset, 0.05)
	_tween.tween_property(self, "modulate", dim_color, 0.2)


func _deal_step(t: float, start_scale: Vector2, target_scale: Vector2, reveal: bool) -> void:
	var s := start_scale.lerp(target_scale, t)
	if reveal:
		s.x *= maxf(absf(cos(t * PI)), 0.05)
		if t >= 0.5 and face_down:
			face_down = false
			update_visuals()
	scale = s


func _on_float_finished(target_z: int, land_squash: bool = true) -> void:
	z_index = target_z
	update_layout()
	hover_enabled = true
	if float_on_table:
		start_table_float()
	if juice_follow:
		_last_position = position
		_smooth_rotation = rotation
		if land_squash:
			punch(CardJuice.DEAL_LAND_SQUASH)
	if InteractionManager.hovered_card == self:
		hover_enter()


func start_table_float() -> void:
	if not CardJuice.ENABLED or juice_follow:
		return
	_table_float = true
	_phase = randf() * TAU
	set_process(true)


func stop_table_float() -> void:
	if not _table_float:
		return
	_table_float = false
	position.y -= _float_offset
	_float_offset = 0.0
	_set_shadow_lift(0.0)
	set_process(juice_follow)


func _step_table_float(delta: float) -> void:
	_time += delta
	var lift := roundf((sin(_time * CardJuice.TABLE_FLOAT_SPEED + _phase) * 0.5 + 0.5) * CardJuice.TABLE_FLOAT_PX)
	position.y += -lift - _float_offset
	_float_offset = -lift
	_set_shadow_lift(lift)


func _set_shadow_lift(lift: float) -> void:
	var shadow := $Background.get_node_or_null(TableShadow.NODE_NAME) as TableShadow
	if shadow != null:
		shadow.lift = lift


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


func enable_juice() -> void:
	if not CardJuice.ENABLED:
		return
	juice_follow = true
	pivot_offset = size * 0.5
	_base_scale = scale
	home_position = position
	_last_position = position
	_smooth_rotation = rotation
	set_process(true)


func set_home(target: Vector2, target_rotation: float, snap: bool) -> void:
	home_position = target
	home_rotation = target_rotation
	if not juice_follow:
		if not dragging:
			position = target
		return
	if snap:
		position = target
		rotation = target_rotation
		_last_position = target
		_smooth_rotation = target_rotation


func punch(amount: float) -> void:
	_squash_velocity += amount


func deny() -> void:
	if not juice_follow:
		return
	_deny_t = 0.0
	punch(CardJuice.PICKUP_SQUASH * 0.5)


func _process(delta: float) -> void:
	if _table_float:
		_step_table_float(delta)
		return
	_time += delta
	if _tween != null and _tween.is_valid() and _tween.is_running():
		_last_position = position
		_smooth_rotation = rotation
		return

	var hover_goal := 1.0 if _hover_active else 0.0
	_hover_t = lerpf(_hover_t, hover_goal, 1.0 - exp(-CardJuice.HOVER_SPEED * delta))
	if _z_restore_pending and _hover_t < 0.2:
		_z_restore_pending = false
		z_index = _base_z

	var calm := 1.0 - _hover_t
	if dragging:
		position = position.lerp(_drag_target, 1.0 - exp(-CardJuice.DRAG_FOLLOW_SPEED * delta))
	else:
		var bob := roundf(sin(_time * CardJuice.IDLE_BOB_SPEED + _phase) * CardJuice.IDLE_BOB_PX * calm)
		var goal := home_position + Vector2(0.0, bob - CardJuice.HOVER_LIFT_PX * _hover_t)
		position = position.lerp(goal, 1.0 - exp(-CardJuice.FOLLOW_SPEED * delta))
	var velocity := (position - _last_position) / maxf(delta, 0.0001)
	_last_position = position

	var target_rotation := home_rotation * calm
	target_rotation += deg_to_rad(CardJuice.IDLE_SWAY_DEG) * sin(_time * CardJuice.IDLE_SWAY_SPEED + _phase * 1.7) * calm
	var squish := 0.0
	if dragging:
		var max_tilt := deg_to_rad(CardJuice.DRAG_TILT_MAX_DEG)
		target_rotation += clampf(deg_to_rad(velocity.x * CardJuice.DRAG_TILT_PER_SPEED), -max_tilt, max_tilt)
	elif _hover_active:
		var local := (get_local_mouse_position() / size - Vector2(0.5, 0.5)).clamp(Vector2(-0.5, -0.5), Vector2(0.5, 0.5)) * 2.0
		target_rotation += deg_to_rad(CardJuice.HOVER_TILT_DEG) * local.x * _hover_t
		squish = local.y * CardJuice.HOVER_SQUISH * _hover_t
	_smooth_rotation = lerp_angle(_smooth_rotation, target_rotation, 1.0 - exp(-CardJuice.ROTATION_SPEED * delta))

	var wobble := 0.0
	if _deny_t >= 0.0:
		_deny_t += delta
		var envelope := exp(-_deny_t * CardJuice.DENY_DECAY)
		wobble = deg_to_rad(CardJuice.DENY_WOBBLE_DEG) * sin(_deny_t * CardJuice.DENY_FREQ) * envelope
		if envelope < 0.02:
			_deny_t = -1.0
	rotation = _smooth_rotation + wobble

	_squash_velocity += (-CardJuice.SQUASH_STIFFNESS * _squash - CardJuice.SQUASH_DAMPING * _squash_velocity) * delta
	_squash = clampf(_squash + _squash_velocity * delta, -CardJuice.SQUASH_MAX, CardJuice.SQUASH_MAX)
	var grow := lerpf(1.0, hover_scale, _hover_t)
	scale = _base_scale * grow * Vector2(1.0 + _squash - squish, 1.0 - _squash + squish)
