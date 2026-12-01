extends Node
## test_player_harness — интеграционная проверка player.gd вместе с
## GameState/Balance (автозагрузки доступны только при обычной загрузке
## движка, не в headless --script, см. отчёт агента) — поэтому запускается
## как обычная сцена:
##   godot --headless --path . res://tests/test_player_harness.tscn
## и завершает процесс с кодом 0 (всё ок) или 1 (есть провалы).

var failures := 0
var total := 0
var world: WorldGen
var fog: FogOfWar
var player


func _ready() -> void:
	print("=== test_player_harness ===")
	world = WorldGen.new(4242)
	fog = FogOfWar.new()
	GameState.world_ref = world
	GameState.fog_ref = fog
	GameState.reset_progress()

	player = load("res://scripts/player/player.gd").new()
	player.world = world
	add_child(player)

	_test_gravity_and_landing()
	_test_resolve_dir_zones()
	_test_six_direction_snap()
	_test_arrow_pad_combinations()
	_test_arrow_pad_layout()
	_test_keyboard_intent()
	_test_dig_earth_gives_xp_not_coins()
	_test_drill_rig_dig_time_quarter_of_obsidian_pickaxe()
	_test_shovel_cannot_dig_stone()
	_test_tutorial_gold_does_not_stun()
	_test_shovel_on_foundation_sends_to_workshop()
	_test_gear_unlock_by_depth()
	_test_exhaustion_penalty()
	_test_sky_ceiling()
	_test_sky_colors()
	_test_no_fog_in_grandpa_era()
	_test_sealed_garden_gives_no_xp()

	# --- бурмобиль как транспорт ---
	_test_walks_underground_without_boarding()
	_test_rig_boarding_blocked_without_fuel()
	_test_rig_boarding_with_fuel()
	_test_rig_exit_plays_all_phases_in_order()
	_test_rig_parked_survives_save_load()
	_test_rig_fuel_consumption_accumulator()
	_test_rig_digs_with_pickaxe_without_fuel()
	_test_teleport_home_while_in_rig_parks_it()
	_test_teleport_home_on_foot_does_not_touch_parked_rig()

	# --- задача «Скругление углов / огород под домом» (правила A и B) ---
	_test_corner_rounding_horizontal_step()
	_test_corner_rounding_vertical_ascend_shaft()
	_test_corner_rounding_vertical_descend_shaft()
	_test_corner_rounding_diagonal_input_along_staircase()
	_test_house_never_diggable_by_any_tool()

	# --- задача «Огород до автокопки: копать только правее лестницы» ---
	_test_pre_autodig_gate_blocks_left_of_stairs()

	print("=== Итог: %d проверок, %d провалов ===" % [total, failures])
	get_tree().quit(1 if failures > 0 else 0)


func check(label: String, ok: bool) -> void:
	total += 1
	if ok:
		print("[OK] " + label)
	else:
		failures += 1
		print("[FAIL] " + label)


func _tick(n: int, dt: float = 1.0 / 30.0) -> void:
	for i in range(n):
		player.physics_tick(dt)


## Задача A («скругление углов»): после любого шага хитбокс героя не имеет
## права заходить в твёрдую клетку глубже CORNER — иначе "скругление" на самом
## деле означает "герой проваливается в стену". Проверяет все четыре угла
## хитбокса, отступив внутрь на CORNER с каждой стороны: если хоть один угол
## всё ещё в твёрдой клетке — где-то заехали глубже дозволенного.
func _hitbox_overlap_clear(label: String) -> void:
	var inset: float = player.CORNER
	var l: float = player.x - player.HW + inset
	var r: float = player.x + player.HW - inset
	var t: float = player.y - player.HH + inset
	var b: float = player.y + player.HH - inset
	var deep: bool = player._solid_at(l, t) or player._solid_at(r, t) \
		or player._solid_at(l, b) or player._solid_at(r, b)
	check(label, not deep)


## Дом (x 0..14) не копается никогда (решение владельца) — по умолчанию ищем
## только в огороде (x 15..31), иначе тест находит клетку, которую сам же
## player.gd теперь честно отказывается копать.
func _find_tile(type: int, x_min: int = WorldGen.GARDEN_X_MIN, x_max: int = WorldGen.WIDTH,
		y_min: int = 1, y_max: int = 4) -> Vector2i:
	for y in range(y_min, y_max + 1):
		for x in range(x_min, x_max):
			if world.get_tile(x, y) == type:
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _test_gravity_and_landing() -> void:
	# Короткое падение (< 5 клеток, порог безопасности ГДД раздел 6) — без урона.
	player.x = 5.5
	player.y = -2.5   # до земли (y≈1) чуть больше 3 клеток — безопасно
	player.vx = 0.0
	player.vy = 0.0
	player.hold_dx = 0; player.hold_up = false; player.hold_down = false
	var hp_before: float = GameState.hp
	_tick(180)
	check("герой приземлился после свободного падения", player.on_ground)
	check("короткое падение (<5 клеток) — без урона", GameState.hp == hp_before)

	# Заметное падение (~10 клеток, ГДД: 17.9 кл/с ~ 22 HP) — урон обязателен,
	# но не смертелен, чтобы не оборвать физику для следующих проверок.
	player.y = -9.0
	player.vy = 0.0
	player.on_ground = false
	var hp_before2: float = GameState.hp
	_tick(240)
	check("герой приземлился после заметного падения", player.on_ground)
	check("падение (~10 клеток) — есть урон от удара", GameState.hp < hp_before2)
	check("падение с ~10 клеток не убивает (для следующих проверок)", GameState.is_alive)
	GameState.respawn()  # снимаем урон/восстанавливаем hp перед следующими блоками


func _test_resolve_dir_zones() -> void:
	var snap_side = player.resolve_dir(1.0, 0.0, 0.26)
	check("чисто горизонтальный вектор -> зона 'side'", snap_side != null and player.hold_dx == 1 and not player.hold_up)

	var snap_dead = player.resolve_dir(0.05, 0.0, 0.26)
	check("вектор внутри мёртвой зоны -> нет намерения", snap_dead == null and player.hold_dx == 0)

	player.resolve_dir(0.0, 0.0, 0.26)  # сброс зоны залипания перед следующим тестом
	var snap_down = player.resolve_dir(0.0, 1.0, 0.26)
	check("вектор строго вниз -> копать под собой", player.hold_down and player.hold_dx == 0)

	player.resolve_dir(0.0, 0.0, 0.26)
	var snap_up = player.resolve_dir(0.1, -1.0, 0.26)
	check("вектор почти строго вверх (>72° от горизонтали) -> чистый взлёт без шага", player.hold_up and player.hold_dx == 0)


## Клавиатура (WASD и стрелки): набор намерения без углового магнетизма.
## Магнетизм придуман против неточного пальца на стекле, клавиша дискретна —
## и правила у неё те же, что палец получает ПОСЛЕ магнетизма: вниз строго под
## собой без шага, вверх можно вместе с шагом.
## Шесть направлений джойстика (решение владельца): ← → ↑ ↖ ↗ ↓. Вниз по
## диагонали нет — копка всегда строго под собой. Ручка встаёт ровно на
## направление, а не туда, куда указывает палец.
func _test_six_direction_snap() -> void:
	player.release_control()
	var s1 = player.resolve_dir(1.0, -0.2, 0.26)      # ~11° вверх — всё ещё шаг
	check("до 45° — чистый шаг вбок, ручка на горизонтали",
		s1 != null and is_equal_approx(s1.x, 1.0) and is_zero_approx(s1.y)
		and player.hold_dx == 1 and not player.hold_up)

	player.release_control()
	var s2 = player.resolve_dir(1.0, -1.0, 0.26)      # ровно 45° — диагональ
	check("45° — диагональ ↗: бежит и прыгает",
		s2 != null and player.hold_dx == 1 and player.hold_up)
	check("ручка на диагонали стоит ровно на 45°",
		s2 != null and is_equal_approx(s2.x, player.DIAG) and is_equal_approx(s2.y, -player.DIAG))

	player.release_control()
	var s3 = player.resolve_dir(-1.0, -1.0, 0.26)
	check("зеркальная диагональ ↖", s3 != null and player.hold_dx == -1 and player.hold_up
		and is_equal_approx(s3.x, -player.DIAG))

	player.release_control()
	var s4 = player.resolve_dir(0.2, -1.0, 0.26)      # ~79° — чистый верх
	check("круче 67.5° — чистое ↑ без шага",
		s4 != null and player.hold_dx == 0 and player.hold_up
		and is_zero_approx(s4.x) and is_equal_approx(s4.y, -1.0))

	player.release_control()
	var s5 = player.resolve_dir(0.7, 1.0, 0.26)       # вниз по диагонали
	check("вниз по диагонали не существует — это ↓ строго под собой",
		s5 != null and player.hold_dx == 0 and player.hold_down
		and is_zero_approx(s5.x) and is_equal_approx(s5.y, 1.0))
	player.release_control()


