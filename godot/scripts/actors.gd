extends Node3D
## 角色：玩家（燈籠守夜人）、村民（沿街走、玩家靠近會轉頭看）、坐騎（R 召喚／上下坐騎）。
## 截圖模式下可用環境變數 DEMO=<秒> 讓時間快轉，角色走到指定位置。

const HERO := "res://assets/chars/hero.glb"
const VILLAGERS := ["res://assets/chars/villager_badger.glb", "res://assets/chars/villager_heron.glb"]
const ELK := "res://assets/chars/mount_elk.glb"
# 試放的敵人（KayKit Skeletons，CC0）：[檔名, x, z, 手上有沒有刀]
const ENEMIES := [["Skeleton_Warrior", -22.0, 96.0, true], ["Skeleton_Minion", -26.0, 92.0, true], ["Skeleton_Minion", -18.5, 91.5, false]]
const ENEMY_SCALE := 0.8   # 模型約 2.17 m，縮到跟村民差不多

var layout: Dictionary
var player: CharacterBody3D
var player_visual: Node3D
var player_anim: AnimationPlayer
var cam_pivot: Node3D
var spring: SpringArm3D
var camera: Camera3D
var elk: Node3D
var elk_anim: AnimationPlayer
var mounted := false
var villagers: Array = []
var stall_vs: Array = []
var enemies: Array = []
var wisp: Node3D
var yaw := 0.0
var pitch := -0.25
var vel_y := 0.0
var demo := OS.get_environment("DEMO") != ""
var demo_t := 0.0
var demo_mounted_once := false
var demo_dismounted := false
# 回饋與戰鬥
var fx: Node3D
var nature: Node3D
var step_dist := 0.0
var step_side := 1.0
var trail: Array = []          # 腳印：[位置, 剩餘秒數, 起始半徑]
var was_on_floor := true
var fall_speed := 0.0
var wall_cd := 0.0
var shake := 0.0
var squash := 0.0
var squash_v := 0.0
var skeleton: Skeleton3D
var pose: SkeletonModifier3D
var sword_hand: Node3D
var sword_back: Node3D
var sword_tip: Marker3D
var sword_hilt: Marker3D
var attacking := false
var attack_t := 0.0
var attack_swing := 0
var attack_queued := false
var attack_hit := false
var attack_rest := 0.0     # 收劍倒數
var plunge := 0            # 下劈：0 沒有、1 空中舉劍、2 俯衝
var plunge_t := 0.0
var stop_left := 0.0       # 卡肉剩餘秒數：只停玩家和被打的人，世界照常動
var attack_landed := false # 這一擊打中了，收掉往前踏的衝力
var whoosh_done := false
var cam_kick := Vector2.ZERO
var cam_kick_v := Vector2.ZERO
var fov_kick := 0.0
var shake_t := 0.0
var sfx: Node
var hold_t := -1.0         # 截圖用：固定在某個揮劍時間點
# 鏡頭距離：滾輪調整，拉到最近再滾一下進第一人稱，V 直接切換
var cam_dist := 5.5        # 第三人稱的目標距離
var cam_cur := 5.5         # 目前距離（平滑追 cam_dist，第一人稱時追 0）
var first_person := false
var eye_h := 1.2           # 第一人稱眼睛高度，建角色時從 head 骨頭算
var body_hidden := false
var body_meshes: Array = []

# 示範時間軸：[開始秒, 前進量, 側向量, 跑步, 鏡頭 yaw]
const DEMO_STEPS := [
	[0.0, 0.0, 0.0, false, 0.0],     # 站著（idle）
	[1.5, 1.0, 0.0, false, 0.0],     # 走向城門
	[4.5, 1.0, 0.0, true, 0.0],      # 跑
	[7.0, 0.0, 0.0, false, 0.0],     # 停、召喚坐騎（7.3 秒）
	[8.0, 1.0, 0.0, false, 0.0],     # 騎進城
	[11.0, 0.7, 0.7, false, -0.5],   # 廣場前往右繞，避開噴水池
	[12.6, 0.0, 0.0, false, -0.5],   # 停、下坐騎（12.9 秒）
	[13.6, 1.0, -0.2, false, -0.5],  # 走向攤販
	[15.6, 0.0, 0.0, false, 2.4],    # 停下，鏡頭繞到前面看大家轉頭
]
const DEMO_END := 21.0

const WALK_SPEED := 2.4
const RUN_SPEED := 6.0
const MOUNT_SPEED := 9.0
const GRAVITY := 22.0
const WORLD_R := 300.0    # 可走範圍半徑；地形只到 ±360，山脊外就是虛空
const FALL_Y := -40.0     # 掉到地形下方就送回出生點
const JUMP_V := 8.0
# 每段的節奏：[總時間, 命中點(0..1), 卡肉秒數, 擊退, 鏡頭晃動, 鏡頭推力, 鏡頭內縮度]。前兩段快，第三段有明顯的蓄力和收尾
const SWINGS := [
	{"time": 0.40, "at": 0.42, "stop": 0.05, "knock": 5.0, "shake": 0.24, "kick": Vector2(1.2, 0.0), "fov": 0.9},
	{"time": 0.40, "at": 0.42, "stop": 0.06, "knock": 6.0, "shake": 0.26, "kick": Vector2(-1.4, 0.0), "fov": 1.1},
	{"time": 0.62, "at": 0.50, "stop": 0.11, "knock": 9.5, "shake": 0.36, "kick": Vector2(0.0, -2.6), "fov": 2.2},
	{"time": 0.55, "at": 0.44, "stop": 0.13, "knock": 11.0, "shake": 0.52, "kick": Vector2(0.0, -3.6), "fov": 3.2},   # 跳起下劈，落地才算命中
]
const PLUNGE_HOP := 6.5      # 按下時再往上蹬一下，看得出蓄力
const PLUNGE_HANG := 0.24    # 舉劍停在空中的秒數
const PLUNGE_FALL := 26.0    # 俯衝速度
const PLUNGE_R := 2.6        # 落地的影響半徑
const PLUNGE_MIN_H := 0.6    # 離地太近不能下劈，避免一跳就砸
const SHEATHE_AFTER := 2.5
const CAM_MIN := 2.0
const CAM_MAX := 9.0
const CAM_STEP := 0.8
var rmb_look := false   # 右鍵按住中
const TP_PITCH_MIN := -0.6   # 第三人稱最多往下看約 34°，避免變成俯視
const ASSIST_R := 4.0                 # 出招輕度瞄準：這個距離內的骷髏
const ASSIST_ANG := 0.785398          # 跟出招方向夾角在這之內才修正
const PUSH_R := 0.75        # 玩家和村民的軟碰撞半徑（兩人圓心距）
const SWORD := "res://assets/chars/sword.glb"

# ---------- 巡夜點燈：骷髏 AI、血量、燐火、光量 ----------
signal embers_changed(n: int)
signal light_changed(light: float, light_max: float)
signal player_hurt(amount: float, from: Vector3)
signal player_knocked_out()
signal enemy_died(d: Dictionary)
signal enemy_respawned(d: Dictionary)

# 開關（預設全關，由 main 依模式打開；舊測試、DEMO、REEL、截圖都假設骷髏不動、打不死）
var ai_enabled := false          # 骷髏移動、預備、出招（出招命中才扣玩家光量）
var damage_enabled := false      # 玩家揮劍／下劈會扣骷髏血、會打死
# 升級要調的數值（progress 寫入）
var sword_damage_mult := 1.0
var plunge_r_mult := 1.0         # 下劈落地半徑＝PLUNGE_R × 這個
var light_max := 100.0
var light := 100.0
# 燐火（這趟身上帶的，未入庫）
var embers := 0
var orbs: Array = []             # 飛行中的燐火：{node, pos, vel, t, value, ...}
var orbs_use_wisp := true        # 實際條件＝orbs_use_wisp and wisp != null
# 失敗與重生
var gate_return := Vector3(0, 0, 50)   # 光量歸零送回的位置（城門內側大道），y 由 _ground_y 算
var respawn_time := 25.0
var respawn_min_dist := 18.0     # 玩家離 home 超過這距離才重生
var invuln_t := 0.0              # 剩餘無敵秒數
var windup_gap_t := 0.0          # 距離上一隻開始預備還要等幾秒
var hurt_since := 999.0          # 距上次受傷的秒數（光量回復用）
var hurt_kb := Vector3.ZERO      # 被打中的小擊退
var ember_sfx_cd := 0.0
var _orb_mat: ShaderMaterial
var _orb_mesh: QuadMesh
const EMBER_COL := Color("9ff2e0")    # 燐火色，HUD 也用這個
const LIGHT_COL := Color("ffd27a")    # 光量色，同 wisp 的 COL_IDLE

