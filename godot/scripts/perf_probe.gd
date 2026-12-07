extends Node
## 效能探針（PERF=1）：等 shader 編譯完，照固定路線跑步、揮劍、轉鏡頭，逐幀記錄時間，最後印統計並結束。
## PERF_OFF=sdfgi,ssao,vfog,glow,shadow,msaa,grass,wisp,fog3d 可逐項關掉特效比較。
## PERF_WARM=暖機幀數（預設 700）、PERF_FRAMES=量測幀數（預設 1500）。

var a: Node3D
var m: Node3D
var rows: Array = []
var ticks := 0
var ts := {}          # 這一幀各時間點（usec）
var seg_rows: Array = []

func _on_pre() -> void:
	ts["pre"] = Time.get_ticks_usec()
func _on_post() -> void:
	ts["post"] = Time.get_ticks_usec()
func _on_proc() -> void:
	ts["proc"] = Time.get_ticks_usec()
func _on_phys() -> void:
	if not ts.has("phys"):
		ts["phys"] = Time.get_ticks_usec()
var phys_us := 0

func _physics_process(_dt: float) -> void:
	ticks += 1

func run(actors: Node3D) -> void:
	a = actors
	m = get_parent()
	if OS.get_environment("PERF_SPOTS") != "":
		await _spots()
		get_tree().quit()
		return
	if OS.get_environment("PERF_COMBAT") != "":
		await _combat()
		get_tree().quit()
		return
	if OS.get_environment("PERF_COLCHECK") != "":
		await _colcheck()
		get_tree().quit()
		return
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	_apply_off(OS.get_environment("PERF_OFF").split(",", false))
	var warm := int(OS.get_environment("PERF_WARM")) if OS.get_environment("PERF_WARM") != "" else 700
	var total := int(OS.get_environment("PERF_FRAMES")) if OS.get_environment("PERF_FRAMES") != "" else 1500
	for i in warm:
		await get_tree().process_frame
	if OS.get_environment("PERF_CUTBENCH") != "":
		var p: Vector3 = a.player.global_position
		for j in 6:
			var u := Time.get_ticks_usec()
			var r: Dictionary = m.nature.cut_cover(p + Vector3(j * 3.0, 0, 0), Vector3.FORWARD, 2.0, -0.1)
			var u2 := Time.get_ticks_usec()
			await get_tree().process_frame
			var u3 := Time.get_ticks_usec()
			await get_tree().process_frame
			print("PERF cut n=%d call=%.2fms next_frame=%.1fms frame2=%.1fms" % [r.n, (u2 - u) / 1000.0, (u3 - u2) / 1000.0, (Time.get_ticks_usec() - u3) / 1000.0])
	RenderingServer.frame_pre_draw.connect(_on_pre)
	RenderingServer.frame_post_draw.connect(_on_post)
	get_tree().process_frame.connect(_on_proc)
	get_tree().physics_frame.connect(_on_phys)
	var t0 := Time.get_ticks_usec()
	var last := t0
	for i in total:
		_drive(i, total)
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		rows.append([
			(now - last) / 1000.0,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(),
			RenderingServer.viewport_get_measured_render_time_gpu(vp),
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		])
		if ts.has("pre") and ts.has("post"):
			# 上一幀：post_draw → 這一幀 process_frame 之間 ＝ 呈現＋物理＋輸入
			seg_rows.append([(now - last) / 1000.0, (ts.post - ts.pre) / 1000.0, (now - ts.post) / 1000.0, ts.has("phys"), ticks])
		ts.erase("phys")
		if (now - last) > 33000:
			var pp: Vector3 = a.player.global_position
			var alive: int = a.enemies.filter(func(d): return not d.get("dead", false)).size()
			print("PERF spike at i=%d phase=%d ms=%.1f ticks=%d pos=(%.0f,%.0f,%.0f) r=%.1f attacking=%s enemies_alive=%d/%d" % [i, i % 90, (now - last) / 1000.0, ticks, pp.x, pp.y, pp.z, Vector2(pp.x, pp.z).length(), a.attacking, alive, a.enemies.size()])
		ticks = 0
		last = now
	_release()
	_report((Time.get_ticks_usec() - t0) / 1e6)
	get_tree().quit()