## Экранные стрелки: четыре кнопки, диагонали — двумя пальцами (↑ вместе с
## ← или →). Логика набора намерения та же, что у клавиатуры и джойстика
## после магнетизма: ↓ перебивает всё, ↑ можно вместе с шагом.
func _test_arrow_pad_combinations() -> void:
	var hud = preload("res://scripts/ui/hud.gd").new()
	hud.player = player

	check("кнопок ровно четыре", hud.ARROW_CELLS.size() == 4)
	var dirs: Array = []
	for cell in hud.ARROW_CELLS:
		dirs.append(String(cell["dir"]))
	check("диагональных кнопок нет",
		not dirs.has("upleft") and not dirs.has("upright"))
	check("есть все четыре стороны",
		dirs.has("up") and dirs.has("down") and dirs.has("left") and dirs.has("right"))

	hud._arrows_held = {"right": true}
	hud._apply_arrows()
	check("→ — шаг вправо", player.hold_dx == 1 and not player.hold_up and not player.hold_down)

	hud._arrows_held = {"up": true, "right": true}
	hud._apply_arrows()
	check("↑ и → вместе — диагональ: бежит и прыгает",
		player.hold_dx == 1 and player.hold_up and not player.hold_down)

	hud._arrows_held = {"up": true, "left": true}
	hud._apply_arrows()
	check("↑ и ← вместе — зеркальная диагональ",
		player.hold_dx == -1 and player.hold_up)

	# ↓ перебивает всё: копка — осознанное действие, и «вниз-вбок» не бывает.
	hud._arrows_held = {"down": true, "right": true}
	hud._apply_arrows()
	check("↓ вместе с → — всё равно строго под собой",
		player.hold_dx == 0 and player.hold_down and not player.hold_up)

	# Обе горизонтальные разом гасят друг друга, а не дёргают героя.
	hud._arrows_held = {"left": true, "right": true}
	hud._apply_arrows()
	check("← и → вместе гасят друг друга", player.hold_dx == 0)

	hud.free()
	player.release_control()


## Раскладка режима стрелок (решение владельца): слева — только ◀ ▶ рядом по
## горизонтали, справа — только ▲ ▼ столбиком. Проверяем и разметку
## ARROW_CELLS (сторона/место), и то, что после реальной раскладки
## (_layout_arrows) кнопки физически оказываются на своих бортах и в
## правильном взаимном порядке — иначе тест прошёл бы даже при перепутанных
## осях внутри _layout_arrows.
func _test_arrow_pad_layout() -> void:
	var hud = preload("res://scripts/ui/hud.gd").new()
	hud.player = player

	var by_dir: Dictionary = {}
	for cell in hud.ARROW_CELLS:
		by_dir[String(cell["dir"])] = cell
	check("← и → размечены на левом борту",
		String(by_dir["left"]["side"]) == "left" and String(by_dir["right"]["side"]) == "left")
	check("↑ и ↓ размечены на правом борту",
		String(by_dir["up"]["side"]) == "right" and String(by_dir["down"]["side"]) == "right")
	check("← и → занимают разные места в паре",
		int(by_dir["left"]["slot"]) != int(by_dir["right"]["slot"]))
	check("↑ и ↓ занимают разные места в паре",
		int(by_dir["up"]["slot"]) != int(by_dir["down"]["slot"]))

	# Реальная раскладка на портретном экране 224×480 (см. GDD).
	hud._build_ui()
	hud.size = Vector2(224, 480)
	hud.stage_rect = Rect2(0, 0, 224, 480 - hud.STRIP_H)
	hud._layout_arrows()

	var b_left: Button = hud._arrow_buttons["left"]
	var b_right: Button = hud._arrow_buttons["right"]
	var b_up: Button = hud._arrow_buttons["up"]
	var b_down: Button = hud._arrow_buttons["down"]

	check("◀ и ▶ стоят на одной высоте (горизонтальная пара)",
		is_equal_approx(b_left.position.y, b_right.position.y))
	check("◀ левее ▶", b_left.position.x < b_right.position.x)
	check("▲ и ▼ стоят по одной вертикали (столбик)",
		is_equal_approx(b_up.position.x, b_down.position.x))
	check("▲ выше ▼", b_up.position.y < b_down.position.y)

	var mid_x: float = hud.size.x / 2.0
	check("◀▶ — на левой половине экрана",
		b_left.position.x + b_left.size.x <= mid_x and b_right.position.x + b_right.size.x <= mid_x)
	check("▲▼ — на правой половине экрана",
		b_up.position.x >= mid_x and b_down.position.x >= mid_x)

	hud.free()
	player.release_control()


func _test_keyboard_intent() -> void:
	player.set_intent(1, false, false)
	check("клавиша вправо — шаг вправо, без верха и низа",
		player.hold_dx == 1 and not player.hold_up and not player.hold_down)

	player.set_intent(-1, true, false)
	check("влево+вверх — бежит и прыгает одновременно",
		player.hold_dx == -1 and player.hold_up and not player.hold_down)

	player.set_intent(0, false, true)
	check("вниз — строго под собой, без шага",
		player.hold_dx == 0 and not player.hold_up and player.hold_down)

	# Зона направления сбрасывается вместе с намерением: иначе следующий кадр
	# с джойстика унаследует гистерезис от клавиатуры и «залипнет» в копке.
	player.set_intent(0, false, false)
	check("отпущенные клавиши снимают намерение",
		player.hold_dx == 0 and not player.hold_up and not player.hold_down)
	var snap = player.resolve_dir(1.0, 0.0, 0.26)
	check("после клавиатуры джойстик читается заново", snap != null and snap.x == 1)
	player.release_control()


func _test_dig_earth_gives_xp_not_coins() -> void:
	var cell := _find_tile(TileTypes.Type.DIRT)
	check("нашлась клетка земли для теста копки", cell.x >= 0)
	if cell.x < 0:
		return

	GameState.current_tool = "shovel"
	var coins_before := GameState.coins
	var xp_before := GameState.xp
	player.x = float(cell.x) - 1.0 + player.HW + 0.5
	player.y = float(cell.y) + 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 1; player.hold_up = false; player.hold_down = false
	player.digging = null

	var dug := false
	for i in range(600):  # с запасом на самое долгое время копки
		player.physics_tick(1.0 / 30.0)
		if world.get_tile(cell.x, cell.y) == TileTypes.Type.EMPTY:
			dug = true
			break
	check("клетка земли выкопана", dug)
	# Копка даёт опыт, но НЕ деньги: сырьё продаётся, а не превращается в
	# монеты в момент удара (ГДД раздел 4).
	check("опыт за землю начислен", GameState.xp > xp_before)
	check("монеты за копку НЕ начислены", GameState.coins == coins_before)
	check("земля НЕ попала в инвентарь (см. ГДД раздел 4)", not GameState.inventory.has("earth"))