const SWING_DAMAGE := [1.0, 1.0, 1.6, 2.0]   # 索引同 SWINGS，3 是下劈；實際傷害 × sword_damage_mult
const ENEMY_STATS := {
	"Skeleton_Warrior": {"hp": 5.0, "dmg": 18.0, "ember": 3},
	"Skeleton_Minion":  {"hp": 3.0, "dmg": 12.0, "ember": 2},
}
const AGGRO_R := 9.0         # 玩家進入這距離（且離 home ≤ HOME_R + 3）就發現
const ATTACK_R := 1.5        # 走到這距離內開始預備
const STRIKE_R := 1.9        # 出招判定距離
const STRIKE_COS := 0.5      # 出招判定：玩家在骷髏面向 ±60° 內
const HOME_R := 12.0         # 離 home 超過就放棄追擊、回家
const CHASE_SPEED := 1.6
const RETURN_SPEED := 2.4
const WINDUP := 0.65         # 預備秒數：攻擊動畫放慢舉起、停頓＋冷色閃光
const WINDUP_HOLD := 0.2     # 預備的最後這一段比例：劍舉在最高點停住，讓玩家看得出要出手
const STRIKE_AT := 0.1       # 出招後多久判定命中
const STRIKE_TIME := 0.35    # 出招狀態的長度，之後進 recover
const RECOVER := 0.7
const ATTACK_CD := 1.4
const MAX_ATTACKERS := 2     # 同時能進入預備的骷髏上限
const WINDUP_GAP := 0.6      # 兩隻骷髏開始預備至少相隔這麼久，避免同一刻一起砍下
const ATTACK_CD_JITTER := 0.35   # 冷卻加上 0~這個秒數的抖動，避免一直同步出手
const SEPARATE_R := 0.8      # 骷髏之間的最小間距
const LIGHT_REGEN := 4.0     # 每秒回復
const LIGHT_REGEN_DELAY := 3.0
const HURT_INVULN := 0.8
const KO_INVULN := 2.0
const DEATH_HIDE := 2.6      # 死亡動畫後多久沉入地面並隱藏
const SINK_TIME := 1.0
const SINK_DEPTH := 0.5
const RISE_TIME := 2.3       # Skeletons_Awaken_Floor 的長度
const ORB_HOVER := 0.6
const ORB_PICKUP_R := 3.0    # 沒有光靈時，玩家走到這距離內燐火才飛過來
const ORB_WISP_R := 14.0     # 有光靈時，玩家在這距離內燐火就飛向光靈
const ORB_SPEED := 9.0
const WALK_ANIM := "Walking_D_Skeletons"
const RUN_ANIM := "Running_A"
const IDLE_ANIM := "Idle_Combat"
const DEATH_ANIM := "Death_C_Skeletons"
const RISE_ANIM := "Skeletons_Awaken_Floor"
# 出招動畫：[有刀, 空手]，以及舉到最高點的時間（動畫秒數；預備時放慢播到這裡）
const ATK_ANIM_ARMED := "1H_Melee_Attack_Chop"
const ATK_ANIM_UNARMED := "Unarmed_Melee_Attack_Punch_A"
const ATK_RAISE_ARMED := 0.38
const ATK_RAISE_UNARMED := 0.5


static func find_anim(root: Node) -> AnimationPlayer:
	var a := root.find_children("*", "AnimationPlayer", true, false)
	return a[0] if a.size() > 0 else null


static func set_loops(ap: AnimationPlayer, names: Array) -> void:
	for n in names:
		if ap.has_animation(n):
			ap.get_animation(n).loop_mode = Animation.LOOP_LINEAR


func setup(l: Dictionary) -> void:
	layout = l
	_make_player()
	_make_villagers()
	_make_enemies()
	_make_elk()
	if OS.get_environment("WISP") != "0":
		wisp = load("res://scripts/wisp.gd").new()
		wisp.name = "Wisp"
		add_child(wisp)
		wisp.setup(self)


func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


func _ground_y(x: float, z: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 400, z), Vector3(x, -40, z))
	if player:
		q.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.position.y if not hit.is_empty() else 0.0


# ---------- 玩家 ----------
func _make_player() -> void:
	player = CharacterBody3D.new()
	player.name = "Player"
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.3
	col.shape = cap
	col.position.y = 0.65
	player.add_child(col)
	player_visual = load(HERO).instantiate()
	player_visual.rotation.y = PI  # 模型面向 +Z，Godot 前方是 -Z
	player.add_child(player_visual)
	player_anim = find_anim(player_visual)
	set_loops(player_anim, ["idle", "walk", "run"])
	player_anim.play("idle")
	add_child(player)
	var sp := _v(layout.spawn)
	var env_p := OS.get_environment("PLAYER")   # 截圖用：PLAYER=x,z
	if env_p != "":
		sp = Vector3(float(env_p.get_slice(",", 0)), 0, float(env_p.get_slice(",", 1)))
	player.global_position = Vector3(sp.x, _ground_y(sp.x, sp.z) + 0.1, sp.z)
	_make_weapon()
	var head := skeleton.find_bone("head")
	if head >= 0:
		eye_h = (skeleton.global_transform * skeleton.get_bone_global_rest(head)).origin.y - player.global_position.y + 0.08
	for g in player_visual.find_children("*", "GeometryInstance3D", true, false):
		if not sword_hand.is_ancestor_of(g):   # 手上的劍第一人稱也要看得到
			body_meshes.append([g, g.cast_shadow])
	yaw = 0.0  # 面向北（城門）

	cam_pivot = Node3D.new()
	add_child(cam_pivot)
	spring = SpringArm3D.new()
	spring.spring_length = 5.5
	# 用球體掃掠：單條射線只保證中心點，貼著地面時鏡頭只離地幾公分。半徑要小於玩家膠囊（0.3），起點才不會卡進牆裡
	var cam_shape := SphereShape3D.new()
	cam_shape.radius = 0.25
	spring.shape = cam_shape
	spring.margin = 0.12
	spring.add_excluded_object(player.get_rid())
	cam_pivot.add_child(spring)
	camera = Camera3D.new()
	camera.fov = 60
	camera.far = 1200
	spring.add_child(camera)
	if OS.get_environment("SHOT") == "":
		camera.make_current()
		# 預設不抓游標：右鍵拖曳轉視角；Esc 切成移動滑鼠就轉的模式（遠端桌面下該模式無效）


# ---------- 武器 ----------
func _make_weapon() -> void:
	skeleton = player_visual.find_children("*", "Skeleton3D", true, false)[0]
	var hand := skeleton.find_bone("hand_r")
	var rest := skeleton.get_bone_global_rest(hand)
	var F := (skeleton.get_bone_global_rest(skeleton.find_bone("middle_01_r")).origin - rest.origin).normalized()   # 手指方向
	var thumb := (skeleton.get_bone_global_rest(skeleton.find_bone("thumb_01_r")).origin - rest.origin).normalized()
	var blade := (thumb - F * thumb.dot(F)).normalized()   # 握拳時劍身從拇指那側伸出去
	var grip := Transform3D(Basis(F, blade, F.cross(blade)).orthonormalized(), rest.origin + F * 0.09)
	var at := BoneAttachment3D.new()
	at.bone_name = "hand_r"
	skeleton.add_child(at)
	sword_hand = load(SWORD).instantiate()
	sword_hand.transform = rest.affine_inverse() * grip
	at.add_child(sword_hand)
	sword_hilt = Marker3D.new(); sword_hilt.position = Vector3(0, 0.08, 0); sword_hand.add_child(sword_hilt)
	sword_tip = Marker3D.new(); sword_tip.position = Vector3(0, 0.68, 0); sword_hand.add_child(sword_tip)
	sword_hand.visible = false
	# 收劍：斜背在背上（劍柄在右肩後）
	var back := BoneAttachment3D.new()
	back.bone_name = "spine_05"
	skeleton.add_child(back)
	sword_back = load(SWORD).instantiate()
	var spine := skeleton.get_bone_global_rest(skeleton.find_bone("spine_05"))
	var to_sk := (player_visual.global_basis.inverse() * skeleton.global_basis).orthonormalized().inverse()
	var dn := (to_sk * Vector3(0.45, -1, -0.12)).normalized()    # 劍尖朝左下（角色空間）
	var side := (to_sk * Vector3(0, 0, 1)).cross(dn).normalized()
	var at_back := Transform3D(Basis(side, dn, side.cross(dn)).orthonormalized(), spine.origin + to_sk * Vector3(-0.05, 0.02, -0.2))
	sword_back.transform = spine.affine_inverse() * at_back
	back.add_child(sword_back)
	pose = load("res://scripts/attack_pose.gd").new()
	skeleton.add_child(pose)
	pose.bind(skeleton)
	pose.to_skeleton = to_sk
	pose.blade_local = (rest.basis.inverse() * blade).normalized()
	pose.curl_axis_local = (rest.basis.inverse() * blade).normalized()
	var h := OS.get_environment("ATTACK_HOLD")    # 截圖用：ATTACK_HOLD=<段數>:<0..1>
	if h != "":
		attack_swing = int(h.get_slice(":", 0))
		hold_t = float(h.get_slice(":", 1))
		attacking = true
		_show_sword(true)


func _show_sword(in_hand: bool) -> void:
	sword_hand.visible = in_hand
	sword_back.visible = not in_hand


## 出招朝向：有按方向鍵就朝那個方向（以鏡頭為基準），沒按就維持目前面向；第一人稱一律朝鏡頭。
## 前方 45 度、4 m 內有骷髏時，轉向最近的那隻
func _attack_facing() -> float:
	var face := player.rotation.y
	if first_person:
		face = yaw
	else:
		var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		if input.length() > 0.2:
			var d := Vector3(input.x, 0, input.y).rotated(Vector3.UP, yaw)
			face = atan2(-d.x, -d.z)
	var fwd := Vector3(-sin(face), 0.0, -cos(face))
	var best_score := INF
	for d in enemies:
		if d.dead:
			continue   # 死掉的不納入瞄準
		var to: Vector3 = d.node.global_position - player.global_position
		to.y = 0.0
		var dist := to.length()
		if dist > ASSIST_R or dist < 0.05:
			continue
		var ang := acos(clampf(fwd.dot(to / dist), -1.0, 1.0))
		if ang > ASSIST_ANG:
			continue
		var score := dist + ang * 2.0
		if score < best_score:
			best_score = score
			face = atan2(-to.x, -to.z)
	return face