# 路線：往城門跑、出城、邊跑邊轉鏡頭、每隔一段揮劍
func _drive(i: int, total: int) -> void:
	var seg := float(i) / total
	Input.action_press("move_forward")
	Input.action_press("run")
	a.yaw = PI + sin(seg * TAU * 2.0) * 1.2
	if OS.get_environment("PERF_ATTACK") != "0" and i % 90 == 0 and not a.attacking:
		var u := Time.get_ticks_usec()
		a._start_attack(0)
		if (Time.get_ticks_usec() - u) > 2000:
			print("PERF start_attack %.1fms" % ((Time.get_ticks_usec() - u) / 1000.0))

func _release() -> void:
	for x in ["move_forward", "run"]:
		Input.action_release(x)

func _apply_off(off: PackedStringArray) -> void:
	var env: Environment = m.env
	for k in off:
		if k.begins_with("proc:"):
			var n: Node = m.find_child(k.substr(5), true, false)
			if n:
				n.set_process(false)
				n.set_physics_process(false)
			else:
				print("PERF no node ", k)
			continue
		match k:
			"sdfgi": env.sdfgi_enabled = false
			"ssao": env.ssao_enabled = false
			"vfog": env.volumetric_fog_enabled = false
			"glow": env.glow_enabled = false
			"shadow": m.sun.shadow_enabled = false
			"msaa": get_viewport().msaa_3d = Viewport.MSAA_DISABLED
			"grass":
				for n in m.nature.find_children("*", "MultiMeshInstance3D", true, false):
					n.visible = false
			"cover", "trees", "treeshadow":
				var cov: Array = m.nature.cover_mms
				for n in m.nature.find_children("*", "MultiMeshInstance3D", true, false):
					var is_cov: bool = cov.has(n.multimesh)
					if k == "cover" and is_cov:
						n.visible = false
					elif k == "trees" and not is_cov:
						n.visible = false
					elif k == "treeshadow" and not is_cov:
						n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				for n in m.nature.find_children("*", "MeshInstance3D", true, false):
					if k == "trees":
						n.visible = false
					elif k == "treeshadow":
						n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			"propshadow":
				for n in m.find_child("Props", false, false).find_children("*", "MeshInstance3D", true, false):
					n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			"anim":
				for n in m.find_children("*", "AnimationMixer", true, false):
					n.active = false
				print("PERF anim off ", m.find_children("*", "AnimationMixer", true, false).size())
			"skel":
				var sk := m.find_children("*", "Skeleton3D", true, false)
				print("PERF skeletons ", sk.size(), " mods ", m.find_children("*", "SkeletonModifier3D", true, false).size())
			"allproc":
				for n in ["Nature", "Fog", "Fx", "Lamps", "Hud", "Wisp", "Progress"]:
					var nn: Node = m.find_child(n, true, false)
					if nn:
						nn.set_process(false)
						nn.set_physics_process(false)
			"shadow4k":
				RenderingServer.directional_shadow_atlas_set_size(4096, true)
			"shadow100":
				m.sun.directional_shadow_max_distance = 100.0
			"wispshadow":
				if a.wisp:
					a.wisp.light.shadow_enabled = false
			"wisp":
				if a.wisp:
					a.wisp.light.visible = false
			"fog3d":
				for n in m.fog.find_children("*", "FogVolume", true, false):
					n.visible = false
	print("PERF_OFF ", off)

func _pct(arr: Array, p: float) -> float:
	var s := arr.duplicate()
	s.sort()
	return s[clampi(int(p * (s.size() - 1)), 0, s.size() - 1)]

func _col(c: int) -> Array:
	return rows.map(func(r): return r[c])

func _avg(arr: Array) -> float:
	var t := 0.0
	for v in arr:
		t += v
	return t / maxf(arr.size(), 1)