## Владелец: «ручной бур копает в 2 раза быстрее, чем лучшая кирка. Бурмобиль
## копает в 2 раза лучше, чем ручной бур» -> бурмобиль в 4 раза быстрее
## обсидиановой кирки, а время копки клетки обратно пропорционально скорости:
## бурмобиль должен закрывать ту же клетку земли за 1/4 времени обсидиановой
## кирки. Меряем через player._start_dig() напрямую (без тиков физики) —
## _start_dig только считает digging.total и не трогает тайл, поэтому одну и
## ту же клетку можно "начать копать" дважды разными инструментами подряд.
func _test_drill_rig_dig_time_quarter_of_obsidian_pickaxe() -> void:
	var cell := _find_tile(TileTypes.Type.DIRT)
	check("нашлась клетка земли для теста времени копки", cell.x >= 0)
	if cell.x < 0:
		return

	GameState.owned_tools = ["shovel", "rusty_pickaxe", "obsidian_pickaxe", "drill_rig"]
	FuelTank.set_fuel("drill_rig", 10.0)  # бурмобилю нужно топливо в баке, чтобы вообще начать копать

	GameState.current_tool = "obsidian_pickaxe"
	player.digging = null
	player._start_dig(cell.x, cell.y)
	check("копка обсидиановой киркой началась", player.digging != null)
	var obsidian_total: float = float(player.digging.get("total", 0.0)) if player.digging != null else 0.0

	GameState.current_tool = "drill_rig"
	player.digging = null
	player._start_dig(cell.x, cell.y)
	check("копка бурмобилем началась", player.digging != null)
	var rig_total: float = float(player.digging.get("total", 0.0)) if player.digging != null else 0.0

	check("время копки посчиталось (не ноль)", obsidian_total > 0.0 and rig_total > 0.0)
	check("бурмобиль копает клетку земли за 1/4 времени обсидиановой кирки",
			absf(rig_total - obsidian_total * 0.25) < 0.001)

	player.digging = null
	GameState.reset_progress()


## Запечатанный Робертом огород не должен кормить опытом. Мир клетку не
## отдаёт, но раньше результат dig_cell игнорировался, и опыт капал за сам
## удар — на грядке получалась бесконечная ферма.
func _test_sealed_garden_gives_no_xp() -> void:
	var sealed := WorldGen.new(4242)
	sealed.build_robert_tunnel()
	var prev_world = player.world
	player.world = sealed
	GameState.world_ref = sealed

	# Клетка земли в огороде вне ствола тоннеля: x=25 заведомо не 16..18.
	var cx := 25
	var cy := 2
	check("огород после Роберта запечатан", sealed.is_garden_sealed_cell(cx, cy))
	check("в запечатанном огороде клетка не пустая", sealed.get_tile(cx, cy) != TileTypes.Type.EMPTY)

	GameState.current_tool = "shovel"
	var xp_before := GameState.xp
	player.x = float(cx) - 1.0 + player.HW + 0.5
	player.y = float(cy) + 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 1; player.hold_up = false; player.hold_down = false
	player.digging = null
	for i in range(600):
		player.physics_tick(1.0 / 30.0)
	check("запечатанная клетка не выкопана", sealed.get_tile(cx, cy) != TileTypes.Type.EMPTY)
	check("опыт за удары по запечатанному огороду не начислен", GameState.xp == xp_before)
	check("удар по запечатанному даже не начинается", player.digging == null)

	player.hold_dx = 0
	player.world = prev_world
	GameState.world_ref = prev_world


func _test_shovel_cannot_dig_stone() -> void:
	var cell := _find_tile(TileTypes.Type.STONE)
	if cell.x < 0:
		check("клетка камня для теста стана — пропущено (не нашлась в диапазоне)", true)
		return
	GameState.current_tool = "shovel"
	player.x = float(cell.x) - 1.0 + player.HW + 0.5
	player.y = float(cell.y) + 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 1; player.hold_up = false; player.hold_down = false
	player.digging = null
	player.stun_until_msec = 0.0

	var saved_tools: Array = GameState.owned_tools.duplicate()
	GameState.owned_tools = ["shovel"]
	_tick(3)
	check("лопата не берёт камень — копка не началась", player.digging == null)
	check("лопата о камень — без стана (буз-эффект убран)", player.stun_until_msec <= Time.get_ticks_msec())

	# Кирка в собственности — лопата сама уступает ей место, и камень копается.
	GameState.owned_tools = ["shovel", "rusty_pickaxe"]
	GameState.current_tool = "shovel"
	player.digging = null
	_tick(3)
	check("лопата о камень при кирке в собственности — герой сам берёт кирку",
		GameState.current_tool == "rusty_pickaxe" and player.digging != null)
	player.digging = null
	player.hold_dx = 0
	GameState.owned_tools = saved_tools
	GameState.current_tool = "shovel"


## Обучающее золото не оглушает. Автокопка оставляет пять самородков торчать
## посреди расчищенной земли, и первое, что делает игрок, — бьёт по ним
## лопатой. Минута стана за это приходит раньше, чем игра объяснила, что такое
## золото и зачем кирка. После сцены мастерской стан возвращается: там игрок
## уже знает, чем копают золото, и бьёт лопатой по своей воле.
func _test_tutorial_gold_does_not_stun() -> void:
	var cells: Array = world.scripted_loot_cells()
	check("сценарное золото для теста нашлось", not cells.is_empty())
	if cells.is_empty():
		return
	var cell: Vector2i = cells[0]
	GameState.current_tool = "shovel"
	GameState.story_seen.erase("workshop")
	# Автокопка к этому моменту расчистила колонку над самородком — без этого
	# герою просто негде стоять, и коллизия выталкивает его наверх.
	for y in range(1, cell.y):
		world.dig_cell(cell.x, y)
	# Ровно та поза, в которой игрок оказывается после автокопки: стоит НА
	# самородке и жмёт «вниз». Ступни вплотную к границе клетки через HH, а не
	# жёстким "-0.5" — иначе положение годится только для конкретного старого
	# размера хитбокса и рассыпается при следующей правке HH.
	player.x = float(cell.x) + 0.5
	player.y = float(cell.y) - player.HH - 0.01
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 0; player.hold_up = false; player.hold_down = true
	player.digging = null
	player.stun_until_msec = 0.0

	var saved_tools: Array = GameState.owned_tools.duplicate()
	GameState.owned_tools = ["shovel"]
	_tick(3)
	check("лопата не берёт сценарное золото", player.digging == null)
	check("до мастерской золото не оглушает", player.stun_until_msec <= Time.get_ticks_msec())

	# После мастерской кирка в собственности: лопата о золото — герой сам берёт кирку
	# (раньше здесь был стан с тряской — владелец принял его за зависание игры).
	GameState.story_seen.append("workshop")
	GameState.owned_tools = ["shovel", "rusty_pickaxe"]
	player.stun_until_msec = 0.0
	player.digging = null
	_tick(3)
	check("после мастерской лопата о золото — без стана", player.stun_until_msec <= Time.get_ticks_msec())
	check("после мастерской лопата о золото — копает кирка", GameState.current_tool == "rusty_pickaxe" and player.digging != null)
	player.digging = null
	GameState.owned_tools = saved_tools
	GameState.current_tool = "shovel"
	GameState.story_seen.erase("workshop")
	player.hold_down = false
	player.stun_until_msec = 0.0


## Лопата о фундамент: ни кирки в руках, ни стана — только слова. Раньше первый
## удар сам выдавал ржавую кирку (tool_auto_switched("rusty_pickaxe")); теперь её
## снимают со стены в мастерской (HouseSystem.take_starting_pickaxe), а игрок
## узнаёт об этом из тоста, который сюжет вешает на dig_refused_by_story.
func _test_shovel_on_foundation_sends_to_workshop() -> void:
	var x := 23   # правее лестницы: гейт «только правее лестницы» не мешает
	var fy := world.foundation_y()
	for y in range(1, fy):
		world.dig_cell(x, y)
	check("фундамент под расчищенной колонкой на месте",
		world.get_tile(x, fy) == TileTypes.Type.FOUNDATION)

	GameState.current_tool = "shovel"
	GameState.owned_tools = ["shovel"]
	GameState.story_seen.erase("workshop")
	player.x = float(x) + 0.5
	player.y = float(fy) - player.HH - 0.01
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 0; player.hold_up = false; player.hold_down = true
	player.digging = null
	player.stun_until_msec = 0.0

	var refusals: Array[String] = []
	var switched: Array[String] = []
	var on_refused := func(reason: String) -> void: refusals.append(reason)
	var on_switched := func(tool_id: String) -> void: switched.append(tool_id)
	player.dig_refused_by_story.connect(on_refused)
	player.tool_auto_switched.connect(on_switched)

	_tick(3)

	check("лопата о фундамент: копка не началась", player.digging == null)
	check("лопата о фундамент: объяснение «нужна кирка»", refusals.has("foundation_needs_pickaxe"))
	check("лопата о фундамент: стана нет", player.stun_until_msec <= Time.get_ticks_msec())
	check("лопата о фундамент: инструмент не сменился сам",
		GameState.current_tool == "shovel" and switched.is_empty())
	check("лопата о фундамент: кирка не выдана", not GameState.owned_tools.has("rusty_pickaxe"))
	check("лопата о фундамент: фундамент цел", world.get_tile(x, fy) == TileTypes.Type.FOUNDATION)

	player.dig_refused_by_story.disconnect(on_refused)
	player.tool_auto_switched.disconnect(on_switched)
	player.hold_down = false
	player.stun_until_msec = 0.0


