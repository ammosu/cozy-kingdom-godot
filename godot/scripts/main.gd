extends Node3D
## 世界組裝：載入 Blender 生成的王國、天空與光、草地、角色。
## 截圖模式（環境變數）：SHOT=<輸出路徑> CAM=x,y,z LOOK=x,y,z [FRAMES=90] [TIME=秒]

# 預設載入 Hunyuan 版（kingdom_hy：建築改由 props.gd 擺生成模型）；KINGDOM=proc 切回全程序化版本
var HY := OS.get_environment("KINGDOM") != "proc" and ResourceLoader.exists("res://assets/kingdom_hy.glb")
var layout: Dictionary
var sun: DirectionalLight3D
var env: Environment
var grass_mat: ShaderMaterial
var nature: Node3D
var fog: Node3D
var wet := 0.0
var wet_shaders: Array[ShaderMaterial] = []
var wet_std: Array = []
var puddle_tex: NoiseTexture2D
# 巡夜點燈
var lamps: Node3D
var progress: Node
var hud: CanvasLayer
var warm_mats: Array = []
var showcase := OS.get_environment("DEMO") != "" or OS.get_environment("REEL") != "" or OS.get_environment("SHOT") != ""
var legacy := showcase or OS.get_environment("SELFTEST") != ""
var loop_env := OS.get_environment("LOOP")      # "1" 強制開、"0" 強制關、空字串＝依模式
var world_on := loop_env == "1" or (loop_env != "0" and not showcase)   # 是否建燈、營地骷髏、升級點
var combat_on := loop_env == "1" or (loop_env != "0" and not legacy)    # AI、傷害、天氣切換、HUD、存讀檔、滑鼠

func _ready() -> void:
	layout = JSON.parse_string(FileAccess.get_file_as_string("res://assets/kingdom%s_layout.json" % ("_hy" if HY else "")))
	_build_environment()
	var kingdom: Node3D = load("res://assets/kingdom%s.glb" % ("_hy" if HY else "")).instantiate()
	add_child(kingdom)
	_tune_kingdom_materials(kingdom)
	var props: Node3D = load("res://scripts/props.gd").new()
	props.name = "Props"
	add_child(props)
	await get_tree().physics_frame
	props.setup(layout, HY)   # 生成模型的碰撞要在種草之前建好，草才會避開
	await get_tree().physics_frame
	await get_tree().physics_frame
	if OS.get_environment("OLD_GRASS") != "":
		_build_grass()
	nature = load("res://scripts/nature.gd").new()
	nature.name = "Nature"
	add_child(nature)
	nature.setup(layout)
	if OS.get_environment("OLD_GRASS") == "":
		nature.plant_ground_cover(self)
	fog = load("res://scripts/fog.gd").new()
	fog.name = "Fog"
	add_child(fog)
	fog.setup(env, sun)   # 要等地形碰撞建好，霧的高度圖才量得到
	_spawn_actors()
	_setup_loop()
	if OS.get_environment("SHOT") != "":
		_screenshot_mode()
	if OS.get_environment("SELFTEST") != "":
		var t: Node = load("res://scripts/selftest.gd").new()
		add_child(t)
		if OS.get_environment("SELFTEST") == "loop":
			t.run_loop_only($Actors, nature)
		else:
			t.run($Actors, nature)
	if OS.get_environment("PERF") != "":
		var pp: Node = load("res://scripts/perf_probe.gd").new()
		add_child(pp)
		pp.run($Actors)
	if OS.get_environment("REEL") != "":
		var r: Node = load("res://scripts/demo_reel.gd").new()
		add_child(r)
		if OS.get_environment("REEL") == "interact":
			r.interact($Actors, fog)
		elif OS.get_environment("REEL") == "wisp":
			r.wisp_clip($Actors, fog)
		else:
			r.reel($Actors, fog)

func _cloud_noise(kind: int, size: int, freq: float, octaves: int) -> NoiseTexture3D:
	var fn := FastNoiseLite.new()
	fn.noise_type = kind
	fn.frequency = freq
	fn.fractal_octaves = octaves
	var n3 := NoiseTexture3D.new()
	n3.width = size; n3.height = size; n3.depth = size
	n3.seamless = true
	n3.normalize = true
	n3.noise = fn
	return n3

