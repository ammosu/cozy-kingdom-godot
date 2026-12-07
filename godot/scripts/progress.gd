extends Node
## 巡夜點燈的局間進度：出城／回城判定、這趟燐火結算、升級（工作台、麵包店）、存讀檔。
## 由 main.gd 建立並呼叫 setup；所有開關預設關閉（persist、weather_enabled、manage_mouse），舊模式不受影響。
## 介面合約見「巡夜點燈：介面合約 v1」第 5 節。

signal trip_started()
signal trip_ended(banked: int, lost: int, failed: bool)
signal bank_changed(n: int)
signal upgraded(id: String, level: int)
signal menu_changed(station: String)     # "" 代表關閉

var save_path := "user://save.json"
var persist := false          # setup 時讀檔、trip_ended／buy／lamp_lit 後自動存檔
var weather_enabled := false  # 出城／回城切換天氣預設
var manage_mouse := false     # 一般遊玩為真；選單只用鍵盤，開關選單都不改滑鼠模式（保留給之後用）
var require_menu := true      # buy() 是否要求對應的選單開著；測試可以設 false 直接買
var bank := 0
var levels := {"sword": 0, "plunge": 0, "light": 0}
var trips := 0
var state := "town"           # "town" | "trip"
var out_preset := 2           # 出城的天氣（濃霧，有貼地低霧，可被點燈清開）
var town_preset := 0          # 出城那一刻記下的 fog.idx
var menu := ""                # "" | "workbench" | "bakery"
var stations: Array = []      # [{"id": "workbench"|"bakery", "pos": Vector3, "r": float, "items": Array[String]}]
var last_trip := {}           # {"banked": int, "lost": int, "failed": bool}

const SAVE_VERSION := 1
const TOWN_R_IN := 54.0       # 玩家 XZ 半徑小於這個值算回城（城牆 58）
const TOWN_R_OUT := 63.0      # 大於這個值算出城（城門樓到 z≈61.3）；兩者之間不切換
const TOWN_START := Vector3(0, 0, 50)
const MENU_LEAVE := 1.5       # 離開升級點 r + 這個距離就自動關選單
const PROMPT_H := 1.4         # 互動提示的世界座標高度（HUD 會再加 0.6）
const UPGRADES := {
	"sword":  {"station": "workbench", "costs": [6, 12, 20],     "values": [1.0, 1.3, 1.6, 2.0]},         # → a.sword_damage_mult
	"plunge": {"station": "workbench", "costs": [6, 12, 20],     "values": [1.0, 1.2, 1.4, 1.6]},         # → a.plunge_r_mult
	"light":  {"station": "bakery",    "costs": [5, 10, 16, 24], "values": [100.0, 125.0, 150.0, 175.0, 200.0]},   # → a.set_light_max
}
const STATION_ITEMS := {"workbench": ["sword", "plunge"], "bakery": ["light"]}

var a: Node3D                 # Actors
var lamps: Node3D             # Lamps（可能沒呼叫過 setup，lamps_total = 0）
var fog: Node3D
var props: Node3D
var layout: Dictionary
var _light_lvl_applied := -1  # 上次套用的光量等級；改變時才補滿光量


func setup(actors: Node3D, lamps_node: Node3D, fog_node: Node3D, props_node: Node3D, l: Dictionary) -> void:
	a = actors
	lamps = lamps_node
	fog = fog_node
	props = props_node
	layout = l
	# 1. 補 InputMap（整合者會加到 project.godot，這裡只是自保）
	if not InputMap.has_action("interact"):
		InputMap.add_action("interact")
		var ev := InputEventKey.new()
		ev.physical_keycode = KEY_E
		InputMap.action_add_event("interact", ev)
	# 2. 升級點
	_find_stations()
	# 3–5. 讀檔 → 套升級 → 點亮存檔裡的燈（load_save 內部依序做完）
	var loaded := false
	if persist:
		loaded = load_save()
	if not loaded:
		apply_upgrades()
	# 6. 依玩家位置決定狀態；開場就在城外時直接算「巡夜中」，不切天氣、不發 signal
	state = _state_from_pos()
	if a:
		if a.has_signal("player_knocked_out"):
			a.player_knocked_out.connect(_on_knocked_out)
	if lamps and lamps.has_signal("lamp_lit"):
		lamps.lamp_lit.connect(_on_lamp_lit)


