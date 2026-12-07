extends CanvasLayer
## 巡夜點燈 HUD：只畫圖示與數字，不放說明文字。
## 全部在一個全螢幕 Control 的 _draw()（透過 draw signal）畫出，不用圖檔、不吃滑鼠。
## 數值每幀輪詢；只有一次性的效果（受傷脈衝、送回城門黑幕、結算）才接 signal。

const EMBER_FALLBACK := Color("9ff2e0")
const LIGHT_FALLBACK := Color("ffd27a")
const PANEL_COL := Color(0.17, 0.11, 0.08, 0.80)     # 暖褐面板
const PANEL_EDGE := Color(1.0, 0.80, 0.50, 0.55)     # 燈籠金邊
const CREAM := Color(1.0, 0.95, 0.85)
const SHADOW := Color(0.10, 0.06, 0.04, 0.85)
const DIM := Color(0.60, 0.56, 0.52, 0.85)           # 不能互動時的灰
const SHORT_COL := Color(1.0, 0.50, 0.40)             # 燐火不夠
const CHECK_COL := Color(0.70, 0.92, 0.55)
const VIGNETTE_COL := Color(0.05, 0.02, 0.04)
const RING_C := Vector2(70, 70)                       # 從左下角算的偏移（x, H−y）
const RING_R := 38.0
const RING_W := 8.0
const KO_HOLD := 0.9
const KO_FADE := 1.2
const RESULT_TIME := 2.5
const HURT_PULSE := 0.25
const HURT_DECAY := 0.4
const ITEMS_FALLBACK := {"workbench": ["sword", "plunge"], "bakery": ["light"]}

var a: Node3D
var lamps: Node3D
var progress: Node

# 給測試讀的狀態（每幀更新）
var shown_ratio := 1.0
var shown_embers := 0
var shown_bank := 0
var bulbs_lit := 0
var prompt := {}
var menu_rows: Array = []

var ember_col := EMBER_FALLBACK
var light_col := LIGHT_FALLBACK
var canvas: Control
var font: Font
var key_box: StyleBoxFlat
var key_box_dim: StyleBoxFlat
var panel_box: StyleBoxFlat
var jar_box: StyleBoxFlat
var bulb_box: StyleBoxFlat
var t := 0.0
var hurt_pulse := 0.0
var ring_flash := 0.0
var ko_t := -1.0
var result_t := 0.0
var result_gain := 0
var result_lost := 0
var result_failed := false
var ember_pop := 0.0
var bank_pop := 0.0
var bulb_pop: Array = []
var bulb_prev: Array = []
var in_town := false
var menu_station := ""


func _init() -> void:
	layer = 10


func _ready() -> void:
	layer = 10
	font = ThemeDB.fallback_font
	canvas = Control.new()
	canvas.name = "Canvas"
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.focus_mode = Control.FOCUS_NONE
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.draw.connect(_on_draw)
	add_child(canvas)
	key_box = _box(Color(0.98, 0.93, 0.80, 0.95), Color(0.55, 0.38, 0.22, 1.0), 7, 2)
	key_box.shadow_color = Color(0, 0, 0, 0.35)
	key_box.shadow_size = 3
	key_box.shadow_offset = Vector2(0, 2)
	key_box_dim = _box(Color(0.45, 0.42, 0.40, 0.80), Color(0.30, 0.28, 0.27, 1.0), 7, 2)
	panel_box = _box(PANEL_COL, PANEL_EDGE, 16, 2)
	panel_box.shadow_color = Color(0, 0, 0, 0.30)
	panel_box.shadow_size = 8
	bulb_box = _box(Color(PANEL_COL, 0.55), Color(PANEL_EDGE, 0.30), 27, 2)
	jar_box = _box(Color(0.30, 0.42, 0.45, 0.55), Color(0.80, 0.93, 0.92, 0.85), 5, 2)


func _box(bg: Color, edge: Color, radius: int, border: int) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = bg
	b.border_color = edge
	b.set_border_width_all(border)
	b.set_corner_radius_all(radius)
	b.anti_aliasing = true
	return b


