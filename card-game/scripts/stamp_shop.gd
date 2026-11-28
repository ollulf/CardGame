extends Control
class_name StampShop

signal closed
signal denied
signal stamp_applied(card: Card)

const CARD_SCENE := preload("res://scenes/Card.tscn")
const PANEL_RECT := Rect2(106, 60, 940, 540)
const ENTRY_SIZE := Vector2(262, 330)
const ENTRY_GAP := 24.0
const ENTRY_PADDING := Vector2(16, 14)
const CARD_SIZE := Vector2(60, 90)
const CARD_SCALE := 1.0
const GRID_COLUMNS := 11
const GRID_GAP := 12
const BADGE_PIXEL := 6.0
const TOOL_PIXEL := 5.0
const BG_COLOR := Color("17161c")
const BORDER_COLOR := Color("6b6390")
const TEXT_COLOR := Color("ffffff")
const MUTED_COLOR := Color("d6d1e6")
const PRICE_COLOR := Color("ffcf6e")
const SELECTED_COLOR := Color("ffcf6e")
const DENY_COLOR := Color(1.0, 0.45, 0.4)
const INELIGIBLE_COLOR := Color(0.35, 0.35, 0.38, 0.8)
const TITLE_TEXT := "Stamp Stand"
const CONFIRM_TEXT := "Really?"
const NOT_ENOUGH_MONEY_TEXT := "Not enough money"
const NO_CARD_TEXT := "No card can take it"
const SOLD_OUT_TEXT := "Sold out until the next match"
const OFFERS_HINT := "Stamps go on common or rare cards, one stamp per card. Tap a stamp, then tap it again to buy it."
const PICK_TITLE := "Stamp a card"
const PICK_HINT := "Put your %s stamp on a card. Click a card to press it down."
const BACK_TEXT := "Back"
const CURSOR_PIXEL := 4.0
const CURSOR_TILT_DEG := -14.0
const CURSOR_RAISE := 22.0
const CURSOR_SHADOW := Color(0.0, 0.0, 0.0, 0.25)
const CURSOR_SHADOW_OFFSET := Vector2(8, 4)
const CURSOR_BOB := 2.0
const CURSOR_BOB_SPEED := 4.0
const PRESS_TIME := 0.09
const LIFT_TIME := 0.25
const CELL_HOVER_SCALE := 1.1
const CELL_HOVER_LIFT := -8.0
const CELL_HOVER_TIME := 0.14