func _start_attack(swing: int, face: float = NAN) -> void:
	attacking = true
	attack_t = 0.0
	attack_swing = swing
	attack_hit = false
	attack_landed = false
	whoosh_done = false
	attack_queued = false
	attack_rest = SHEATHE_AFTER
	_show_sword(true)
	# 沒指定方向（示範片、自我測試）就朝鏡頭方向揮
	player.rotation.y = yaw if is_nan(face) else face


func _update_attack(dt: float) -> void:
	if hold_t >= 0.0:
		pose.swing = attack_swing
		pose.t = hold_t
		pose.weight = 1.0
		return
	if plunge != 0:
		_update_plunge()
		return
	if stop_left > 0.0:
		stop_left -= dt
		player_anim.speed_scale = 0.0
		return
	if attacking:
		var cfg: Dictionary = SWINGS[attack_swing]
		attack_t += dt / cfg.time
		pose.swing = attack_swing
		if not whoosh_done and attack_t > cfg.at - 0.2:
			whoosh_done = true
			sfx.play("whoosh_heavy" if attack_swing == 2 else "whoosh")
		pose.t = clampf(attack_t, 0.0, 1.0)
		pose.weight = clampf(attack_t / 0.08, 0.0, 1.0) * clampf((1.0 - attack_t) / 0.18, 0.0, 1.0)
		if attack_t > cfg.at - 0.14 and attack_t < cfg.at + 0.26:   # 只畫真正揮砍的那段，蓄力不畫
			fx.add_trail(sword_hilt.global_position, sword_tip.global_position)
		if attack_t > cfg.at and not attack_hit:
			attack_hit = true
			_resolve_hit()
		if attack_queued and attack_t > 0.62:
			_start_attack((attack_swing + 1) % 3, _attack_facing())
		elif attack_t >= 1.0:
			attacking = false
			pose.weight = 0.0
	elif attack_rest > 0.0:
		attack_rest -= dt
		if attack_rest <= 0.0:
			_show_sword(false)


