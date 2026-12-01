extends  Node

signal trump_chosen(suit: Card.Suit)
signal trump_cleared
signal card_played(player_id: int, card: Card)
signal special_played(card: Card, seat: int)
signal suit_bonus_changed(player_id: int)

const PLAY_ZONE_OFFSET := Vector2(-330, -350)
const PLAY_ZONE_SIZE := Vector2(660, 400)
const HAND_SIZE := 5
const TABLE_FLIGHT_Z := 9
const DEAL_INTERVAL := 0.12
const DEAL_SETTLE_TIME := 0.45
const RETURN_FLY_TIME := 0.4
const CLEAR_TIME := 0.45
const CLEAR_STAGGER := 0.08
const COLLECT_GATHER_TIME := 0.25
const COLLECT_FLIP_TIME := 0.15
const COLLECT_FLY_TIME := 0.45

var table_root: Control

var played_cards_turn: Hand = Hand.new()
var played_cards_round: Hand = Hand.new()

var player_deck: Deck
var AI_1_deck: Deck
var AI_2_deck: Deck
var _ai_cards := {}
var _ai_cards_match := -1

var player_hand: Hand
var AI_1_hand: Hand
var AI_2_hand: Hand

const NO_TRUMP := Card.Suit.SMOKE
var trump_suit : Card.Suit = NO_TRUMP

var leading_card : Card
var first_trump_card : Card
var last_played_by := {}
var suit_bonuses := {}

func suit_bonus(player_id: int, suit: Card.Suit) -> int:
	return suit_bonuses.get(player_id, {}).get(suit, 0)

func add_suit_bonus(player_id: int, suit: Card.Suit, amount: int) -> void:
	var owned: Dictionary = suit_bonuses.get(player_id, {})
	owned[suit] = owned.get(suit, 0) + amount
	suit_bonuses[player_id] = owned
	suit_bonus_changed.emit(player_id)
	apply_buffs(player_id)

func _clear_match_buffs() -> void:
	last_played_by.clear()
	var seats := suit_bonuses.keys()
	suit_bonuses.clear()
	for seat in seats:
		suit_bonus_changed.emit(seat)

func _ready() -> void:
	PlayerDataManager.stats_changed.connect(apply_buffs)
	trump_chosen.connect(_on_trump_chosen)
	GameManager.round_finished.connect(_discard_leftover_hands)
	GameManager.new_match_started.connect(_clear_match_buffs)

func _discard_leftover_hands(_loosers) -> void:
	var pairs := [[player_hand, player_deck, Card.Owner.HUMAN], [AI_1_hand, AI_1_deck, Card.Owner.AI_1], [AI_2_hand, AI_2_deck, Card.Owner.AI_2]]
	for pair in pairs:
		var hand: Hand = pair[0]
		var deck: Deck = pair[1]
		if hand == null or hand.is_empty():
			continue
		var returned := hand.cards.duplicate()
		hand.cards.clear()
		var home := _deck_pile_center(pair[2], table_root) if table_root != null else Vector2.ZERO
		for card: Card in returned:
			card.rank = card.base_rank
			card.buff_parts = []
			card.copying = false
			if deck != null:
				deck.cards.append(card)
			_fly_card_to_deck(card, home)
		if deck != null:
			deck.cards.shuffle()
			deck.move_draw_first_to_top()

func _fly_card_to_deck(card: Card, home: Vector2) -> void:
	var visual := _find_visual(get_tree().root, card)
	if visual == null:
		card.remove()
		return
	if card.removed.is_connected(visual.destroy):
		card.removed.disconnect(visual.destroy)
	visual.mouse_filter = Control.MOUSE_FILTER_IGNORE
	visual.z_index = 40
	var tween := visual.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.tween_property(visual, "global_position", home - visual.size * 0.5, RETURN_FLY_TIME)
	tween.tween_property(visual, "scale", Vector2.ONE * 0.5, RETURN_FLY_TIME)
	tween.chain().tween_callback(visual.queue_free)
	Sfx.play_card_move()

