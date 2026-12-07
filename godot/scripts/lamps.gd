extends Node3D
## 巡夜點燈：城外三盞熄滅的路燈（ck_lamppost），每盞旁邊有一營骷髏。
## 清光整營後站到燈旁按 E 點亮：燈亮起、那一區霧常駐清開（fog 清霧區）、該營骷髏不再重生、噴出燐火獎勵。
## 沒呼叫 setup 時（DEMO／REEL／SHOT）lamps 是空陣列，所有函式都可以安全呼叫。

signal lamp_lit(i: int)
signal all_lamps_lit()

# 每盞：{"i", "pos" 底座貼地, "top" 燈頭上方(pos+Y 3.0), "node" 模型 holder, "camp" (= i), "spawns" 骷髏出生點,
#        "lit", "light" OmniLight3D, "zone" 清霧區 id（未點亮 -1）}
# 另有內部欄位："head" 燈籠實際位置、"halo" 光暈、"motes" 上升光點、"grow" 清霧區長大經過秒數（-1 = 沒在長）
var lamps: Array = []
var lamps_lit := 0
var lamps_total := 0

const LAMP_COUNT := 3
const SEARCH_CENTERS := [Vector2(-75, 95), Vector2(78, 100), Vector2(-30, 140)]
const SEARCH_R := 16.0
const SEARCH_R_WIDE := 28.0
const SEARCH_STEP := 2.0
const INTERACT_R := 2.8
const CAMP := [["Skeleton_Warrior", true], ["Skeleton_Minion", true], ["Skeleton_Minion", false]]
const CAMP_SPAWN_R := 4.5
const CLEAR_R := 18.0
const CLEAR_GROW := 2.5
const LAMP_BONUS := 5
const MIN_LEGACY_DIST := 25.0
const MIN_LAMP_DIST := 40.0
const MAX_RADIUS := 150.0
const TREE_CLEAR := 3.5       # 跟 layout.trees 的距離（樹是 MultiMesh，射線不一定打得到）
const LEGACY_SPOTS := [Vector2(0,66), Vector2(1,58), Vector2(-16,66), Vector2(22,84), Vector2(0,68), Vector2(24,90),
	Vector2(0,84), Vector2(0,92), Vector2(0,100), Vector2(0,110), Vector2(-22,96), Vector2(-26,92), Vector2(-18.5,91.5),
	Vector2(34.3,79.5), Vector2(-29.3,106), Vector2(32.3,116), Vector2(6,88), Vector2(-1,92),
	Vector2(120,90), Vector2(190,150), Vector2(-160,150), Vector2(0,290), Vector2(0,300)]
const LAMP_HEIGHT := 3.4
const TOP_Y := 3.0
# 燈籠吊在燈柱的橫臂下：從模型頂點量出來，約在高度 1.9 m、往模型正面（+Z）0.55 m
const LANTERN_OFS := Vector3(0.0, 1.9, 0.55)
const LIGHT_COL := Color("ffcf7a")
const LIGHT_ENERGY := 3.0
const LIGHT_RAMP := 0.5       # 點亮時燈光從暗到全亮的秒數

var a: Node3D
var props: Node3D
var fog: Node3D
var layout: Dictionary
var halo_mat: StandardMaterial3D
var mote_mat: StandardMaterial3D
var mote_pm: ParticleProcessMaterial

func setup(actors: Node3D, props_node: Node3D, fog_node: Node3D, l: Dictionary) -> void:
	a = actors
	props = props_node
	fog = fog_node
	layout = l
	var chosen: Array[Vector2] = []
	for k in LAMP_COUNT:
		var c: Vector2 = SEARCH_CENTERS[k]
		var p := _search(c, SEARCH_R, chosen)
		if p.x == INF:
			p = _search(c, SEARCH_R_WIDE, chosen)
		if p.x == INF:
			push_warning("lamps: 第 %d 盞在 %s 附近找不到合適的位置，略過" % [k, c])
			continue
		chosen.append(p)
		_build_lamp(p)
	lamps_total = lamps.size()
	var pts := []
	for d in lamps:
		pts.append("(%.1f, %.2f, %.1f)" % [d.pos.x, d.pos.y, d.pos.z])
	print("lamps: ", lamps_total, " ", ", ".join(pts))