## 離地夠高才算空中（走下小坡不會誤判）
func _can_plunge() -> bool:
	if mounted or plunge != 0 or player.is_on_floor():
		return false
	var from := player.global_position
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * PLUNGE_MIN_H)
	q.exclude = [player.get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _start_plunge(face: float = NAN) -> void:
	attacking = true
	attack_t = 0.0
	attack_swing = 3
	attack_hit = true
	attack_landed = true
	whoosh_done = true
	attack_queued = false
	attack_rest = SHEATHE_AFTER
	plunge = 1
	plunge_t = 0.0
	vel_y = PLUNGE_HOP
	player.rotation.y = yaw if is_nan(face) else face
	pose.swing = 3
	_show_sword(true)


func _update_plunge() -> void:
	pose.swing = 3
	pose.weight = clampf(plunge_t / 0.06, 0.0, 1.0)
	if plunge == 1:
		pose.t = 0.3 * clampf(plunge_t / PLUNGE_HANG, 0.0, 1.0)
		return
	pose.t = minf(pose.t + 0.004, 0.36)
	fx.add_trail(sword_hilt.global_position, sword_tip.global_position)
	if player.is_on_floor():
		_land_plunge()


func _land_plunge() -> void:
	plunge = 0
	attack_t = 0.42
	var cfg: Dictionary = SWINGS[3]
	var p := player.global_position
	var fwd := -player.global_basis.z
	var struck := 0
	var pr := PLUNGE_R * plunge_r_mult
	for d in villagers + stall_vs + enemies:
		if d.get("dead", false):
			continue
		var n: Node3D = d.node
		var to: Vector3 = n.global_position - p
		to.y = 0.0
		if to.length() < pr:
			var dir := to.normalized() if to.length() > 0.05 else fwd
			var near_cfg := cfg.duplicate()
			near_cfg.knock = cfg.knock * lerpf(1.0, 0.55, to.length() / pr)   # 越靠近落點飛越遠
			_hit_npc(d, dir, near_cfg)
			if damage_enabled and d.has("hp"):
				damage_enemy(d, SWING_DAMAGE[3] * sword_damage_mult, dir)
			fx.impact(n.global_position + Vector3.UP * 0.8 - dir * 0.3, dir, true)
			struck += 1
	var cut: Dictionary = nature.cut_cover(p, fwd, pr, -1.1)
	for s: Vector3 in cut.blades:
		fx.burst("blade", s + Vector3.UP * 0.25, 4, 2.8, 3.4, 0.2, 0.7)
	for s: Vector3 in cut.petals:
		fx.burst("petal", s + Vector3.UP * 0.25, 6, 2.6, 3.0, 0.13, 1.1)
	fx.impact(p + fwd * 0.7 + Vector3.UP * 0.1, Vector3.UP, true)
	for i in 10:
		var a := TAU * i / 10.0
		fx.burst("dust", p + Vector3(cos(a), 0.08, sin(a)) * 0.6, 2, 3.0, 0.4, 0.34, 0.6)
	get_parent().fog.blast(p)
	sfx.play("hit_heavy" if struck > 0 else "hit_hard")
	_add_shake(cfg.shake)
	cam_kick_v += cfg.kick
	fov_kick = maxf(fov_kick, cfg.fov)
	stop_left = cfg.stop


func _resolve_hit() -> void:
	var cfg: Dictionary = SWINGS[attack_swing]
	var heavy := attack_swing == 2
	var fwd := -player.global_basis.z
	var at := player.global_position + Vector3.UP * 0.75
	var struck := 0
	for d in villagers + stall_vs + enemies:
		if d.get("dead", false):
			continue
		var n: Node3D = d.node
		var to: Vector3 = n.global_position - player.global_position
		to.y = 0.0
		if to.length() < 1.9 and to.normalized().dot(fwd) > 0.3:
			var dir := to.normalized()
			_hit_npc(d, dir, cfg)
			if damage_enabled and d.has("hp"):
				damage_enemy(d, SWING_DAMAGE[attack_swing] * sword_damage_mult, dir)
			fx.impact(n.global_position + Vector3.UP * 0.85 - dir * 0.3, dir, heavy)
			struck += 1
	# 砍到牆、房子、道具：火花和金屬聲
	var q := PhysicsRayQueryParameters3D.create(at, at + fwd * 1.5)
	q.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var hard: bool = not hit.is_empty() and hit.normal.y < 0.6
	if hard:
		fx.impact(hit.position, hit.normal, false)
	# 砍草：揮過的扇形裡，草被削短、噴出草屑和花瓣（第三擊是直劈，範圍窄但遠）
	var tip := player.global_position + fwd * 1.1
	if player.is_on_floor():
		var cut: Dictionary = nature.cut_cover(player.global_position, fwd, 2.2 if heavy else 1.9, 0.55 if heavy else -0.1)
		for s: Vector3 in cut.blades:
			fx.burst("blade", s + Vector3.UP * 0.3, 4, 2.4, 3.2, 0.2, 0.7)
		for s: Vector3 in cut.petals:
			fx.burst("petal", s + Vector3.UP * 0.25, 5, 1.8, 2.4, 0.13, 1.0)
	# 每一揮都帶起風，把前方的霧吹開
	get_parent().fog.gust(player.global_position + Vector3.UP * 1.1, fwd, heavy)
	if struck > 0:
		sfx.play("hit_heavy" if heavy else "hit_soft")
	elif hard:
		sfx.play("hit_hard")
	if struck == 0 and not hard:
		return
	attack_landed = true
	if heavy:
		fx.burst("dust", tip + Vector3.UP * 0.05, 5, 2.8, 0.4, 0.3, 0.4)
	_add_shake(cfg.shake)
	cam_kick_v += cfg.kick
	fov_kick = maxf(fov_kick, cfg.fov)
	stop_left = cfg.stop


## 命中：先定格抖動，卡肉結束才飛出去
func _hit_npc(d: Dictionary, dir: Vector3, cfg: Dictionary) -> void:
	if d.get("dead", false):
		return
	var n: Node3D = d.node
	d.stun = cfg.stop
	d.hit_v = dir * cfg.knock
	var local: Vector3 = n.global_basis.inverse() * dir
	d.hit_lean = Vector2(local.z, -local.x) * (0.1 + 0.02 * cfg.knock)
	d.flash = 1.0
	if d.has("hit_anim"):
		d.anim.play(d.hit_anim, 0.05)   # 有真正的受擊動作就用它，卡肉結束才開始播
	elif d.react == null:
		var sk: Skeleton3D = n.find_children("*", "Skeleton3D", true, false)[0]
		d.react = load("res://scripts/hit_react.gd").new()
		sk.add_child(d.react)
		d.react.bind(sk)
	if d.react != null:
		d.react.dir = dir
		d.react.amount = clampf(cfg.knock / 9.5, 0.6, 1.0)
	if d.anim.speed_scale > 0.0:
		d.anim_speed = d.anim.speed_scale
	d.anim.speed_scale = 0.0
	if d.has("ai"):
		# 骷髏：預備時動畫是放慢的，受擊動作要用正常速度播
		d.anim_speed = 1.0
		if ai_enabled:
			d.ai = "stagger"     # 預備、出招被打斷，這一擊不會扣光量
			d.ai_t = 0.0
	_ensure_flash(d)
	for mi in d.meshes:
		mi.material_overlay = d.flash_mat


func _ensure_flash(d: Dictionary) -> void:
	if d.flash_mat == null:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		d.flash_mat = m
		var n: Node3D = d.node
		d.meshes = n.find_children("*", "MeshInstance3D", true, false)


func _add_shake(a: float) -> void:
	shake = maxf(shake, a)


# ---------- 走路、撞擊的回饋 ----------
func _footstep(pos: Vector3, heavy: bool) -> void:
	var onroad: bool = get_parent()._on_road_or_building(Vector2(pos.x, pos.z))
	if onroad:
		fx.burst("dust", pos + Vector3.UP * 0.05, 3 if heavy else 1, 0.5, 0.35, 0.28 if heavy else 0.2, 0.55)
	else:
		fx.burst("blade", pos + Vector3.UP * 0.15, 8 if heavy else 4, 1.3, 2.4, 0.24, 0.6)
		if randf() < (0.35 if heavy else 0.15):
			fx.burst("petal", pos + Vector3.UP * 0.25, 3, 1.0, 1.8, 0.13, 1.0)
		trail.append([pos, 1.8, 0.85 if not mounted else 1.5])
		if trail.size() > 5:
			trail.pop_front()


func _update_feedback(dt: float, moved: float, running: bool) -> void:
	# 腳步：依移動距離踩點，不依賴動作長度
	var stride := 1.8 if mounted else (1.25 if running else 0.62)
	if player.is_on_floor():
		step_dist += moved
		if step_dist >= stride:
			step_dist = 0.0
			step_side = -step_side
			var side := player.global_basis.x * step_side * (0.45 if mounted else 0.13)
			_footstep(player.global_position + side, running or mounted)
	# 落地
	if player.is_on_floor() and not was_on_floor and fall_speed > 3.0:
		var k := clampf(fall_speed / 10.0, 0.2, 1.0)
		var p := player.global_position
		var road: bool = get_parent()._on_road_or_building(Vector2(p.x, p.z))
		fx.burst("dust" if road else "blade", p + Vector3.UP * 0.08, int(4 + 8 * k), 1.8, 1.0 if road else 2.6, 0.3 if road else 0.16, 0.6)
		_add_shake(0.25 * k)
		squash_v -= 5.0 * k
	was_on_floor = player.is_on_floor()
	fall_speed = maxf(-player.get_real_velocity().y, 0.0)
	# 撞牆（跑步或騎乘時，正面撞上才有反應）
	wall_cd -= dt
	var want := Vector3(player.velocity.x, 0, player.velocity.z)
	if wall_cd <= 0.0 and want.length() > WALK_SPEED * 1.4:
		for i in player.get_slide_collision_count():
			var c := player.get_slide_collision(i)
			var n := c.get_normal()
			if absf(n.y) < 0.5 and want.normalized().dot(n) < -0.7:
				fx.burst("dust", c.get_position(), 6, 1.4, 0.9, 0.3, 0.5)
				_add_shake(0.3)
				squash_v -= 3.5
				wall_cd = 0.55
				break
	# 跟村民、坐騎的軟碰撞：彼此推開，村民被撞會晃一下
	var pp := player.global_position
	var r := PUSH_R + (0.5 if mounted else 0.0)
	for d in villagers + stall_vs + enemies:
		if d.get("dead", false):
			continue
		_soft_collide(d, pp, r, want.length())
	if not mounted and elk:
		var to := Vector3(pp.x - elk.global_position.x, 0, pp.z - elk.global_position.z)
		if to.length() < 1.15 and to.length() > 0.001:
			player.global_position += to.normalized() * (1.15 - to.length()) * minf(1.0, 12.0 * dt)
	# 擠壓彈簧（落地、撞牆時身體一縮再彈回）
	squash_v += (-squash * 180.0 - squash_v * 16.0) * dt
	squash += squash_v * dt
	var sy := 1.0 + clampf(squash, -0.28, 0.28)
	player_visual.scale = Vector3(1.0 / sqrt(sy), sy, 1.0 / sqrt(sy))
	# 草被推開：玩家當下的位置＋還沒彈回的腳印
	var pts := PackedVector4Array()
	pts.append(Vector4(pp.x, pp.y, pp.z, 1.25 if mounted else 0.8))
	var kept := []
	for tr in trail:
		tr[1] -= dt
		if tr[1] > 0.0:
			kept.append(tr)
			pts.append(Vector4(tr[0].x, tr[0].y, tr[0].z, tr[2] * clampf(tr[1] / 1.2, 0.0, 1.0)))
	trail = kept
	while pts.size() < 6:
		pts.append(Vector4.ZERO)
	nature.set_pushers(pts, pp + Vector3.UP * 0.6, 1.3 if mounted else 0.95)


func _soft_collide(d: Dictionary, pp: Vector3, r: float, speed: float) -> void:
	if d.get("dead", false):
		return
	d.cd -= get_physics_process_delta_time()
	var n: Node3D = d.node
	var to := Vector3(pp.x - n.global_position.x, 0, pp.z - n.global_position.z)
	var len := to.length()
	if len >= r or len < 0.001:
		return
	var dir := to / len
	player.global_position += dir * (r - len) * 0.6
	if d.cd <= 0.0 and speed > WALK_SPEED * 0.8:
		d.cd = 0.7
		d.bump_v = -dir * (2.0 + speed * 0.45)
		d.spin = clampf(speed / RUN_SPEED, 0.3, 1.0)
		fx.burst("dust", n.global_position + Vector3.UP * 0.5, 4, 1.2, 0.8, 0.26, 0.45)
		_add_shake(0.1 + 0.14 * clampf(speed / RUN_SPEED, 0.0, 1.0))
		squash_v -= 2.0


## 村民被撞的位移彈簧與身體搖晃
func _npc_spring(d: Dictionary, dt: float, spring_k := 42.0) -> void:
	var n: Node3D = d.node
	if d.flash > 0.0:
		d.flash = move_toward(d.flash, 0.0, dt / 0.11)
		d.flash_mat.albedo_color = Color(1.0, 0.95, 0.85, d.flash * 0.32)
		if d.flash <= 0.0:
			for mi in d.meshes:
				mi.material_overlay = null
	if d.stun > 0.0:
		d.stun -= dt
		n.position = d.base_pos + d.bump + n.global_basis.x * sin(d.stun * 190.0) * 0.022
		if d.stun <= 0.0:
			d.bump_v = d.hit_v
			d.spin = 1.0
			d.lean = d.hit_lean
			d.anim.speed_scale = d.anim_speed
		return
	if d.react != null:
		d.react.amount *= exp(-5.0 * dt)
	d.bump_v += (-d.bump * spring_k - d.bump_v * 7.0) * dt   # spring_k=0：倒下時被打飛就不彈回
	d.bump += d.bump_v * dt
	d.spin = move_toward(d.spin, 0.0, dt * 1.4)
	d.lean *= exp(-5.0 * dt)
	n.position = d.base_pos + d.bump
	n.rotation.x = d.lean.x
	n.rotation.z = sin(d.spin * 18.0) * d.spin * 0.28 + d.lean.y


func _unhandled_input(e: InputEvent) -> void:
	# 按住右鍵拖曳轉視角。不抓游標，遠端桌面只送絕對位置，抓住游標會收不到移動量
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_RIGHT:
		rmb_look = e.pressed
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		if not mounted:
			if _can_plunge():
				_start_plunge(_attack_facing())
			elif plunge != 0:
				pass
			elif not attacking:
				_start_attack(0, _attack_facing())
			elif attack_t > 0.3:
				attack_queued = true
	if e is InputEventMouseMotion and (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or rmb_look):
		yaw -= e.relative.x * 0.004
		pitch = clamp(pitch - e.relative.y * 0.003, -1.2 if first_person else TP_PITCH_MIN, 1.2 if first_person else 0.4)
	if e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			if cam_dist <= CAM_MIN + 0.01:
				_set_first_person(true)
			else:
				cam_dist = maxf(CAM_MIN, cam_dist - CAM_STEP)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if first_person:
				cam_dist = CAM_MIN
				_set_first_person(false)
			else:
				cam_dist = minf(CAM_MAX, cam_dist + CAM_STEP)
	if e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_V:
		_set_first_person(not first_person)
	if e is InputEventKey and e.pressed and e.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
	if e.is_action_pressed("mount"):
		_toggle_mount()


# 鏡頭到正下方地面的距離（晃動幅度不能超過它）
func _set_first_person(on: bool) -> void:
	first_person = on
	if not on:
		pitch = clampf(pitch, TP_PITCH_MIN, 0.4)


## 第一人稱時身體只留影子，低頭還看得到自己的影子
func _hide_body(hide: bool) -> void:
	if hide == body_hidden:
		return
	body_hidden = hide
	for b in body_meshes:
		var g: GeometryInstance3D = b[0]
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if hide else b[1]


func _camera_clearance() -> float:
	var from := camera.global_position
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0)
	q.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return 3.0 if hit.is_empty() else from.y - hit.position.y