func _find_visual(node: Node, card: Card) -> CardVisual:
	if node is CardVisual and node.card == card:
		return node
	for child in node.get_children():
		var found := _find_visual(child, card)
		if found != null:
			return found
	return null

static func entry_effect(entry: Array) -> CardEffect.Id:
	return entry[2] if entry.size() > 2 else CardEffect.Id.NONE

func _on_trump_chosen(_suit: Card.Suit) -> void:
	for player_id in PlayerDataManager.PLAYERS:
		apply_buffs(player_id)

func hand_of(player_id: int) -> Hand:
	match player_id:
		0:
			return player_hand
		1:
			return AI_1_hand
		2:
			return AI_2_hand
	return null

func apply_buffs(player_id: int) -> void:
	var hand := hand_of(player_id)
	if hand == null:
		return
	var smoke_bonus := PlayerDataManager.get_smoking(player_id)
	var drink_penalty := PlayerDataManager.get_drink_penalty(player_id)
	var drink_bonus := PlayerDataManager.get_drink_bonus(player_id)
	var cigarettes := smoke_bonus / maxi(PlayerDataManager.SMOKE_BONUS_PER_CIGARETTE, 1)
	var drink_rounds := PlayerDataManager.get_drinking(player_id)
	for card in hand.cards:
		var parts: Array[Dictionary] = []
		var copied := CardEffect.copied_rank(card, player_id)
		if copied >= 0:
			var copy_target := _apply_drinks(card, copied, mini(copied, 1), parts, drink_penalty, drink_bonus, drink_rounds)
			var copy_changed := card.rank != copy_target or not card.copying or card.buff_parts != parts
			card.buff_parts = parts
			card.copying = true
			if copy_changed:
				card.rank = copy_target
				card.apply_modifiers()
			continue
		card.copying = false
		var target := card.base_rank
		var floor_rank := mini(target, 1)
		if card.suit == Card.Suit.SMOKE and smoke_bonus != 0:
			target += smoke_bonus
			parts.append({"kind": "smoke", "amount": smoke_bonus, "count": cigarettes})
		target = _apply_drinks(card, target, floor_rank, parts, drink_penalty, drink_bonus, drink_rounds)
		var suit_extra := suit_bonus(player_id, card.suit)
		if suit_extra != 0:
			parts.append({"kind": "suit_up", "amount": suit_extra, "count": suit_extra})
		target = CardEffect.modify_rank(card, target, player_id)
		var changed := card.rank != target or card.buff_parts != parts
		card.buff_parts = parts
		if changed:
			card.rank = target
			card.apply_modifiers()

func _apply_drinks(card: Card, target: int, floor_rank: int, parts: Array[Dictionary], drink_penalty: int, drink_bonus: int, drink_rounds: int) -> int:
	if card.suit == Card.Suit.ALK:
		if drink_bonus != 0:
			parts.append({"kind": "drink_bonus", "amount": drink_bonus, "count": drink_rounds})
		return target + drink_bonus
	var lowered := maxi(target - drink_penalty, floor_rank)
	if drink_penalty != 0 and target > 0:
		parts.append({"kind": "drink_penalty", "amount": lowered - target, "count": drink_rounds, "capped": lowered - target != -drink_penalty, "floor": floor_rank})
	return lowered

