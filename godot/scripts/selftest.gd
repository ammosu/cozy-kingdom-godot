extends Node
## 實際跑物理的自我測試（SELFTEST=1）：真的按方向鍵走、撞、揮劍，印 PASS/FAIL，並存幾張動態截圖到 shots/。
## 用法：SELFTEST=1 godot --path godot --windowed --resolution 1600x900

var a: Node3D
var nature: Node3D
var fails := 0

func check(name: String, ok: bool, info = "") -> void:
	print("%s %s %s" % ["PASS" if ok else "FAIL", name, info])
	if not ok:
		fails += 1

func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func tp(x: float, z: float, yaw_v: float = 0.0) -> void:
	a.player.global_position = Vector3(x, a._ground_y(x, z) + 0.1, z)
	a.yaw = yaw_v
	a.player.rotation.y = yaw_v
	await frames(3)

func hold(act: Array, n: int) -> void:
	for x in act:
		Input.action_press(x)
	await frames(n)
	for x in act:
		Input.action_release(x)

# 鏡頭正下方的地形高度（略過樹與建築的碰撞）
func terrain_y(x: float, z: float) -> float:
	var space: PhysicsDirectSpaceState3D = a.get_world_3d().direct_space_state
	var ex := [a.player.get_rid()]
	for i in 12:
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, 500, z), Vector3(x, -60, z))
		q.exclude = ex
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return -INF
		if String(hit.collider.get_parent().name).begins_with("Terrain"):
			return hit.position.y
		ex.append(hit.rid)
	return -INF

func snap(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path("res://../shots/%s.png" % name))

