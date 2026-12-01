extends Node

# --- Signals ---
signal turn_started(turn_index: int, starting_player_id: int)
signal request_play_card(player_id: int)
signal turn_completed(turn_index: int, winner_id: int)
signal round_finished(winner_id: int)
signal round_started()
signal match_lost(looser_id: int)
signal next_round_available()
signal match_finished(looser_ids: Array[int])
signal run_won()
signal new_match_started()
signal player_kicked()
signal send_message(text: String)
signal hint_message(text: String)

# --- Config ---
const MAX_TURNS := 5
const MAX_LIVES := 2
const TRUMP_REVEAL_TIME := 3.2
const TURN_WINNER_SHOW_TIME := 1.5
const TURN_FINISH_DELAY := 1.0
const MAX_TIE_DRAWS := 5

const HUMAN_ID := 0
const PLAYER_NAMES := ["You", "Bernd", "Manfred"]
const MATCH_TEXT := "Match %d of %d"
const ROUND_SERVE_STAGGER := 0.25
const ROUND_SERVE_TIME := 1.6

const MOVIE_WINDOW_POSITION := Vector2i(-10000, -10000)
const DECK_PILE_GROUP := "deck_piles"
const WON_PILE_GROUP := "won_piles"
const WON_ROUNDS_UI_GROUP := "won_rounds_ui"
const PRIZE_POT_GROUP := "prize_pot"
const COIN_POP_RISE := 40.0
const COIN_POP_TIME := 0.9

# --- State ---
var current_turn := 0

var play_order: Array[int] = []
var current_play_index := 0

var human_player: Player
var ai_player_1: Player
var ai_player_2: Player

var last_round_loosers : Array[int]
var last_match_loosers : Array[int] = []

var _intro_done := false
var _announced_match := -1
var _deal_pending := false
var _trump_pending := false
var _trump_revealed := false
var match_trump := -1
var round_over := false
var match_active := false
var round_token := 0
var _match_start_state := {}
var _game_start_state := {}
var _continue_arrow: ContinueArrow

func _init() -> void:
	if Engine.get_write_movie_path() != "":
		DisplayServer.window_set_position(MOVIE_WINDOW_POSITION)

func register(player : Player):
	match player.player_id:
		0:
			human_player = player
		1:
			ai_player_1 = player
		2:
			ai_player_2 = player
		_:
			printerr("Wrong Player ID in register()")

func set_table_root(node: Control) -> void:
	CardManager.set_table_root(node)

func start_round(starting_player_id: int) -> void:
	var token := round_token
	match_active = true
	current_turn = 0
	round_over = false
	CardManager.played_cards_round.clear()
	var tutorial_before := TutorialScript.capture_state()
	TutorialScript.begin_round()
	starting_player_id = TutorialScript.starter(starting_player_id)
	await CardManager.load_player_decks()
	if token != round_token:
		return
	var first_round := not _intro_done
	_intro_done = true
	_announce_match()
	if match_trump < 0:
		_pick_match_trump()
	if _game_start_state.is_empty():
		_game_start_state = _capture_state()
		_game_start_state["tutorial"] = tutorial_before
		_match_start_state = _game_start_state
	_trump_pending = first_round and DialogueManager.has_cue(1, "match_start", "show_trump")
	if first_round and DialogueManager.has_cue(1, "match_start", "show_deck"):
		for pile in get_tree().get_nodes_in_group(DECK_PILE_GROUP):
			pile.hide_pile()
	if first_round and DialogueManager.has_cue(1, "match_start", "deal_cards"):
		_deal_pending = true
	else:
		await _deal_and_reveal()
		if token != round_token:
			return

	round_started.emit()

	await DialogueManager.wait_until_idle()
	if token != round_token:
		return
	if _deal_pending:
		await _deal_and_reveal()
		if token != round_token:
			return
	if _trump_pending:
		await _reveal_pending_trump()
		if token != round_token:
			return

	start_new_turn(starting_player_id)