func load_player_decks():
	var match_number := DialogueManager.upcoming_match()
	var min_rank := Missions.LOWEST_RANK
	var player_cards: Array[Card]
	if Missions.deck_cards(match_number, 0).is_empty() and PlayerDataManager.active_deck.is_empty():
		PlayerDataManager.init_active_deck(PlayerDataManager.starter_deck())
	if Missions.deck_cards(match_number, 0).is_empty() and PlayerDataManager.has_active_deck():
		player_cards = _lock_suits(_raise_low_ranks(PlayerDataManager.active_deck_copy(), min_rank), match_number)
	else:
		player_cards = _mission_cards(match_number, 0, Card.Owner.HUMAN)
	player_deck = Deck.new(player_cards)
	player_deck.move_draw_first_to_top()
	if match_number != _ai_cards_match:
		_ai_cards_match = match_number
		_ai_cards = {1: _mission_cards(match_number, 1, Card.Owner.AI_1), 2: _mission_cards(match_number, 2, Card.Owner.AI_2)}
	AI_1_deck = Deck.new(_fresh_copies(_ai_cards[1], Card.Owner.AI_1))
	AI_2_deck = Deck.new(_fresh_copies(_ai_cards[2], Card.Owner.AI_2))

func _fresh_copies(cards: Array, owner: Card.Owner) -> Array[Card]:
	var copies: Array[Card] = []
	for card: Card in cards:
		copies.append(card.copy_for(owner))
	copies.shuffle()
	return copies

func _mission_cards(match_number: int, seat: int, owner: Card.Owner) -> Array[Card]:
	var min_rank := Missions.LOWEST_RANK
	var listed: Array = Missions.deck_cards(match_number, seat)
	var size := Missions.DECK_SIZE if seat == 0 else Missions.AI_DECK_SIZE
	var cards := generate_cards(size - listed.size(), owner, min_rank)
	if listed.is_empty():
		return cards
	var given: Array[Card] = []
	for entry in listed:
		given.append(Card.new(entry[0], entry[1], owner, false, entry_effect(entry)))
	cards.append_array(_lock_suits(_raise_low_ranks(given, min_rank), match_number))
	cards.shuffle()
	return cards

func _raise_low_ranks(cards: Array[Card], min_rank: int) -> Array[Card]:
	var result: Array[Card] = []
	for card in cards:
		if card.base_rank < min_rank and not card.has_stamp():
			result.append(Card.new(card.suit, randi_range(min_rank, 9), card.owner, false, card.effect))
		else:
			result.append(card)
	return result

func _lock_suits(cards: Array[Card], match_number: int) -> Array[Card]:
	if Missions.allows_alk(match_number):
		return cards
	var result: Array[Card] = []
	for card in cards:
		if card.suit == Card.Suit.ALK:
			result.append(Card.new(randi_range(0, Card.Suit.CLUBS), card.printed_rank, card.owner, false, card.effect, card.stamp))
		else:
			result.append(card)
	return result

func random_trump_suit() -> Card.Suit:
	return [Card.Suit.DIAMONDS, Card.Suit.HEARTS, Card.Suit.SPADES, Card.Suit.CLUBS].pick_random()

func set_trump_suit(suit: Card.Suit) -> void:
	trump_suit = suit
	trump_chosen.emit(trump_suit)

func clear_trump() -> void:
	if trump_suit == NO_TRUMP:
		return
	trump_suit = NO_TRUMP
	trump_cleared.emit()

func change_trump_to(suit: Card.Suit, whole_match: bool) -> void:
	if suit == Card.Suit.SMOKE or suit == Card.Suit.ALK or suit == trump_suit:
		return
	if whole_match:
		GameManager.match_trump = suit
	set_trump_suit(suit)
	Sfx.play_trump_swap()

func generate_player_hands():	
	_place_scripted_cards(player_deck, 0, Card.Owner.HUMAN)
	_place_scripted_cards(AI_1_deck, 1, Card.Owner.AI_1)
	_place_scripted_cards(AI_2_deck, 2, Card.Owner.AI_2)
	player_hand = Hand.new()
	AI_1_hand = Hand.new()
	AI_2_hand = Hand.new()

	GameManager.human_player.recieve_hand(player_hand)
	GameManager.ai_player_1.recieve_hand(AI_1_hand)
	GameManager.ai_player_2.recieve_hand(AI_2_hand)

	await _deal_cards([
		[player_deck, GameManager.human_player, Card.Owner.HUMAN],
		[AI_1_deck, GameManager.ai_player_1, Card.Owner.AI_1],
		[AI_2_deck, GameManager.ai_player_2, Card.Owner.AI_2],
	])