# ---------- 選點（不用亂數，每次結果相同） ----------
func _search(center: Vector2, r: float, chosen: Array[Vector2]) -> Vector2:
	var best := Vector2(INF, INF)
	var best_score := INF
	var n := int(r / SEARCH_STEP)
	for gx in range(-n, n + 1):
		for gz in range(-n, n + 1):
			var off := Vector2(gx, gz) * SEARCH_STEP
			if off.length() > r:
				continue
			var p := center + off
			if not _valid_spot(p, chosen):
				continue
			var rng := _height_range(p)
			if rng == INF:
				continue
			var score := rng + off.length() * 0.001   # 平手時取離中心近的
			if score < best_score:
				best_score = score
				best = p
	return best

func _valid_spot(p: Vector2, chosen: Array[Vector2]) -> bool:
	if p.length() > MAX_RADIUS:
		return false
	for s in LEGACY_SPOTS:
		if p.distance_to(s) < MIN_LEGACY_DIST:
			return false
	for q in chosen:
		if p.distance_to(q) < MIN_LAMP_DIST:
			return false
	for t in layout.get("trees", []):
		if p.distance_to(Vector2(t[0], t[2])) < TREE_CLEAR:
			return false
	if not props._on_grass(p, 2.0):
		return false
	if not props._free(p, 2.5):
		return false
	return true

## 5 個取樣點（中心＋前後左右 2 m）的高低差；打不到地面回 INF
func _height_range(p: Vector2) -> float:
	var lo := INF
	var hi := -INF
	for o in [Vector2.ZERO, Vector2(2, 0), Vector2(-2, 0), Vector2(0, 2), Vector2(0, -2)]:
		var hit: Dictionary = props._ground(p + o)
		if hit.is_empty():
			return INF
		var y: float = hit.position.y
		lo = minf(lo, y)
		hi = maxf(hi, y)
	return hi - lo

func _ground_y(p: Vector2) -> float:
	var hit: Dictionary = props._ground(p)
	return hit.position.y if not hit.is_empty() else 0.0

# ---------- 擺放 ----------
func _build_lamp(p: Vector2) -> void:
	var i := lamps.size()
	var yaw_deg := rad_to_deg(atan2(-p.x, -p.y))   # 燈籠的橫臂朝向城堡
	var pos := Vector3(p.x, _ground_y(p), p.y)   # 先量地面，燈柱的碰撞建好後射線會打到橫臂
	var holder: Node3D = props.place("ck_lamppost", p, yaw_deg, {"height": LAMP_HEIGHT})
	var head := pos + Basis(Vector3.UP, deg_to_rad(yaw_deg)) * LANTERN_OFS
	var spawns := _camp_spawns(p, i)
	var d := {"i": i, "pos": pos, "top": pos + Vector3(0, TOP_Y, 0), "node": holder, "camp": i, "spawns": spawns,
		"lit": false, "light": null, "zone": -1, "head": head, "halo": null, "motes": null, "grow": -1.0}
	lamps.append(d)
	for k in CAMP.size():
		var s: Vector3 = spawns[k]
		var out := Vector2(s.x - pos.x, s.z - pos.z)
		a.spawn_enemy(CAMP[k][0], s, CAMP[k][1], i, atan2(out.x, out.y))   # 背對燈、面向外面守著

## 骷髏平均分布在燈的四周；起始角度依序轉 20°，直到三個點都在空的草地上（避開岩石、小路）
func _camp_spawns(p: Vector2, i: int) -> Array:
	var n := CAMP.size()
	var base := float(i) * 0.7
	var pick := []
	for t in 18:
		var ang0 := base + deg_to_rad(20.0) * t
		var pts := []
		var ok := true
		for k in n:
			var ang := ang0 + TAU * k / n
			var s := p + Vector2(cos(ang), sin(ang)) * CAMP_SPAWN_R
			pts.append(s)
			if ok and not (props._on_grass(s, 0.6) and props._free(s, 0.8)):
				ok = false
		if t == 0 or ok:
			pick = pts
		if ok:
			break
	var out := []
	for s in pick:
		var v: Vector2 = s
		out.append(Vector3(v.x, _ground_y(v), v.y))
	return out