func run_cue(cue: String) -> void:
	match cue:
		"show_deck":
			await _show_deck_piles()
		"deal_cards":
			if _deal_pending:
				await _deal_and_reveal()
		"show_trump":
			if _trump_pending:
				await _reveal_pending_trump()
		"show_purse":
			var wallet = get_tree().get_first_node_in_group("wallet")
			if wallet:
				await wallet.reveal()
		"show_cigs":
			var cigs_ui = get_tree().get_first_node_in_group("ai_cigarettes_ui")
			if cigs_ui:
				await cigs_ui.reveal()
		"ai_one_smokes":
			if ai_player_1:
				await ai_player_1.smoke()
		"ai_two_smokes":
			if ai_player_2:
				await ai_player_2.smoke()
		"show_drinks":
			var cigs_ui = get_tree().get_first_node_in_group("ai_cigarettes_ui")
			if cigs_ui:
				cigs_ui.reveal_drinks()
		"show_drink_round":
			await _show_drink_round()
		"show_won_turns", "show_life_cards":
			var ui = get_tree().get_first_node_in_group(WON_ROUNDS_UI_GROUP)
			if ui:
				await ui.run_cue(cue)
		_:
			var words := cue.split(" ", false)
			if words.size() == 2 and words[0] == DialogueManager.GIVE_CIGS_CUE:
				var pack: CigPack = InteractionManager.cigPack
				if pack != null:
					pack.add_cigarettes(words[1].to_int())
			elif not words.is_empty() and DialogueManager.PAY_CUES.has(words[0]):
				var amount := words[1].to_int() if words.size() > 1 else Missions.prize_money(DialogueManager.upcoming_match())
				await _pay_prize(DialogueManager.PAY_CUES[words[0]], amount)

func _show_drink_round() -> void:
	Sfx.play_drink_round()
	var glass = get_tree().get_first_node_in_group(DrinkGlass.GROUP)
	if glass:
		glass.drink_round(true)
	for ai in [ai_player_1, ai_player_2]:
		if ai is AIPlayer:
			await get_tree().create_timer(ROUND_SERVE_STAGGER, false).timeout
			ai.drink(true)
	await get_tree().create_timer(ROUND_SERVE_TIME, false).timeout

func serve_round_of_drinks(buyer: int) -> void:
	DialogueManager.play_round_ordered(buyer)
	Sfx.play_drink_round()
	var glass = get_tree().get_first_node_in_group(DrinkGlass.GROUP)
	var servings: Array = []
	for seat in PlayerDataManager.PLAYERS:
		if seat == HUMAN_ID:
			if glass:
				glass.drink_round()
			else:
				PlayerDataManager.drink(seat)
		else:
			var ai: AIPlayer = ai_player_1 if seat == 1 else ai_player_2
			if ai is AIPlayer:
				servings.append(ai)
			else:
				PlayerDataManager.drink(seat)
	for ai in servings:
		await get_tree().create_timer(ROUND_SERVE_STAGGER, false).timeout
		ai.drink()
	await get_tree().create_timer(ROUND_SERVE_TIME, false).timeout

func _pay_prize(seat: int, amount: int) -> void:
	var pot = get_tree().get_first_node_in_group(PRIZE_POT_GROUP)
	if pot:
		await pot.pay(seat, amount)

func _auto_pay_prize() -> void:
	var match_number := DialogueManager.upcoming_match()
	if match_number <= 1 or last_match_loosers.is_empty() or DialogueManager.match_pays_prize(match_number):
		return
	var amount := Missions.prize_money(match_number)
	if amount <= 0:
		return
	var share := amount / last_match_loosers.size()
	for id in last_match_loosers:
		await _pay_prize(id, share)

func _pay_out_prize(loosers: Array[int]) -> void:
	var pot = get_tree().get_first_node_in_group(PRIZE_POT_GROUP)
	if pot == null:
		return
	var winners: Array[int] = []
	for id in range(3):
		if not id in loosers:
			winners.append(id)
	await pot.pay_out(winners)

func _show_deck_piles() -> void:
	var hidden_piles: Array = get_tree().get_nodes_in_group(DECK_PILE_GROUP).filter(func(pile): return not pile.visible)
	for pile in hidden_piles:
		pile.show_pile()
	if not hidden_piles.is_empty():
		await get_tree().create_timer(DeckPile.SHOW_TIME, false).timeout