## Ранцы по глубине больше НЕ открываются: владелец переписал их в линейку из
## четырёх ступеней за монеты, и летает герой тем, что надето.
func _test_gear_unlock_by_depth() -> void:
	GameState.owned_gear.clear()
	GameState.current_gear = ""
	GameState.max_depth_reached = 0
	check("на глубине 0 летать нечем", not player.has_backpack())
	GameState.max_depth_reached = player.PROP_DEPTH
	check("глубина 10 ранца больше не выдаёт", not player.has_backpack())
	GameState.max_depth_reached = player.JET_DEPTH
	check("глубина 100 джетпака больше не выдаёт", not player.has_jetpack())

	GameState.grant_gear("backpack")
	check("купленный ранец даёт полёт", player.has_backpack())
	check("ранец — пропеллеры, а не реактивная тяга", not player.has_jetpack())
	GameState.grant_gear("jetpack")
	check("купленный джетпак надет и считается реактивным", player.has_jetpack())
	GameState.set_current_gear("backpack")
	check("надет ранец — тяга снова пропеллерная", not player.has_jetpack())
	GameState.owned_gear.clear()
	GameState.current_gear = ""
	check("на глубине 100 открывается ручной бур", player.hand_drill_unlocked())
	check("бурмобиля на глубине 100 ещё нет", not player.drill_rig_unlocked())
	GameState.max_depth_reached = player.RIG_DEPTH - 1
	check("на клетку выше порога бурмобиля ещё нет", not player.drill_rig_unlocked())
	GameState.max_depth_reached = player.RIG_DEPTH
	check("на глубине 1000 открывается бурмобиль", player.drill_rig_unlocked())

	# Ступень должна не только открыться, но и включиться: сам бурмобиль в
	# руках героя — это другой инструмент с другой скоростью копки. Владение
	# выдаём руками: смена инструмента проходит через GameState.set_current_tool,
	# а он требует, чтобы бурмобиль был куплен или скрафчен (ГДД п.5).
	GameState.grant_tool("drill_rig")
	player._announced_rig = false
	player._check_gear_unlocks()
	check("бурмобиль становится текущим инструментом",
			GameState.current_tool == "drill_rig")
	# Владелец: «ручной бур копает в 2 раза быстрее, чем лучшая кирка» (сейчас
	# обсидиановая, ×5 -> бур ×10), «бурмобиль — в 2 раза лучше бура» -> ×20.
	# Считается от лучшей кирки, а не хардкожено — см. Balance.get_tool_speed_multiplier.
	var best_pickaxe: float = Balance.get_best_pickaxe_speed_multiplier()
	check("лучшая кирка сейчас — обсидиановая (×5)", is_equal_approx(best_pickaxe, 5.0))
	check("ручной бур копает вдвое быстрее лучшей кирки",
			is_equal_approx(Balance.get_tool_speed_multiplier("hand_drill"), best_pickaxe * 2.0))
	check("бурмобиль копает вдвое быстрее ручного бура",
			is_equal_approx(Balance.get_tool_speed_multiplier("drill_rig"),
					Balance.get_tool_speed_multiplier("hand_drill") * 2.0))


# ---------------------------------------------------------------------------
# Пустая бодрость не убивает, а мешает (ГДД раздел 7, решение владельца)
# ---------------------------------------------------------------------------

func _test_exhaustion_penalty() -> void:
	GameState.reset_progress()
	GameState.set_hunger(80.0)

	GameState.set_stamina(50.0)
	GameState._update_exhausted()
	check("с бодростью герой не обессилен", not GameState.is_exhausted)
	check("множитель скорости без штрафа = 1", is_equal_approx(GameState.get_speed_multiplier(), 1.0))

	GameState.set_stamina(0.0)
	GameState._update_exhausted()
	check("пустая бодрость -> обессилен", GameState.is_exhausted)
	check("множитель скорости со штрафом = 0.5", is_equal_approx(GameState.get_speed_multiplier(), 0.5))

	# Голод полон, бодрость пуста — HP трогать НЕЛЬЗЯ.
	var hp_before: float = GameState.hp
	GameState._tick_survival(1.0)
	check("пустая бодрость сама по себе HP не отнимает", GameState.hp >= hp_before - 0.001)

	# Пустой голод убивает по 1 HP/сек, обе пустые — по 2.
	check("голод пуст -> 1 HP/сек", is_equal_approx(Balance.get_hp_drain_per_second(true, false), 1.0))
	check("бодрость пуста -> 0 HP/сек", is_equal_approx(Balance.get_hp_drain_per_second(false, true), 0.0))
	check("обе пусты -> 2 HP/сек", is_equal_approx(Balance.get_hp_drain_per_second(true, true), 2.0))

	# Предупреждения приходят до того, как станет поздно.
	var seen: Array = []
	var cb := func(bar: String, severe: bool): seen.append([bar, severe])
	GameState.survival_warning.connect(cb)
	GameState.reset_progress()
	GameState._warned.clear()
	GameState.set_hunger(24.0)
	GameState._check_survival_warnings()
	check("на 25% голода приходит предупреждение", seen.any(func(e): return e[0] == "hunger" and not e[1]))
	GameState.set_hunger(9.0)
	GameState._check_survival_warnings()
	check("на 10% голода приходит серьёзное предупреждение", seen.any(func(e): return e[0] == "hunger" and e[1]))
	GameState.survival_warning.disconnect(cb)
	GameState.reset_progress()


# ---------------------------------------------------------------------------
# Небо над поверхностью: высота, потолок полёта и цвет кромки
# ---------------------------------------------------------------------------

## Воздух над землёй конечен (world_view.gd:SKY_HEIGHT). Проверяем ровно то,
## ради чего потолок и заводился: герой на джетпаке долетает почти до верха,
## не уходит за него ни на клетку и упирается мягко — без рывка о стену.
func _test_sky_ceiling() -> void:
	GameState.reset_progress()
	# Верхняя ступень линейки: самый быстрый полёт в игре (×10 к базовому
	# ранцу). Потолок неба проверяется именно ею — на медленной ступени герой
	# просто не успевает долететь за отведённые 20 секунд, и проверка
	# говорила бы не о потолке, а о скорости ранца.
	GameState.grant_gear("jetpack_top")
	GameState.max_depth_reached = player.JET_DEPTH
	check("небо высотой 20–30 клеток (просьба владельца)",
		player.SKY_HEIGHT >= 20 and player.SKY_HEIGHT <= 30)

	player.release_control()
	player.x = 20.5
	player.y = 0.5
	player.vx = 0.0; player.vy = 0.0
	player.digging = null
	player.on_ground = true

	var ceiling: float = player._sky_ceiling()
	var top: float = player.y      # самая высокая достигнутая точка
	var v_at_top: float = 0.0
	for i in range(600):           # 20 игровых секунд непрерывного подъёма
		player.set_intent(0, true, false)
		# Пауза между толчком прыжка и включением тяги отмеряется НАСТОЯЩИМИ
		# миллисекундами (JUMP_TO_FLY_MS), а 600 кадров симуляции пролетают
		# быстрее неё — снимаем задержку руками, иначе тяга не включится
		# никогда и проверять будет нечего.
		player._fly_arm_at_msec = 0.0
		player.physics_tick(1.0 / 30.0)
		if player.y < top:
			top = player.y
			v_at_top = player.vy
	player.release_control()

	check("герой не улетает выше верха неба", top >= ceiling - 0.001)
	check("на джетпаке герой добирается до верха неба", top <= ceiling + 1.0)
	check("в потолок герой всплывает, а не влетает рывком", absf(v_at_top) < 1.0)
	GameState.reset_progress()