# ---------- 天空、太陽、後製 ----------
func _build_environment() -> void:
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky_atmos.gdshader")
	sky_mat.set_shader_parameter("shape_tex", _cloud_noise(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 96, 0.022, 5))
	sky_mat.set_shader_parameter("detail_tex", _cloud_noise(FastNoiseLite.TYPE_CELLULAR, 48, 0.09, 3))
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.sdfgi_enabled = true
	env.sdfgi_use_occlusion = true
	env.sdfgi_bounce_feedback = 0.6
	env.sdfgi_cascades = 4
	env.ssao_enabled = true
	env.ssao_radius = 1.2
	env.ssao_intensity = 1.6
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_bloom = 0.08
	env.fog_enabled = true
	env.fog_light_color = Color("cfe3f2")
	env.fog_density = 0.0011
	env.fog_aerial_perspective = 0.45
	env.fog_sky_affect = 0.3
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0015
	env.volumetric_fog_albedo = Color("fff3dc")
	env.volumetric_fog_anisotropy = 0.6
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.05
	env.adjustment_contrast = 1.08
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.light_color = Color("fff0d4")
	sun.light_energy = 2.2
	sun.rotation_degrees = Vector3(-38, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 100.0   # 配合 4096 陰影貼圖：近處密度跟原本 8192／150 m 差不多，GPU 少約 1.8 ms
	sun.directional_shadow_split_1 = 0.05
	sun.directional_shadow_split_2 = 0.16
	sun.directional_shadow_split_3 = 0.42
	sun.shadow_normal_bias = 2.6   # 高密度模型的屋簷、窗框下方會出現梳齒狀的自陰影
	sun.shadow_bias = 0.08
	sun.shadow_blur = 2.2
	sun.directional_shadow_blend_splits = true
	sun.light_angular_distance = 0.0
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_ULTRA)   # 預設品質的軟陰影在牆面上是一片顆粒
	sun.light_volumetric_fog_energy = 1.2
	add_child(sun)

# 材質名稱前綴 → [貼圖, 每公尺重複次數, 是否保留 Blender 底色（染色）]
const TEX := {
	"Wall_": ["plaster", 0.5, true],
	"Roof": ["roof_tiles", 0.6, true],
	"Cobble": ["cobblestone", 0.4, false],
	"Dirt": ["dirt_path", 0.35, false],
	"StoneDark": ["stone_wall", 0.4, true],
	"Stone": ["stone_wall", 0.35, false],
	"Timber": ["wood_planks", 0.8, true],
	"Door": ["wood_planks", 0.8, true],
	"Shutter_": ["wood_planks", 0.8, true],
	"Grass": ["grass_ground", 0.18, false],
}

func _apply_texture(m: BaseMaterial3D) -> void:
	for prefix in TEX:
		if not m.resource_name.begins_with(prefix):
			continue
		var t: Array = TEX[prefix]
		var path := "res://assets/tex/%s.png" % t[0]
		if not ResourceLoader.exists(path):
			return
		m.albedo_texture = load(path)
		if not t[2]:
			m.albedo_color = Color(1, 1, 1)
		else:
			# 貼圖本身偏淺，底色稍微提亮避免整體變暗
			m.albedo_color = m.albedo_color.lightened(0.15)
		var npath := "res://assets/tex/%s_n.png" % t[0]
		if ResourceLoader.exists(npath):
			m.normal_enabled = true
			m.normal_texture = load(npath)
			m.normal_scale = 0.8
		m.uv1_scale = Vector3(t[1], t[1], 1)
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		return

func _wet_road(m: BaseMaterial3D) -> ShaderMaterial:
	var rm := ShaderMaterial.new()
	rm.shader = load("res://shaders/wet_road.gdshader")
	rm.set_shader_parameter("albedo_tex", m.albedo_texture)
	rm.set_shader_parameter("normal_tex", m.normal_texture)
	rm.set_shader_parameter("uv_scale", Vector2(m.uv1_scale.x, m.uv1_scale.y))
	rm.set_shader_parameter("base_rough", m.roughness)
	if puddle_tex == null:
		var f := FastNoiseLite.new()
		f.frequency = 0.012
		f.fractal_octaves = 4
		puddle_tex = NoiseTexture2D.new()
		puddle_tex.noise = f
		puddle_tex.seamless = true
		puddle_tex.width = 512
		puddle_tex.height = 512
	rm.set_shader_parameter("puddle_tex", puddle_tex)
	wet_shaders.append(rm)
	return rm