func _deal_and_reveal() -> void:
	_deal_pending = false
	await CardManager.generate_player_hands()
	if _trump_pending:
		return
	await reveal_trump()

func _reveal_pending_trump() -> void:
	_trump_pending = false
	await reveal_trump()

func restart_round():
	var token := round_token
	current_turn = 0
	round_over = false
	TutorialScript.begin_round()

	await CardManager.generate_player_hands()
	if token != round_token:
		return

	await reveal_trump()
	if token != round_token:
		return

	round_started.emit()

	await DialogueManager.wait_until_idle()
	if token != round_token:
		return

	var fallback: int = last_round_loosers.pick_random() if not last_round_loosers.is_empty() else randi() % 3
	start_new_turn(TutorialScript.starter(fallback))

func reveal_trump() -> void:
	if match_trump < 0:
		_pick_match_trump()
	var first_reveal := not _trump_revealed
	_trump_revealed = true
	CardManager.set_trump_suit(match_trump)
	if first_reveal:
		await get_tree().create_timer(TRUMP_REVEAL_TIME, false).timeout

func _pick_match_trump() -> void:
	match_trump = TutorialScript.match_trump(DialogueManager.upcoming_match(), CardManager.random_trump_suit())

func start_new_match() -> void:
	var total_loosers := get_total_loosers()
	var starting_player_id: int = total_loosers.pick_random() if not total_loosers.is_empty() else randi() % 3
	if match_trump < 0:
		_pick_match_trump()
	_trump_revealed = false
	_match_start_state = _capture_state()

	for id in range(3):
		id_to_player(id).lost_rounds = 0
	last_round_loosers.clear()

	CardManager.clear_all_cards()

	match_active = false
	new_match_started.emit()
	starting_over = false

	var token := round_token
	await _auto_pay_prize()
	if token != round_token:
		return

	start_round(starting_player_id)

func _announce_match() -> void:
	var number := DialogueManager.upcoming_match()
	if number == _announced_match:
		return
	_announced_match = number
	message(MATCH_TEXT % [number, Missions.matches.size()])

func _message_name(player_id: int) -> String:
	return "You" if player_id == HUMAN_ID else str(PLAYER_NAMES[player_id])

func player_name(player_id: int) -> String:
	if player_id == HUMAN_ID and PlayerDataManager.player_name != "":
		return PlayerDataManager.player_name
	return str(PLAYER_NAMES[player_id])


func start_new_turn(starting_player_id: int) -> void:
	current_turn += 1

	CardManager.turn_clean_up()

	play_order = _build_play_order(starting_player_id)
	current_play_index = 0


	emit_signal("turn_started", current_turn, starting_player_id)
	
	_request_current_player()


func _build_play_order(starting_player_id: int) -> Array[int]:
	var order: Array[int] = []

	for i in range(3):
		order.append((starting_player_id + i) % 3)

	return order


func _request_current_player() -> void:
	var token := round_token
	await DialogueManager.wait_until_idle()
	if token != round_token:
		return

	if current_play_index >= play_order.size():
		_finish_turn()
		return

	var player_id := play_order[current_play_index]
	emit_signal("request_play_card", player_id)

# Called by human & AI controllers
func play_callback(player_id: int) -> void:
	current_play_index += 1
	_request_current_player()


func _finish_turn() -> void:
	var token := round_token
	await get_tree().create_timer(TURN_FINISH_DELAY, false).timeout
	await DialogueManager.wait_until_idle()
	if token != round_token:
		return

	var winner : Card.Owner = CardManager.get_turn_winner()
	var winner_visual := CardManager.highlight_turn_winner()

	message(_message_name(owner_to_id(winner)) + " won the trick")
	_pay_gamble_stamps(winner)

	await _wait_for_continue(winner_visual, winner)
	if token != round_token:
		return
	await CardManager.collect_table(winner)
	if token != round_token:
		return

	turn_completed.emit(current_turn, owner_to_id(winner))

	await DialogueManager.wait_until_idle()
	if token != round_token:
		return

	#Checks if round is over
	if current_turn >= MAX_TURNS:
		var loosers := await resolve_tie(get_round_looser())
		if token != round_token:
			return
		await _end_round(loosers)
		return

	start_new_turn(owner_to_id(winner))