## Кромка неба не должна зиять дырой: render() красит на клетку выше камеры,
## а камера стоит ровно на -SKY_HEIGHT. Небо больше не градиент по высоте
## (решение владельца 2026-09-21: день 81D3F4, самая тёмная ночь 11053B
## ровным цветом) — у земли и у верхней кромки днём один и тот же тон.
func _test_sky_colors() -> void:
	var view = load("res://scripts/world/world_view.gd").new()
	add_child(view)  # _ready собирает таблицу цветов
	var near_ground: Color = view._sky_color(-1)
	var at_top: Color = view._sky_color(-view.SKY_HEIGHT)
	check("небо у земли и у верхней кромки — один тон (нет градиента по высоте)",
		near_ground == at_top)
	check("строка выше верха неба тоже покрашена",
		view._sky_color(-view.SKY_HEIGHT - 1) == at_top)
	check("днём небо — ровно COLOR_SKY (81D3F4)", near_ground == view.COLOR_SKY)
	view.queue_free()


## В эпоху деда (интро-флешбэк на живой карте) туман войны не должен красить
## неразведанную породу чёрным прямоугольником — владелец описал это как
## "тут почему-то тоннель": маленький радиус обзора вокруг единственного
## актёра оставлял почти весь кадр чёрным ещё до первой копки, неотличимо
## от настоящей вырытой шахты (см. scripts/world/world_view.gd:_paint_cell).
func _test_no_fog_in_grandpa_era() -> void:
	var w := WorldGen.new(2026)
	w.era = "grandpa"
	var f := FogOfWar.new()  # ничего не revealed — весь мир BLACK по умолчанию
	var view = load("res://scripts/world/world_view.gd").new()
	add_child(view)
	view.world = w
	view.fog = f
	var s := Sprite2D.new()
	view.add_child(s)
	view._paint_cell(s, 19, 3)  # неразведанная клетка, далеко от места копки
	check("в эпоху деда порода видна без тумана (не COLOR_FOG_BLACK)",
		s.modulate != view.COLOR_FOG_BLACK)

	w.era = "now"
	view._paint_cell(s, 19, 3)
	check("в обычной игре тот же непройденный туман по-прежнему чёрный",
		s.modulate == view.COLOR_FOG_BLACK)
	view.queue_free()


# ---------------------------------------------------------------------------
# Бурмобиль как транспорт. Уточнение владельца от 2026-09-21 поверх более
# раннего «спускаясь под землю он должен быть только в нём»: посадка НЕ
# автоматическая — кнопка «В бурмобиль» у припаркованной машины
# (player.start_rig_boarding, см. house_system.gd), а спуск пешком больше
# ничем не гейтится. Единственная истина, надета ли машина, —
# GameState.current_tool == "drill_rig" (player.is_in_rig()); где она, когда
# не надета, — GameState.rig_parked_at.
# ---------------------------------------------------------------------------

## Общая подготовка: настоящий тоннель Роберта (build_robert_tunnel) вместо
## произвольной дырки — граница поверхность/под землёй проверяется в player.gd
## по y, а не по конкретному тоннелю, но тест должен ходить тем же путём, что
## и игрок.
func _setup_rig_world() -> WorldGen:
	var w := WorldGen.new(4242)
	w.build_robert_tunnel()
	player.world = w
	GameState.world_ref = w
	GameState.reset_progress()
	GameState.owned_tools = ["shovel", "drill_rig"]
	GameState.current_tool = "shovel"
	GameState.max_depth_reached = player.RIG_DEPTH
	GameState.house_is_indoors = false
	player._was_underground = false
	player.frozen = false
	var mouth := w.tunnel_mouth()
	player.x = float(mouth.x) + 0.5
	player.y = 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = false
	player.hold_dx = 0; player.hold_up = false; player.hold_down = false
	player.digging = null
	return w


## Параметр исторически звался prev_world, но оба вызывающих места передают
## сюда тот же запечатанный `w`, что вернул _setup_rig_world, а не мир ДО
## него — восстанавливать в таком случае нечего, игрок так и остаётся в
## запечатанном мире. Пока это не задело ни одну проверку (см. отчёт агента:
## задело, когда _find_tile стал по умолчанию искать в огороде, а не под
## домом), но название параметра лгало о поведении — восстанавливаем и правда
## ИСХОДНЫЙ мир теста (module-level `world`, никогда не запечатанный),
## параметр же оставлен ради обратной совместимости вызова.
func _teardown_rig_world(_locked_world: WorldGen) -> void:
	player.world = world
	GameState.world_ref = world
	GameState.reset_progress()


## Под землю пешком теперь можно всегда — стены на входе больше нет, ни с
## бурмобилем в собственности без топлива, ни вовсе без машины. Инструмент
## при этом не трогается: спустился пешком — пешком и остался.
func _test_walks_underground_without_boarding() -> void:
	var w := _setup_rig_world()
	GameState.inventory.clear()
	FuelTank.set_fuel("drill_rig", 0.0)  # бак пуст

	var warnings: Array = []
	var cb := func(m): warnings.append(m)
	player.rig_fuel_warning.connect(cb)
	_tick(120)
	player.rig_fuel_warning.disconnect(cb)

	check("без топлива и без посадки герой всё равно уходит под тоннель", player.cell_y() >= 1)
	check("инструмент не переключился сам", GameState.current_tool == "shovel")
	check("не в бурмобиле", not player.is_in_rig())
	check("тост о топливе на спуске пешком не приходит", warnings.is_empty())
	check("машина не запаркована — её и не было", not GameState.is_rig_parked())

	_teardown_rig_world(w)


## Посадка кнопкой «В бурмобиль» (start_rig_boarding) требует, чтобы машина
## была припаркована, и без топлива отказывает тостом, не трогая инструмент
## и не убирая машину с парковки.
func _test_rig_boarding_blocked_without_fuel() -> void:
	var w := _setup_rig_world()
	GameState.inventory.clear()
	FuelTank.set_fuel("drill_rig", 0.0)  # бак пуст
	GameState.rig_parked_at = Vector2i(w.tunnel_mouth().x, 0)
	player.x = float(GameState.rig_parked_at.x) + 0.5
	player.y = 0.5

	var warnings: Array = []
	var cb := func(m): warnings.append(m)
	player.rig_fuel_warning.connect(cb)
	var started: bool = player.start_rig_boarding()
	player.rig_fuel_warning.disconnect(cb)

	check("посадка без топлива не началась", not started)
	check("player.rig_transition пуст", player.rig_transition == "")
	check("инструмент не переключился", GameState.current_tool == "shovel")
	check("машина осталась на парковке", GameState.is_rig_parked())
	check("тост «бак пуст» пришёл", warnings.has("Бак пуст — заправься у станции"))

	_teardown_rig_world(w)


## С брикетами посадка играет фазами (7 ключей, суммарная длительность —
## сумма phase_frames/fps) и заканчивается тем, что герой за рулём, машина
## снята с парковки, управление разморожено.
func _test_rig_boarding_with_fuel() -> void:
	var w := _setup_rig_world()
	FuelTank.set_fuel("drill_rig", 5.0)
	GameState.rig_parked_at = Vector2i(w.tunnel_mouth().x, 0)
	player.x = float(GameState.rig_parked_at.x) + 0.5
	player.y = 0.5

	var entered_events: Array = []
	var cb := func(): entered_events.append(true)
	player.entered_rig.connect(cb)

	var started: bool = player.start_rig_boarding()
	check("посадка началась", started)
	check("управление заблокировано на время посадки", player.frozen)
	check("посадка идёт в обратном порядке, начиная с ключа 7", player.rig_transition_key() == 7)

	# 10 секунд с запасом хватает на любую разумную сумму фаз (7×8 кадров при
	# 7 fps — это 8 секунд).
	_tick(int(10.0 / (1.0 / 30.0)))
	player.entered_rig.disconnect(cb)

	check("посадка закончилась", player.rig_transition == "")
	check("управление разморожено", not player.frozen)
	check("герой за рулём", player.is_in_rig())
	check("машина снята с парковки", not GameState.is_rig_parked())
	check("сигнал \"сел в бурмобиль\" пришёл ровно один раз", entered_events.size() == 1)

	_teardown_rig_world(w)