var pending_stamp := CardStamp.Id.NONE
var close_after_pick := false
var _pending_index := -1
var _offers_root: Control
var _pick_root: Control
var _title: Label
var _cash_label: Label
var _hint_label: Label
var _close_button: Button
var _back_button: Button
var _entries: Array[PanelContainer] = []
var _footers: Array[Label] = []
var _styles: Array[StyleBoxFlat] = []
var _sold_out_label: Label
var _grid: GridContainer
var _confirm_index := -1
var _hover_cell: Control
var _cursor: Node2D
var _cursor_stamp: Sprite2D
var _cursor_shadow: Sprite2D
var _cursor_time := 0.0
var _pressing := false
var _deny_tween: Tween


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	PlayerDataManager.stamp_offers_changed.connect(_on_offers_changed)
	hide()


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var panel := Panel.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.position = PANEL_RECT.position
	panel.size = PANEL_RECT.size
	panel.add_theme_stylebox_override("panel", _box_style(BORDER_COLOR))
	add_child(panel)

	_title = HeadlineLabel.new()
	_title.text = TITLE_TEXT
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.position = PANEL_RECT.position + Vector2(0, 14)
	_title.size = Vector2(PANEL_RECT.size.x, 44)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_title)

	_cash_label = _label("", 22, PRICE_COLOR)
	_cash_label.position = PANEL_RECT.position + Vector2(PANEL_RECT.size.x - 140, 18)
	_cash_label.size = Vector2(120, 32)
	_cash_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(_cash_label)
	PlayerDataManager.money_changed.connect(_on_money_changed)
	_on_money_changed(PlayerDataManager.money)

	_hint_label = _centered(_label(OFFERS_HINT, 15, MUTED_COLOR))
	_hint_label.position = PANEL_RECT.position + Vector2(20, 58)
	_hint_label.size = Vector2(PANEL_RECT.size.x - 40, 40)
	add_child(_hint_label)

	_offers_root = Control.new()
	_offers_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_offers_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_offers_root)
	_sold_out_label = _centered(_label(SOLD_OUT_TEXT, 22, MUTED_COLOR))
	_sold_out_label.position = PANEL_RECT.position + Vector2(0, PANEL_RECT.size.y * 0.45)
	_sold_out_label.size = Vector2(PANEL_RECT.size.x, 40)
	_offers_root.add_child(_sold_out_label)

	_pick_root = Control.new()
	_pick_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pick_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pick_root.z_index = 1
	add_child(_pick_root)
	var scroll := ScrollContainer.new()
	scroll.position = PANEL_RECT.position + Vector2(24, 104)
	scroll.size = Vector2(PANEL_RECT.size.x - 48, PANEL_RECT.size.y - 124)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_pick_root.add_child(scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.add_child(center)
	_grid = GridContainer.new()
	_grid.columns = GRID_COLUMNS
	_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_grid.add_theme_constant_override("h_separation", GRID_GAP)
	_grid.add_theme_constant_override("v_separation", GRID_GAP)
	center.add_child(_grid)

	_close_button = Button.new()
	_close_button.text = "Close"
	_close_button.focus_mode = Control.FOCUS_NONE
	_close_button.size = Vector2(110, 32)
	_close_button.position = Vector2(PANEL_RECT.get_center().x - 55, PANEL_RECT.end.y - 46)
	_close_button.pressed.connect(close)
	add_child(_close_button)

	_back_button = Button.new()
	_back_button.text = BACK_TEXT
	_back_button.focus_mode = Control.FOCUS_NONE
	_back_button.size = Vector2(110, 32)
	_back_button.position = PANEL_RECT.position + Vector2(20, 18)
	_back_button.pressed.connect(cancel_pick)
	_back_button.hide()
	add_child(_back_button)

	_cursor = Node2D.new()
	_cursor.z_index = 20
	_cursor.hide()
	add_child(_cursor)
	_cursor_shadow = _cursor_sprite()
	_cursor_shadow.modulate = CURSOR_SHADOW
	_cursor_shadow.position = CURSOR_SHADOW_OFFSET
	_cursor.add_child(_cursor_shadow)
	_cursor_stamp = _cursor_sprite()
	_cursor.add_child(_cursor_stamp)
	set_process(false)


func _cursor_sprite() -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.scale = Vector2.ONE * CURSOR_PIXEL
	sprite.offset = Vector2(0, -StampArt.TOOL_SIZE.y * 0.5)
	sprite.rotation_degrees = CURSOR_TILT_DEG
	return sprite


func _show_cursor(stamp: int) -> void:
	var texture := StampArt.tool(stamp)
	_cursor_stamp.texture = texture
	_cursor_shadow.texture = texture
	_cursor_stamp.position = Vector2(0, -CURSOR_RAISE)
	_cursor_stamp.rotation_degrees = CURSOR_TILT_DEG
	_cursor_shadow.rotation_degrees = CURSOR_TILT_DEG
	_cursor.modulate = Color.WHITE
	_cursor_time = 0.0
	_pressing = false
	_cursor.global_position = get_global_mouse_position().round()
	_cursor.show()
	set_process(true)


func _hide_cursor() -> void:
	_cursor.hide()
	_pressing = false
	set_process(false)
	_set_cell_hover(_hover_cell, false)


func _process(delta: float) -> void:
	if _pressing:
		return
	_cursor.global_position = get_global_mouse_position().round()
	_cursor_time += delta
	_cursor_stamp.position.y = round(-CURSOR_RAISE + sin(_cursor_time * CURSOR_BOB_SPEED) * CURSOR_BOB)


func open() -> void:
	if pending_stamp != CardStamp.Id.NONE:
		_show_pick()
	else:
		_show_offers()
	show()


func close() -> void:
	if not visible or pending_stamp != CardStamp.Id.NONE:
		return
	_cancel_confirm()
	hide()
	closed.emit()


func _show_offers() -> void:
	_cancel_confirm()
	_title.text = TITLE_TEXT
	_hint_label.text = OFFERS_HINT
	_hint_label.modulate = Color.WHITE
	_pick_root.hide()
	_offers_root.show()
	_close_button.show()
	_back_button.hide()
	_hide_cursor()
	_rebuild_offers()


func _rebuild_offers() -> void:
	for entry in _entries:
		entry.queue_free()
	_entries.clear()
	_footers.clear()
	_styles.clear()
	_confirm_index = -1
	var offers := PlayerDataManager.get_stamp_offers()
	_sold_out_label.visible = offers.is_empty()
	var row_width := offers.size() * ENTRY_SIZE.x + maxi(offers.size() - 1, 0) * ENTRY_GAP
	var left := PANEL_RECT.get_center().x - row_width / 2.0
	for i in offers.size():
		var entry := _build_entry(offers[i])
		entry.position = Vector2(left + i * (ENTRY_SIZE.x + ENTRY_GAP), PANEL_RECT.position.y + 110)
		_offers_root.add_child(entry)
		_entries.append(entry)


func _build_entry(stamp: int) -> PanelContainer:
	var entry := PanelContainer.new()
	entry.mouse_filter = Control.MOUSE_FILTER_IGNORE
	entry.custom_minimum_size = ENTRY_SIZE
	entry.size = ENTRY_SIZE
	entry.pivot_offset = ENTRY_SIZE / 2.0
	var style := _box_style(BORDER_COLOR)
	style.bg_color = BG_COLOR.lightened(0.06)
	style.content_margin_left = ENTRY_PADDING.x
	style.content_margin_right = ENTRY_PADDING.x
	style.content_margin_top = ENTRY_PADDING.y
	style.content_margin_bottom = ENTRY_PADDING.y
	entry.add_theme_stylebox_override("panel", style)
	_styles.append(style)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 8)
	entry.add_child(box)

	var holder := HBoxContainer.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.alignment = BoxContainer.ALIGNMENT_CENTER
	holder.add_theme_constant_override("separation", 14)
	box.add_child(holder)
	var tool := TextureRect.new()
	tool.texture = StampArt.tool(stamp)
	tool.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tool.stretch_mode = TextureRect.STRETCH_SCALE
	tool.custom_minimum_size = Vector2(StampArt.TOOL_SIZE) * TOOL_PIXEL
	tool.size_flags_vertical = Control.SIZE_SHRINK_END
	tool.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(tool)
	holder.add_child(StampBadge.create(stamp, BADGE_PIXEL))

	box.add_child(_centered(_label(CardStamp.display_name(stamp), 22, CardStamp.color(stamp).lightened(0.25))))
	box.add_child(_centered(_label("%d$" % CardStamp.price(stamp), 22, PRICE_COLOR)))
	box.add_child(_centered(_label(CardStamp.description(stamp), 15, MUTED_COLOR)))
	var footer := _centered(_label("", 18, SELECTED_COLOR))
	footer.custom_minimum_size = Vector2(0, 26)
	box.add_child(footer)
	_footers.append(footer)
	return entry