# ---------- 升級點 ----------
func _find_stations() -> void:
	stations.clear()
	var plaza := Vector3.ZERO
	var plaza_r := 13.0
	if layout.has("plaza"):
		plaza = Vector3(float(layout.plaza[0]), 0.0, float(layout.plaza[2]))
	if layout.has("plaza_radius"):
		plaza_r = float(layout.plaza_radius)
	var bench: Node3D = null
	var bakery: Node3D = null
	var bakery_d := INF
	if props:
		for c in props.get_children():
			if not (c is Node3D):
				continue
			var nm := String(c.name)
			# 重名的節點會變成 "@ck_bakery@N"，所以用 contains
			if bench == null and nm.contains("sc_workbench"):
				bench = c
			elif nm.contains("ck_bakery"):
				var d := Vector2(c.position.x - plaza.x, c.position.z - plaza.z).length()
				if d < bakery_d:
					bakery_d = d
					bakery = c
	var wb_pos: Vector3
	if bench:
		wb_pos = bench.global_position
	else:
		wb_pos = _grounded(plaza + Vector3(plaza_r + 1.8, 0, 0))
	stations.append({"id": "workbench", "pos": wb_pos, "r": 2.2, "items": STATION_ITEMS["workbench"].duplicate()})
	var bk_pos: Vector3
	if bakery:
		var yaw := bakery.rotation.y
		bk_pos = _grounded(bakery.global_position + Vector3(sin(yaw), 0, cos(yaw)) * 4.2)
	else:
		bk_pos = _grounded(plaza + Vector3(0, 0, -(plaza_r + 3.0)))
	stations.append({"id": "bakery", "pos": bk_pos, "r": 2.8, "items": STATION_ITEMS["bakery"].duplicate()})


func _grounded(p: Vector3) -> Vector3:
	if a and a.has_method("_ground_y"):
		return Vector3(p.x, a._ground_y(p.x, p.z), p.z)
	return p


func _station(id: String) -> Dictionary:
	for st in stations:
		if st["id"] == id:
			return st
	return {}


func _xz_dist(p: Vector3, q: Vector3) -> float:
	return Vector2(p.x - q.x, p.z - q.z).length()


# ---------- 城內／城外 ----------
func _player_pos() -> Vector3:
	if a and a.player and is_instance_valid(a.player):
		return a.player.global_position
	return Vector3.ZERO


func _state_from_pos() -> String:
	# 沒有遲滯的初始判定：以城牆附近的中點分界
	var p := _player_pos()
	return "town" if Vector2(p.x, p.z).length() < (TOWN_R_IN + TOWN_R_OUT) * 0.5 else "trip"


func in_town(p: Vector3) -> bool:
	var r := Vector2(p.x, p.z).length()
	if state == "town":
		return r <= TOWN_R_OUT
	return r < TOWN_R_IN


func place_player_in_town() -> void:
	if a == null or a.player == null:
		return
	var y: float = a._ground_y(TOWN_START.x, TOWN_START.z) + 0.1
	a.player.global_position = Vector3(TOWN_START.x, y, TOWN_START.z)
	a.player.velocity = Vector3.ZERO
	a.vel_y = 0.0
	a.yaw = PI                    # 面向城門
	a.player.rotation.y = PI
	state = "town"


func _apply_weather(preset: int) -> void:
	# FOG 環境變數有設時一律以它為準，不切換
	if not weather_enabled or fog == null or OS.get_environment("FOG") != "":
		return
	if fog.idx == preset:
		return
	fog.apply(preset, false)


func start_trip() -> void:
	close_menu()
	if fog:
		town_preset = fog.idx
	_apply_weather(out_preset)
	state = "trip"
	trip_started.emit()


func end_trip(failed := false) -> void:
	_finish_trip(failed)