func _wait_for_continue(anchor: Control, winner: Card.Owner) -> void:
	var dir := Vector2.DOWN
	if winner == Card.Owner.AI_1:
		dir = Vector2.LEFT
	elif winner == Card.Owner.AI_2:
		dir = Vector2.RIGHT
	await _wait_for_click(anchor, dir)

func _wait_for_tie_click(anchor: Control) -> bool:
	var token := round_token
	await _wait_for_click(anchor, Vector2.RIGHT)
	return token == round_token

func _wait_for_click(anchor: Control, dir: Vector2) -> void:
	if Engine.get_write_movie_path() != "" or DisplayServer.get_name() == "headless" or anchor == null:
		await get_tree().create_timer(TURN_WINNER_SHOW_TIME, false).timeout
		return
	var token := round_token
	await DialogueManager.wait_until_idle()
	await TutorialPopups.wait_idle()
	if token != round_token or not is_instance_valid(anchor):
		return
	_free_continue_arrow()
	var arrow := ContinueArrow.new()
	_continue_arrow = arrow
	get_tree().current_scene.add_child(arrow)
	var rect := anchor.get_global_rect()
	var center := rect.get_center()
	arrow.angle = dir.angle() - PI * 0.5
	var edge := minf(rect.size.x * 0.5 / maxf(absf(dir.x), 0.001), rect.size.y * 0.5 / maxf(absf(dir.y), 0.001)) + 20.0
	arrow.global_position = center + dir * edge - Vector2(5.0, 3.0)
	await arrow.clicked
	_free_continue_arrow()

func _free_continue_arrow() -> void:
	var arrow := _continue_arrow
	_continue_arrow = null
	if is_instance_valid(arrow):
		arrow.clicked.emit()
		arrow.queue_free()

func _end_round(loosers: Array[int]) -> void:
	last_round_loosers = loosers

	notify_round_loosers(last_round_loosers)

	if(last_round_loosers.size() == 1):
		message(_message_name(last_round_loosers[0]) + " lost the round!")
	else:
		message(_message_name(last_round_loosers[0]) + " and " +
		_message_name(last_round_loosers[1]) + " lost the round!")

	round_over = true
	round_finished.emit(last_round_loosers)
	var token := round_token
	var life_ui = get_tree().get_first_node_in_group(WON_ROUNDS_UI_GROUP)
	if life_ui:
		await life_ui.wait_for_life_loss()
	if token != round_token:
		return

	#Check if somebody lost twice
	var total_loosers := get_total_loosers()
	if not total_loosers.is_empty():
		await _reset_table_for_match_end()
		if token != round_token:
			return
	for total_looser in total_loosers:
		await _show_match_loser(total_looser)
		if token != round_token:
			return
		match_lost.emit(total_looser)

	await DialogueManager.wait_until_idle()

	if total_loosers.is_empty():
		next_round_available.emit()
	elif total_loosers.has(HUMAN_ID):
		match_active = false
		CardManager.clear_trump()
		player_kicked.emit()
	else:
		match_active = false
		last_match_loosers = total_loosers.duplicate()
		match_trump = -1
		CardManager.clear_trump()
		await _pay_out_prize(total_loosers)
		if Missions.is_last_match(current_match()):
			await DialogueManager.play_run_won()
			run_won.emit()
		else:
			match_finished.emit(total_loosers)

func _reset_table_for_match_end() -> void:
	await CardManager.clear_table()
	CardManager.clear_all_cards()
	var life_ui = get_tree().get_first_node_in_group(WON_ROUNDS_UI_GROUP)
	if life_ui == null or life_ui.piles.all(func(pile): return pile.count == 0):
		return
	life_ui.reset_UI(true)
	await get_tree().create_timer(Bierdeckel.FLY_TIME + WonPile.RETURN_STAGGER * (WonPile.MAX_LAYERS - 1), false).timeout