func setup(actors: Node3D, lamps_node: Node3D, progress_node: Node) -> void:
	a = actors
	lamps = lamps_node
	progress = progress_node
	if a and a.get_script():
		var cm: Dictionary = a.get_script().get_script_constant_map()
		if cm.get("EMBER_COL") is Color:
			ember_col = cm["EMBER_COL"]
		if cm.get("LIGHT_COL") is Color:
			light_col = cm["LIGHT_COL"]
	if a:
		if a.has_signal("player_hurt") and not a.is_connected("player_hurt", _on_player_hurt):
			a.connect("player_hurt", _on_player_hurt)
		if a.has_signal("player_knocked_out") and not a.is_connected("player_knocked_out", _on_knocked_out):
			a.connect("player_knocked_out", _on_knocked_out)
	if progress and progress.has_signal("trip_ended") and not progress.is_connected("trip_ended", _on_trip_ended):
		progress.connect("trip_ended", _on_trip_ended)


# ---------------- signal（一次性效果） ----------------

func _on_player_hurt(_amount: float, _from: Vector3) -> void:
	hurt_pulse = HURT_PULSE
	ring_flash = 1.0


func _on_knocked_out() -> void:
	ko_t = 0.0
	hurt_pulse = 0.0


func _on_trip_ended(banked: int, lost: int, failed: bool) -> void:
	if banked <= 0 and lost <= 0 and not failed:
		return
	result_gain = banked
	result_lost = lost
	result_failed = failed
	result_t = RESULT_TIME


# ---------------- 每幀輪詢 ----------------

func _process(dt: float) -> void:
	t += dt
	hurt_pulse = maxf(0.0, hurt_pulse - dt * HURT_PULSE / HURT_DECAY)
	ring_flash = maxf(0.0, ring_flash - dt * 3.0)
	ember_pop = maxf(0.0, ember_pop - dt * 4.0)
	bank_pop = maxf(0.0, bank_pop - dt * 4.0)
	for k in bulb_pop.size():
		bulb_pop[k] = maxf(0.0, float(bulb_pop[k]) - dt * 1.5)
	if ko_t >= 0.0:
		ko_t += dt
		if ko_t > KO_HOLD + KO_FADE:
			ko_t = -1.0
	if result_t > 0.0:
		result_t = maxf(0.0, result_t - dt)
	if not visible or a == null or canvas == null:
		return
	_poll(dt)
	canvas.queue_redraw()


func _poll(dt: float) -> void:
	# 光量
	var target := 1.0
	var lv = a.get("light")
	var lm = a.get("light_max")
	if lv != null and lm != null and float(lm) > 0.0:
		target = clampf(float(lv) / float(lm), 0.0, 1.0)
	shown_ratio = lerpf(shown_ratio, target, 1.0 - exp(-14.0 * dt))
	if absf(shown_ratio - target) < 0.002:
		shown_ratio = target
	# 身上燐火
	var ev = a.get("embers")
	var n: int = int(ev) if ev != null else 0
	if n > shown_embers:
		ember_pop = 1.0
	shown_embers = n
	# 庫存與城內狀態
	if progress:
		var bv = progress.get("bank")
		var b: int = int(bv) if bv != null else 0
		if b != shown_bank:
			bank_pop = 1.0
		shown_bank = b
		in_town = progress.get("state") == "town"
		var mv = progress.get("menu")
		menu_station = mv if mv is String else ""
	else:
		in_town = false
		menu_station = ""
	# 燈的進度
	var ls: Array = _lamp_list()
	bulbs_lit = 0
	if bulb_pop.size() != ls.size():
		bulb_pop.resize(ls.size())
		bulb_pop.fill(0.0)
		bulb_prev.resize(ls.size())
		bulb_prev.fill(false)
	for k in ls.size():
		var lit := false
		if ls[k] is Dictionary:
			lit = bool(ls[k].get("lit", false))
		if lit:
			bulbs_lit += 1
			if not bool(bulb_prev[k]):
				bulb_pop[k] = 1.0
		bulb_prev[k] = lit
	# 互動提示：先問燈，再問升級點
	prompt = {}
	if a.get("player") != null:
		var p: Vector3 = a.player.global_position
		if lamps and lamps.has_method("get_prompt"):
			var r = lamps.get_prompt(p)
			if r is Dictionary:
				prompt = r
		if prompt.is_empty() and progress and progress.has_method("get_prompt"):
			var r2 = progress.get_prompt(p)
			if r2 is Dictionary:
				prompt = r2
	# 升級選單
	menu_rows = []
	if menu_station != "" and progress:
		var levels = progress.get("levels")
		var ups: Dictionary = {}
		if progress.get_script():
			var cm: Dictionary = progress.get_script().get_script_constant_map()
			if cm.get("UPGRADES") is Dictionary:
				ups = cm["UPGRADES"]
		for id in _station_items(menu_station):
			var lvl := 0
			if levels is Dictionary:
				lvl = int(levels.get(id, 0))
			var mx := 0
			if ups.has(id) and ups[id] is Dictionary:
				var costs = ups[id].get("costs", [])
				if costs is Array:
					mx = costs.size()
			var c := -1
			if progress.has_method("cost"):
				c = int(progress.cost(id))
			menu_rows.append({"id": id, "level": lvl, "max": maxi(mx, lvl), "cost": c,
				"affordable": c >= 0 and shown_bank >= c})