# 走到世界邊界時去掉往外的速度，沿邊界滑動，走路動畫也會跟實際速度一致
func _limit_to_world() -> void:
	var pos := Vector2(player.global_position.x, player.global_position.z)
	if pos.length() < WORLD_R:
		return
	var n := pos.normalized()
	var v := Vector2(player.velocity.x, player.velocity.z)
	var out := v.dot(n)
	if out > 0.0:
		v -= n * out
		player.velocity.x = v.x
		player.velocity.z = v.y

func _clamp_to_world() -> void:
	var pos := Vector2(player.global_position.x, player.global_position.z)
	if pos.length() > WORLD_R:
		pos = pos.normalized() * WORLD_R
		player.global_position.x = pos.x
		player.global_position.z = pos.y
	if player.global_position.y < FALL_Y:
		var sp := _v(layout.spawn)
		player.global_position = Vector3(sp.x, _ground_y(sp.x, sp.z) + 0.1, sp.z)
		vel_y = 0.0

func _physics_process(dt: float) -> void:
	if player == null:
		return
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var running := Input.is_action_pressed("run")
	var demo_jump := false
	if demo:
		demo_t += dt
		var step: Array = DEMO_STEPS[0]
		for st in DEMO_STEPS:
			if demo_t >= st[0]:
				step = st
		input = Vector2(step[2], -step[1])
		running = step[3]
		yaw = lerp_angle(yaw, step[4], 1.0 - exp(-1.5 * dt))
		pitch = -0.22
		if demo_t > 7.3 and not demo_mounted_once:
			demo_mounted_once = true
			_toggle_mount()
		if demo_t > 12.9 and mounted and not demo_dismounted:
			demo_dismounted = true
			_toggle_mount()
		if demo_t > DEMO_END:
			get_tree().quit()
	var dir := Vector3(input.x, 0, input.y).rotated(Vector3.UP, yaw)
	var speed := MOUNT_SPEED if mounted else (RUN_SPEED if running else WALK_SPEED)
	if attacking:
		# 揮劍時放慢，揮下去那一刻往前踏一步
		speed *= 0.3
	player.velocity.x = dir.x * speed
	player.velocity.z = dir.z * speed
	if attacking and not attack_landed and attack_t > 0.25 and attack_t < 0.5:
		var lunge := -player.global_basis.z * 3.2
		player.velocity.x += lunge.x
		player.velocity.z += lunge.z
	if hurt_kb.length_squared() > 0.0001:
		# 被骷髏打中：往後退一小步
		player.velocity.x += hurt_kb.x
		player.velocity.z += hurt_kb.z
		hurt_kb *= exp(-9.0 * dt)
	if stop_left > 0.0:
		player.velocity.x = 0.0
		player.velocity.z = 0.0
	var before := player.global_position
	if plunge == 1:
		plunge_t += dt
		vel_y -= GRAVITY * dt
		if plunge_t >= PLUNGE_HANG:
			plunge = 2
			sfx.play("whoosh_heavy")
	elif plunge == 2:
		vel_y = -PLUNGE_FALL
		var drift := -player.global_basis.z * 5.0
		player.velocity.x += drift.x
		player.velocity.z += drift.z
	elif player.is_on_floor():
		vel_y = -1.0
		if Input.is_action_just_pressed("jump") and not mounted:
			vel_y = JUMP_V
			player_anim.play("jump", 0.1)
	else:
		vel_y -= GRAVITY * dt
	player.velocity.y = vel_y
	_limit_to_world()
	player.move_and_slide()
	_clamp_to_world()
	var moved := Vector2(player.global_position.x - before.x, player.global_position.z - before.z).length()
	if first_person and not attacking:
		player.rotation.y = lerp_angle(player.rotation.y, yaw, 1.0 - exp(-12.0 * dt))
	elif dir.length() > 0.05 and not attacking:
		var target := atan2(-dir.x, -dir.z)
		player.rotation.y = lerp_angle(player.rotation.y, target, 1.0 - exp(-12.0 * dt))
	# 依實際移動判斷（撞牆時不會原地跑）
	var real_speed := Vector2(player.get_real_velocity().x, player.get_real_velocity().z).length()
	_update_player_anim(dir.length() > 0.05 and real_speed > 0.5, running)
	_update_attack(dt)
	_update_feedback(dt, moved, running)
	cam_cur = lerpf(cam_cur, 0.0 if first_person else cam_dist, 1.0 - exp(-10.0 * dt))
	var saddle := 1.45 if mounted else 0.0
	var tp_h := 3.0 if mounted else 1.4
	cam_pivot.global_position = player.global_position + Vector3(0, lerpf(eye_h + saddle, tp_h, clampf(cam_cur / CAM_MIN, 0.0, 1.0)), 0)
	cam_pivot.rotation = Vector3(pitch, yaw, 0)
	spring.spring_length = cam_cur + (2.5 if mounted else 0.0) * clampf(cam_cur / CAM_MIN, 0.0, 1.0)
	_hide_body(cam_cur < 0.6)
	_update_villagers(dt)
	_update_light(dt)
	_update_orbs(dt)
	_update_elk(dt)
	# 鏡頭晃動（平方衰減，小晃動幾乎察覺不到）
	shake = move_toward(shake, 0.0, dt * 1.6)
	var a := shake * shake * 0.55
	cam_kick_v += (-cam_kick * 260.0 - cam_kick_v * 22.0) * dt
	cam_kick += cam_kick_v * dt
	fov_kick *= exp(-14.0 * dt)
	camera.fov = 60.0 - fov_kick
	# 鏡頭被擠近地面或牆時不晃，不然會晃進去
	var room := 1.0 if spring.spring_length < 0.3 else smoothstep(0.35, 1.0, spring.get_hit_length() / spring.spring_length)
	var total := (a + cam_kick.length()) * room
	if total > 0.001:
		room *= minf(1.0, maxf(_camera_clearance() - 0.3, 0.0) / total)
	shake_t += dt
	camera.h_offset = (sin(shake_t * 47.0) * a + cam_kick.x) * room
	camera.v_offset = (sin(shake_t * 61.0 + 1.3) * a + cam_kick.y) * room


func _update_player_anim(moving: bool, running: bool) -> void:
	if mounted:
		if player_anim.current_animation != "idle":
			player_anim.play("idle", 0.2)
		return
	if player_anim.current_animation == "jump" and player_anim.is_playing() and not player.is_on_floor():
		return
	var want := "idle"
	if moving:
		want = "run" if running else "walk"
	if player_anim.current_animation != want:
		player_anim.play(want, 0.2)
	# 步頻對齊移動速度（Tripo walk 原地踏步約 1.2 m/s、run 約 3.5 m/s）
	player_anim.speed_scale = 1.0
	if want == "walk":
		player_anim.speed_scale = WALK_SPEED / 1.4
	elif want == "run":
		player_anim.speed_scale = RUN_SPEED / 4.5


# ---------- 村民 ----------
func _make_villagers() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var roads: Array = layout.roads
	for i in 14:
		var path: String = VILLAGERS[i % VILLAGERS.size()]
		var v: Node3D = load(path).instantiate()
		add_child(v)
		var ap := find_anim(v)
		set_loops(ap, ["idle", "walk"])
		ap.play("walk")
		ap.seek(rng.randf() * 2.0)
		var r: Dictionary = roads[rng.randi() % roads.size()]
		var a := _v(r.a)
		var b := _v(r.b)
		# 走在路的一側，避免全部擠在中線
		var side := (b - a).normalized().cross(Vector3.UP) * rng.randf_range(-r.w * 0.3, r.w * 0.3)
		var t := rng.randf()
		villagers.append({"node": v, "anim": ap, "a": a + side, "b": b + side, "t": t, "dir": 1 if rng.randf() < 0.5 else -1,
			"speed": rng.randf_range(0.9, 1.3), "len": a.distance_to(b), "look": 0.0,
			"base_pos": Vector3.ZERO, "bump": Vector3.ZERO, "bump_v": Vector3.ZERO, "spin": 0.0, "cd": 0.0, "stun": 0.0, "hit_v": Vector3.ZERO, "hit_lean": Vector2.ZERO, "lean": Vector2.ZERO, "flash": 0.0, "flash_mat": null, "react": null, "meshes": [], "anim_speed": 1.0})
	# 市集固定攤販（站著）
	var stalls: Array = layout.stalls
	for i in stalls.size():
		var v: Node3D = load(VILLAGERS[i % 2]).instantiate()
		add_child(v)
		var ap := find_anim(v)
		set_loops(ap, ["idle"])
		ap.play("idle")
		ap.seek(i * 0.7)
		var s := _v(stalls[i])
		var plaza := _v(layout.plaza)
		var out := (s - plaza).normalized()
		v.global_position = s + out * 1.2
		var to_plaza := plaza - v.global_position
		v.rotation.y = atan2(to_plaza.x, to_plaza.z)  # 面向廣場（模型正面是 +Z）
		stall_vs.append({"node": v, "anim": ap, "stun": 0.0, "hit_v": Vector3.ZERO, "hit_lean": Vector2.ZERO, "lean": Vector2.ZERO, "flash": 0.0, "flash_mat": null, "react": null, "meshes": [], "anim_speed": 1.0, "base": v.rotation.y, "base_pos": v.global_position, "bump": Vector3.ZERO, "bump_v": Vector3.ZERO, "spin": 0.0, "cd": 0.0})


func _make_enemies() -> void:
	# enemies[0..2] 永遠是這三隻，位置、朝向、動畫起點都跟以前一樣
	for e in ENEMIES:
		spawn_enemy(e[0], Vector3(e[1], 0.0, e[2]), e[3])