func run(actors: Node3D, nat: Node3D) -> void:
	a = actors
	nature = nat
	_loop_pre()
	await frames(30)
	var p: CharacterBody3D = a.player
	# 1. 穿過城門
	await tp(0, 66)
	await hold(["move_forward", "run"], 200)
	check("穿過城門", p.global_position.z < 52.0, p.global_position)
	loop_gate_idx = a.get_parent().fog.idx
	# 2. 門洞側牆擋得住（裡面往右走）
	await tp(1.0, 58)
	await hold(["move_right", "run"], 90)
	check("門洞側牆擋住", p.global_position.x < 2.2 and p.global_position.x > 1.0, p.global_position)
	# 3. 城牆擋得住（城外往北撞牆）
	await tp(-16, 66)
	await hold(["move_forward", "run"], 150)
	var r := Vector2(p.global_position.x, p.global_position.z).length()
	check("城牆擋住", r > 54.0, "r=%.2f" % r)
	# 4. 撞牆時不原地跑、有晃動
	a.shake = 0.0
	Input.action_press("move_forward"); Input.action_press("run")
	await frames(20)
	var anim_wall: String = a.player_anim.current_animation
	Input.action_release("move_forward"); Input.action_release("run")
	check("撞牆不原地跑", anim_wall == "idle", anim_wall)
	# 5. 走在草上：有草屑、推草資料有更新
	await tp(22, 84, 1.2)
	await hold(["move_forward", "run"], 40)
	var blades: int = a.fx.pools.blade.list.size()
	check("踏草有草屑", blades > 0, blades)
	check("腳印會更新", a.trail.size() > 0, a.trail.size())
	await snap("test_grass_run")
	# 6. 路上：揚塵
	await tp(0, 68)
	await frames(30)
	await hold(["move_forward", "run"], 40)
	check("路上有揚塵", a.fx.pools.dust.list.size() > 0)
	await snap("test_road_run")
	# 7. 撞村民：有反彈且不會穿過去
	var d: Dictionary = a.villagers[0]
	var n: Node3D = d.node
	var from: Vector3 = n.global_position + n.global_basis.z * 2.5
	var ang := atan2(from.x - n.global_position.x, from.z - n.global_position.z)
	await tp(from.x, from.z, ang)
	await hold(["move_forward", "run"], 40)
	var dist := Vector2(p.global_position.x - n.global_position.x, p.global_position.z - n.global_position.z).length()
	check("撞村民被擋開", dist > 0.5, "dist=%.2f" % dist)
	check("村民有反應", d.bump.length() > 0.001 or d.bump_v.length() > 0.001 or d.spin > 0.0, d.spin)
	# 8. 三段連擊
	await tp(0, 68)
	var seen := {}
	a._start_attack(0)
	for i in 110:
		await get_tree().physics_frame
		seen[a.attack_swing] = true
		if a.attacking and a.attack_t > 0.3:
			a.attack_queued = a.attack_swing < 2
		if i == 16:
			await snap("test_swing")
	check("三段連擊", seen.size() == 3, seen.keys())
	check("揮完結束", not a.attacking)
	check("劍在手上", a.sword_hand.visible and not a.sword_back.visible)
	await frames(180)
	check("收回背上", a.sword_back.visible and not a.sword_hand.visible)
	# 9. 打擊感：卡肉只停當事人、第三擊最重、音效和鏡頭都有反應
	var stops := []
	for swing in [0, 2]:
		from = n.global_position + n.global_basis.z * 1.4
		ang = atan2(from.x - n.global_position.x, from.z - n.global_position.z)
		await tp(from.x, from.z, ang)
		a._start_attack(swing)
		var before_soft: int = a.sfx.played.hit_soft + a.sfx.played.hit_heavy
		while a.stop_left <= 0.0 and a.attacking:
			await get_tree().physics_frame
		check("砍到村民觸發卡肉", a.stop_left > 0.0, swing)
		check("命中音效", a.sfx.played.hit_soft + a.sfx.played.hit_heavy == before_soft + 1)
		check("命中後鏡頭內縮", a.camera.fov < 59.5, a.camera.fov)
		var t0: float = a.attack_t
		check("受擊有骨架動作", d.react != null and d.react.amount > 0.5 and not d.react.ids.values().has(-1), d.react.ids if d.react else null)
		var n_frames := 0
		while a.stop_left > 0.0:
			await get_tree().physics_frame
			n_frames += 1
		stops.append(n_frames)
		check("卡肉中揮劍定住", is_equal_approx(a.attack_t, t0), a.attack_t)
		check("世界沒有被減速", is_equal_approx(Engine.time_scale, 1.0), Engine.time_scale)
		await frames(3)
		check("卡肉後被擊退", d.bump.length() > 0.01 or d.bump_v.length() > 0.1, d.bump)
		check("卡肉後揮劍繼續", a.attack_t > t0)
		while a.attacking:
			await get_tree().physics_frame
		await frames(45)
	check("第三擊卡肉較長", stops[1] > stops[0] and stops[0] >= 2 and stops[1] <= 10, stops)
	check("閃白結束", d.flash <= 0.0)
	check("受擊動作收回", d.react.amount < 0.05, d.react.amount)
	check("鏡頭視野回復", absf(a.camera.fov - 60.0) < 0.1, a.camera.fov)
	# 揮空：有風聲，沒有卡肉
	await tp(24, 90, 0.0)
	var w: int = a.sfx.played.whoosh
	var h0: int = a.sfx.played.hit_hard + a.sfx.played.hit_soft
	a._start_attack(0)
	var any_stop := false
	while a.attacking:
		await get_tree().physics_frame
		any_stop = any_stop or a.stop_left > 0.0
	check("揮空有風聲", a.sfx.played.whoosh == w + 1)
	check("揮空不卡肉", not any_stop, "%d %s" % [a.sfx.played.hit_hard + a.sfx.played.hit_soft - h0, a.player.global_position])
	# 10. 騎乘時不能揮劍的情況與上下坐騎
	await tp(0, 68)
	a._toggle_mount()
	await hold(["move_forward"], 30)
	check("騎乘可移動", a.mounted and p.global_position.z < 67.5, p.global_position)
	a._toggle_mount()
	await frames(10)
	check("下坐騎", not a.mounted)
	# 11. 世界邊界：跑不出去，會沿著邊界滑
	# 外圈山坡太陡，走路到不了邊界，所以直接放到界外，再從界線上往外跑
	await tp(0, 310, PI)
	var edge := Vector2(p.global_position.x, p.global_position.z).length()
	check("界外會被拉回", edge <= a.WORLD_R + 0.05, "r=%.2f" % edge)
	await tp(0, a.WORLD_R, PI)
	var max_r := 0.0
	Input.action_press("move_forward"); Input.action_press("run")
	for i in 40:
		await get_tree().physics_frame
		max_r = maxf(max_r, Vector2(p.global_position.x, p.global_position.z).length())
	Input.action_release("move_forward"); Input.action_release("run")
	check("世界邊界擋住", max_r <= a.WORLD_R + 0.05, "max r=%.2f" % max_r)
	# 12. 掉到地形下會回出生點
	p.global_position.y = a.FALL_Y - 5.0
	await frames(4)
	check("掉出地形會回來", p.global_position.y > a.FALL_Y, p.global_position)
	# 13. 平地、緩坡、山腰各轉一圈，鏡頭仰到底加晃動，都要在地面上
	var lowest := INF
	var lowest_body := INF
	var low_at := Vector3.ZERO
	var spots := [Vector2(0, 30), Vector2(22, 84), Vector2(120, 90), Vector2(190, 150), Vector2(-160, 150), Vector2(0, 290)]
	for spot: Vector2 in spots:
		await tp(spot.x, spot.y)
		a.pitch = 0.4
		for i in 16:
			a.yaw = TAU * i / 16.0
			a.shake = 1.0
			await frames(3)
			var c: Camera3D = a.camera
			var eye := c.global_position + c.global_basis.y * c.v_offset + c.global_basis.x * c.h_offset
			var g := eye.y - terrain_y(eye.x, eye.z)
			if g < lowest:
				lowest = g
				low_at = eye
			lowest_body = minf(lowest_body, c.global_position.y - terrain_y(c.global_position.x, c.global_position.z))
	check("鏡頭不穿地", lowest >= 0.2, "含晃動最低 %.2f m，不含晃動 %.2f m @ %s" % [lowest, lowest_body, low_at])
	a.pitch = -0.25
	# 11. 砍草、揮劍的風、敵人受擊
	await tp(24, 90, 0.876)
	var cut_before: int = a.nature.cover_cut.size()
	a._start_attack(0)
	while a.attacking:
		await get_tree().physics_frame
	check("砍草有削短", a.nature.cover_cut.size() > cut_before, a.nature.cover_cut.size())
	var cut_id: int = a.nature.cover_cut.keys()[0]
	var cut_mm: MultiMesh = a.nature.cover_mms[cut_id >> 24]
	var cut_i: int = cut_id & 0xFFFFFF
	var full_h: float = a.nature.cover_cut[cut_id].xf.basis.y.length()
	check("被砍的草變矮", cut_mm.get_instance_transform(cut_i).basis.y.length() < 0.2, full_h)
	a.nature.cover_cut[cut_id].t = 3.9
	await frames(20)
	check("草會長回來", absf(cut_mm.get_instance_transform(cut_i).basis.y.length() - full_h) < 0.001 and not a.nature.cover_cut.has(cut_id))
	var fog_n: Node3D = a.get_parent().fog
	check("揮劍帶起風", fog_n.gusts.size() > 0, fog_n.gusts.size())
	await frames(int(4.2 * Engine.physics_ticks_per_second))
	check("霧會補回來", fog_n.gusts.is_empty(), fog_n.gusts.size())
	var en: Dictionary = a.enemies[0]
	var en_n: Node3D = en.node
	await tp(en_n.global_position.x, en_n.global_position.z + 1.4, 0.0)
	a._start_attack(0)
	while a.stop_left <= 0.0 and a.attacking:
		await get_tree().physics_frame
	check("打得到敵人", en.stun > 0.0)
	await frames(10)
	check("敵人播受擊動作", en.anim.current_animation == "Hit_A", en.anim.current_animation)
	await frames(90)
	check("敵人回到待機", en.anim.current_animation == "Idle_Combat", en.anim.current_animation)
	# 12. 跳起下劈：空中才能用、落地範圍命中、霧有衝擊波
	await frames(60)
	check("地上不能下劈", not a._can_plunge())
	await tp(en_n.global_position.x + 1.2, en_n.global_position.z + 0.8, 0.9)
	await hold(["jump"], 2)
	await frames(10)
	check("空中可以下劈", a._can_plunge())
	var cut_n: int = a.nature.cover_cut.size()
	var hit_before: float = en.stun
	a._start_plunge()
	var top_y: float = p.global_position.y
	while a.plunge == 1:
		await get_tree().physics_frame
		top_y = maxf(top_y, p.global_position.y)
	check("下劈先往上蹬", top_y > terrain_y(p.global_position.x, p.global_position.z) + 1.0, top_y)
	var dive_guard := 0
	while a.plunge == 2 and dive_guard < 120:
		dive_guard += 1
		await get_tree().physics_frame
	check("俯衝很快落地", dive_guard < 40, dive_guard)
	check("落地卡肉", a.stop_left > 0.0)
	check("落地打到周圍的敵人", en.stun > 0.0 and en.stun != hit_before, en.stun)
	check("落地砍掉一圈草", a.nature.cover_cut.size() >= cut_n)
	check("落地產生衝擊波", fog_n.blasts.size() == 1, fog_n.blasts.size())
	await frames(int(7.0 * Engine.physics_ticks_per_second))
	check("衝擊波結束", fog_n.blasts.is_empty(), fog_n.blasts.size())
	check("下劈收招", not a.attacking and a.plunge == 0)
	# 13. 小光靈：跟隨、不穿牆、注意敵人、瞬移跟上、光會閃動
	var wsp: Node3D = a.wisp
	await tp(0, 84, 0.0)
	await frames(20)
	var far := 0.0
	var energies := {}
	for i in 90:
		Input.action_press("move_forward")
		Input.action_press("run")
		await get_tree().physics_frame
		if wsp.focus == null and wsp.leash <= wsp.REST_LEASH:   # 路上遇到村民會飛過去，這不算跟丟
			far = maxf(far, wsp.global_position.distance_to(wsp._anchor()))
		energies[snappedf(wsp.light.light_energy, 0.01)] = true
	Input.action_release("move_forward")
	Input.action_release("run")
	check("光靈跟著跑", far <= wsp.REST_LEASH + 0.05, far)
	check("光靈的光會閃動", energies.size() > 20, energies.size())
	await tp(1.0, 58, -PI / 2.0)
	var through := 0
	for i in 150:
		Input.action_press("move_forward")
		await get_tree().physics_frame
		var ws: Vector3 = wsp.global_position
		if wsp._clear(wsp._anchor(), ws) != ws:
			through += 1
	Input.action_release("move_forward")
	check("光靈不穿牆", through == 0, through)
	await frames(30)
	var ep: Vector3 = en_n.global_position
	await tp(ep.x + 4.0, ep.z + 3.0, atan2(4.0, 3.0))
	var idle_blue: float = wsp.tint.b
	await frames(90)
	check("光靈注意到敵人", wsp.focus == en_n, wsp.focus)
	check("靠近敵人時換色", wsp.tint.b > idle_blue + 0.2, wsp.tint)
	check("光靈飛到敵人旁邊", wsp.global_position.distance_to(ep + Vector3.UP * wsp.FOE_HEAD) < 1.6, wsp.global_position)
	await tp(0, 110, 0.0)
	await frames(30)
	check("瞬移後光靈跟上", wsp.global_position.distance_to(wsp._anchor()) < wsp.REST_LEASH, wsp.global_position)
	check("離開後不再注意", wsp.focus == null, wsp.focus)
	# 14. 天氣：雨天開關、地面變濕、切回晴天全部復原
	var main_n: Node = a.get_parent()
	fog_n.apply(fog_n.RAIN)
	await frames(30)
	var sky_m: ShaderMaterial = main_n.env.sky.sky_material
	check("雨天下雨", fog_n.rain.drops.emitting and fog_n.rain.drops.visible)
	check("雨天有雨聲", fog_n.rain.audio.playing)
	check("雨天烏雲", sky_m.get_shader_parameter("storm") == 1.0)
	check("雨天地面變濕", main_n.wet == 1.0 and main_n.wet_shaders.size() > 1, main_n.wet_shaders.size())
	fog_n.apply(fog_n.RAIN + 1)
	await frames(120)
	check("切回晴天雨停", not fog_n.rain.drops.emitting and fog_n.idx == 0, fog_n.idx)
	check("雨聲停止", not fog_n.rain.audio.playing)
	check("地面變乾", main_n.wet == 0.0 and sky_m.get_shader_parameter("storm") == 0.0)
	# 15. 出招方向：跟方向鍵、沒按維持面向、前方有骷髏輕度轉向
	await tp(0, 68, 0.0)
	Input.action_press("move_right")
	var face_r: float = a._attack_facing()
	Input.action_release("move_right")
	check("按右鍵往右砍", absf(angle_difference(face_r, -PI / 2.0)) < 0.01, face_r)
	a.player.rotation.y = 1.0
	check("沒按方向維持面向", absf(angle_difference(a._attack_facing(), 1.0)) < 0.01)
	a._start_attack(0, a._attack_facing())
	check("出招轉向指定方向", absf(angle_difference(a.player.rotation.y, 1.0)) < 0.01, a.player.rotation.y)
	while a.attacking:
		await get_tree().physics_frame
	ep = en_n.global_position
	await tp(ep.x + 0.8, ep.z + 2.2, 0.0)
	var to_en: Vector3 = en_n.global_position - a.player.global_position
	var aim: float = a._attack_facing()
	check("前方骷髏自動修正", absf(angle_difference(aim, atan2(-to_en.x, -to_en.z))) < 0.01, aim)
	a.player.rotation.y = PI
	check("背後骷髏不修正", absf(angle_difference(a._attack_facing(), PI)) < 0.01)
	# 16. 鏡頭：滾輪縮放、拉到底進第一人稱、V 切換
	await tp(0, 68, 0.0)
	a._set_first_person(false)   # 桌面上的視窗可能收到真的滾輪事件，先重設
	a.cam_dist = 5.5
	var wheel := func(up: bool) -> void:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		ev.pressed = true
		a._unhandled_input(ev)
	for i in 5:
		wheel.call(true)
	check("滾輪拉近到最近", absf(a.cam_dist - a.CAM_MIN) < 0.01 and not a.first_person, a.cam_dist)
	wheel.call(true)
	await frames(60)
	check("再滾進第一人稱", a.first_person and a.cam_cur < 0.05 and a.body_hidden, a.cam_cur)
	var eye_y: float = a.camera.global_position.y - a.player.global_position.y
	check("第一人稱在眼睛高度", eye_y > 0.9 and eye_y < 1.6, eye_y)
	await snap("test_first_person")
	a._start_attack(0, a._attack_facing())
	var sword_seen := false
	for i in 40:
		await frames(1)
		var cam: Camera3D = a.camera
		if not sword_seen and a.sword_hand.visible and cam.is_position_in_frustum(a.sword_tip.global_position):
			sword_seen = true
			await snap("test_fp_swing")
	var sword_mesh: GeometryInstance3D = a.sword_hand.find_children("*", "GeometryInstance3D", true, false)[0]
	check("第一人稱揮劍看得到劍", sword_seen and sword_mesh.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	await frames(60)
	wheel.call(false)
	await frames(60)
	check("滾回第三人稱", not a.first_person and absf(a.cam_cur - a.CAM_MIN) < 0.05 and not a.body_hidden, a.cam_cur)
	for i in 12:
		wheel.call(false)
	check("滾輪拉遠有上限", absf(a.cam_dist - a.CAM_MAX) < 0.01, a.cam_dist)
	var vk := InputEventKey.new()
	vk.keycode = KEY_V
	vk.pressed = true
	a._unhandled_input(vk)
	check("V 切第一人稱", a.first_person)
	a._unhandled_input(vk)
	check("V 切回第三人稱", not a.first_person)
	a.cam_dist = 5.5
	await frames(60)
	await _loop_tests()
	print("SELFTEST done fails=", fails)
	get_tree().quit()

# ======================================================================
# 巡夜點燈（SELFTEST=1 接在舊案例之後；SELFTEST=loop 只跑這段）
# ======================================================================
var loop_flags_off := false     # run() 一開始記下：舊測試期間 AI 與傷害是關的
var loop_save_existed := false  # run() 一開始記下：正式存檔是否存在
var loop_save_sig := ""         # 正式存檔原本的 md5＋修改時間（不存在時是空字串）
var loop_idx0 := -1             # run() 一開始的天氣
var loop_gate_idx := -1         # 舊測試 1 穿過城門後的天氣
var n_died := 0
var n_ko := 0
var n_trip := 0
var n_lit := 0
var last_lit := -1

func _loop_pre() -> void:
	loop_flags_off = not a.ai_enabled and not a.damage_enabled
	loop_save_existed = FileAccess.file_exists("user://save.json")
	loop_save_sig = _save_sig()
	loop_idx0 = a.get_parent().fog.idx

## SELFTEST=loop：只跑巡夜點燈的測試（搭配 WISP=0）；城門那段自己走一次
func run_loop_only(actors: Node3D, nat: Node3D) -> void:
	a = actors
	nature = nat
	_loop_pre()
	await frames(30)
	await tp(0, 66)
	await hold(["move_forward", "run"], 200)
	loop_gate_idx = a.get_parent().fog.idx
	await _loop_tests()
	print("SELFTEST done fails=", fails)
	get_tree().quit()

## 正式存檔的指紋：存在與否、md5、修改時間都要一樣才算沒動到
func _save_sig() -> String:
	var f := "user://save.json"
	if not FileAccess.file_exists(f):
		return ""
	return "%s@%d" % [FileAccess.get_md5(f), FileAccess.get_modified_time(f)]

func _save_untouched() -> bool:
	return FileAccess.file_exists("user://save.json") == loop_save_existed and _save_sig() == loop_save_sig

func _on_died(_d: Dictionary) -> void:
	n_died += 1

func _on_ko() -> void:
	n_ko += 1

func _on_trip(_b: int, _l: int, _f: bool) -> void:
	n_trip += 1

func _on_lit(i: int) -> void:
	n_lit += 1
	last_lit = i

## HUD 在 _process 更新；畫面慢時幾個 physics frame 才跑一次 process，讀 HUD 前要等真正的畫面幀
func pframes(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func secs(t: float) -> void:
	await frames(int(t * Engine.physics_ticks_per_second))

func xz(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)

## 讓玩家站在 d 的正前方 dist 公尺、面向它
func face_enemy(d: Dictionary, dist: float) -> float:
	var n: Node3D = d.node
	var fwd := Vector3(sin(n.rotation.y), 0.0, cos(n.rotation.y))
	var from: Vector3 = n.global_position + fwd * dist
	var ang := atan2(from.x - n.global_position.x, from.z - n.global_position.z)
	await tp(from.x, from.z, ang)
	return ang

## 玩家面向 d 時的出招方向
func aim_at(d: Dictionary) -> float:
	var to: Vector3 = (d.node as Node3D).global_position - a.player.global_position
	return atan2(-to.x, -to.z)

func swing_once(face: float) -> void:
	a._start_attack(0, face)
	while a.attacking:
		await get_tree().physics_frame

func plunge_once() -> void:
	await hold(["jump"], 2)
	await frames(10)
	a._start_plunge()
	var guard := 0
	while a.plunge != 0 and guard < 180:
		guard += 1
		await get_tree().physics_frame
	while a.attacking:
		await get_tree().physics_frame

func _loop_tests() -> void:
	var main_n: Node = a.get_parent()
	var lp: Node3D = main_n.lamps
	var pg: Node = main_n.progress
	var hud: CanvasLayer = main_n.hud
	var fog_n: Node3D = main_n.fog
	var p: CharacterBody3D = a.player
	a.enemy_died.connect(_on_died)
	a.player_knocked_out.connect(_on_ko)
	pg.trip_ended.connect(_on_trip)
	lp.lamp_lit.connect(_on_lit)

	# ---------- 舊模式隔離 ----------
	check("巡夜：舊測試期間 AI 與傷害關閉", loop_flags_off)
	var intact := true
	for k in 3:
		var e: Dictionary = a.enemies[k]
		intact = intact and not e.dead and is_equal_approx(e.hp, e.hp_max)
	check("巡夜：原本三隻沒死也沒扣血", intact)
	check("巡夜：穿城門不切天氣", loop_gate_idx == loop_idx0 and not pg.weather_enabled, "%d→%d" % [loop_idx0, loop_gate_idx])
	check("巡夜：舊測試不寫正式存檔", _save_untouched())
	check("巡夜：舊模式 HUD 隱藏", not hud.visible)
	var at_home := true
	for k in 3:
		var e0: Array = a.ENEMIES[k]
		at_home = at_home and xz((a.enemies[k].node as Node3D).global_position).distance_to(Vector2(e0[1], e0[2])) < 0.5
	check("巡夜：原本三隻在原位、營地數量正確", at_home and a.enemies.size() == 3 + 3 * lp.lamps_total, a.enemies.size())

	a.ai_enabled = true
	a.damage_enabled = true
	pg.reset()
	hud.visible = true
	a.invuln_t = 999.0   # 不是在測受傷的段落一律無敵，避免營地骷髏干擾

	# ---------- 燈的擺放 ----------
	check("燈有三盞", lp.lamps_total == 3, lp.lamps_total)
	var place_ok := true
	var place_info := []
	for L in lp.lamps:
		var lpos: Vector3 = L.pos
		var q := xz(lpos)
		for s in lp.LEGACY_SPOTS:
			if q.distance_to(s) < 25.0:
				place_ok = false
				place_info.append("legacy %s" % q)
		for L2 in lp.lamps:
			if L2 != L and q.distance_to(xz(L2.pos)) < 40.0:
				place_ok = false
				place_info.append("近 %s" % q)
		if main_n._on_road_or_building(q):
			place_ok = false
			place_info.append("路上 %s" % q)
		var ty := terrain_y(lpos.x, lpos.z)
		if absf(lpos.y - ty) >= 0.4:
			place_ok = false
			place_info.append("高差 %.2f" % (lpos.y - ty))
	check("燈的位置避開舊測試點、道路、彼此分開、貼地", place_ok, place_info)
	var camp_ok := true
	for L in lp.lamps:
		var ce: Array = a.camp_enemies(L.i)
		camp_ok = camp_ok and ce.size() == 3
		for e in ce:
			camp_ok = camp_ok and xz((e.node as Node3D).global_position).distance_to(xz(L.pos)) < 8.0
	check("每營三隻骷髏圍在燈旁", camp_ok)

	# ---------- 骷髏血量與死亡（營地 0；AI 暫時關掉讓骷髏站著不動） ----------
	a.ai_enabled = false
	var c0: Array = a.camp_enemies(0)
	var w: Dictionary = c0[0]
	await frames(5)
	await face_enemy(w, 1.4)
	var hp0: float = w.hp
	await swing_once(aim_at(w))
	check("揮劍扣骷髏血", absf((hp0 - w.hp) - 1.0 * a.sword_damage_mult) < 0.01, "%.2f→%.2f" % [hp0, w.hp])
	n_died = 0
	var size0: int = a.enemies.size()
	for k in 12:
		if w.dead:
			break
		await frames(20)
		await face_enemy(w, 1.4)
		await swing_once(aim_at(w))
	check("骷髏被打死", w.dead and n_died == 1, "hp=%.2f died=%d" % [w.hp, n_died])
	await secs(a.DEATH_HIDE + 1.5)
	var wn: Node3D = w.node
	check("屍體沉下後隱藏、節點保留", is_instance_valid(wn) and not wn.visible and a.enemies.size() == size0 and w.ai == "dead", w.ai)
	# 死後的迴圈都安全
	var corpse: Vector3 = wn.global_position
	var cdir := Vector3(sin(wn.rotation.y), 0.0, cos(wn.rotation.y))
	var cp := corpse + cdir * 1.4
	await tp(cp.x, cp.z, atan2(cdir.x, cdir.z))
	await swing_once(atan2(cdir.x, cdir.z))
	var st_swing: float = w.stun
	await tp(corpse.x + 0.6, corpse.z, 0.0)
	await plunge_once()
	check("揮劍與下劈都不碰屍體", st_swing == 0.0 and w.stun == 0.0, "%.3f %.3f" % [st_swing, w.stun])
	var c2 := corpse + cdir * 2.0
	await tp(c2.x, c2.z, 0.0)
	var face_off := atan2(cdir.x, cdir.z) + 0.4   # 屍體在前方 0.4 rad 內，活的會被自動修正
	p.rotation.y = face_off
	check("出招不瞄準屍體", absf(angle_difference(a._attack_facing(), face_off)) < 0.01)
	# 踩過屍體位置 vs 空地：位移要一樣
	var walk := func(sx: float, sz: float) -> float:
		await tp(sx, sz, atan2(cdir.x, cdir.z))
		var st: Vector3 = p.global_position
		await hold(["move_forward"], 20)
		return xz(p.global_position - st).length()
	var c1 := corpse + cdir * 0.5
	var d_corpse: float = await walk.call(c1.x, c1.z)
	var side := Vector3(cdir.z, 0.0, -cdir.x) * 6.0
	var d_free: float = await walk.call(c1.x + side.x, c1.z + side.z)
	check("屍體不推人", absf(d_corpse - d_free) < 0.08, "%.2f vs %.2f" % [d_corpse, d_free])
	check("光靈不盯屍體", a.wisp == null or a.wisp.focus != wn)

	# ---------- 燐火 ----------
	var m1: Dictionary = c0[1]
	await face_enemy(m1, 1.0)
	await secs(1.0)
	var em0: int = a.embers
	a.kill_enemy(m1)
	var got := false
	var pulsed: bool = a.wisp == null   # WISP=0 時沒有光靈可量，只驗收到
	for k in int(4.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		if a.wisp and a.wisp.pulse_k > 0.3:
			pulsed = true
		if a.embers - em0 >= 2 and a.orbs.is_empty():
			got = true
			break
	if a.wisp and a.wisp.pulse_k > 0.3:
		pulsed = true
	check("燐火被收走（有光靈時飛向光靈）", got and pulsed and a.embers - em0 == 2, "%d pulse=%s" % [a.embers - em0, pulsed])
	a.orbs_use_wisp = false
	var m2: Dictionary = c0[2]
	await face_enemy(m2, 1.0)
	var m2p: Vector3 = (m2.node as Node3D).global_position
	em0 = a.embers
	a.kill_enemy(m2)
	await tp(m2p.x + 10.0, m2p.z, 0.0)
	await secs(2.0)
	check("沒光靈：離太遠燐火不會飛過來", a.embers == em0 and a.orbs.size() > 0, "%d %d" % [a.embers - em0, a.orbs.size()])
	await tp(m2p.x + 0.8, m2p.z, 0.0)
	got = false
	for k in int(2.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		if a.embers - em0 >= 2:
			got = true
			break
	check("沒光靈：走近才收到燐火", got and a.embers - em0 == 2, a.embers - em0)
	a.orbs_use_wisp = true

	# ---------- 重生 ----------
	await tp(xz(w.home).x + 12.0, xz(w.home).y, 0.0)
	a.respawn_min_dist = 0.0
	w.respawn_t = 0.1
	var saw_rise := false
	var revived := false
	var rev_dist := INF
	for k in int(3.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		saw_rise = saw_rise or w.ai == "rise"
		if not w.dead:
			revived = true
			rev_dist = xz((w.node as Node3D).global_position).distance_to(xz(w.home))
			break
	check("骷髏重生", revived and saw_rise and is_equal_approx(w.hp, w.hp_max) and rev_dist < 1.0 and wn.visible, "rise=%s d=%.2f" % [saw_rise, rev_dist])
	a.respawn_min_dist = 18.0
	# 營地 0 剩下兩隻屍體不要再起來干擾後面的測試
	for e in c0:
		if e.dead:
			e.respawn = false
			e.respawn_t = -1.0

	# ---------- AI（營地 1，只留帶刀的那隻） ----------
	a.ai_enabled = true
	var c1e: Array = a.camp_enemies(1)
	var g: Dictionary = c1e[0]
	for k in [1, 2]:
		a.kill_enemy(c1e[k], false)
		c1e[k].respawn = false
	var gh: Vector3 = g.home
	var gf := Vector3(sin(float(g.base)), 0.0, cos(float(g.base)))
	var ps := gh + gf * 7.0
	await tp(ps.x, ps.z, atan2(gf.x, gf.z))
	var d0 := xz((g.node as Node3D).global_position).distance_to(xz(p.global_position))
	var saw_chase := false
	for k in int(2.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		saw_chase = saw_chase or g.ai == "chase"
	var d1 := xz((g.node as Node3D).global_position).distance_to(xz(p.global_position))
	check("骷髏發現玩家並靠近", saw_chase and d0 - d1 >= 2.0, "%.2f→%.2f" % [d0, d1])
	# 先預備才傷害
	a.invuln_t = 0.0
	a.refill_light()
	var lt0: float = a.light
	var t_w := -1.0
	var t_h := -1.0
	var tt := 0.0
	for k in int(8.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		tt += 1.0 / Engine.physics_ticks_per_second
		if t_w < 0.0 and g.ai == "windup":
			t_w = tt
		if a.light < lt0:
			t_h = tt
			break
	check("骷髏先預備才打中", t_w >= 0.0 and t_h - t_w >= a.WINDUP * 0.9, "windup %.2f hit %.2f" % [t_w, t_h])
	check("打中扣光量", absf((lt0 - a.light) - float(g.dmg)) < 0.01, lt0 - a.light)
	# 打斷：預備 0.2 s 時砍牠
	var interrupted := false
	var saw_stagger := false
	var light_drop := false
	for k in int(8.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		if g.ai == "windup" and g.ai_t >= 0.2:
			a.invuln_t = 0.0
			a._start_attack(0, aim_at(g))
			var lt1: float = a.light
			for j in int(1.2 * Engine.physics_ticks_per_second):
				await get_tree().physics_frame
				saw_stagger = saw_stagger or g.ai == "stagger"
				light_drop = light_drop or a.light < lt1
			interrupted = true
			break
	check("出手前被砍會中斷、不扣光量", interrupted and saw_stagger and not light_drop, "%s %s %s" % [interrupted, saw_stagger, light_drop])
	# 回家
	a.invuln_t = 999.0
	var away := gh - gf * 20.0
	await tp(away.x, away.z, 0.0)
	var saw_ret := false
	var home_ok := false
	for k in int(6.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		saw_ret = saw_ret or g.ai == "return"
		if saw_ret and xz((g.node as Node3D).global_position).distance_to(xz(gh)) < 1.5:
			home_ok = true
			break
	check("追太遠會回家", saw_ret and home_ok, xz((g.node as Node3D).global_position).distance_to(xz(gh)))
	# 多隻圍攻：同一時間最多一隻在出招，開始預備的時間要錯開
	for k in [1, 2]:
		a.revive_enemy(c1e[k])
	await secs(2.8)
	var gs := gh + gf * 2.0
	await tp(gs.x, gs.z, atan2(-gf.x, -gf.z))
	a.invuln_t = 999.0
	var max_strike := 0
	var n_windup := 0
	var min_gap := INF
	var last_w := -INF
	var prev_ai := {}
	tt = 0.0
	for k in int(7.0 * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		tt += 1.0 / Engine.physics_ticks_per_second
		a.invuln_t = 999.0
		var ns := 0
		for e in c1e:
			if e.ai == "strike":
				ns += 1
			if e.ai == "windup" and prev_ai.get(e.node, "") != "windup":
				n_windup += 1
				min_gap = minf(min_gap, tt - last_w)
				last_w = tt
			prev_ai[e.node] = e.ai
		max_strike = maxi(max_strike, ns)
	check("多隻骷髏不同時出手", n_windup >= 3 and max_strike <= 1 and min_gap >= a.WINDUP_GAP * 0.9, "windups=%d strike=%d gap=%.2f" % [n_windup, max_strike, min_gap])
	for k in [1, 2]:
		a.kill_enemy(c1e[k], false)
		c1e[k].respawn = false
		c1e[k].respawn_t = -1.0

	# ---------- 光量 ----------
	await tp(0, 30, 0.0)
	await frames(5)
	a.light = 50.0
	await secs(a.LIGHT_REGEN_DELAY + 2.0)
	check("光量會慢慢回復", a.light >= 50.0 + a.LIGHT_REGEN * 1.5, a.light)
	# 歸零送回城門
	await tp(0, 75, 0.0)
	await frames(5)
	pg.start_trip()
	a.embers = 0
	a.add_embers(11)
	var bank0: int = pg.bank
	n_ko = 0
	n_trip = 0
	a.invuln_t = 0.0
	a.hurt_player(9999.0, p.global_position)
	check("光量歸零觸發一次", n_ko == 1, n_ko)
	check("送回城門、光量補滿", xz(p.global_position).distance_to(xz(a.gate_return)) < 1.0 and is_equal_approx(a.light, a.light_max), p.global_position)
	var lt: Dictionary = pg.last_trip
	check("歸零燐火掉一半、其餘入庫", pg.bank - bank0 == 6 and a.embers == 0 and pg.state == "town"
		and int(lt.get("banked", -1)) == 6 and int(lt.get("lost", -1)) == 5 and lt.get("failed", false) == true, "%d %s" % [pg.bank - bank0, lt])
	await frames(30)
	check("歸零不重複結算", n_trip == 1, n_trip)
	# WISP=0 路徑（同一程序內模擬）
	var wsp = a.wisp
	a.wisp = null
	a.invuln_t = 0.0
	a.refill_light()
	a.hurt_player(10.0, p.global_position + Vector3(1, 0, 0))
	var hurt_ok: bool = is_equal_approx(a.light, a.light_max - 10.0)
	a.hurt_since = 10.0
	await secs(1.0)
	var regen_ok: bool = a.light > a.light_max - 10.0 + a.LIGHT_REGEN * 0.8
	em0 = a.embers
	a.spawn_orbs(p.global_position + Vector3.UP * 1.2, 3)
	await secs(3.0)
	check("沒有光靈時光量與燐火照常", hurt_ok and regen_ok and a.embers - em0 == 3 and a.orbs.is_empty(), "%s %s %d" % [hurt_ok, regen_ok, a.embers - em0])
	a.wisp = wsp
	a.invuln_t = 999.0

	# ---------- 點燈與清霧（營地 2） ----------
	a.ai_enabled = false
	var L2d: Dictionary = lp.lamps[2]
	var lpos2: Vector3 = L2d.pos
	var toward := (Vector3(0, 0, 0) - lpos2)
	toward.y = 0.0
	toward = toward.normalized()
	var stand := lpos2 + toward * 2.0
	await tp(stand.x, stand.z, atan2(toward.x, toward.z))   # 背對城、面向燈
	n_lit = 0
	await hold(["interact"], 2)
	var pr: Dictionary = lp.get_prompt(p.global_position)
	check("營地還有骷髏時點不亮", not L2d.lit and not pr.is_empty() and pr.ok == false and pr.count > 0, pr)
	for e in a.camp_enemies(2):
		a.kill_enemy(e, false)
	await frames(2)
	# 甦醒中（ai == "rise"）也算活著：點不亮；燈亮（關掉重生）時會被收回去
	var c2r: Array = a.camp_enemies(2)
	var riser: Dictionary = c2r[0]
	a.revive_enemy(riser)
	n_lit = 0
	await hold(["interact"], 2)
	var pr_r: Dictionary = lp.get_prompt(p.global_position)
	var deny_rise: bool = not L2d.lit and n_lit == 0 and a.camp_alive(2) == 1 and not pr_r.is_empty() and pr_r.ok == false and pr_r.count == 1
	a.set_camp_respawn(2, false)
	var buried: bool = riser.dead and riser.ai == "dead" and not (riser.node as Node3D).visible and a.camp_alive(2) == 0
	await secs(a.RISE_TIME + 0.5)
	buried = buried and riser.dead and a.camp_alive(2) == 0
	check("甦醒中的骷髏擋住點燈、燈亮時收回", deny_rise and buried, "%s %s %s" % [deny_rise, buried, pr_r])
	a.set_camp_respawn(2, true)
	for e in c2r:
		e.respawn_t = -1.0
	n_lit = 0
	em0 = a.embers
	await hold(["interact"], 2)
	var ol: OmniLight3D = L2d.light
	check("清光後按 E 點亮", L2d.lit and lp.lamps_lit == 1 and n_lit == 1 and last_lit == 2 and ol != null and ol.is_visible_in_tree() and ol.light_energy > 0.0, "%s %d %d" % [L2d.lit, lp.lamps_lit, n_lit])
	await secs(3.0)
	var cz = fog_n.mat.get_shader_parameter("clear_zone")
	var czw: float = cz[0].w if cz != null and cz.size() > 0 else -1.0
	check("點燈後那一區霧清開", fog_n.clear_at(lpos2 + Vector3.UP * 2.0) > 0.99 and fog_n.clear_at(lpos2 + Vector3(40, 0, 0)) == 0.0 and absf(czw - lp.CLEAR_R) < 0.01, czw)
	a.cam_dist = 7.0
	await frames(30)
	await snap("test_loop_lamp")
	var bonus_ok := false
	for k in int(1.0 * Engine.physics_ticks_per_second):
		if a.embers - em0 >= lp.LAMP_BONUS:
			bonus_ok = true
			break
		await get_tree().physics_frame
	check("點燈獎勵燐火", bonus_ok and a.embers - em0 == lp.LAMP_BONUS, a.embers - em0)
	a.respawn_min_dist = 0.0
	for e in a.camp_enemies(2):
		e.respawn_t = 0.1
	await secs(4.0)
	var still := true
	for e in a.camp_enemies(2):
		still = still and e.dead
	check("點亮後營地不再重生", still and a.camp_alive(2) == 0)
	a.respawn_min_dist = 18.0
	a.cam_dist = 5.5

	# ---------- 巡夜結算與天氣 ----------
	if OS.get_environment("FOG") == "":
		pg.weather_enabled = true
		fog_n.apply(0)
		pg.town_preset = 0
		await tp(0, 45, 0.0)
		await frames(5)
		var s_town: bool = pg.state == "town"
		await tp(0, 70, 0.0)
		await frames(5)
		var s_trip: bool = pg.state == "trip" and fog_n.idx == pg.out_preset
		a.embers = 0
		a.add_embers(7)
		var b0: int = pg.bank
		await tp(0, 45, 0.0)
		await frames(5)
		check("出城開始巡夜、切濃霧", s_town and s_trip, "%s %s" % [s_town, s_trip])
		check("回城結算入庫、天氣還原", pg.state == "town" and fog_n.idx == 0 and pg.bank - b0 == 7 and a.embers == 0, "%s %d %d" % [pg.state, fog_n.idx, pg.bank - b0])
	pg.weather_enabled = false
	var idx_l: int = fog_n.idx
	await tp(0, 70, 0.0)
	await frames(5)
	var idx_a: int = fog_n.idx
	await tp(0, 45, 0.0)
	await frames(5)
	check("天氣切換關閉時穿城門不變", idx_a == idx_l and fog_n.idx == idx_l)
	await tp(0, 58, 0.0)
	await frames(3)
	var s0: String = pg.state
	var hyst := true
	for k in 60:
		p.global_position.z = 58.0 + 2.0 * sin(k * 0.35)
		await get_tree().physics_frame
		hyst = hyst and pg.state == s0
	check("城門附近來回不會反覆切換", hyst, s0)

	# ---------- 升級與存檔 ----------
	var wb: Dictionary = pg.stations[0]
	var wbp: Vector3 = wb.pos
	await tp(wbp.x + 1.0, wbp.z + 0.5, 0.0)
	pg.bank = 30
	await hold(["interact"], 2)
	await pframes(3)
	check("工作台按 E 開選單", pg.menu == "workbench" and hud.menu_rows.size() == 2, "%s %d" % [pg.menu, hud.menu_rows.size()])
	await snap("test_loop_menu")
	var bought: bool = pg.buy("sword")
	check("買劍傷害", bought and pg.levels.sword == 1 and pg.bank == 24 and is_equal_approx(a.sword_damage_mult, 1.3), "%s %d %.2f" % [bought, pg.bank, a.sword_damage_mult])
	pg.bank = 0
	var b_fail: bool = pg.buy("sword")
	check("燐火不夠買不了", not b_fail and pg.levels.sword == 1 and pg.bank == 0)
	# 下一刀傷害 1.3（營地 0 重生的那隻）
	var e2: Dictionary = w
	await face_enemy(e2, 1.4)
	hp0 = e2.hp
	await swing_once(aim_at(e2))
	check("升級後下一刀傷害", absf((hp0 - e2.hp) - 1.3) < 0.01, hp0 - e2.hp)
	await frames(60)
	# 下劈範圍：2.9 m 外落地，升級前打不到、升級後打得到
	var en_p: Vector3 = (e2.node as Node3D).global_position
	var plunge_at := func() -> float:
		var q := en_p + Vector3(2.9, 0, 0)
		await tp(q.x, q.z, 0.0)   # 面向側邊，落點不會往骷髏偏
		var st0: float = e2.stun
		await plunge_once()
		await frames(2)
		return st0
	await plunge_at.call()
	var land0: float = xz(p.global_position).distance_to(xz((e2.node as Node3D).global_position))
	var hp_b: float = e2.hp
	pg.bank = 30
	pg.open_menu("workbench")
	var bp_ok: bool = pg.buy("plunge")
	await frames(60)
	await plunge_at.call()
	var hp_a: float = e2.hp
	check("下劈範圍升級", bp_ok and is_equal_approx(a.plunge_r_mult, 1.2) and is_equal_approx(hp_b, hp0 - 1.3) and hp_a < hp_b - 0.01, "land %.2f hp %.2f→%.2f→%.2f" % [land0, hp0 - 1.3, hp_b, hp_a])
	# 麵包店
	var bk: Dictionary = pg.stations[1]
	var bkp: Vector3 = bk.pos
	await tp(bkp.x, bkp.z, 0.0)
	pg.bank = 30
	await hold(["interact"], 2)
	var b_light: bool = pg.buy("light")
	check("麵包店買光量上限", pg.menu == "bakery" and b_light and is_equal_approx(a.light_max, 125.0) and is_equal_approx(a.light, 125.0), "%s %s %.1f %.1f" % [pg.menu, b_light, a.light_max, a.light])
	var off := (bkp - Vector3(0, bkp.y, 0)).normalized() * (float(bk.r) + 2.0)
	await tp(bkp.x - off.x, bkp.z - off.z, 0.0)
	await frames(2)
	check("走遠選單自動關閉", pg.menu == "", pg.menu)
	# 存讀檔
	check("自我測試用獨立存檔", pg.save_path == "user://selftest_save.json")
	pg.save()
	var data = JSON.parse_string(FileAccess.get_file_as_string(pg.save_path))
	var save_ok: bool = typeof(data) == TYPE_DICTIONARY and int(data.version) == 1 and int(data.bank) == pg.bank \
		and int(data.levels.sword) == pg.levels.sword and int(data.levels.plunge) == pg.levels.plunge and int(data.levels.light) == pg.levels.light \
		and data.lamps == lp.lit_states()
	var bank_keep: int = pg.bank
	var lit_n0 := n_lit
	# 把記憶體裡的進度全弄亂（含熄燈），讀檔要全部還原；燈要靜默點亮（不發 signal、不給獎勵）
	pg.bank = 999
	pg.levels.sword = 0
	a.sword_damage_mult = 1.0
	lp.reset()
	await frames(2)
	em0 = a.embers
	var loaded: bool = pg.load_save()
	await frames(2)
	check("存檔內容正確、讀檔還原", save_ok and loaded and pg.bank == bank_keep and pg.levels.sword == 1 and is_equal_approx(a.sword_damage_mult, 1.3),
		"%s %s %d %d %.2f" % [save_ok, loaded, pg.bank, pg.levels.sword, a.sword_damage_mult])
	check("讀檔點回燈、營地退場、霧清開（靜默）", lp.lamps_lit == 1 and L2d.lit and L2d.light != null and a.camp_alive(2) == 0
		and fog_n.clear_at(lpos2 + Vector3.UP * 2.0) > 0.99 and n_lit == lit_n0 and a.embers == em0,
		"%d %s %d %d %d" % [lp.lamps_lit, L2d.lit, a.camp_alive(2), n_lit - lit_n0, a.embers - em0])
	check("沒動到正式存檔", _save_untouched())
	pg.reset()
	var lv_zero := true
	for id in pg.levels:
		lv_zero = lv_zero and pg.levels[id] == 0
	check("重置進度", pg.bank == 0 and lv_zero and lp.lamps_lit == 0 and fog_n.clear_zones.is_empty() and not FileAccess.file_exists(pg.save_path))

	# ---------- HUD ----------
	lp.try_light(1, true)
	await tp(0, 30, 0.0)
	a.embers = 4
	a.light = 60.0
	a.hurt_since = 0.0
	await secs(0.5)
	await pframes(2)
	check("HUD 數值同步", absf(hud.shown_ratio - a.light / a.light_max) < 0.02 and hud.shown_embers == a.embers and hud.bulbs_lit == lp.lamps_lit,
		"%.3f/%.3f %d/%d %d/%d" % [hud.shown_ratio, a.light / a.light_max, hud.shown_embers, a.embers, hud.bulbs_lit, lp.lamps_lit])
	var L0: Dictionary = lp.lamps[0]
	var l0p: Vector3 = L0.pos
	var t0 := (Vector3.ZERO - l0p)
	t0.y = 0.0
	t0 = t0.normalized()
	var s0p := l0p + t0 * 2.2
	await tp(s0p.x, s0p.z, atan2(t0.x, t0.z))
	await pframes(3)
	var k_lamp: String = hud.prompt.get("kind", "")
	await snap("test_loop_hud")
	await tp(wbp.x + 1.0, wbp.z + 0.5, 0.0)
	await pframes(3)
	var k_wb: String = hud.prompt.get("kind", "")
	await tp(0, 30, 0.0)
	await pframes(3)
	check("HUD 互動提示", k_lamp == "lamp" and k_wb == "workbench" and hud.prompt.is_empty(), "%s %s %s" % [k_lamp, k_wb, hud.prompt])

	# 收尾
	a.ai_enabled = false
	a.damage_enabled = false
	a.invuln_t = 0.0
	pg.reset()