func _input(event: InputEvent) -> void:
	if not visible or pending_stamp == CardStamp.Id.NONE:
		return
	var is_escape: bool = event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE
	var is_right_click: bool = event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT
	if is_escape or is_right_click:
		get_viewport().set_input_as_handled()
		cancel_pick()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		accept_event()
		if _offers_root.visible:
			click_at(event.position)


func click_at(point: Vector2) -> void:
	for i in _entries.size():
		if _entries[i].get_rect().has_point(point):
			Sfx.play_button()
			select(i)
			return
	_cancel_confirm()


func select(index: int) -> void:
	if _confirm_index != index:
		_cancel_confirm()
		_confirm_index = index
		_styles[index].border_color = SELECTED_COLOR
		_footers[index].modulate = Color.WHITE
		_footers[index].text = CONFIRM_TEXT
		return
	buy(index)


func buy(index: int) -> bool:
	_cancel_confirm()
	if not PlayerDataManager.has_stampable_card():
		deny(index, NO_CARD_TEXT)
		return false
	var stamp := PlayerDataManager.buy_stamp(index)
	if stamp == CardStamp.Id.NONE:
		deny(index, NOT_ENOUGH_MONEY_TEXT)
		return false
	pending_stamp = stamp
	_pending_index = index
	_show_pick()
	return true