func _update_villagers(dt: float) -> void:
	var pp := player.global_position
	_update_enemies(dt)
	for d in stall_vs:
		var n: Node3D = d.node
		var target: float = d.base
		if n.global_position.distance_to(pp) < 6.0:
			var to := pp - n.global_position
			target = atan2(to.x, to.z)
		n.rotation.y = lerp_angle(n.rotation.y, target, 1.0 - exp(-4.0 * dt))
		_npc_spring(d, dt)
	for d in villagers:
		var n: Node3D = d.node
		var near := n.global_position.distance_to(pp) < 4.0
		if near:
			# 停下來轉頭看玩家
			var to := pp - n.global_position
			var target := atan2(to.x, to.z)
			n.rotation.y = lerp_angle(n.rotation.y, target, 1.0 - exp(-5.0 * dt))
			if d.anim.current_animation != "idle":
				d.anim.play("idle", 0.3)
			_npc_spring(d, dt)
			continue
		if d.anim.current_animation != "walk":
			d.anim.play("walk", 0.3)
		d.anim.speed_scale = d.speed / 1.2
		d.t += d.dir * d.speed * dt / max(d.len, 0.1)
		if d.t > 1.0 or d.t < 0.0:
			d.dir *= -1
			d.t = clamp(d.t, 0.0, 1.0)
		var p: Vector3 = d.a.lerp(d.b, d.t)
		p.y = 0.0
		var fwd: Vector3 = (d.b - d.a) * d.dir
		d.base_pos = p
		n.rotation.y = lerp_angle(n.rotation.y, atan2(fwd.x, fwd.z), 1.0 - exp(-6.0 * dt))
		_npc_spring(d, dt)


# ---------- 骷髏：建立、血量、死亡、重生 ----------
func _sfx(group: String, db := 0.0) -> void:
	if sfx and sfx.streams.has(group):
		sfx.play(group, db)


## 建立一隻骷髏並 append 到 enemies。pos.y 由 _ground_y 重算；yaw 是 NAN 時面向城門外大道
func spawn_enemy(kind: String, pos: Vector3, armed: bool, camp := -1, face_yaw := NAN) -> Dictionary:
	var v: Node3D = load("res://assets/chars/kaykit/%s.glb" % kind).instantiate()
	add_child(v)
	v.scale = Vector3.ONE * ENEMY_SCALE
	var ap := find_anim(v)
	set_loops(ap, [IDLE_ANIM, WALK_ANIM, RUN_ANIM])
	ap.play(IDLE_ANIM)
	ap.seek(enemies.size() * 0.37)
	if armed:
		var at := BoneAttachment3D.new()
		at.bone_name = "handslot.r"
		v.find_children("*", "Skeleton3D", true, false)[0].add_child(at)
		at.add_child(load("res://assets/chars/kaykit/Skeleton_Blade.gltf").instantiate())
	var p := Vector3(pos.x, _ground_y(pos.x, pos.z), pos.z)
	v.global_position = p
	v.rotation.y = atan2(-p.x, 84.0 - p.z) if is_nan(face_yaw) else face_yaw    # 預設面向城門外的大道
	v.set_meta("dead", false)
	var st: Dictionary = ENEMY_STATS.get(kind, ENEMY_STATS["Skeleton_Warrior"])
	var d := {"node": v, "anim": ap, "hit_anim": "Hit_A", "stun": 0.0, "hit_v": Vector3.ZERO, "hit_lean": Vector2.ZERO, "lean": Vector2.ZERO, "flash": 0.0, "flash_mat": null, "react": null, "meshes": [], "anim_speed": 1.0, "base": v.rotation.y, "base_pos": p, "bump": Vector3.ZERO, "bump_v": Vector3.ZERO, "spin": 0.0, "cd": 0.0,
		"kind": kind, "armed": armed, "hp": float(st.hp), "hp_max": float(st.hp), "dmg": float(st.dmg), "ember": int(st.ember),
		"dead": false, "respawn": true, "respawn_t": -1.0, "home": p, "camp": camp, "ai": "idle", "ai_t": 0.0, "atk_cd": 0.0,
		"struck": false, "death_played": false, "gy_t": 0.0}
	enemies.append(d)
	return d


## 扣血（不看 damage_enabled）；回傳是否打死
func damage_enemy(d: Dictionary, amount: float, _dir: Vector3) -> bool:
	if d.get("dead", false) or not d.has("hp"):
		return false
	d.hp = maxf(float(d.hp) - amount, 0.0)
	if d.hp <= 0.001:
		kill_enemy(d)
		return true
	return false


func kill_enemy(d: Dictionary, drop_embers := true) -> void:
	if d.get("dead", false):
		return
	var n: Node3D = d.node
	d.dead = true
	d.hp = 0.0
	d.ai = "dying"
	d.ai_t = 0.0
	d.death_played = false
	d.respawn_t = -1.0
	d.anim_speed = 1.0
	n.set_meta("dead", true)
	if d.flash <= 0.0:
		_clear_overlay(d)
	_sfx("enemy_death")
	if drop_embers:
		spawn_orbs(n.global_position + Vector3.UP * 1.1, int(d.ember))
	enemy_died.emit(d)


## 立即在 home 重生，播甦醒動畫；播完才算活過來（dead 才設回 false）
func revive_enemy(d: Dictionary) -> void:
	var n: Node3D = d.node
	var home: Vector3 = d.home
	d.dead = true
	n.set_meta("dead", true)
	d.ai = "rise"
	d.ai_t = 0.0
	d.hp = d.hp_max
	d.respawn_t = -1.0
	d.atk_cd = 0.0
	d.stun = 0.0
	d.flash = 0.0
	d.base_pos = home
	d.bump = Vector3.ZERO
	d.bump_v = Vector3.ZERO
	d.lean = Vector2.ZERO
	d.spin = 0.0
	_clear_overlay(d)
	n.position = home
	n.rotation = Vector3(0.0, d.base, 0.0)
	n.visible = true
	d.anim_speed = 1.0
	d.anim.speed_scale = 1.0
	d.anim.play(RISE_ANIM, 0.0)
	d.anim.seek(0.0, true)


func camp_enemies(camp: int) -> Array:
	var out := []
	for d in enemies:
		if d.camp == camp:
			out.append(d)
	return out


func camp_alive(camp: int) -> int:
	var c := 0
	for d in enemies:
		# 正在甦醒（rise）的也算活著：爬起來的 2.3 s 內不能點燈
		if d.camp == camp and (not d.dead or d.ai == "rise"):
			c += 1
	return c


func set_camp_respawn(camp: int, on: bool) -> void:
	for d in enemies:
		if d.camp != camp:
			continue
		d.respawn = on
		if not on:
			d.respawn_t = -1.0
			if d.ai == "rise":
				_bury(d)   # 已經開始爬起來的也收回去，燈亮後不會有骷髏活過來
		elif d.ai == "dead" and d.respawn_t < 0.0:
			d.respawn_t = respawn_time


## 甦醒中被取消：直接回到死亡、隱藏的狀態（不掉燐火）
func _bury(d: Dictionary) -> void:
	var n: Node3D = d.node
	d.dead = true
	d.ai = "dead"
	d.ai_t = 0.0
	d.respawn_t = -1.0
	d.stun = 0.0
	d.flash = 0.0
	_clear_overlay(d)
	n.set_meta("dead", true)
	n.visible = false


## 讀檔用：整營直接消失，不掉燐火、不重生
func retire_camp(camp: int) -> void:
	for d in enemies:
		if d.camp != camp:
			continue
		var n: Node3D = d.node
		d.dead = true
		d.hp = 0.0
		d.ai = "dead"
		d.ai_t = 0.0
		d.respawn = false
		d.respawn_t = -1.0
		d.stun = 0.0
		d.flash = 0.0
		_clear_overlay(d)
		n.set_meta("dead", true)
		n.visible = false


func _clear_overlay(d: Dictionary) -> void:
	for mi in d.meshes:
		if is_instance_valid(mi):
			mi.material_overlay = null


func _set_speed(d: Dictionary, s: float) -> void:
	d.anim_speed = s
	if d.stun <= 0.0:   # 卡肉中維持 0，結束時 _npc_spring 會用 anim_speed 恢復
		d.anim.speed_scale = s


func _idle_anim(d: Dictionary) -> void:
	if d.stun > 0.0:
		return
	var cur: String = d.anim.current_animation
	if not d.anim.is_playing() or cur == WALK_ANIM or cur == RUN_ANIM:
		d.anim.play(IDLE_ANIM, 0.2)
		_set_speed(d, 1.0)


func _loop_anim(d: Dictionary, anim_name: String) -> void:
	if d.stun > 0.0:
		return
	if d.anim.current_animation != anim_name or not d.anim.is_playing():
		d.anim.play(anim_name, 0.2)
	_set_speed(d, 1.0)


func _set_ai(d: Dictionary, s: String) -> void:
	if d.ai == "windup" and s != "windup":
		if d.flash <= 0.0:
			_clear_overlay(d)
		if s != "strike" and d.stun <= 0.0:
			# 預備被中途取消（送回城門等）：解除舉劍停住的姿勢
			_set_speed(d, 1.0)
			d.anim.play(IDLE_ANIM, 0.2)
	d.ai = s
	d.ai_t = 0.0