## 結算這趟：失敗時掉一半（無條件捨去），其餘入庫
func _finish_trip(failed: bool) -> void:
	var was_trip := state == "trip"
	var carried := 0
	if a and "embers" in a:
		carried = int(a.embers)
	var lost := carried / 2 if failed else 0
	var banked := carried - lost
	bank += banked
	_set_embers_zero()
	if not failed:
		_call_a("refill_light")    # 失敗時由 actors 在傳送後自己補滿
	if was_trip:
		trips += 1
	state = "town"
	close_menu()
	if was_trip:
		_apply_weather(town_preset)
	last_trip = {"banked": banked, "lost": lost, "failed": failed}
	if persist:
		save()
	trip_ended.emit(banked, lost, failed)
	bank_changed.emit(bank)


func _set_embers_zero() -> void:
	if a == null or not ("embers" in a):
		return
	a.embers = 0
	if a.has_signal("embers_changed"):
		a.embers_changed.emit(0)


func _on_knocked_out() -> void:
	# 合約 3.7 步驟 2：同步完成損失、入庫、切回城內；就算 state 已是 town 也照樣處理
	_finish_trip(true)


func _on_lamp_lit(_i: int) -> void:
	if persist:
		save()


# ---------- 每幀 ----------
func _physics_process(_dt: float) -> void:
	if a == null or a.player == null or not is_instance_valid(a.player):
		return
	var p: Vector3 = a.player.global_position
	var r := Vector2(p.x, p.z).length()
	if state == "town" and r > TOWN_R_OUT:
		start_trip()
	elif state == "trip" and r < TOWN_R_IN:
		end_trip(false)
	# 升級選單：在升級點 r 內按 E 開啟，開著時再按一次關閉；走遠自動關閉
	if menu != "":
		var st := _station(menu)
		if st.is_empty() or _xz_dist(p, st["pos"]) > float(st["r"]) + MENU_LEAVE:
			close_menu()
	if Input.is_action_just_pressed("interact"):
		if menu != "":
			close_menu()
		else:
			var near := _near_station(p)
			if not near.is_empty():
				open_menu(near["id"])