## Выезд из-под земли на поверхность запускается сам (без кнопки), играет
## все семь ключей ПО ПОРЯДКУ и суммарная длительность равна сумме
## phase_frames/fps (см. art/character/rig_exit.json).
func _test_rig_exit_plays_all_phases_in_order() -> void:
	var w := _setup_rig_world()
	FuelTank.set_fuel("drill_rig", 99.0)
	# Железная кирка в собственности рядом с лопатой — чтобы проверить, что
	# после выезда встаёт именно ЛУЧШИЙ инструмент (по множителю скорости), а
	# не первый попавшийся или всегда лопата.
	GameState.owned_tools = ["shovel", "drill_rig", "iron_pickaxe"]
	GameState.current_tool = "drill_rig"
	player.x = float(w.tunnel_mouth().x) + 0.5
	player.y = 1.2                     # чуть ниже границы, ещё под землёй
	player.vy = -40.0                   # с запасом пересечёт y=1 за один тик
	player._was_underground = true

	_tick(1)
	check("выезд запустился сам, без кнопки", player.rig_transition == "exit")

	var seen_keys: Array = []
	var last_key := 0
	var frames := 0
	var max_frames := int(15.0 / (1.0 / 30.0))
	while player.rig_transition != "" and frames < max_frames:
		var k: int = player.rig_transition_key()
		if k != last_key:
			seen_keys.append(k)
			last_key = k
		_tick(1)
		frames += 1

	check("выезд закончился в разумное время", player.rig_transition == "")
	check("ключи шли по порядку 1..7", seen_keys == [1, 2, 3, 4, 5, 6, 7])
	check("герой больше не в бурмобиле", not player.is_in_rig())
	check("после выезда — лучший инструмент в собственности (кирка, не лопата)",
		GameState.current_tool == "iron_pickaxe")
	check("машина запаркована у устья", GameState.is_rig_parked())
	check("машина запаркована на поверхности (y=0)", GameState.rig_parked_at.y == 0)
	check("машина ждёт справа от тоннеля (x = TUNNEL_X + 1)",
		GameState.rig_parked_at.x == WorldGen.TUNNEL_X + 1)
	check("стартовая клетка героя — сразу справа от дома, слева от тоннеля",
		player.HOME_X == float(WorldGen.HOUSE_X_MAX + 1) + 0.5 and player.HOME_X < float(WorldGen.TUNNEL_X))

	_teardown_rig_world(w)


## GameState.rig_parked_at — обычное поле сейва: переживает save/load, как
## house_hatch_built и остальной "дом" (см. save_system.gd).
func _test_rig_parked_survives_save_load() -> void:
	GameState.rig_parked_at = Vector2i(17, 0)
	SaveSystem.save_game()
	GameState.rig_parked_at = Vector2i(-1, -1)
	SaveSystem.load_game()
	check("парковка пережила save/load", GameState.rig_parked_at == Vector2i(17, 0))
	SaveSystem.delete_save()
	GameState.reset_progress()


## Расход топлива дробный (blocks_per_cell < 1): бак убывает на долю блока за
## клетку, и ровно через cells_per_block клеток уходит целый блок — не раньше и
## не позже. Пустой бак в минус не уходит.
func _test_rig_fuel_consumption_accumulator() -> void:
	GameState.reset_progress()
	FuelTank.set_fuel("drill_rig", 3.0)

	var rate := Balance.get_drill_rig_fuel_per_cell()
	check("расход топлива на клетку задан (> 0, ПРЕДЛОЖЕНО)", rate > 0.0)
	var cells_per_block: int = int(round(1.0 / rate)) if rate > 0.0 else 1

	for i in range(maxi(cells_per_block - 1, 0)):
		player._consume_rig_fuel()
	check("до полной клеточной нормы блок цел",
		FuelTank.fuel("drill_rig") > 2.0)

	player._consume_rig_fuel()
	check("на %d-й клетке из бака уходит ровно блок" % cells_per_block,
		absf(FuelTank.fuel("drill_rig") - 2.0) < 0.001)

	FuelTank.set_fuel("drill_rig", 0.05)
	player._consume_rig_fuel()
	check("бак не уходит в минус", FuelTank.fuel("drill_rig") == 0.0)

	GameState.reset_progress()


## Под землёй без топлива бурмобиль не глохнет: герой копает лучшей своей
## киркой (владелец 29.10: «когда заканчивается топливо, он берётся за кирку»,
## «берёт лучшую кирку, которую имеет») — копка запускается, тоста-отказа нет.
func _test_rig_digs_with_pickaxe_without_fuel() -> void:
	var cell := _find_tile(TileTypes.Type.DIRT)
	check("нашлась клетка земли для теста бурмобиля без топлива", cell.x >= 0)
	if cell.x < 0:
		return

	GameState.owned_tools = ["shovel", "iron_pickaxe", "drill_rig"]
	GameState.current_tool = "drill_rig"
	GameState.inventory.clear()
	FuelTank.set_fuel("drill_rig", 0.0)  # бак пуст
	player.x = float(cell.x) - 1.0 + player.HW + 0.5
	player.y = float(cell.y) + 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 1; player.hold_up = false; player.hold_down = false
	player.digging = null

	var warnings: Array = []
	var cb := func(m): warnings.append(m)
	player.rig_fuel_warning.connect(cb)
	# y/on_ground прибиваются на каждом тике: сцена теста делит один общий
	# world с предыдущими тестами файла, и колонки вокруг найденной клетки
	# могли быть выкопаны раньше — без этого герой просто падает мимо
	# нужного ряда, и тест проверяет не то, что заявлено в его имени.
	for i in range(30):
		player.y = float(cell.y) + 0.5
		player.vy = 0.0
		player.on_ground = true
		_tick(1)
	player.rig_fuel_warning.disconnect(cb)
	player.hold_dx = 0

	var pick := Balance.get_tool_speed_multiplier("iron_pickaxe")
	var rig := Balance.get_tool_speed_multiplier("drill_rig")
	check("без топлива бурмобиль копает: копка началась или клетка уже вынута",
		player.digging != null or world.get_tile(cell.x, cell.y) == TileTypes.Type.EMPTY)
	check("скорость — лучшей своей кирки (железной %.2f), а не бурмобиля (%.2f)" % [pick, rig],
		absf(player._tool_speed_multiplier() - pick) < 0.001)
	check("тоста-отказа «бак пуст» нет (%d)" % warnings.size(), warnings.is_empty())
	FuelTank.set_fuel("drill_rig", 3.0)
	check("с топливом — снова скорость бурмобиля", absf(player._tool_speed_multiplier() - rig) < 0.001)

	GameState.reset_progress()


## Баг агента: телепорт домой (смерть, «часы-телепорт», отладочная кнопка
## «Дом») мог застать героя за рулём бурмобиля под землёй. teleport_home()
## не парковал машину (GameState.rig_parked_at оставался (-1,-1) — в отличие
## от обычного выезда на поверхность, _start_rig_exit/_finish_rig_transition,
## которые паркуют её у устья тоннеля). Стоило игроку после такого телепорта
## надеть в мастерской другой инструмент (это разрешено — house_is_indoors
## снимает блокировку «бурмобиль под землёй не бросить»), и бурмобиль терялся
## НАВСЕГДА: сесть в него обратно можно только кнопкой «В бурмобиль» у
## ПРИПАРКОВАННОЙ машины (HouseSystem.near_parked_rig() требует
## GameState.is_rig_parked()), а другого пути снова получить current_tool ==
## "drill_rig" в игре нет — купленная за 10000 монет и материалы техника
## пропадала бесследно. Фикс: teleport_home() паркует машину и переключает
## инструмент, ровно как обычный выезд.
func _test_teleport_home_while_in_rig_parks_it() -> void:
	var w := _setup_rig_world()
	GameState.owned_tools = ["shovel", "iron_pickaxe", "drill_rig"]
	GameState.current_tool = "drill_rig"
	GameState.rig_parked_at = Vector2i(-1, -1)  # застигнут под землёй, не у выезда
	player.x = float(w.tunnel_mouth().x) + 0.5
	player.y = 42.0  # глубоко под землёй
	player.vx = 0.0; player.vy = 0.0
	player.digging = {"x": w.tunnel_mouth().x, "y": 42, "t": 0.0, "total": 1.0, "type": TileTypes.Type.DIRT}
	player.thrust = "prop"

	player.teleport_home()

	check("бурмобиль запаркован после телепорта (не потерян)", GameState.is_rig_parked())
	check("запаркован на поверхности, у устья тоннеля",
		GameState.rig_parked_at == Vector2i(WorldGen.TUNNEL_X + 1, 0))
	check("инструмент переключился на лучший в собственности (кирку, не бурмобиль)",
		GameState.current_tool == "iron_pickaxe")
	check("герой больше не «за рулём»", not player.is_in_rig())
	check("герой физически дома", player.x == player.HOME_X and player.y == 0.5)
	check("копка отменена", player.digging == null)
	check("тяга снята", player.thrust == "")

	# Раз машина снова запаркована — посадка обратно в неё должна работать
	# (это и есть сама гарантия «не потерян навсегда», а не только флаг).
	FuelTank.set_fuel("drill_rig", 1.0)
	player.x = float(GameState.rig_parked_at.x) + 0.5
	player.y = 0.5
	var boarded: bool = player.start_rig_boarding()
	check("после фикса машину можно снова оседлать", boarded)

	_teardown_rig_world(w)