func deny(index: int, text: String) -> void:
	if _deny_tween:
		_deny_tween.kill()
	var entry := _entries[index]
	var footer := _footers[index]
	footer.text = text
	footer.modulate = DENY_COLOR
	entry.rotation = 0.0
	denied.emit()
	_deny_tween = create_tween()
	for angle in [0.04, -0.04, 0.025, -0.025, 0.0]:
		_deny_tween.tween_property(entry, "rotation", angle, 0.04)
	_deny_tween.tween_interval(1.2)
	_deny_tween.tween_callback(func() -> void:
		if is_instance_valid(footer) and _confirm_index != index:
			footer.text = ""
			footer.modulate = Color.WHITE)


func _cancel_confirm() -> void:
	if _confirm_index < 0 or _confirm_index >= _styles.size():
		_confirm_index = -1
		return
	_styles[_confirm_index].border_color = BORDER_COLOR
	_footers[_confirm_index].text = ""
	_confirm_index = -1


func begin_pick(stamp: int, offer_index := -1) -> void:
	pending_stamp = stamp
	_pending_index = offer_index
	close_after_pick = true
	_cancel_confirm()
	_show_pick()
	show()


func _show_pick() -> void:
	_title.text = PICK_TITLE
	_hint_label.text = PICK_HINT % CardStamp.display_name(pending_stamp)
	_hint_label.modulate = Color.WHITE
	_offers_root.hide()
	_close_button.hide()
	_back_button.show()
	_pick_root.show()
	_hover_cell = null
	_show_cursor(pending_stamp)
	for child in _grid.get_children():
		child.queue_free()
	var cards: Array[Card] = []
	cards.append_array(PlayerDataManager.active_deck)
	cards.append_array(PlayerDataManager.collection)
	cards.sort_custom(func(a: Card, b: Card) -> bool:
		var a_ok := CardStamp.can_stamp(a)
		var b_ok := CardStamp.can_stamp(b)
		if a_ok != b_ok:
			return a_ok
		if a.suit != b.suit:
			return a.suit < b.suit
		return a.base_rank < b.base_rank)
	for card in cards:
		_grid.add_child(_card_cell(card))


func _card_cell(card: Card) -> Control:
	var cell := Control.new()
	cell.custom_minimum_size = CARD_SIZE * CARD_SCALE
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	var visual: CardVisual = CARD_SCENE.instantiate()
	_ignore_mouse(visual)
	visual.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	visual.size = CARD_SIZE
	visual.pivot_offset = Vector2.ZERO
	visual.hover_enabled = false
	cell.add_child(visual)
	visual.setup(card, false)
	visual.scale = Vector2.ONE * CARD_SCALE
	visual.position = Vector2.ZERO
	if CardStamp.can_stamp(card):
		cell.gui_input.connect(_on_cell_input.bind(card, cell))
		cell.mouse_entered.connect(_on_cell_hover.bind(cell, true))
		cell.mouse_exited.connect(_on_cell_hover.bind(cell, false))
	else:
		cell.modulate = INELIGIBLE_COLOR
	return cell


func _on_cell_input(event: InputEvent, card: Card, cell: Control) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		cell.accept_event()
		press_onto(card, cell)


func _on_cell_hover(cell: Control, on: bool) -> void:
	if _pressing:
		return
	if on:
		_set_cell_hover(_hover_cell, false)
		_hover_cell = cell
		_set_cell_hover(cell, true)
	elif _hover_cell == cell:
		_set_cell_hover(cell, false)
		_hover_cell = null