# ---------- 點燈 ----------
func _physics_process(_dt: float) -> void:
	if a == null or lamps.is_empty() or not InputMap.has_action("interact"):
		return
	if not Input.is_action_just_pressed("interact"):
		return
	var i := _near_lamp(a.player.global_position)
	if i >= 0:
		try_light(i)

## 玩家水平距離 INTERACT_R 內、最近的未點亮燈；沒有回 -1
func _near_lamp(p: Vector3) -> int:
	var best := -1
	var best_d := INTERACT_R
	for d in lamps:
		if d.lit:
			continue
		var pos: Vector3 = d.pos
		var dist := Vector2(p.x - pos.x, p.z - pos.z).length()
		if dist <= best_d:
			best_d = dist
			best = d.i
	return best

## force = true 跳過距離與骷髏條件（測試用）
func try_light(i: int, force := false) -> bool:
	if i < 0 or i >= lamps.size() or lamps[i].lit:
		return false
	if not force:
		var near := _near_lamp(a.player.global_position) == i
		var alive: int = a.camp_alive(i)
		if not near or alive > 0:
			_sfx("deny")
			return false
	_light_up(i, false)
	return true

func _light_up(i: int, silent: bool) -> void:
	var d: Dictionary = lamps[i]
	d.lit = true
	var head: Vector3 = d.head
	var light := OmniLight3D.new()
	light.light_color = LIGHT_COL
	light.light_energy = LIGHT_ENERGY if silent else LIGHT_ENERGY * 0.3
	light.omni_range = 10.0
	light.shadow_enabled = false
	light.light_indirect_energy = 0.0       # 不讓 SDFGI 重烘
	light.light_volumetric_fog_energy = 2.0
	add_child(light)
	light.global_position = head
	d.light = light
	var halo := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(1.3, 1.3)
	halo.mesh = q
	halo.material_override = _halo_material()
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halo.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(halo)
	halo.global_position = head
	halo.scale = Vector3.ONE if silent else Vector3.ONE * 0.2
	d.halo = halo
	var motes := _make_motes()
	add_child(motes)
	motes.global_position = head + Vector3(0, 0.15, 0)
	d.motes = motes
	if fog:
		d.zone = fog.add_clear_zone(d.pos, CLEAR_R if silent else 0.0)
	d.grow = -1.0 if silent else 0.0
	lamps_lit += 1
	if silent:
		a.retire_camp(i)
		return
	if a.fx:
		a.fx.burst("spark", head, 18, 1.8, 2.6, 0.14, 0.9, Color(1.0, 0.85, 0.5))
	_sfx("lamp_lit")
	a.set_camp_respawn(i, false)
	for e in a.camp_enemies(i):
		e.respawn_t = -1.0
	a.spawn_orbs(d.top, LAMP_BONUS)
	lamp_lit.emit(i)
	if lamps_lit >= lamps_total:
		all_lamps_lit.emit()

func _process(dt: float) -> void:
	for d in lamps:
		if d.grow < 0.0:
			continue
		d.grow += dt
		var k := clampf(d.grow / CLEAR_GROW, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - k, 2.0)   # 一開始推得快，邊緣慢慢停下
		if fog and d.zone >= 0:
			fog.set_clear_zone(d.zone, d.pos, CLEAR_R * e)
		var kl := clampf(d.grow / LIGHT_RAMP, 0.0, 1.0)
		if d.light:
			(d.light as OmniLight3D).light_energy = LIGHT_ENERGY * lerpf(0.3, 1.0, kl)
		if d.halo:
			(d.halo as Node3D).scale = Vector3.ONE * lerpf(0.2, 1.0, 1.0 - pow(1.0 - kl, 3.0))
		if k >= 1.0:
			d.grow = -1.0