func _report(secs: float) -> void:
	var ft := _col(0)
	var spikes := ft.filter(func(v): return v > 33.3).size()
	var big := ft.filter(func(v): return v > 50.0).size()
	print("PERF fps_avg=%.1f frame_ms p50=%.2f p95=%.2f p99=%.2f max=%.1f spikes>33ms=%d >50ms=%d" % [rows.size() / secs, _pct(ft, 0.5), _pct(ft, 0.95), _pct(ft, 0.99), _pct(ft, 1.0), spikes, big])
	print("PERF process_ms=%.2f physics_ms=%.2f render_cpu_ms=%.2f gpu_ms=%.2f (p95 gpu=%.2f) draws=%d prims=%.1fM" % [_avg(_col(1)), _avg(_col(2)), _avg(_col(3)), _avg(_col(4)), _pct(_col(4), 0.95), int(_avg(_col(5))), _avg(_col(6)) / 1e6])
	var slow := seg_rows.filter(func(r): return r[0] > 9.0)
	var fast := seg_rows.filter(func(r): return r[0] <= 9.0)
	for grp in [["slow", slow], ["fast", fast]]:
		var g: Array = grp[1]
		if g.is_empty():
			continue
		var draw := 0.0; var after := 0.0; var with_phys := 0; var tk := 0
		for r in g:
			draw += r[1]; after += r[2]; with_phys += 1 if r[3] else 0; tk += r[4]
		print("PERF %s n=%d draw=%.2fms post->proc=%.2fms frames_with_physics=%d%% ticks=%.2f" % [grp[0], g.size(), draw / g.size(), after / g.size(), 100 * with_phys / g.size(), float(tk) / g.size()])
	# 尖峰幀的組成
	var worst := rows.duplicate()
	worst.sort_custom(func(x, y): return x[0] > y[0])
	for r in worst.slice(0, 5):
		print("PERF spike frame=%.1f process=%.1f physics=%.1f rcpu=%.1f gpu=%.1f" % [r[0], r[1], r[2], r[3], r[4]])


## 碰撞形狀檢查：每個模型各放一份原始三角網格與減面形狀到遠處，在玩家身高（0.2–1.6 m）從四周打水平射線，比較命中距離
func _colcheck() -> void:
	var props: Node = m.find_child("Props", false, false)
	var space := get_viewport().get_world_3d().direct_space_state
	var done := {}
	var worst := []
	var ox := 5000.0
	for holder in props.get_children():
		var file := String(holder.name).rstrip("0123456789@")
		for mi in holder.find_children("*", "MeshInstance3D", true, false):
			var key := "%s_%s" % [file, mi.name]
			if done.has(key) or not props.col_shapes.has(key):
				continue
			done[key] = true
			var xf: Transform3D = (holder as Node3D).global_transform.affine_inverse() * (mi as Node3D).global_transform
			var res := []
			for which in 2:
				var body := StaticBody3D.new()
				var cs := CollisionShape3D.new()
				cs.shape = (mi as MeshInstance3D).mesh.create_trimesh_shape() if which == 0 else props.col_shapes[key]
				if which == 0:
					(cs.shape as ConcavePolygonShape3D).backface_collision = true
				body.add_child(cs)
				add_child(body)
				body.global_transform = Transform3D(xf.basis, Vector3(ox + which * 200.0, 1000.0, 0.0) + xf.origin)
				await get_tree().physics_frame
				await get_tree().physics_frame
				var c := Vector3(ox + which * 200.0, 1000.0, 0.0)
				var d := []
				for hi in 4:
					var h := 0.2 + hi * 0.45
					for k in 24:
						var dir := Vector3(cos(k * TAU / 24.0), 0, sin(k * TAU / 24.0))
						var q := PhysicsRayQueryParameters3D.create(c + dir * 40.0 + Vector3(0, h, 0), c + Vector3(0, h, 0))
						var hit := space.intersect_ray(q)
						d.append(-1.0 if hit.is_empty() else (hit.position - (c + Vector3(0, h, 0))).length())
				res.append(d)
				body.queue_free()
			ox += 600.0
			var diffs := []
			var miss := 0
			for i in res[0].size():
				var x: float = res[0][i]; var y: float = res[1][i]
				if (x < 0) != (y < 0):
					miss += 1
				elif x >= 0:
					diffs.append(absf(x - y))
			diffs.sort()
			var p90: float = diffs[int(diffs.size() * 0.9)] if diffs.size() > 0 else 0.0
			var mx: float = diffs[-1] if diffs.size() > 0 else 0.0
			worst.append([p90, key, mx, miss, diffs.size()])
	worst.sort_custom(func(x, y): return x[0] > y[0])
	for w in worst:
		print("COLCHECK %-28s p90=%.2fm max=%.2fm hit_mismatch=%d/%d" % [w[1], w[0], w[2], w[3], 96])