func _set_cell_hover(cell: Control, on: bool) -> void:
	if cell == null or not is_instance_valid(cell) or cell.get_child_count() == 0:
		return
	var visual := cell.get_child(0) as Control
	cell.pivot_offset = cell.size * 0.5
	cell.z_index = 1 if on else 0
	var tween := cell.create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(cell, "scale", Vector2.ONE * (CELL_HOVER_SCALE if on else 1.0), CELL_HOVER_TIME)
	tween.tween_property(visual, "position:y", CELL_HOVER_LIFT if on else 0.0, CELL_HOVER_TIME)


func press_onto(card: Card, cell: Control) -> void:
	if _pressing or pending_stamp == CardStamp.Id.NONE or not CardStamp.can_stamp(card):
		return
	_pressing = true
	if _hover_cell != cell:
		_on_cell_hover(cell, true)
	var visual := cell.get_child(0) as Control
	_cursor.global_position = get_global_mouse_position().round()
	var target := _cursor.to_local(visual.get_global_transform_with_canvas() * (visual.size * 0.5))
	var tween := create_tween().set_parallel(true).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(_cursor_stamp, "position", target, PRESS_TIME)
	tween.tween_property(_cursor_stamp, "rotation_degrees", 0.0, PRESS_TIME)
	tween.tween_property(_cursor_shadow, "position", target, PRESS_TIME)
	tween.tween_property(_cursor_shadow, "rotation_degrees", 0.0, PRESS_TIME)
	tween.chain().tween_callback(func() -> void:
		Sfx.play_button()
		pick(card, cell))
	tween.chain().tween_property(_cursor_stamp, "position:y", target.y - CURSOR_RAISE, LIFT_TIME).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(_cursor, "modulate:a", 0.0, LIFT_TIME)
	tween.chain().tween_callback(func() -> void:
		_cursor_shadow.position = CURSOR_SHADOW_OFFSET
		if pending_stamp == CardStamp.Id.NONE:
			_hide_cursor()
			return
		_cursor.modulate = Color.WHITE
		_cursor_stamp.rotation_degrees = CURSOR_TILT_DEG
		_cursor_shadow.rotation_degrees = CURSOR_TILT_DEG
		_pressing = false)


func pick(card: Card, cell: Control = null) -> bool:
	if pending_stamp == CardStamp.Id.NONE or not CardStamp.can_stamp(card):
		return false
	var stamp := pending_stamp
	if not PlayerDataManager.apply_stamp(card, stamp):
		return false
	pending_stamp = CardStamp.Id.NONE
	_pending_index = -1
	_back_button.hide()
	stamp_applied.emit(card)
	var stamped_cell := cell
	var visual: CardVisual = null
	if stamped_cell != null and is_instance_valid(stamped_cell) and stamped_cell.get_child_count() > 0:
		visual = stamped_cell.get_child(0) as CardVisual
	if visual != null:
		visual.update_stamp_badge()
		CardFx.stamp_thump(visual, stamp)
	if close_after_pick:
		close_after_pick = false
		get_tree().create_timer(CardFx.STAMP_LENGTH if visual != null else 0.0, true).timeout.connect(_finish_pick)
		return true
	_show_offers()
	return true


func cancel_pick() -> void:
	if not visible or _pressing or pending_stamp == CardStamp.Id.NONE:
		return
	Sfx.play_button()
	PlayerDataManager.return_stamp(pending_stamp, _pending_index)
	pending_stamp = CardStamp.Id.NONE
	_pending_index = -1
	_hide_cursor()
	if close_after_pick:
		close_after_pick = false
		hide()
		closed.emit()
		return
	_show_offers()


func _finish_pick() -> void:
	if not visible:
		return
	hide()
	closed.emit()


func _ignore_mouse(node: Node) -> void:
	if node is Control:
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_ignore_mouse(child)


func _on_offers_changed() -> void:
	if visible and _offers_root.visible:
		_rebuild_offers()


func _on_money_changed(money: int) -> void:
	_cash_label.text = "%d$" % money


func _box_style(border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(6)
	style.bg_color = BG_COLOR
	style.border_color = border
	style.set_border_width_all(2)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style


func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", InteractionManager.font_px(font_size))
	label.add_theme_color_override("font_color", color)
	return label


func _centered(label: Label) -> Label:
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label