func _deal_cards(seats: Array) -> void:
	var counts: Array[int] = []
	for seat in seats:
		counts.append(mini(HAND_SIZE, seat[0].cards.size()))

	for slot in range(HAND_SIZE):
		for i in range(seats.size()):
			if slot >= counts[i]:
				continue
			var deck: Deck = seats[i][0]
			seats[i][1].deal_card(deck.cards.pop_back(), _deck_pile_center(seats[i][2], seats[i][1]), slot, counts[i])
			await get_tree().create_timer(DEAL_INTERVAL, false).timeout

	await get_tree().create_timer(DEAL_SETTLE_TIME, false).timeout
	for seat in seats:
		seat[1].finish_deal()

func _deck_pile_center(owner: Card.Owner, fallback: Control) -> Vector2:
	for pile in get_tree().get_nodes_in_group(GameManager.DECK_PILE_GROUP):
		if pile.deck_owner == owner:
			return pile.global_position
	return fallback.global_position

func _place_scripted_cards(deck: Deck, seat: int, owner: Card.Owner) -> void:
	var planned: Array = TutorialScript.hand_cards(seat)
	for i in min(planned.size(), deck.cards.size()):
		var index: int = deck.cards.size() - 1 - i
		deck.replace_card(index, Card.new(planned[i][0], planned[i][1], owner, false, entry_effect(planned[i])))

func is_legal_play(hand: Hand, card: Card) -> bool:
	if not hand.contains(card):
		return false
	if leading_card == null or card.is_colorless():
		return true
	if leading_card.is_trump:
		return card.is_trump or not hand.has_trump_card()
	var lead := lead_suit()
	if lead < 0:
		return true
	return card.suit == lead or not hand.contains_card_of_suit(lead)

func lead_suit() -> int:
	if leading_card == null or leading_card.is_colorless():
		return -1
	return leading_card.suit

func generate_cards(amount: int, owner : Card.Owner, min_rank: int = Missions.LOWEST_RANK) -> Array[Card]:
	var cards: Array[Card] = []

	var rng := RandomNumberGenerator.new()
	rng.randomize()

	for i in range(amount):
		var random_suit: Card.Suit = rng.randi_range(0, Card.Suit.CLUBS)
		var random_rank: int = rng.randi_range(min_rank, 9)

		var card := Card.new(
			random_suit,
			random_rank,
			owner,
			false
		)
		cards.append(card)
	return cards


# In this function the Card Manager should get through the active buffs and update the cards of that player
func update_cards(cigarettes_lit: int, player_id: int = 0) -> void:
	if cigarettes_lit <= 0:
		return
	PlayerDataManager.smoke(player_id, cigarettes_lit * PlayerDataManager.SMOKE_BONUS_PER_CIGARETTE)

func submit_play(player_id: int, card: Card, from: Transform2D = Transform2D.IDENTITY) -> void:
	if card == null:
		GameManager.play_callback(player_id)
		return

	# Track leading card
	if leading_card == null:
		leading_card = card
	
	# Track first played trump suit
	if first_trump_card == null and card.is_trump:
		first_trump_card = card

	played_cards_turn.append(card)
	played_cards_round.append(card)
	render_played_card(card, from)
	Sfx.play_card_flip()
	card_played.emit(player_id, card)
	if card.has_effect() or card.has_stamp():
		special_played.emit(card, player_id)
	if card.suit == Card.Suit.SMOKE:
		PlayerDataManager.unlock_smoke()

	if card.has_effect():
		var token := GameManager.round_token
		await CardEffect.on_played(card, player_id)
		if token != GameManager.round_token:
			return
	last_played_by[player_id] = card
	apply_buffs(player_id)

	GameManager.play_callback(player_id)