func _lamp_list() -> Array:
	if lamps == null:
		return []
	var ls = lamps.get("lamps")
	if ls is Array:
		return ls
	return []


func _station_items(station: String) -> Array:
	var st = progress.get("stations")
	if st is Array:
		for s in st:
			if s is Dictionary and s.get("id", "") == station and s.get("items") is Array:
				return s["items"]
	return ITEMS_FALLBACK.get(station, [])


# ---------------- 繪製 ----------------

func _on_draw() -> void:
	if a == null:
		return
	var sz: Vector2 = canvas.size
	if sz.x < 2.0 or sz.y < 2.0:
		sz = get_viewport().get_visible_rect().size
	_draw_vignette(sz)
	_draw_light(sz)
	_draw_counts(sz)
	_draw_bulbs(sz)
	_draw_prompt(sz)
	_draw_menu(sz)
	_draw_ko(sz)
	_draw_result(sz)


func _draw_vignette(sz: Vector2) -> void:
	var al := 0.55 * pow(1.0 - shown_ratio, 1.3) + hurt_pulse
	if al < 0.004:
		return
	al = minf(al, 0.92)
	var c := sz * 0.5
	var half := sz * 0.5
	var c0 := Color(VIGNETTE_COL, 0.0)
	var c1 := Color(VIGNETTE_COL, al * 0.75)
	var c2 := Color(VIGNETTE_COL, al)
	var seg := 40
	for k in seg:
		var a0 := TAU * float(k) / seg
		var a1 := TAU * float(k + 1) / seg
		var d0 := Vector2(cos(a0), sin(a0)) * half
		var d1 := Vector2(cos(a1), sin(a1)) * half
		# 內圈透明 → 螢幕邊緣 → 角落外側
		canvas.draw_polygon(PackedVector2Array([c + d0 * 0.55, c + d1 * 0.55, c + d1 * 1.0, c + d0 * 1.0]),
			PackedColorArray([c0, c0, c1, c1]))
		canvas.draw_polygon(PackedVector2Array([c + d0 * 1.0, c + d1 * 1.0, c + d1 * 1.6, c + d0 * 1.6]),
			PackedColorArray([c1, c1, c2, c2]))