func _near_station(p: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	for st in stations:
		var d := _xz_dist(p, st["pos"])
		if d <= float(st["r"]) and d < best_d:
			best_d = d
			best = st
	return best


func _unhandled_key_input(e: InputEvent) -> void:
	if menu == "":
		return
	var k := e as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	var slot := -1
	if k.physical_keycode == KEY_1:
		slot = 0
	elif k.physical_keycode == KEY_2:
		slot = 1
	if slot < 0:
		return
	var st := _station(menu)
	if st.is_empty():
		return
	var items: Array = st["items"]
	if slot < items.size():
		buy(String(items[slot]))
		get_viewport().set_input_as_handled()


# ---------- 選單 ----------
func open_menu(station: String) -> void:
	if menu == station:
		return
	menu = station
	menu_changed.emit(menu)


func close_menu() -> void:
	if menu == "":
		return
	menu = ""
	menu_changed.emit("")


# ---------- 升級 ----------
func cost(id: String) -> int:
	if not UPGRADES.has(id):
		return -1
	var costs: Array = UPGRADES[id]["costs"]
	var lvl := int(levels.get(id, 0))
	if lvl >= costs.size():
		return -1
	return int(costs[lvl])


func value(id: String) -> float:
	if not UPGRADES.has(id):
		return 0.0
	var vals: Array = UPGRADES[id]["values"]
	return float(vals[clampi(int(levels.get(id, 0)), 0, vals.size() - 1)])


func buy(id: String) -> bool:
	if not UPGRADES.has(id):
		_sfx("deny")
		return false
	var c := cost(id)
	if c < 0 or bank < c or (require_menu and menu != String(UPGRADES[id]["station"])):
		_sfx("deny")
		return false
	bank -= c
	levels[id] = int(levels.get(id, 0)) + 1
	apply_upgrades()     # 光量等級改變時會補滿光量
	_sfx("buy")
	upgraded.emit(id, int(levels[id]))
	bank_changed.emit(bank)
	if persist:
		save()
	return true


func apply_upgrades() -> void:
	if a == null:
		return
	if "sword_damage_mult" in a:
		a.sword_damage_mult = value("sword")
	if "plunge_r_mult" in a:
		a.plunge_r_mult = value("plunge")
	var lvl := int(levels.get("light", 0))
	if a.has_method("set_light_max"):
		a.set_light_max(value("light"))
	if lvl != _light_lvl_applied:
		_light_lvl_applied = lvl
		_call_a("refill_light")


# ---------- 存讀檔 ----------
func save() -> void:
	var lit: Array = []
	if lamps and lamps.has_method("lit_states"):
		lit = lamps.lit_states()
	var data := {
		"version": SAVE_VERSION,
		"bank": bank,
		"levels": {"sword": int(levels.sword), "plunge": int(levels.plunge), "light": int(levels.light)},
		"lamps": lit,
		"trips": trips,
	}
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f == null:
		push_warning("progress: 無法寫入存檔 %s（%s）" % [save_path, error_string(FileAccess.get_open_error())])
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()


## 讀檔：格式不對就整個忽略並回傳 false。成功時套用升級、點亮存檔裡亮著的燈
func load_save() -> bool:
	if not FileAccess.file_exists(save_path):
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(save_path))
	if typeof(data) != TYPE_DICTIONARY:
		return false
	if not _is_num(data.get("version")) or int(data["version"]) != SAVE_VERSION:
		return false
	if not _is_num(data.get("bank")) or not _is_num(data.get("trips")):
		return false
	if typeof(data.get("levels")) != TYPE_DICTIONARY or typeof(data.get("lamps")) != TYPE_ARRAY:
		return false
	var lv: Dictionary = data["levels"]
	for id in UPGRADES:
		if lv.has(id) and not _is_num(lv[id]):
			return false
	var saved_lamps: Array = data["lamps"]
	for v in saved_lamps:
		if typeof(v) != TYPE_BOOL:
			return false
	# 驗證通過才寫入
	bank = maxi(0, int(data["bank"]))
	trips = maxi(0, int(data["trips"]))
	for id in UPGRADES:
		var n: int = (UPGRADES[id]["costs"] as Array).size()
		levels[id] = clampi(int(lv.get(id, 0)), 0, n)
	apply_upgrades()
	_restore_lamps(saved_lamps)
	bank_changed.emit(bank)
	return true


func _restore_lamps(saved: Array) -> void:
	if lamps == null or not lamps.has_method("restore"):
		return
	var total := 0
	if "lamps_total" in lamps:
		total = int(lamps.lamps_total)
	var cur: Array = lamps.lit_states() if lamps.has_method("lit_states") else []
	# 長度不同時只套用前面相同長度的部分；傳給 restore 的陣列固定補到 lamps_total 長
	var lit: Array = []
	var any := false
	for i in total:
		var already: bool = i < cur.size() and bool(cur[i])
		var on: bool = i < saved.size() and bool(saved[i]) and not already   # 已經亮的不重複點
		lit.append(on)
		any = any or on
	if any:
		lamps.restore(lit)


func _is_num(v) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT


func reset() -> void:
	bank = 0
	trips = 0
	for id in UPGRADES:
		levels[id] = 0
	last_trip = {}
	close_menu()
	_set_embers_zero()
	if lamps and lamps.has_method("reset"):
		lamps.reset()
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	apply_upgrades()
	_call_a("refill_light")
	state = _state_from_pos()
	bank_changed.emit(bank)


# ---------- 互動提示（合約第 6 節） ----------
func get_prompt(p: Vector3) -> Dictionary:
	var st := _near_station(p)
	if st.is_empty():
		return {}
	var pos: Vector3 = st["pos"]
	return {"kind": st["id"], "pos": pos + Vector3(0, PROMPT_H, 0), "ok": true, "count": 0}


# ---------- 小工具 ----------
func _call_a(m: String) -> void:
	if a and a.has_method(m):
		a.call(m)


func _sfx(grp: String, db := 0.0) -> void:
	if a == null or not ("sfx" in a):
		return
	var s = a.sfx
	if s and s.streams.has(grp):
		s.play(grp, db)