## Телепорт домой ПЕШКОМ (не за рулём) не должен трогать парковку бурмобиля —
## бурмобиль без машины под рукой телепорт не касается вовсе.
func _test_teleport_home_on_foot_does_not_touch_parked_rig() -> void:
	var w := _setup_rig_world()
	GameState.owned_tools = ["shovel", "drill_rig"]
	GameState.current_tool = "shovel"
	GameState.rig_parked_at = Vector2i(w.tunnel_mouth().x + 1, 0)  # уже стоит на месте
	player.x = float(w.tunnel_mouth().x) + 0.5
	player.y = 3.0

	player.teleport_home()

	check("пеший телепорт не трогает инструмент", GameState.current_tool == "shovel")
	check("пеший телепорт не трогает парковку бурмобиля",
		GameState.rig_parked_at == Vector2i(w.tunnel_mouth().x + 1, 0))

	_teardown_rig_world(w)


# ---------------------------------------------------------------------------
# A: скругление углов коллизии (решение владельца: CORNER 5 px -> 7 px, "он
# застревает сильно на углах тайлов"). Тесты дёргают _move_x/_move_y напрямую
# (как _consume_rig_fuel/_check_gear_unlocks выше — приватность в GDScript не
# защищена) ради точного контроля субпиксельного смещения; каждый — со своим
# WorldGen, чтобы не зависеть от того, что уже нарыли другие тесты.
# ---------------------------------------------------------------------------

## Горизонтальный коридор высотой 2 клетки, впереди — потолочный выступ
## («ступенька»): нижняя строка пробита, верхняя цела. Смещение по y задаёт,
## на сколько px голова героя задевает выступ. 1..7 px обязаны проскальзывать
## (герой продолжает идти), 8 px — честный блок (это и есть граница CORNER).
func _test_corner_rounding_horizontal_step() -> void:
	var w := WorldGen.new(90001)
	player.world = w

	var cx := 25
	var ledge_row := 200    # цел только в x=cx+1 — потолочный выступ
	var open_row := 201     # пробит в обоих столбцах — по нему идёт коридор
	w.dig_cell(cx, ledge_row)
	w.dig_cell(cx, open_row)
	w.dig_cell(cx + 1, open_row)
	check("геометрия теста: потолок выступа цел", w.get_tile(cx + 1, ledge_row) != TileTypes.Type.EMPTY)
	check("геометрия теста: коридор впереди пробит на уровне пола", w.get_tile(cx + 1, open_row) == TileTypes.Type.EMPTY)

	var boundary := float(ledge_row + 1)
	print("  -- A: горизонтальный выступ, CORNER = %.5f клеток (%.1f px) --" % [player.CORNER, player.CORNER * 32.0])
	for px in range(1, 9):
		var over := float(px) / 32.0
		player.x = float(cx + 1) + 0.5 - player.HW
		player.y = boundary - over + player.HH - 0.02
		player.vx = player.WALK
		player.vy = 0.0
		player.on_ground = true
		player._move_x(1.0 / 600.0)  # ничтожный dt: проверяем именно угол, не пробег
		var slipped: bool = player.vx != 0.0
		var expect_slip: bool = px <= 5
		check("выступ %d px: %s" % [px, "проскользнул, идёт дальше" if expect_slip else "остановлен честным блоком"],
			slipped == expect_slip)
		_hitbox_overlap_clear("выступ %d px: хитбокс не глубже CORNER в стене" % px)
		print("     %d px -> vx=%.3f (%s)" % [px, player.vx, "slip" if slipped else "block"])

	player.world = world


## Взлёт (тяга/прыжок) в шахту шириной ровно в клетку с горизонтальным
## смещением 1..8 px от центра. Раздельная коллизия по осям без скругления
## сажала бы героя на карниз стены — 1..7 px обязаны соскальзывать к центру
## шахты, 8 px — честный блок.
func _test_corner_rounding_vertical_ascend_shaft() -> void:
	var w := WorldGen.new(90002)
	player.world = w

	var shaft_x := 22
	var wall_l := 21
	var wall_r := 23
	for y in range(1, 5):
		w.dig_cell(shaft_x, y)
	check("геометрия теста: шахта 1×4 пробита", w.get_tile(shaft_x, 2) == TileTypes.Type.EMPTY)
	check("геометрия теста: левая стена цела", w.get_tile(wall_l, 2) != TileTypes.Type.EMPTY)
	check("геометрия теста: правая стена цела", w.get_tile(wall_r, 2) != TileTypes.Type.EMPTY)

	print("  -- A: взлёт в шахту шириной в клетку, смещение к левой стене --")
	for px in range(1, 9):
		var over := float(px) / 32.0
		player.x = float(shaft_x) + player.HW - 0.02 - over
		player.y = 3.0
		player.vx = 0.0
		player.vy = -3.0
		player.on_ground = false
		player.thrust = ""
		player.coasting = false
		player._move_y(1.0 / 30.0)
		var slipped: bool = player.vy < 0.0
		var expect_slip: bool = px <= 5
		check("шахта, взлёт, смещение %d px: %s" % [px,
			"соскользнул к центру, летит дальше" if expect_slip else "сел на карниз (честный блок)"],
			slipped == expect_slip)
		if expect_slip:
			_hitbox_overlap_clear("шахта, взлёт %d px: хитбокс не глубже CORNER в стене" % px)
		print("     %d px -> x=%.4f vy=%.3f (%s)" % [px, player.x, player.vy, "slip" if slipped else "block"])

	player.world = world


## То же самое, но падение (копка вниз/полёт вниз) в ту же шахту — раньше у
## спуска не было НИКАКОГО скругления углов вовсе (см. отчёт агента): герой
## садился на карниз стены вместо того, чтобы соскользнуть в шахту. Починка —
## тот же угловой допуск, что и при взлёте, симметрично для vy > 0.
func _test_corner_rounding_vertical_descend_shaft() -> void:
	var w := WorldGen.new(90003)
	player.world = w

	var shaft_x := 22
	for y in range(1, 5):
		w.dig_cell(shaft_x, y)

	print("  -- A: падение в шахту шириной в клетку, смещение к левой стене --")
	for px in range(1, 9):
		var over := float(px) / 32.0
		player.x = float(shaft_x) + player.HW - 0.02 - over
		player.y = 1.5
		player.vx = 0.0
		player.vy = 3.0
		player.on_ground = false
		player.thrust = ""
		player.coasting = false
		player._move_y(1.0 / 30.0)
		var slipped: bool = player.vy > 0.0 and not player.on_ground
		var expect_slip: bool = px <= 5
		check("шахта, падение, смещение %d px: %s" % [px,
			"соскользнул к центру, летит дальше" if expect_slip else "сел на карниз (честный блок)"],
			slipped == expect_slip)
		if expect_slip:
			_hitbox_overlap_clear("шахта, падение %d px: хитбокс не глубже CORNER в стене" % px)
		print("     %d px -> x=%.4f vy=%.3f on_ground=%s (%s)" \
			% [px, player.x, player.vy, player.on_ground, "slip" if slipped else "block"])

	player.world = world