func _draw_light(sz: Vector2) -> void:
	var c := Vector2(RING_C.x, sz.y - RING_C.y)
	# 底盤與暖光
	var glow := light_col
	for k in 4:
		glow.a = 0.06 * shown_ratio * (4 - k)
		canvas.draw_circle(c, RING_R + 6.0 + k * 7.0, glow)
	canvas.draw_circle(c, RING_R + 8.0, Color(0.13, 0.08, 0.06, 0.60))
	canvas.draw_arc(c, RING_R, 0.0, TAU, 64, Color(0.32, 0.23, 0.16, 0.85), RING_W, true)
	var col := light_col
	if shown_ratio < 0.25:
		var k2 := 0.5 + 0.5 * sin(t * 4.0)
		col = col.lerp(Color(1.0, 0.55, 0.38), 0.4 * k2)
		col.a = 0.55 + 0.45 * k2
	if ring_flash > 0.0:
		col = col.lerp(Color(1, 1, 1), 0.6 * ring_flash)
	if shown_ratio > 0.001:
		var pts := maxi(6, int(64.0 * shown_ratio))
		canvas.draw_arc(c, RING_R, -PI * 0.5, -PI * 0.5 + TAU * shown_ratio, pts, col, RING_W, true)
		# 弧頭的小亮點
		var tip_a := -PI * 0.5 + TAU * shown_ratio
		canvas.draw_circle(c + Vector2(cos(tip_a), sin(tip_a)) * RING_R, RING_W * 0.55, Color(1, 0.97, 0.88, 0.9 * col.a))
	# 中央小燈火：亮度跟著光量
	var fc := light_col
	fc.a = 0.35 + 0.65 * shown_ratio
	var flick := 1.0 + 0.04 * sin(t * 9.0) + 0.03 * sin(t * 13.7)
	_flame(c + Vector2(0, 6), 11.0 * flick * lerpf(0.75, 1.0, shown_ratio), fc, Color(1, 0.98, 0.9, fc.a))


func _draw_counts(sz: Vector2) -> void:
	var x0 := RING_C.x + RING_R + 26.0
	# 身上燐火
	var ey := sz.y - RING_C.y - (18.0 if in_town else 0.0)
	var s := 1.0 + 0.25 * ember_pop
	_flame(Vector2(x0, ey + 4), 9.0 * s, ember_col, Color(0.92, 1.0, 0.97))
	_num(Vector2(x0 + 18, ey), str(shown_embers), int(28 * (1.0 + 0.12 * ember_pop)), CREAM)
	# 庫存（城內才顯示）
	if in_town:
		var by := ey + 38.0
		_jar(Vector2(x0, by), 1.0 + 0.2 * bank_pop)
		_num(Vector2(x0 + 18, by), str(shown_bank), 24, Color(0.88, 0.97, 0.95))


func _draw_bulbs(sz: Vector2) -> void:
	var ls := _lamp_list()
	var n := ls.size()
	if n == 0:
		return
	var gap := 46.0
	var y := 38.0
	var x0 := sz.x * 0.5 - gap * (n - 1) * 0.5
	# 圓角底座
	var w := gap * n + 10.0
	var back := Rect2(Vector2(sz.x * 0.5 - w * 0.5, y - 26.0), Vector2(w, 54.0))
	canvas.draw_style_box(bulb_box, back)
	for k in n:
		var lit := false
		if ls[k] is Dictionary:
			lit = bool(ls[k].get("lit", false))
		var pop: float = float(bulb_pop[k]) if k < bulb_pop.size() else 0.0
		_bulb(Vector2(x0 + gap * k, y), lit, pop)


func _draw_prompt(sz: Vector2) -> void:
	if prompt.is_empty() or not prompt.has("pos"):
		return
	var ok := bool(prompt.get("ok", false))
	var cam: Camera3D = a.get("camera") as Camera3D
	if cam == null:
		cam = get_viewport().get_camera_3d()
	var sp := Vector2(sz.x * 0.5, sz.y - 120.0)
	if cam:
		var wp: Vector3 = prompt["pos"] + Vector3(0, 0.6, 0)
		if not cam.is_position_behind(wp):
			sp = cam.unproject_position(wp)
			sp.x = clampf(sp.x, 40.0, sz.x - 40.0)
			sp.y = clampf(sp.y, 40.0, sz.y - 40.0)
	sp.y += sin(t * 3.0) * 3.0
	var kind := str(prompt.get("kind", ""))
	var cnt := int(prompt.get("count", 0))
	if kind == "lamp" and cnt > 0:
		# [E] 左、骷髏＋數量右，整組置中
		_keycap(sp + Vector2(-26, 0), "E", ok)
		_skull(sp + Vector2(12, 0), 11.0, Color(0.92, 0.88, 0.80, 0.95))
		_num(Vector2(sp.x + 28, sp.y), str(cnt), 22, CREAM)
	else:
		_keycap(sp, "E", ok)