## 雨天把道路、地形、屋瓦和石材弄濕；0 是乾的
func set_wet(v: float) -> void:
	wet = v
	for m in wet_shaders:
		m.set_shader_parameter("wet", v)
	for e in wet_std:
		e[0].roughness = lerpf(e[1], 0.42, v)
		e[0].albedo_color = (e[2] as Color).lerp((e[2] as Color) * 0.72, v)

func _tune_kingdom_materials(root: Node) -> void:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		if String(mi.name).begins_with("Tree") or String(mi.name).begins_with("HiddenCol"):
			mi.visible = false   # 舊的圓錐樹只留碰撞；樹改由 nature.gd 種
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as BaseMaterial3D
			if m == null:
				continue
			_apply_texture(m)
			if m.resource_name.begins_with("Grass"):
				var tm := ShaderMaterial.new()
				tm.shader = load("res://shaders/terrain.gdshader")
				tm.set_shader_parameter("albedo_tex", m.albedo_texture)
				tm.set_shader_parameter("normal_tex", m.normal_texture)
				var mn := NoiseTexture2D.new()
				var mf := FastNoiseLite.new(); mf.frequency = 0.01; mf.fractal_octaves = 5
				mn.noise = mf; mn.seamless = true; mn.width = 512; mn.height = 512
				tm.set_shader_parameter("macro_tex", mn)
				mi.mesh.surface_set_material(i, tm)
				wet_shaders.append(tm)
			elif m.resource_name.begins_with("Cobble") or m.resource_name.begins_with("Dirt"):
				mi.mesh.surface_set_material(i, _wet_road(m))
			elif m.resource_name.begins_with("Roof") or m.resource_name.begins_with("Stone"):
				wet_std.append([m, m.roughness, m.albedo_color])
			if m.resource_name == "Window":
				m.emission_enabled = true
				m.emission = Color("ffcf7a")
				m.emission_energy_multiplier = 0.6
			if m.resource_name == "Water":
				m.metallic_specular = 0.9
				m.roughness = 0.08
				m.albedo_color.a = 0.85
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			if m.resource_name.begins_with("Cloth") or m.resource_name == "Banner":
				m.cull_mode = BaseMaterial3D.CULL_DISABLED

# ---------- 草地（MultiMesh＋風） ----------
func _blade_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 3
	var pts := []
	for i in segs + 1:
		var t := float(i) / segs
		var w := 0.05 * (1.0 - t * 0.85)
		pts.append([Vector3(-w, t, 0), Vector3(w, t, 0), t])
	for i in segs:
		var a = pts[i]; var b = pts[i + 1]
		for v in [[a[0], a[2]], [a[1], a[2]], [b[1], b[2]], [a[0], a[2]], [b[1], b[2]], [b[0], b[2]]]:
			st.set_uv(Vector2(0.5, v[1]))
			st.set_normal(Vector3.UP)
			st.add_vertex(v[0])
	return st.commit()