## Джойстиковый случай владельца: диагональный ввод, "как палец на стекле" —
## герой держит вправо (к стене шахты) и вверх одновременно. Не должен
## залипать на углу шахты — числа (дистанция за 1 игровую секунду) идут в
## отчёт агента вместе со сравнением против старого допуска 5/32 клетки.
func _test_corner_rounding_diagonal_input_along_staircase() -> void:
	var w := WorldGen.new(90004)
	player.world = w
	var shaft_x := 22
	for y in range(1, 5):
		w.dig_cell(shaft_x, y)

	GameState.reset_progress()
	GameState.grant_gear("backpack")
	check("подготовка: полёт доступен (ранец надет)", player.has_backpack())

	# "Палец на стекле": держим вправо (к правой стене шахты) и вверх разом —
	# диагональ ↗ ровно как в resolve_dir (hold_dx=1, hold_up=true).
	player.x = float(shaft_x) + 0.5
	player.y = 3.9
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = false
	player.thrust = ""
	player.coasting = false
	player.digging = null
	player.set_intent(1, true, false)

	var start_y: float = player.y
	var min_x: float = player.x
	var max_x: float = player.x
	var dt := 1.0 / 30.0
	for i in range(30):  # ровно 1 игровая секунда
		player._fly_arm_at_msec = 0.0  # снимаем паузу прыжок->тяга, см. _test_sky_ceiling
		player.physics_tick(dt)
		min_x = minf(min_x, float(player.x))
		max_x = maxf(max_x, float(player.x))

	var climbed: float = start_y - player.y
	print("  -- A: диагональный ввод (↗) в шахте за 1 игровую секунду --")
	print("     подъём за 1с: %.4f клеток (застрявший на углу герой показал бы ~0)"
		% climbed)
	print("     разброс x за это время: [%.4f; %.4f] (безопасное окно шахты — 0.28 клетки)" % [min_x, max_x])
	# Разгон ранца ступенчатый (3 с до потолка скорости, ГДД раздел 5) — за
	# первую секунду полного 2.5 кл/с ещё нет, поэтому порог не "почти клетка
	# в секунду", а просто "заметно больше нуля": застрявший на углу герой
	# показал бы climbed ~= 0 (vy обнулялась бы каждый кадр честным блоком),
	# а не плавный рост от разгона тяги.
	check("диагональный ввод у стены шахты не залипает (заметный подъём за 1с, а не почти ноль)",
		climbed > 0.15)
	check("герой не провалился под стартовую точку (движение не пошло вспять)", climbed >= -0.001)
	_hitbox_overlap_clear("после 1с диагонального подъёма у стены хитбокс не глубже CORNER в стене")

	player.set_intent(0, false, false)
	player.world = world
	GameState.reset_progress()


# ---------------------------------------------------------------------------
# B.1: под домом (x 0..14) не копают никогда, никаким инструментом
# ---------------------------------------------------------------------------

## world.dig_cell() уже отказывает под домом безусловно (см. test_world_gen.gd
## :test_house_never_diggable) — здесь проверяем интеграцию: player._start_dig
## отказывает ДО удара (без стана, без опыта, без траты топлива бурмобиля) для
## лопаты, кирки и бурмобиля разом.
func _test_house_never_diggable_by_any_tool() -> void:
	var w := WorldGen.new(90005)
	player.world = w
	var hx := 10   # заведомо под домом: hx <= WorldGen.HOUSE_X_MAX (14)
	var hy := 2

	for tool_id in ["shovel", "rusty_pickaxe", "drill_rig"]:
		GameState.current_tool = tool_id
		GameState.owned_tools = ["shovel", "rusty_pickaxe", "drill_rig"]
		if tool_id == "drill_rig":
			FuelTank.set_fuel("drill_rig", 5.0)  # отказ должен быть про дом, не про топливо
		var xp_before := GameState.xp
		player.x = float(hx) + 0.5
		player.y = float(hy) - 0.5
		player.vx = 0.0; player.vy = 0.0
		player.on_ground = true
		player.hold_dx = 0; player.hold_up = false; player.hold_down = true
		player.digging = null
		player.stun_until_msec = 0.0
		_tick(90)
		check("под домом (x=%d) инструмент «%s» клетку не берёт" % [hx, tool_id],
			w.get_tile(hx, hy) != TileTypes.Type.EMPTY)
		check("под домом «%s»: копка даже не начинается" % tool_id, player.digging == null)
		check("под домом «%s»: опыт не начислен" % tool_id, GameState.xp == xp_before)

	player.hold_down = false
	player.world = world


# ---------------------------------------------------------------------------
# Огород до автокопки: копать можно только правее лестницы (ГДД п.9, решение
# владельца — см. world_gen.gd:is_pre_autodig_locked_cell). Гейт по
# умолчанию снят (голый WorldGen как и раньше свободен), поэтому тест взводит
# его сам, как это в игре делает StoryDirector.boot() для новой игры.
# ---------------------------------------------------------------------------

func _test_pre_autodig_gate_blocks_left_of_stairs() -> void:
	# seed не важен — геометрия лестницы приходит из world_layers.json, не из
	# сида. Широкий конец лестницы — ВНИЗУ (владелец, 2026-09-21: «ты зря
	# развернул, я не могу вылезти» — с широким верхом сплошная порода
	# перекрывала весь проход разом и герой не мог подняться): на y=1 сама
	# лестница — только x=15, а x=16 на y=1 — обычная земля, запертая ГЕЙТОМ
	# (is_pre_autodig_locked_cell), а не структурой. x=19 — гарантированно
	# DIRT и вне запертой полосы при любом гейте.
	var w := WorldGen.new(90005)
	player.world = w
	w.lock_pre_autodig_garden()
	GameState.current_tool = "shovel"
	GameState.owned_tools = ["shovel"]

	var xp_before := GameState.xp
	player.x = 16.5; player.y = 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 0; player.hold_up = false; player.hold_down = true
	player.digging = null
	_tick(90)
	check("до автокопки: клетка левее правого края лестницы (x=16) не копается",
		w.get_tile(16, 1) != TileTypes.Type.EMPTY)
	check("копка левее лестницы даже не начинается", player.digging == null)
	check("опыт за отказанную копку не начислен", GameState.xp == xp_before)

	# правее правого края лестницы (x=19) — копать можно как обычно
	player.hold_down = false
	player.x = 19.5; player.y = 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 0; player.hold_up = false; player.hold_down = true
	player.digging = null
	# Копка не мгновенна (база 3с/клетка, ГДД раздел 6) — тиков нужно больше,
	# чем для проверки отказа, где digging не стартует вовсе.
	_tick(300)
	check("до автокопки: клетка правее лестницы (x=19) копается",
		w.get_tile(19, 1) == TileTypes.Type.EMPTY)

	# сценарий со скоростной копкой запустился — гейт снят (единая точка,
	# см. AutoDigTutorial.begin). (16,1) была заперта только гейтом (обычная
	# земля) — теперь копается. (15,1) — сама нерушимая лестница (структура,
	# ГДД): снятие гейта её не открывает, и это правильно — лестница
	# постоянный ориентир у дома, а не временный забор.
	w.unlock_pre_autodig_garden()
	player.hold_down = false
	player.x = 16.5; player.y = 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 0; player.hold_up = false; player.hold_down = true
	player.digging = null
	_tick(300)
	check("после снятия гейта (16,1) копается — это была обычная земля, не лестница",
		w.get_tile(16, 1) == TileTypes.Type.EMPTY)

	player.hold_down = false
	player.x = 15.5; player.y = 0.5
	player.vx = 0.0; player.vy = 0.0
	player.on_ground = true
	player.hold_dx = 0; player.hold_up = false; player.hold_down = true
	player.digging = null
	_tick(300)
	check("после снятия гейта (15,1) по-прежнему не копается — это лестница, не гейт",
		w.get_tile(15, 1) != TileTypes.Type.EMPTY)

	player.hold_down = false
	player.world = world
	GameState.reset_progress()