func _show_match_loser(looser_id: int) -> void:
	var life_ui = get_tree().get_first_node_in_group(WON_ROUNDS_UI_GROUP)
	if life_ui == null:
		return
	await MatchLoserBanner.show_for(life_ui, looser_id)

func retry_match() -> void:
	_restore_state(_match_start_state)
	start_new_match()

var starting_over := false
var replaying_finish := false

func start_over() -> void:
	_intro_done = false
	_announced_match = -1
	PlayerDataManager.reset_buttons_unlock()
	_restore_state(_game_start_state)
	starting_over = true
	start_new_match()

func resume_run(match_state: Dictionary, game_state: Dictionary, between_matches: bool) -> void:
	_intro_done = true
	_game_start_state = game_state
	_restore_state(match_state)
	_match_start_state = match_state
	if between_matches:
		match_active = false
		new_match_started.emit()
		replaying_finish = true
		match_finished.emit(last_match_loosers.duplicate())
		replaying_finish = false
	else:
		start_new_match()

func start_without_tutorial() -> void:
	_intro_done = true
	_game_start_state = _capture_state()
	PlayerDataManager.grant_starting_money()
	last_match_loosers.assign([1])
	var state := _capture_state()
	state["match"] = 2
	_restore_state(state)
	_match_start_state = state
	match_active = false
	new_match_started.emit()
	DialogueManager.play_match_end()
	var token := round_token
	await DialogueManager.wait_until_idle()
	if token != round_token:
		return
	replaying_finish = true
	match_finished.emit(last_match_loosers.duplicate())
	replaying_finish = false

func current_match() -> int:
	return _match_start_state.get("match", 1)

func _capture_state() -> Dictionary:
	var state := PlayerDataManager.capture_state()
	state["match"] = DialogueManager.upcoming_match()
	state["tutorial"] = TutorialScript.capture_state()
	state["cigarettes"] = InteractionManager.held_cigarette_count()
	state["last_match_loosers"] = last_match_loosers.duplicate()
	state["trump"] = match_trump
	return state

func _restore_state(state: Dictionary) -> void:
	round_token += 1
	_free_continue_arrow()
	DialogueManager.clear_waiting()
	DialogueManager.rewind_to_match(state.get("match", 1))
	TutorialScript.restore_state(state.get("tutorial", {}))
	PlayerDataManager.restore_state(state)
	InteractionManager.reset_cigarettes(state.get("cigarettes", 0))
	last_match_loosers.assign(state.get("last_match_loosers", []))
	match_trump = state.get("trump", -1)
	if match_trump < 0:
		CardManager.clear_trump()
	var pot = get_tree().get_first_node_in_group(PRIZE_POT_GROUP)
	if pot:
		pot.clear()

func can_skip_round() -> bool:
	return current_turn > 0 and not round_over

func skip_round(looser_id: int) -> void:
	if not can_skip_round():
		return
	round_token += 1
	_free_continue_arrow()
	current_turn = MAX_TURNS
	round_over = true
	if human_player is HumanPlayer:
		human_player.is_my_turn = false
	for id in range(3):
		id_to_player(id).set_active(false)
	DialogueManager.clear_waiting()
	await CardManager.clear_table()
	CardManager.clear_all_cards()
	var loosers: Array[int] = [looser_id]
	await _end_round(loosers)

func can_skip_tutorial() -> bool:
	return can_skip_round() and DialogueManager.upcoming_match() == 1

func skip_tutorial(cues: Array) -> void:
	if not can_skip_tutorial():
		return
	DialogueManager.skip_all(true)
	for cue in cues:
		run_cue(cue)
	ai_player_1.lost_rounds = MAX_LIVES - 1
	var life_ui = get_tree().get_first_node_in_group(WON_ROUNDS_UI_GROUP)
	if life_ui:
		life_ui.sync_lost_lifes(1)
	DialogueManager.skip_all(false)
	await skip_round(1)

func get_total_loosers() -> Array[int]:
	var result: Array[int] = []

	for id in last_round_loosers:
		if id_to_player(id).lost_rounds == MAX_LIVES:
			result.append(id)

	return result

func notify_round_loosers(ids : Array[int]):
	for id in ids:
		id_to_player(id).lost_rounds += 1