func _draw_menu(sz: Vector2) -> void:
	if menu_rows.is_empty():
		return
	var row_h := 62.0
	var head_h := 52.0
	var w := 300.0
	var h := head_h + row_h * menu_rows.size() + 14.0
	var pos := Vector2(sz.x - w - 34.0, sz.y * 0.5 - h * 0.5)
	canvas.draw_style_box(panel_box, Rect2(pos, Vector2(w, h)))
	# 標頭：升級點圖示＋庫存
	var hc := pos + Vector2(34, head_h * 0.5 + 4)
	if menu_station == "bakery":
		_bread(hc, 13.0)
	else:
		_hammer(hc, 13.0)
	_jar(pos + Vector2(w - 92, head_h * 0.5 + 4), 1.0)
	_num(pos + Vector2(w - 74, head_h * 0.5 + 4), str(shown_bank), 22, Color(0.88, 0.97, 0.95))
	canvas.draw_line(pos + Vector2(16, head_h), pos + Vector2(w - 16, head_h), Color(PANEL_EDGE, 0.35), 2.0, true)
	for k in menu_rows.size():
		var r: Dictionary = menu_rows[k]
		var cy := pos.y + head_h + 8.0 + row_h * (k + 0.5)
		var lvl := int(r.get("level", 0))
		var mx := int(r.get("max", 0))
		var cost := int(r.get("cost", -1))
		var aff := bool(r.get("affordable", false))
		var maxed := cost < 0
		_keycap(Vector2(pos.x + 30, cy), str(k + 1), aff or maxed)
		_icon(str(r.get("id", "")), Vector2(pos.x + 76, cy), 15.0, light_col if aff or maxed else Color(light_col, 0.6))
		# 等級圓點
		var dx := pos.x + 108.0
		for j in mx:
			var dc := Vector2(dx + j * 15.0, cy)
			if j < lvl:
				canvas.draw_circle(dc, 5.0, light_col, true, -1.0, true)
			else:
				canvas.draw_circle(dc, 4.5, Color(1, 0.9, 0.75, 0.5), false, 1.6, true)
		# 花費或滿級勾號
		var cx := pos.x + w - 70.0
		if maxed:
			_check(Vector2(cx + 20, cy), 11.0)
		else:
			_flame(Vector2(cx, cy + 3), 7.5, ember_col if aff else Color(ember_col, 0.45), Color(0.92, 1.0, 0.97, 0.9 if aff else 0.4))
			_num(Vector2(cx + 14, cy), str(cost), 22, CREAM if aff else SHORT_COL)


func _draw_ko(sz: Vector2) -> void:
	if ko_t < 0.0:
		return
	var al := 0.96
	if ko_t > KO_HOLD:
		al = 0.96 * (1.0 - clampf((ko_t - KO_HOLD) / KO_FADE, 0.0, 1.0))
	if al > 0.001:
		canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.02, 0.012, 0.02, al))


func _draw_result(sz: Vector2) -> void:
	if result_t <= 0.0:
		return
	var age := RESULT_TIME - result_t
	var al := clampf(age / 0.2, 0.0, 1.0) * clampf(result_t / 0.5, 0.0, 1.0)
	var c := Vector2(sz.x * 0.5, sz.y * 0.30 - 8.0 * clampf(age / 0.4, 0.0, 1.0))
	var show_lost := result_failed and result_lost > 0
	var gx := c.x - (56.0 if show_lost else 18.0)
	_flame(Vector2(gx, c.y + 5), 13.0, Color(ember_col, al), Color(0.92, 1.0, 0.97, al))
	_num(Vector2(gx + 20, c.y), "+" + str(result_gain), 36, Color(CREAM, al))
	if show_lost:
		var lx := c.x + 54.0
		_flame(Vector2(lx, c.y + 5), 11.0, Color(0.30, 0.38, 0.40, al * 0.9), Color(0.45, 0.52, 0.55, al * 0.9))
		_num(Vector2(lx + 18, c.y), "-" + str(result_lost), 30, Color(0.62, 0.62, 0.66, al))