func render_played_card(card : Card, from: Transform2D) -> void:
	
	var card_visual := preload("res://scenes/Card.tscn").instantiate() as CardVisual
	card_visual.setup(card, false)
	card_visual.add_table_shadow()
	card_visual.drag_z_index = TABLE_FLIGHT_Z
	
	table_root.add_child(card_visual)

	var center := _get_table_center_world()

	var offset : Vector2
	
	match card.owner:
		Card.Owner.HUMAN:
			offset = Vector2(0, -135)
		Card.Owner.AI_1:
			offset = Vector2(-70, -160)
		Card.Owner.AI_2:
			offset = Vector2(60, -195)

	card_visual.global_position = center + offset
	card_visual.scale = Vector2(1.5, 1.5)

	# Layering: later plays on top
	card_visual.z_index = played_cards_turn.size()
	card_visual.float_on_table = true
	card_visual.update_layout()
	card_visual.float_in_from(from)

func turn_clean_up() -> void:
	leading_card = null
	first_trump_card = null
	
	if played_cards_turn.size() == 0:
		return
	
	played_cards_turn.empty()

func played_visuals() -> Array[CardVisual]:
	var visuals: Array[CardVisual] = []
	if table_root == null:
		return visuals
	for child in table_root.get_children():
		if child is CardVisual and played_cards_turn.cards.has(child.card):
			visuals.append(child)
	return visuals

func clear_table() -> void:
	if table_root == null:
		return
	var visuals: Array[CardVisual] = []
	for child in table_root.get_children():
		if child is CardVisual and played_cards_turn.cards.has(child.card):
			visuals.append(child)
	if visuals.is_empty():
		return
	var top := table_root.get_viewport().get_visible_rect().position.y
	var duration := 0.0
	for i in visuals.size():
		var delay := i * CLEAR_STAGGER
		visuals[i].fly_off_top(top, delay, CLEAR_TIME)
		Sfx.play_card_move(delay)
		duration = maxf(duration, delay + CLEAR_TIME)
	await get_tree().create_timer(duration, false).timeout

func collect_table(winner: Card.Owner) -> void:
	var pile := won_pile_of(winner)
	if table_root == null or pile == null:
		await clear_table()
		return
	var winning_card := get_turn_winning_card()
	var visuals: Array[CardVisual] = []
	var winner_visual: CardVisual = null
	for child in table_root.get_children():
		if child is CardVisual and played_cards_turn.cards.has(child.card):
			visuals.append(child)
			if child.card == winning_card:
				winner_visual = child
	if visuals.is_empty():
		return
	if winner_visual == null:
		winner_visual = visuals[visuals.size() - 1]
	winner_visual.z_index = top_z_of(visuals)
	for i in visuals.size():
		var visual := visuals[i]
		var graveyard := graveyard_of(visual.card.owner)
		var delay := i * CLEAR_STAGGER
		var center := visual.global_position + visual.size * 0.5
		if graveyard == null:
			visual.fly_off_top(table_root.get_viewport().get_visible_rect().position.y, delay, CLEAR_TIME)
		else:
			var slot := graveyard.top_position()
			get_tree().create_timer(COLLECT_GATHER_TIME + delay + COLLECT_FLIP_TIME + COLLECT_FLY_TIME, false).timeout.connect(graveyard.add_cards.bind(1))
			visual.collect_to(center, slot, Vector2.ONE, COLLECT_GATHER_TIME + delay, COLLECT_FLIP_TIME, COLLECT_FLY_TIME)
		Sfx.play_card_move(COLLECT_GATHER_TIME + delay + COLLECT_FLIP_TIME)
	var cards_time := COLLECT_GATHER_TIME + (visuals.size() - 1) * CLEAR_STAGGER + COLLECT_FLIP_TIME + COLLECT_FLY_TIME
	await get_tree().create_timer(cards_time, false).timeout
	var stack: BierdeckelStack = get_tree().get_first_node_in_group(BierdeckelStack.GROUP)
	if stack != null:
		Sfx.play_card_move()
		await Bierdeckel.fly(pile.get_parent(), stack.take(), pile.top_position())
	pile.add_turn()