## AI 關閉時回到原本的待機（舊行為）
func _reset_ai(d: Dictionary) -> void:
	_set_ai(d, "idle")
	if d.flash <= 0.0:
		_clear_overlay(d)
	if d.stun <= 0.0:
		_set_speed(d, 1.0)
		d.anim.play(IDLE_ANIM, 0.2)


## 移動只改 base_pos 的 XZ；y 每 0.1 s 量一次地面（高差太大代表打到樹或屋頂，忽略）
func _move_enemy(d: Dictionary, dir: Vector3, speed: float, dt: float) -> void:
	if d.stun > 0.0:
		return
	var bp: Vector3 = d.base_pos
	bp.x += dir.x * speed * dt
	bp.z += dir.z * speed * dt
	d.gy_t -= dt
	if d.gy_t <= 0.0:
		d.gy_t = 0.1
		var gy := _ground_y(bp.x, bp.z)
		if absf(gy - bp.y) < 1.2:
			bp.y = gy
	d.base_pos = bp


func _update_enemies(dt: float) -> void:
	var pp := player.global_position
	var busy := 0
	windup_gap_t = maxf(windup_gap_t - dt, 0.0)
	if ai_enabled:
		for d in enemies:
			if not d.dead and (d.ai == "windup" or d.ai == "strike"):
				busy += 1
		_separate_enemies()
	for d in enemies:
		if d.dead:
			_update_dead(d, dt)
			continue
		if not ai_enabled:
			if d.ai != "idle":
				_reset_ai(d)
			# 舊行為：10 m 內轉頭看玩家，動畫播完補播待機
			var n: Node3D = d.node
			var target: float = d.base
			if n.global_position.distance_to(pp) < 10.0:
				var to := pp - n.global_position
				target = atan2(to.x, to.z)
			n.rotation.y = lerp_angle(n.rotation.y, target, 1.0 - exp(-4.0 * dt))
			if not d.anim.is_playing() and d.stun <= 0.0:
				d.anim.play(IDLE_ANIM, 0.2)
			_npc_spring(d, dt)
			continue
		busy = _enemy_ai(d, dt, pp, busy)
		_npc_spring(d, dt)


## 骷髏彼此推開（只動 base_pos）
func _separate_enemies() -> void:
	var n := enemies.size()
	for i in n:
		var e1: Dictionary = enemies[i]
		if e1.dead:
			continue
		for j in range(i + 1, n):
			var e2: Dictionary = enemies[j]
			if e2.dead:
				continue
			var p1: Vector3 = e1.base_pos
			var p2: Vector3 = e2.base_pos
			var dx := p2.x - p1.x
			var dz := p2.z - p1.z
			var l2 := dx * dx + dz * dz
			if l2 >= SEPARATE_R * SEPARATE_R:
				continue
			var l := sqrt(l2)
			var push := Vector3(1.0, 0.0, 0.0) if l < 0.001 else Vector3(dx / l, 0.0, dz / l)
			var half := (SEPARATE_R - l) * 0.5
			e1.base_pos = p1 - push * half
			e2.base_pos = p2 + push * half


func _enemy_ai(d: Dictionary, dt: float, pp: Vector3, busy: int) -> int:
	var n: Node3D = d.node
	d.ai_t += dt
	d.atk_cd = maxf(d.atk_cd - dt, 0.0)
	var bp: Vector3 = d.base_pos
	var home: Vector3 = d.home
	var to := Vector3(pp.x - bp.x, 0.0, pp.z - bp.z)
	var dist := to.length()
	var to_dir := to / dist if dist > 0.001 else Vector3.FORWARD
	var face_player := atan2(to.x, to.z)          # 模型正面是 +Z
	var from_home := Vector2(bp.x - home.x, bp.z - home.z).length()
	var p_home := Vector2(pp.x - home.x, pp.z - home.z).length()
	var aggro := dist < AGGRO_R and p_home <= HOME_R + 3.0
	var keep := dist < AGGRO_R * 1.5 and p_home <= HOME_R + 3.0   # 已經在追的，放寬一點才放棄
	var face := NAN
	var turn := 4.0
	match d.ai:
		"idle":
			face = face_player if dist < 10.0 else float(d.base)
			_idle_anim(d)
			if aggro:
				_set_ai(d, "chase")
			elif from_home > 1.0:
				_set_ai(d, "return")
		"chase":
			if from_home > HOME_R or not keep:
				_set_ai(d, "return")
			elif dist < ATTACK_R:
				face = face_player
				turn = 8.0
				_idle_anim(d)
				if busy < MAX_ATTACKERS and d.atk_cd <= 0.0 and windup_gap_t <= 0.0:
					_begin_windup(d)
					busy += 1
					windup_gap_t = WINDUP_GAP
			else:
				face = face_player
				turn = 6.0
				_move_enemy(d, to_dir, CHASE_SPEED, dt)
				_loop_anim(d, WALK_ANIM)
		"windup":
			# 前段慢慢舉起並轉向玩家，最後一段停在最高點、方向鎖定（玩家可以閃開）
			if d.ai_t < WINDUP * (1.0 - WINDUP_HOLD):
				face = face_player
				turn = 10.0
			elif d.anim_speed > 0.0:
				_set_speed(d, 0.0)
			_windup_glow(d)
			if d.ai_t >= WINDUP:
				_set_ai(d, "strike")
				d.struck = false
				_set_speed(d, 1.15)
		"strike":
			if d.ai_t < STRIKE_AT + 0.05:
				_move_enemy(d, Vector3(sin(n.rotation.y), 0.0, cos(n.rotation.y)), 2.4, dt)   # 出手時往前踏
			if not d.struck and d.ai_t >= STRIKE_AT:
				d.struck = true
				var fwd := Vector3(sin(n.rotation.y), 0.0, cos(n.rotation.y))
				var tp := Vector3(pp.x - n.global_position.x, 0.0, pp.z - n.global_position.z)
				var tl := tp.length()
				if tl < STRIKE_R and (tl < 0.05 or fwd.dot(tp / tl) >= STRIKE_COS):
					hurt_player(float(d.dmg), n.global_position)
			if d.ai_t >= STRIKE_TIME:
				_set_ai(d, "recover")
				d.atk_cd = ATTACK_CD + randf() * ATTACK_CD_JITTER
		"recover":
			face = face_player
			turn = 2.5
			_idle_anim(d)
			if d.ai_t >= RECOVER:
				_after_break(d, aggro, from_home)
		"stagger":
			face = face_player
			turn = 3.0
			if d.stun > 0.0 or (d.anim.is_playing() and d.anim.current_animation == d.hit_anim):
				d.ai_t = 0.0    # 卡肉與受擊動作播完才開始算那 0.3 s
			elif d.ai_t >= 0.3:
				d.atk_cd = maxf(d.atk_cd, 0.5)
				_after_break(d, aggro and from_home <= HOME_R, from_home)
			else:
				_idle_anim(d)
		"return":
			var th := Vector3(home.x - bp.x, 0.0, home.z - bp.z)
			if th.length() < 1.0:
				d.hp = d.hp_max
				_set_ai(d, "idle")
				_idle_anim(d)
			else:
				face = atan2(th.x, th.z)
				turn = 8.0
				_move_enemy(d, th.normalized(), RETURN_SPEED, dt)
				_loop_anim(d, RUN_ANIM)
		_:
			_set_ai(d, "idle")
	if not is_nan(face):
		n.rotation.y = lerp_angle(n.rotation.y, face, 1.0 - exp(-turn * dt))
	return busy


func _after_break(d: Dictionary, aggro: bool, from_home: float) -> void:
	if aggro:
		_set_ai(d, "chase")
	elif from_home > 1.0:
		_set_ai(d, "return")
	else:
		_set_ai(d, "idle")


func _begin_windup(d: Dictionary) -> void:
	_set_ai(d, "windup")
	d.struck = false
	var armed: bool = d.armed
	d.anim.play(ATK_ANIM_ARMED if armed else ATK_ANIM_UNARMED, 0.12)
	d.anim.seek(0.0, true)
	# 舉到最高點剛好花掉預備的前段時間
	_set_speed(d, (ATK_RAISE_ARMED if armed else ATK_RAISE_UNARMED) / (WINDUP * (1.0 - WINDUP_HOLD)))
	_ensure_flash(d)
	_sfx("enemy_windup", -3.0)


## 預備時的冷色脈動（量很小：白骷髏太亮會整隻染藍）
func _windup_glow(d: Dictionary) -> void:
	_ensure_flash(d)
	if d.flash > 0.0:
		return   # 命中的白閃優先
	var k := clampf(d.ai_t / WINDUP, 0.0, 1.0)
	var pulse := 0.5 + 0.5 * sin(d.ai_t * 24.0)
	for mi in d.meshes:
		if is_instance_valid(mi):
			mi.material_overlay = d.flash_mat
	d.flash_mat.albedo_color = Color(0.55, 0.8, 1.0, (0.05 + 0.15 * pulse) * k)