func get_round_looser() -> Array[int]:
	var result: Array[int] = []

	var min_wins = human_player.won_turns

	# Find the minimum first
	min_wins = min(
		human_player.won_turns,
		ai_player_1.won_turns,
		ai_player_2.won_turns
	)
	
	
	# Collect all players that match the minimum
	if human_player.won_turns == min_wins:
		result.append(human_player.player_id)

	if ai_player_1.won_turns == min_wins:
		result.append(ai_player_1.player_id)

	if ai_player_2.won_turns == min_wins:
		result.append(ai_player_2.player_id)

	return result

func resolve_tie(loosers: Array[int]) -> Array[int]:
	var token := round_token
	var attempts := 0
	if loosers.size() > 1 and _any_deck_has_cards(loosers):
		message("Tie! Drawing...")
		DialogueManager.play_round_tie()
		TutorialPopups.tip("tiebreak")
		await DialogueManager.wait_until_idle()
		await TutorialPopups.wait_idle()
		if token != round_token:
			return loosers
	while loosers.size() > 1 and attempts < MAX_TIE_DRAWS:
		attempts += 1
		var draws := {}
		var any_card := false
		for id in loosers:
			draws[id] = CardManager.draw_tie_card(id)
			any_card = any_card or draws[id] != null
		if not any_card:
			return loosers
		message("Tie! Drawing...")
		var lowest := 99
		for id in loosers:
			lowest = mini(lowest, tie_rank(draws[id]))
		var next: Array[int] = []
		for id in loosers:
			if tie_rank(draws[id]) == lowest:
				next.append(id)
		await CardManager.show_tie_break(draws, next, _wait_for_tie_click)
		if token != round_token:
			return next
		loosers = next
	return loosers

func _any_deck_has_cards(ids: Array[int]) -> bool:
	for id in ids:
		var deck := CardManager.deck_of(id)
		if deck != null and not deck.cards.is_empty():
			return true
	return false

func tie_rank(card: Card) -> int:
	return 0 if card == null else card.base_rank

func id_to_player(id : int) -> Player:
	match id:
		0:
			return human_player
		1:
			return ai_player_1
		2:
			return ai_player_2
		_:
			return null

func owner_to_id(owner: Card.Owner) -> int:
	match owner:
		Card.Owner.HUMAN:
			return 0
		Card.Owner.AI_1:
			return 1
		Card.Owner.AI_2:
			return 2
		_:
			return 0

func message(text: String) -> void:
	send_message.emit(text)
	


func _pay_gamble_stamps(winner: Card.Owner) -> void:
	for visual in CardManager.played_visuals():
		var card: Card = visual.card
		if card.stamp != CardStamp.Id.GAMBLE or card.owner == winner:
			continue
		var seat := owner_to_id(card.owner)
		if seat == HUMAN_ID:
			PlayerDataManager.add_money(CardStamp.GAMBLE_PAY)
		else:
			Missions.add_budget(seat, CardStamp.GAMBLE_PAY)
		Sfx.play_coin_drop()
		_coin_pop(visual, "+%d$" % CardStamp.GAMBLE_PAY)


func _coin_pop(visual: CardVisual, text: String) -> void:
	var pop := Label.new()
	pop.text = text
	pop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pop.z_index = 50
	pop.add_theme_font_size_override("font_size", InteractionManager.font_px(22))
	pop.add_theme_color_override("font_color", Color("#" + ShopTooltip.NUMBER))
	pop.add_theme_color_override("font_outline_color", Color(0.1, 0.08, 0.07))
	pop.add_theme_constant_override("outline_size", 6)
	visual.get_parent().add_child(pop)
	pop.reset_size()
	var card_rect := Rect2(visual.global_position, visual.size * visual.get_global_transform().get_scale())
	pop.global_position = card_rect.get_center() - pop.size * 0.5
	var tween := pop.create_tween()
	tween.tween_property(pop, "global_position:y", pop.global_position.y - COIN_POP_RISE, COIN_POP_TIME).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween.parallel().tween_property(pop, "modulate:a", 0.0, COIN_POP_TIME).set_ease(Tween.EASE_IN)
	tween.tween_callback(pop.queue_free)