func _on_road_or_building(p: Vector2, margin := 0.3) -> bool:
	for r in layout.roads + layout.get("paths", []):
		var a := Vector2(r.a[0], r.a[2]); var b := Vector2(r.b[0], r.b[2])
		var ab := b - a
		var t: float = clamp((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		if (p - (a + ab * t)).length() < r.w * 0.5 + margin:
			return true
	var plaza := Vector2(layout.plaza[0], layout.plaza[2])
	if p.distance_to(plaza) < layout.plaza_radius + 0.5:
		return true
	return false

func _build_grass() -> void:
	grass_mat = ShaderMaterial.new()
	grass_mat.shader = load("res://shaders/grass.gdshader")
	var mesh := _blade_mesh()
	mesh.surface_set_material(0, grass_mat)
	var space := get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var xforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var flowers: Array[Transform3D] = []
	var target := 700000
	var radius := 95.0
	var q := PhysicsRayQueryParameters3D.new()
	var attempts := 0
	while xforms.size() < target and attempts < target * 4:
		attempts += 1
		var r := sqrt(rng.randf()) * radius
		var a := rng.randf() * TAU
		var p := Vector2(cos(a) * r, sin(a) * r)
		if _on_road_or_building(p):
			continue
		q.from = Vector3(p.x, 80, p.y)
		q.to = Vector3(p.x, -30, p.y)
		var hit := space.intersect_ray(q)
		if attempts < 400 and OS.get_environment("GRASS_DEBUG") != "":
			print("hit ", "none" if hit.is_empty() else str(hit.collider.get_parent().name) + " n=" + str(hit.normal))
		if hit.is_empty() or not String(hit.collider.get_parent().name).begins_with("Terrain"):
			continue
		if hit.normal.y < 0.8:
			continue
		var outside: bool = r > layout.wall_radius + 4.0
		var h := rng.randf_range(0.25, 0.55) if outside else rng.randf_range(0.1, 0.2)   # 城內是修剪過的短草
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(0.8, h, 0.8))
		basis = basis.rotated(Vector3(rng.randf() - 0.5, 0, rng.randf() - 0.5).normalized(), rng.randf_range(0.0, 0.25))
		xforms.append(Transform3D(basis, hit.position - Vector3(0, 0.02, 0)))
		var tint := rng.randf_range(0.8, 1.15)
		if outside:
			colors.append(Color(tint, tint * rng.randf_range(0.95, 1.05), tint * 0.9))
		else:
			colors.append(Color(tint * 1.05, tint * 1.12, tint * 0.85))
		if rng.randf() < (0.045 if outside else 0.012):
			flowers.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU), hit.position + Vector3(0, h * rng.randf_range(0.7, 1.1), 0)))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_color(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 140.0
	add_child(mmi)
	print("grass blades: ", xforms.size(), " flowers: ", flowers.size())
	_build_flowers(flowers, rng)

func _build_flowers(xs: Array[Transform3D], rng: RandomNumberGenerator) -> void:
	# 小花：五瓣星形平面＋花心，顏色隨機
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 5:
		var a0 := TAU * i / 5.0
		var a1 := a0 + TAU / 10.0
		var a2 := a0 - TAU / 10.0
		for v in [Vector3.ZERO, Vector3(cos(a1), 0, sin(a1)) * 0.035, Vector3(cos(a0), 0, sin(a0)) * 0.075,
				Vector3.ZERO, Vector3(cos(a0), 0, sin(a0)) * 0.075, Vector3(cos(a2), 0, sin(a2)) * 0.035]:
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	var mesh := st.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 0.8
	mesh.surface_set_material(0, m)
	var palette := [Color("ffffff"), Color("ffe066"), Color("f7a8c4"), Color("b69cf0"), Color("ff9f6b")]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xs.size()
	for i in xs.size():
		mm.set_instance_transform(i, xs[i])
		mm.set_instance_color(i, palette[rng.randi() % palette.size()])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 90.0
	add_child(mmi)

# ---------- 角色 ----------
func _spawn_actors() -> void:
	if ResourceLoader.exists("res://scenes/actors.gd"):
		pass
	var actors_script := load("res://scripts/actors.gd") if ResourceLoader.exists("res://scripts/actors.gd") else null
	if actors_script:
		var a: Node3D = actors_script.new()
		a.name = "Actors"
		add_child(a)
		a.fx = load("res://scripts/fx.gd").new()
		a.fx.name = "Fx"
		add_child(a.fx)
		a.sfx = load("res://scripts/sfx.gd").new()
		add_child(a.sfx)
		a.nature = nature
		a.setup(layout)
		fog.target = a.player

# ---------- 巡夜點燈：燈、進度、HUD ----------
## 全部同步執行（不能 await）：actors 的 _physics_process 不能在旗標設好之前跑到
func _setup_loop() -> void:
	var a: Node3D = get_node_or_null("Actors")
	if a == null:
		return
	a.ai_enabled = combat_on
	a.damage_enabled = combat_on
	lamps = load("res://scripts/lamps.gd").new()
	lamps.name = "Lamps"
	add_child(lamps)
	if world_on:
		lamps.setup(a, $Props, fog, layout)
	progress = load("res://scripts/progress.gd").new()
	progress.name = "Progress"
	add_child(progress)
	if OS.get_environment("SELFTEST") != "":
		progress.save_path = "user://selftest_save.json"
	if OS.get_environment("PERF") != "":
		progress.save_path = "user://perf_save.json"   # 效能探針不可讀寫正式存檔
	progress.persist = combat_on and OS.get_environment("PERF") == ""
	progress.weather_enabled = combat_on and OS.get_environment("FOG") == ""
	progress.manage_mouse = combat_on
	progress.setup(a, lamps, fog, $Props, layout)
	if combat_on:
		progress.place_player_in_town()
	hud = load("res://scripts/hud.gd").new()
	hud.name = "Hud"
	add_child(hud)
	hud.setup(a, lamps, progress)
	hud.visible = combat_on
	if world_on:
		_prewarm(a)

## 預熱：點燈的光暈與光點粒子、受擊閃白，第一次出現時要臨時編譯 shader，曾讓點燈那一幀卡 44 ms。
## 進場時在鏡頭前放一份極小的，畫幾幀讓 shader 編好再移除
func _prewarm(a: Node3D) -> void:
	var holder := Node3D.new()
	holder.name = "Prewarm"
	add_child(holder)
	var q := QuadMesh.new()
	q.size = Vector2.ONE * 0.001
	var halo := MeshInstance3D.new()
	halo.mesh = q
	halo.material_override = lamps._halo_material()
	holder.add_child(halo)
	var flash := MeshInstance3D.new()
	flash.mesh = q
	var fm := StandardMaterial3D.new()   # 跟 actors._ensure_flash 同一組設定
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flash.material_overlay = fm
	holder.add_child(flash)
	warm_mats.append(fm)   # 要一直持有：同設定的標準材質共用一份 shader，最後一份材質釋放時 shader 也會被丟掉
	# fx 的粒子與劍光拖尾：平常是空的不會畫，第一次出招才編譯，曾讓第一刀卡 26–36 ms
	var mats := []
	for g in a.fx.find_children("*", "GeometryInstance3D", true, false):
		if g.material_override:
			mats.append(g.material_override)
		if g is MultiMeshInstance3D and g.multimesh and g.multimesh.mesh:
			var mm_mesh: Mesh = g.multimesh.mesh
			for si in mm_mesh.get_surface_count():
				if mm_mesh.surface_get_material(si):
					mats.append(mm_mesh.surface_get_material(si))
			if mm_mesh is PrimitiveMesh and (mm_mesh as PrimitiveMesh).material:
				mats.append((mm_mesh as PrimitiveMesh).material)
	for mat in mats:
		var mi := MeshInstance3D.new()
		mi.mesh = q
		mi.material_override = mat
		holder.add_child(mi)
	var motes: GPUParticles3D = lamps._make_motes()
	motes.preprocess = 0.0
	motes.scale = Vector3.ONE * 0.001
	holder.add_child(motes)
	for i in 8:
		await get_tree().process_frame
		var cam := get_viewport().get_camera_3d()
		if cam:
			holder.global_transform = cam.global_transform.translated_local(Vector3(0, 0, -0.5))
	holder.queue_free()

# ---------- 截圖 ----------
func _vec(s: String) -> Vector3:
	var p := s.split(",")
	return Vector3(float(p[0]), float(p[1]), float(p[2]))

func _ground(p: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, 200, p.z), Vector3(p.x, -50, p.z))
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.position.y if not hit.is_empty() else 0.0

func _screenshot_mode() -> void:
	var t := OS.get_environment("TIME")
	if t != "":
		if grass_mat:
			grass_mat.set_shader_parameter("time_override", float(t))
		nature.set_time(float(t))
		$Props.set_time(float(t))
	var cam := Camera3D.new()
	cam.fov = 55
	cam.far = 1200
	add_child(cam)
	var cp := _vec(OS.get_environment("CAM"))
	var lp := _vec(OS.get_environment("LOOK"))
	if OS.get_environment("REL") != "":  # y 當成離地高度
		cp.y += _ground(cp)
		lp.y += _ground(lp)
	cam.global_position = cp
	cam.look_at(lp)
	cam.make_current()
	var frames := int(OS.get_environment("FRAMES")) if OS.get_environment("FRAMES") != "" else 90
	for i in frames:
		await get_tree().process_frame
	print("fps ", Engine.get_frames_per_second(), " frames ", frames, " msec ", Time.get_ticks_msec())
	var img := get_viewport().get_texture().get_image()
	img.save_png(OS.get_environment("SHOT"))
	print("saved ", OS.get_environment("SHOT"))
	get_tree().quit()