func _frame_ms_list(n: int, sweep := 0.0) -> Array:
	var out := []
	var last := Time.get_ticks_usec()
	var y0: float = a.yaw
	var vp := get_viewport().get_viewport_rid()
	var g := {"slow": [0, 0.0, 0.0, 0.0, 0], "fast": [0, 0.0, 0.0, 0.0, 0]}
	for i in n:
		if sweep > 0.0:
			a.yaw = y0 + sin(float(i) / n * TAU) * sweep
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var ms := (now - last) / 1000.0
		out.append(ms)
		var k := "slow" if ms > 9.0 else "fast"
		g[k][0] += 1
		g[k][1] += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		g[k][2] += RenderingServer.viewport_get_measured_render_time_cpu(vp)
		g[k][3] += (ts.get("post", 0) - ts.get("pre", 0)) / 1000.0
		g[k][4] += 1 if ts.has("phys") else 0
		ts.erase("phys")
		last = now
	for k in g:
		var c: int = maxi(g[k][0], 1)
		print("SPOTSEG %s n=%d gpu=%.2f rcpu=%.2f draw=%.2f phys%%=%d" % [k, g[k][0], g[k][1] / c, g[k][2] / c, g[k][3] / c, 100 * g[k][4] / c])
	return out

## 定點量測：玩家站在固定位置、鏡頭左右慢慢掃，每個點先暖機再量
const SPOTS := [["plaza", 0.0, 22.0, PI], ["gate_out", 0.0, 80.0, 0.0], ["field", -60.0, 80.0, 0.6], ["camp", -70.0, 86.0, 0.8], ["keep_wall", 0.0, 8.0, PI]]
func _spots() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_apply_off(OS.get_environment("PERF_OFF").split(",", false))
	RenderingServer.frame_pre_draw.connect(_on_pre)
	RenderingServer.frame_post_draw.connect(_on_post)
	get_tree().physics_frame.connect(_on_phys)
	a.ai_enabled = false
	a.damage_enabled = false
	await _wait(500)
	for sp in SPOTS:
		a.player.global_position = Vector3(sp[1], a._ground_y(sp[1], sp[2]) + 0.1, sp[2])
		a.player.velocity = Vector3.ZERO
		a.yaw = sp[3]
		await _wait(150)
		var ft: Array = await _frame_ms_list(900, 0.8)
		var tot := 0.0
		for v in ft:
			tot += v
		print("SPOT %-10s fps=%.1f p50=%.2f p95=%.2f p99=%.2f max=%.1f" % [sp[0], ft.size() / (tot / 1000.0), _pct(ft, 0.5), _pct(ft, 0.95), _pct(ft, 0.99), _pct(ft, 1.0)])

func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame

## 戰鬥路線：到 0 號燈的營地、開 AI，自動朝最近的骷髏出招直到清光；點燈；最後被打倒一次。超過 20 ms 的幀都記下當下發生的事
func _combat() -> void:
	await _wait(500)
	var lamps: Node = m.lamps
	var L: Dictionary = lamps.lamps[0]
	var lp: Vector3 = L.pos
	a.player.global_position = lp + Vector3(3, 0.5, 3)
	a.ai_enabled = true
	a.damage_enabled = true
	print("COMBAT setup lp=%s player=%s enemies=%s" % [lp, a.player.global_position, str(a.camp_enemies(0).map(func(d): return "%s %s %.0f" % [d.dead, d.node.global_position, d.hp]))])
	await _wait(60)
	print("COMBAT after60 player=%s enemies=%s" % [a.player.global_position, str(a.camp_enemies(0).map(func(d): return "%s %s %.0f" % [d.dead, d.node.global_position, d.hp]))])
	RenderingServer.frame_pre_draw.connect(_on_pre)
	RenderingServer.frame_post_draw.connect(_on_post)
	get_tree().physics_frame.connect(_on_phys)
	var last := Time.get_ticks_usec()
	var ev := []
	var embers0: int = a.embers
	var dead0 := 0
	var lit := false
	var ko := false
	var slow := 0
	for i in 2400:
		a.invuln_t = maxf(a.invuln_t, 0.5) if not ko else a.invuln_t
		var alive: Array = a.camp_enemies(0).filter(func(d): return not d.dead)
		if not alive.is_empty() and not a.attacking and i >= int(OS.get_environment("PERF_ATK_DELAY") if OS.get_environment("PERF_ATK_DELAY") != "" else "0"):
			var t: Dictionary = alive[0]
			var to: Vector3 = t.node.global_position - a.player.global_position
			to.y = 0
			if to.length() > 1.4:
				var at: Vector3 = t.node.global_position - to.normalized() * 1.2
				a.player.global_position = Vector3(at.x, a._ground_y(at.x, at.z) + 0.1, at.z)
			a.player.rotation.y = atan2(-to.x, -to.z)
			a._start_attack(0, atan2(-to.x, -to.z))
			ev.append("attack")
		if i % 300 == 0:
			var ce: Array = a.camp_enemies(0)
			var info := []
			for d in ce:
				info.append("%s hp=%s dead=%s ai=%s dist=%.1f" % [d.get("kind", "?"), str(d.get("hp", "?")), str(d.dead), str(d.get("ai", "?")), (d.node.global_position - a.player.global_position).length()])
			print("COMBAT dbg i=%d n=%d %s attacking=%s attack_t=%.2f stop=%.2f plunge=%d floor=%s light=%.0f" % [i, ce.size(), "; ".join(info), a.attacking, a.attack_t, a.stop_left, a.plunge, a.player.is_on_floor(), a.light])
		var nd: int = a.camp_enemies(0).filter(func(d): return d.dead).size()
		if nd != dead0:
			ev.append("kill x%d" % (nd - dead0)); dead0 = nd
		if a.embers != embers0:
			ev.append("embers %d" % a.embers); embers0 = a.embers
		if alive.is_empty() and not lit:
			a.player.global_position = lp + Vector3(1.2, 0.3, 0)
			lit = lamps.try_light(0)
			ev.append("light %s" % lit)
			if not lit and i % 120 == 0:
				print("COMBAT light fail i=%d camp_alive=%d near=%d states=%s" % [i, a.camp_alive(0), lamps._near_lamp(a.player.global_position), str(a.camp_enemies(0).map(func(d): return "%s/%s" % [d.dead, d.get("ai", "")]))])
		if lit and not ko and i > 1800:
			a.invuln_t = 0.0
			a.hurt_player(9999.0, a.player.global_position + Vector3(1, 0, 0))
			ko = true
			ev.append("knockout")
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var ms := (now - last) / 1000.0
		if ms > 20.0:
			slow += 1
			print("COMBAT slow i=%d ms=%.1f draw=%.1f post->now=%.1f phys=%s attack_t=%.2f recent=%s" % [i, ms, (ts.get("post", 0) - ts.get("pre", 0)) / 1000.0, (now - ts.get("post", now)) / 1000.0, ts.has("phys"), a.attack_t, ", ".join(ev.slice(-3))])
		ts.erase("phys")
		if ev.size() > 0 and ev[-1] != "attack":
			pass
		last = now
	print("COMBAT done slow_frames=%d kills=%d lit=%s ko=%s embers=%d" % [slow, dead0, lit, ko, a.embers])