func top_z_of(visuals: Array[CardVisual]) -> int:
	var top := 0
	for visual in visuals:
		top = maxi(top, visual.z_index)
	return top + 2

func won_pile_of(owner: Card.Owner) -> WonPile:
	for pile in get_tree().get_nodes_in_group(GameManager.WON_PILE_GROUP):
		if pile.pile_owner == owner:
			return pile
	return null

func graveyard_of(owner: Card.Owner) -> GraveyardPile:
	for pile in get_tree().get_nodes_in_group(GraveyardPile.GROUP):
		if pile.pile_owner == owner:
			return pile
	return null

func clear_all_cards() -> void:
	turn_clean_up()
	played_cards_round.clear()

	for hand in [player_hand, AI_1_hand, AI_2_hand]:
		if hand != null:
			hand.empty()

func get_turn_winning_card() -> Card:
	var highest_trump = played_cards_turn.get_highest_trump_card()
	if highest_trump != null:
		return highest_trump
	return played_cards_turn.get_highest_card_of_suit(lead_suit())

func highlight_turn_winner() -> CardVisual:
	var winning_card := get_turn_winning_card()
	if winning_card == null or table_root == null:
		return null
	for child in table_root.get_children():
		if child is CardVisual and child.card == winning_card:
			var others: Array[CardVisual] = []
			for other in table_root.get_children():
				if other is CardVisual and other != child:
					others.append(other)
			child.z_index = top_z_of(others)
			child.set_winner(true)
			Sfx.play_win_card()
			return child
	return null

func get_turn_winner() -> Card.Owner:
	return get_turn_winning_card().owner

func turn_won_by_tie() -> bool:
	var winner := get_turn_winning_card()
	if winner == null:
		return false
	for card in played_cards_turn.cards:
		if card == winner or card.rank != winner.rank:
			continue
		if winner.is_trump:
			if card.is_trump:
				return true
		elif not card.is_trump and card.matches_suit(lead_suit()):
			return true
	return false

static func has_rank_at_least(cards: Array[Card], rank: int) -> bool:
	for card in cards:
		if card.rank >= rank:
			return true
	return false

func deck_of(player_id: int) -> Deck:
	match player_id:
		0:
			return player_deck
		1:
			return AI_1_deck
		2:
			return AI_2_deck
	return null

func draw_extra_card(player_id: int) -> void:
	var deck := deck_of(player_id)
	if deck == null or deck.cards.is_empty():
		return
	var hand := hand_of(player_id)
	if hand == null or hand.size() >= HAND_SIZE:
		return
	var card: Card = deck.cards.pop_back()
	await give_card(player_id, card)

func give_card(player_id: int, card: Card) -> void:
	var hand := hand_of(player_id)
	var player := GameManager.id_to_player(player_id)
	if hand == null or player == null or card == null:
		return
	var count := hand.size() + 1
	player.deal_card(card, _deck_pile_center(player.player_id_to_Owner(player_id), player), count - 1, count)
	await get_tree().create_timer(DEAL_SETTLE_TIME, false).timeout
	if is_instance_valid(player):
		player.finish_deal()
	apply_buffs(player_id)

# - - - HELPER - - -

func _get_table_center_world() -> Vector2:
	var vs := get_viewport().get_visible_rect().size
	return Vector2(vs.x * 0.5, vs.y * 0.5 + 60.0)

func is_in_play_zone(point: Vector2) -> bool:
	return Rect2(_get_table_center_world() + PLAY_ZONE_OFFSET, PLAY_ZONE_SIZE).has_point(point)

func set_table_root(node: Control) -> void:
	table_root = node

func get_highest_lead_card() -> Card:
	return played_cards_turn.get_highest_card_of_suit(lead_suit())

func get_highest_trump_card() -> Card:
	return played_cards_turn.get_highest_trump_card()