# ---------------- 小元件 ----------------

## 數字：左側對齊在 pos.x，垂直置中在 pos.y，帶暖色描邊
func _num(pos: Vector2, text: String, size: int, col: Color) -> void:
	if font == null:
		return
	var base := Vector2(pos.x, pos.y + (font.get_ascent(size) - font.get_descent(size)) * 0.5)
	canvas.draw_string_outline(font, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 6, Color(SHADOW, SHADOW.a * col.a))
	canvas.draw_string(font, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


func _keycap(c: Vector2, label: String, ok: bool) -> void:
	var s := 32.0
	var r := Rect2(c - Vector2(s, s) * 0.5, Vector2(s, s))
	if ok:
		var g := light_col
		g.a = 0.18 + 0.08 * sin(t * 4.0)
		canvas.draw_circle(c, s * 0.85, g)
	canvas.draw_style_box(key_box if ok else key_box_dim, r)
	if font:
		var fs := 20
		var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var base := Vector2(c.x - tw * 0.5, c.y + (font.get_ascent(fs) - font.get_descent(fs)) * 0.5 - 1.0)
		canvas.draw_string(font, base, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			Color(0.35, 0.22, 0.12) if ok else Color(0.85, 0.83, 0.80, 0.9))


## 水滴火焰：圓底＋尖頂，s 約為底圓半徑
func _flame(c: Vector2, s: float, col: Color, core: Color) -> void:
	canvas.draw_polygon(_flame_pts(c, s), PackedColorArray([col]))
	canvas.draw_polygon(_flame_pts(c + Vector2(0, s * 0.25), s * 0.5), PackedColorArray([core]))


func _flame_pts(c: Vector2, s: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var seg := 14
	for k in seg + 1:
		var ang := lerpf(-0.25, PI + 0.25, float(k) / seg)
		pts.append(c + Vector2(cos(ang), sin(ang)) * s)
	pts.append(c + Vector2(-s * 0.55, -s * 1.3))
	pts.append(c + Vector2(0, -s * 2.2))
	pts.append(c + Vector2(s * 0.55, -s * 1.3))
	# 底弧由右經底部到左，再接左肩 → 尖 → 右肩，不會自交
	return pts


## 燐火罐（庫存）
func _jar(c: Vector2, s: float) -> void:
	var body := Rect2(c + Vector2(-9, -8) * s, Vector2(18, 20) * s)
	canvas.draw_style_box(jar_box, body)
	canvas.draw_rect(Rect2(c + Vector2(-7, -13) * s, Vector2(14, 5) * s), Color(0.72, 0.50, 0.30), true)
	var g := ember_col
	canvas.draw_circle(c + Vector2(-3, 5) * s, 2.6 * s, g)
	canvas.draw_circle(c + Vector2(3, 2) * s, 2.2 * s, g)
	canvas.draw_circle(c + Vector2(1, 8) * s, 2.0 * s, g)


func _bulb(c: Vector2, lit: bool, pop: float) -> void:
	var r := 12.0 * (1.0 + 0.35 * pop)
	if lit:
		var g := light_col
		for k in 4:
			g.a = (0.10 + 0.15 * pop) * (4 - k) * 0.5
			canvas.draw_circle(c, r + 4.0 + k * 5.0 * (1.0 + pop), g)
		canvas.draw_circle(c, r, light_col, true, -1.0, true)
		canvas.draw_circle(c + Vector2(-r * 0.3, -r * 0.3), r * 0.35, Color(1, 0.98, 0.9, 0.85), true, -1.0, true)
	else:
		canvas.draw_circle(c, r, Color(0.22, 0.19, 0.17, 0.85), true, -1.0, true)
		canvas.draw_circle(c, r, Color(0.75, 0.65, 0.52, 0.7), false, 1.8, true)
	# 燈座
	var bc := Color(0.62, 0.45, 0.30) if lit else Color(0.40, 0.33, 0.27)
	canvas.draw_rect(Rect2(c + Vector2(-r * 0.45, r * 0.8), Vector2(r * 0.9, r * 0.55)), bc, true)


func _skull(c: Vector2, s: float, col: Color) -> void:
	canvas.draw_circle(c + Vector2(0, -s * 0.15), s, col, true, -1.0, true)
	canvas.draw_rect(Rect2(c + Vector2(-s * 0.55, s * 0.45), Vector2(s * 1.1, s * 0.6)), col, true)
	var e := Color(0.18, 0.12, 0.10)
	canvas.draw_circle(c + Vector2(-s * 0.38, -s * 0.05), s * 0.27, e, true, -1.0, true)
	canvas.draw_circle(c + Vector2(s * 0.38, -s * 0.05), s * 0.27, e, true, -1.0, true)
	canvas.draw_line(c + Vector2(-s * 0.2, s * 0.6), c + Vector2(-s * 0.2, s * 1.0), e, 1.5)
	canvas.draw_line(c + Vector2(s * 0.2, s * 0.6), c + Vector2(s * 0.2, s * 1.0), e, 1.5)


func _check(c: Vector2, s: float) -> void:
	canvas.draw_polyline(PackedVector2Array([c + Vector2(-0.6, 0.0) * s, c + Vector2(-0.15, 0.45) * s, c + Vector2(0.7, -0.5) * s]),
		CHECK_COL, 4.0, true)


func _icon(id: String, c: Vector2, s: float, col: Color) -> void:
	match id:
		"sword":
			_sword(c, s, col, Vector2(1, -1).normalized())
		"plunge":
			_sword(c + Vector2(0, -s * 0.25), s * 0.85, col, Vector2(0, 1))
			canvas.draw_set_transform(c + Vector2(0, s * 0.7), 0.0, Vector2(1.0, 0.35))
			canvas.draw_arc(Vector2.ZERO, s * 0.55, 0.0, TAU, 24, col, 2.5, true)
			canvas.draw_arc(Vector2.ZERO, s * 1.0, 0.0, TAU, 32, Color(col, col.a * 0.6), 2.0, true)
			canvas.draw_set_transform(Vector2.ZERO)
		"light":
			_bulb(c, true, 0.0)
		_:
			canvas.draw_circle(c, s * 0.5, col)


## 劍：dir 是劍尖方向
func _sword(c: Vector2, s: float, col: Color, dir: Vector2) -> void:
	var tip := c + dir * s
	var guard := c - dir * s * 0.45
	var pommel := c - dir * s * 0.95
	var side := Vector2(-dir.y, dir.x)
	canvas.draw_line(guard, tip, col, 4.0, true)
	canvas.draw_line(guard + side * s * 0.42, guard - side * s * 0.42, col, 4.0, true)
	canvas.draw_line(guard, pommel, Color(0.72, 0.50, 0.30, col.a), 4.0, true)
	canvas.draw_circle(pommel, 3.2, col, true, -1.0, true)


func _hammer(c: Vector2, s: float) -> void:
	var wood := Color(0.78, 0.56, 0.34)
	canvas.draw_line(c + Vector2(-0.7, 0.8) * s, c + Vector2(0.3, -0.3) * s, wood, 4.0, true)
	var head := PackedVector2Array([c + Vector2(-0.1, -0.9) * s, c + Vector2(0.9, 0.1) * s,
		c + Vector2(0.55, 0.45) * s, c + Vector2(-0.45, -0.55) * s])
	canvas.draw_colored_polygon(head, Color(0.80, 0.78, 0.74))


func _bread(c: Vector2, s: float) -> void:
	canvas.draw_set_transform(c, 0.0, Vector2(1.0, 0.62))
	canvas.draw_circle(Vector2.ZERO, s, Color(0.86, 0.58, 0.30), true, -1.0, true)
	canvas.draw_set_transform(Vector2.ZERO)
	var cut := Color(1.0, 0.86, 0.62)
	for k in 3:
		var x := (float(k) - 1.0) * s * 0.55
		canvas.draw_line(c + Vector2(x - s * 0.15, s * 0.2), c + Vector2(x + s * 0.15, -s * 0.25), cut, 2.0, true)