## 死亡、重生計時、下沉、甦醒
func _update_dead(d: Dictionary, dt: float) -> void:
	var n: Node3D = d.node
	match d.ai:
		"dying":
			d.ai_t += dt
			_npc_spring(d, dt, 0.0)
			if not d.death_played and d.stun <= 0.0:
				d.death_played = true    # 等卡肉結束才倒，命中的停頓感保留
				_set_speed(d, 1.0)
				d.anim.play(DEATH_ANIM, 0.08)
			var sink := clampf((d.ai_t - DEATH_HIDE) / SINK_TIME, 0.0, 1.0) * SINK_DEPTH
			n.position.y -= sink
			if d.ai_t >= DEATH_HIDE + SINK_TIME:
				n.visible = false
				d.ai = "dead"
				d.ai_t = 0.0
				d.stun = 0.0
				d.flash = 0.0
				_clear_overlay(d)
				if d.respawn and d.respawn_t < 0.0:   # 測試可能已經先設了 respawn_t，不覆蓋
					d.respawn_t = respawn_time
		"dead":
			if d.respawn and d.respawn_t >= 0.0:
				d.respawn_t = maxf(d.respawn_t - dt, 0.0)
				var home: Vector3 = d.home
				var pd := Vector2(player.global_position.x - home.x, player.global_position.z - home.z).length()
				if d.respawn_t <= 0.0 and pd >= respawn_min_dist:
					revive_enemy(d)
		"rise":
			d.ai_t += dt
			_npc_spring(d, dt)
			if d.ai_t >= RISE_TIME or (d.ai_t > 0.3 and not d.anim.is_playing()):
				d.dead = false
				n.set_meta("dead", false)
				d.ai = "idle"
				d.ai_t = 0.0
				d.anim.play(IDLE_ANIM, 0.25)
				_set_speed(d, 1.0)
				enemy_respawned.emit(d)


# ---------- 燐火 ----------
func add_embers(n: int) -> void:
	embers += n
	embers_changed.emit(embers)


## 在 pos 噴出 n 顆燐火（打死骷髏、點燈獎勵）
func spawn_orbs(pos: Vector3, n: int) -> void:
	if n <= 0:
		return
	if _orb_mat == null:
		_orb_mat = ShaderMaterial.new()
		_orb_mat.shader = load("res://shaders/wisp.gdshader")    # 面向鏡頭的加亮面片，不吃霧、不掛光
		_orb_mat.set_shader_parameter("tint", Vector3(EMBER_COL.r, EMBER_COL.g, EMBER_COL.b))
		_orb_mat.set_shader_parameter("gain", 1.1)
		_orb_mesh = QuadMesh.new()
		_orb_mesh.size = Vector2.ONE * 0.28
	var floor_y := minf(_ground_y(pos.x, pos.z) + 0.35, pos.y)   # 射線可能打到燈柱或樹冠，不可把燐火往上抬
	for i in n:
		var mi := MeshInstance3D.new()
		mi.mesh = _orb_mesh
		mi.material_override = _orb_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 1.0
		add_child(mi)
		mi.global_position = pos
		var ang := TAU * (float(i) + randf() * 0.5) / float(n)
		var vel := Vector3(cos(ang), 0.0, sin(ang)) * randf_range(1.2, 2.2) + Vector3.UP * randf_range(2.4, 3.4)
		orbs.append({"node": mi, "pos": pos, "vel": vel, "t": 0.0, "value": 1, "fy": floor_y, "homing": false, "ht": 0.0, "ph": randf() * TAU})


func _clear_orbs() -> void:
	for o in orbs:
		if is_instance_valid(o.node):
			o.node.queue_free()
	orbs.clear()


func _update_orbs(dt: float) -> void:
	ember_sfx_cd -= dt
	if orbs.is_empty():
		return
	var use_w: bool = orbs_use_wisp and wisp != null and is_instance_valid(wisp)
	var pp := player.global_position
	var chest := pp + Vector3.UP * (2.4 if mounted else 1.0)
	var kept := []
	for o in orbs:
		o.t += dt
		var p: Vector3 = o.pos
		var v: Vector3 = o.vel
		var homing := false
		var target := chest
		if o.t > ORB_HOVER:
			var pd := Vector2(p.x - pp.x, p.z - pp.z).length()   # 水平距離：燈頭噴出的燐火比較高
			var r := ORB_WISP_R if use_w else ORB_PICKUP_R
			if pd < r * (1.5 if o.homing else 1.0):
				homing = true
				if use_w:
					target = wisp.global_position
		if homing:
			o.homing = true
			o.ht += dt
			var to := target - p
			var dist := to.length()
			var sp := minf(ORB_SPEED, 2.5 + o.ht * 16.0)
			if dist < 0.35 or dist < sp * dt or o.ht > 4.0:
				_collect_orb(o, use_w)
				continue
			v = v.lerp(to / dist * sp, 1.0 - exp(-8.0 * dt))
		else:
			o.homing = false
			o.ht = 0.0
			if o.t <= ORB_HOVER:
				v.y -= 6.0 * dt
				v *= exp(-3.0 * dt)
			else:
				# 停在空中輕輕上下飄
				v = v.lerp(Vector3(0.0, sin(o.t * 3.0 + o.ph) * 0.25, 0.0), 1.0 - exp(-3.0 * dt))
		p += v * dt
		if not homing and p.y < o.fy:
			p.y = o.fy
			v.y = maxf(v.y, 0.0)
		o.pos = p
		o.vel = v
		var mi: MeshInstance3D = o.node
		mi.global_position = p
		mi.scale = Vector3.ONE * (1.0 + 0.18 * sin(o.t * 9.0 + o.ph))
		kept.append(o)
	orbs = kept


func _collect_orb(o: Dictionary, use_w: bool) -> void:
	if is_instance_valid(o.node):
		o.node.queue_free()
	embers += int(o.value)
	embers_changed.emit(embers)
	if ember_sfx_cd <= 0.0:
		ember_sfx_cd = 0.06     # 一次收很多顆時不要疊成一團
		_sfx("ember", -4.0)
	if use_w and wisp.has_method("pulse"):
		wisp.pulse()


# ---------- 玩家光量（生命） ----------
func light_ratio() -> float:
	return clampf(light / light_max, 0.0, 1.0) if light_max > 0.0 else 0.0


func set_light_max(v: float) -> void:
	light_max = v
	light = minf(light, v)
	light_changed.emit(light, light_max)


func refill_light() -> void:
	light = light_max
	light_changed.emit(light, light_max)


func hurt_player(amount: float, from: Vector3) -> void:
	if invuln_t > 0.0 or amount <= 0.0:
		return
	light = maxf(light - amount, 0.0)
	invuln_t = HURT_INVULN
	hurt_since = 0.0
	# 回饋：鏡頭小震、身體一縮、往後退一小步
	_add_shake(0.3)
	squash_v -= 3.0
	var away := Vector3(player.global_position.x - from.x, 0.0, player.global_position.z - from.z)
	if away.length() > 0.01:
		hurt_kb = away.normalized() * 5.0
	cam_kick_v += Vector2(0.0, 1.2)
	fx.burst("spark", player.global_position + Vector3.UP * 1.0, 1, 0.0, 0.0, 0.9, 0.12, Color(0.6, 0.8, 1.0))
	_sfx("player_hurt")
	player_hurt.emit(amount, from)
	light_changed.emit(light, light_max)
	if light <= 0.0:
		_knock_out()


## 光量歸零：清掉飛行中的燐火 → 通知（progress 結算損失）→ 送回城門
func _knock_out() -> void:
	_clear_orbs()
	player_knocked_out.emit()
	send_to_gate()


func send_to_gate() -> void:
	if mounted:
		_toggle_mount()
	# 收掉出招、下劈的狀態
	plunge = 0
	attacking = false
	attack_queued = false
	stop_left = 0.0
	if pose:
		pose.weight = 0.0
	hurt_kb = Vector3.ZERO
	var g := gate_return
	player.global_position = Vector3(g.x, _ground_y(g.x, g.z) + 0.1, g.z)
	player.velocity = Vector3.ZERO
	vel_y = 0.0
	yaw = 0.0
	player.rotation.y = 0.0     # 面向城內
	light = light_max
	invuln_t = KO_INVULN
	hurt_since = 999.0
	for d in enemies:
		if not d.dead:
			_set_ai(d, "return")
	light_changed.emit(light, light_max)


func _update_light(dt: float) -> void:
	invuln_t = maxf(invuln_t - dt, 0.0)
	hurt_since += dt
	if hurt_since > LIGHT_REGEN_DELAY and light < light_max:
		light = minf(light + LIGHT_REGEN * dt, light_max)
		light_changed.emit(light, light_max)


# ---------- 坐騎 ----------
func _make_elk() -> void:
	elk = load(ELK).instantiate()
	add_child(elk)
	elk_anim = find_anim(elk)
	set_loops(elk_anim, ["walk"])
	elk_anim.play("walk")
	elk_anim.speed_scale = 0.0
	var sp := _v(layout.spawn)
	elk.global_position = Vector3(sp.x + 4, _ground_y(sp.x + 4, sp.z + 2), sp.z + 2)
	elk.rotation.y = PI * 0.75


func _toggle_mount() -> void:
	if mounted:
		mounted = false
		was_on_floor = false
		player.global_position = elk.global_position + elk.global_basis.x * 1.5
		player_visual.position = Vector3.ZERO
		return
	# 召喚：坐騎跳到玩家身旁，然後騎上去
	mounted = true
	elk.global_position = player.global_position
	elk.rotation.y = player.rotation.y + PI


func _update_elk(dt: float) -> void:
	if mounted:
		elk.global_position = player.global_position
		elk.rotation.y = player.rotation.y + PI
		player_visual.position = Vector3(0, 1.45, 0.15)  # 鞍座高度
		var moving := Vector2(player.velocity.x, player.velocity.z).length() > 0.3
		elk_anim.speed_scale = 1.6 if moving else 0.0
	else:
		elk_anim.speed_scale = 0.0