# ---------- 讀檔與重置 ----------
## 讀檔用：靜默點亮（無音效、粒子爆發、獎勵），清霧區直接全開，營地直接退場。
## 如果有燈目前是亮的、但存檔說是熄的，先整個 reset 再點。
func restore(lit: Array) -> void:
	if lamps.is_empty():
		return
	var n := mini(lit.size(), lamps.size())
	for i in n:
		if lamps[i].lit and not _is_true(lit[i]):
			reset()
			break
	for i in n:
		if _is_true(lit[i]) and not lamps[i].lit:
			_light_up(i, true)

func _is_true(v: Variant) -> bool:
	return typeof(v) == TYPE_BOOL and v

## 全部熄掉、清霧區清空、各營恢復重生並把死掉的骷髏叫回來
func reset() -> void:
	for d in lamps:
		for k in ["light", "halo", "motes"]:
			var nd = d[k]
			if nd != null and is_instance_valid(nd):
				(nd as Node).queue_free()
			d[k] = null
		d.lit = false
		d.zone = -1
		d.grow = -1.0
	lamps_lit = 0
	if fog:
		fog.clear_zones_reset()
	if a == null:
		return
	for d in lamps:
		var i: int = d.i
		a.set_camp_respawn(i, true)
		for e in a.camp_enemies(i):
			if e.get("dead", false):
				a.revive_enemy(e)

func lit_states() -> Array:
	var out := []
	for d in lamps:
		out.append(d.lit)
	return out

## 互動提示（HUD 讀）：不在任何未點亮的燈旁回 {}
func get_prompt(p: Vector3) -> Dictionary:
	if a == null:
		return {}
	var i := _near_lamp(p)
	if i < 0:
		return {}
	var alive: int = a.camp_alive(i)
	return {"kind": "lamp", "pos": lamps[i].top, "ok": alive == 0, "count": alive}

# ---------- 外觀 ----------
func _glow_tex() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	return tex

func _halo_material() -> StandardMaterial3D:
	if halo_mat == null:
		halo_mat = StandardMaterial3D.new()
		halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		halo_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		halo_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		halo_mat.billboard_keep_scale = true
		halo_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		halo_mat.no_depth_test = false
		halo_mat.albedo_color = Color(LIGHT_COL.r, LIGHT_COL.g, LIGHT_COL.b, 0.55)
		halo_mat.albedo_texture = _glow_tex()
	return halo_mat

## 燈頭持續往上飄的小光點（數量少，不掛光源）
func _make_motes() -> GPUParticles3D:
	if mote_pm == null:
		mote_pm = ParticleProcessMaterial.new()
		mote_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		mote_pm.emission_sphere_radius = 0.25
		mote_pm.direction = Vector3(0, 1, 0)
		mote_pm.spread = 30.0
		mote_pm.initial_velocity_min = 0.15
		mote_pm.initial_velocity_max = 0.45
		mote_pm.gravity = Vector3(0, 0.05, 0)
		mote_pm.scale_min = 0.6
		mote_pm.scale_max = 1.3
		var curve := Curve.new()
		curve.add_point(Vector2(0, 0)); curve.add_point(Vector2(0.2, 1)); curve.add_point(Vector2(0.7, 1)); curve.add_point(Vector2(1, 0))
		var ct := CurveTexture.new()
		ct.curve = curve
		mote_pm.scale_curve = ct
		mote_mat = StandardMaterial3D.new()
		mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mote_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mote_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mote_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		mote_mat.albedo_color = Color(1.0, 0.85, 0.55, 0.9)
		mote_mat.albedo_texture = _glow_tex()
	var q := QuadMesh.new()
	q.size = Vector2(0.07, 0.07)
	q.material = mote_mat
	var m := GPUParticles3D.new()
	m.draw_pass_1 = q
	m.process_material = mote_pm
	m.amount = 18
	m.lifetime = 2.6
	m.preprocess = 2.6
	m.local_coords = false
	m.visibility_aabb = AABB(Vector3(-2, -1, -2), Vector3(4, 6, 4))
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return m

func _sfx(group: String, db := 0.0) -> void:
	if a == null:
		return
	var s = a.sfx
	if s and s.streams.has(group):
		s.play(group, db)
