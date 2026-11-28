extends Node3D
## Ein Gladiator: Modell, Animation, Zustände, Treffer
class_name Fighter

const ATTACKS := {
	"sword": {
		"stab": {"dmg": 13, "range": 2.0, "arc": 35.0, "windup": 0.17, "recover": 0.26, "sta": 8, "push": 1.0},
		"slash": {"dmg": 18, "range": 2.2, "arc": 75.0, "windup": 0.30, "recover": 0.38, "sta": 14, "push": 1.6, "disarm": 0.3},
		"kick": {"dmg": 7, "range": 1.6, "arc": 45.0, "windup": 0.20, "recover": 0.30, "sta": 10, "push": 3.0, "guardbreak": true},
	},
	"spear": {
		"stab": {"dmg": 15, "range": 3.1, "arc": 24.0, "windup": 0.24, "recover": 0.32, "sta": 9, "push": 1.3},
		"slash": {"dmg": 16, "range": 2.8, "arc": 85.0, "windup": 0.36, "recover": 0.45, "sta": 15, "push": 2.0, "disarm": 0.25},
		"kick": {"dmg": 7, "range": 1.6, "arc": 45.0, "windup": 0.20, "recover": 0.30, "sta": 10, "push": 3.0, "guardbreak": true},
	},
}
const SPEED := 4.8
const HIT_AT := {"Sword_Attack": 0.42, "Punch_Cross": 0.38, "Punch_Jab": 0.35}

var game  # Haupt-Skript
var cls = "sword"
var team = Color(0.2, 0.5, 1.0)
var hp = 100.0
var sta = 100.0
var st = "idle"          # idle, block, wind, rec, dodge, stun, hurt, dead
var st_t = 0.0           # Restzeit im Zustand
var act = ""
var combo = 0
var last_atk = -9.0
var cd_atk = 0.0
var cd_dodge = 0.0
var sta_delay = 0.0
var block_since = -9.0
var vel = Vector3.ZERO   # Lauf-Geschwindigkeit
var push = Vector3.ZERO  # Rückstoß
var dodge_dir = Vector3.ZERO
var yaw = 0.0
var lean = 0.0
var tilt = 0.0
var flash = 0.0
var foe: Fighter

var model: Node3D
var skel: Skeleton3D
var anim: AnimationPlayer
var weapon_pivot: Node3D
var cur_anim = ""
var B := {}               # Knochen-Index nach Name
var body_mats: Array[StandardMaterial3D] = []
var body_sm: ShaderMaterial

func setup(g, c: String, col: Color) -> void:
	game = g; cls = c; team = col
	model = g.CHAR_SCENE.instantiate()
	add_child(model)
	skel = model.find_children("*", "Skeleton3D", true, false)[0]
	for i in skel.get_bone_count():
		B[skel.get_bone_name(i)] = i
	anim = AnimationPlayer.new()
	model.add_child(anim)
	anim.add_animation_library("", g.ANIM_LIB)
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for m in model.find_children("*", "MeshInstance3D", true, false):
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var sm = m.get_active_material(0)
		if sm is StandardMaterial3D:
			var d: StandardMaterial3D = sm.duplicate()
			if m.name == "SuperHero_Male":
				d.albedo_color = Color(0.9, 0.8, 0.74)
				d.roughness = 0.6
				d.rim_enabled = true; d.rim = 0.35; d.rim_tint = 0.6
			m.set_surface_override_material(0, d)
			body_mats.append(d)
	_dress()
	_make_weapon()
	# Bodenring + weicher Kontaktschatten
	var ring = MeshInstance3D.new()
	var tm = TorusMesh.new(); tm.inner_radius = 0.56; tm.outer_radius = 0.66; tm.rings = 40
	ring.mesh = tm; ring.scale = Vector3(1, 0.05, 1); ring.position.y = 0.02
	var rm = StandardMaterial3D.new(); rm.albedo_color = team; rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.emission_enabled = true; rm.emission = team; rm.emission_energy_multiplier = 0.6
	ring.material_override = rm; ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)
	var blob = MeshInstance3D.new(); var q = QuadMesh.new(); q.size = Vector2(1.3, 1.3); blob.mesh = q
	blob.rotation.x = -PI / 2; blob.position.y = 0.015; blob.material_override = g.blob_mat
	blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(blob)

func _bone_xf(n: String) -> Transform3D:
	return skel.global_transform * skel.get_bone_global_rest(B[n])

func _attach(n: String, node: Node3D, world_xf: Transform3D) -> void:
	# Teil so an einen Knochen hängen, dass es in der Ruhepose an world_xf sitzt
	var ba = BoneAttachment3D.new(); ba.bone_name = n
	skel.add_child(ba)
	ba.add_child(node)
	node.transform = _bone_xf(n).affine_inverse() * world_xf

func _mi(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var m = MeshInstance3D.new(); m.mesh = mesh; m.material_override = mat; return m

func _dress() -> void:
	# Tunika: Oberteil wird direkt auf den Körper gemalt (Shader), Rock ist ein eigenes, mitbewegtes Netz
	var body: MeshInstance3D = model.find_child("SuperHero_Male", true, false)
	body_sm = game.dress_body(body, team)
	body_mats.clear()
	skel.add_child(game.make_skirt(body, team))
	var pel = _bone_xf("pelvis").origin
	var belt = _mi(game.belt_mesh, game.leather_mat)
	_attach("pelvis", belt, Transform3D(Basis().scaled(Vector3(game.hip.x + 0.03, 1.0, game.hip.y + 0.03)), Vector3(pel.x, game.waist_y + 0.03, pel.z)))
	var hair = _mi(game.hair_mesh, game.hair_mat)
	var hd = _bone_xf("Head").origin
	_attach("Head", hair, Transform3D(Basis(Vector3.RIGHT, -0.45).scaled(Vector3(1.03, 1, 1.1)), hd + Vector3(0, 0.095, 0.005)))
	for s in ["l", "r"]:
		var f = _bone_xf("foot_" + s).origin
		var sole = _mi(game.sole_mesh, game.leather_mat)
		_attach("foot_" + s, sole, Transform3D(Basis(), Vector3(f.x, 0.012, f.z + 0.05)))
		var c = _bone_xf("calf_" + s).origin
		for k in 3:
			var r = _mi(game.strap_mesh, game.leather_mat)
			_attach("calf_" + s, r, Transform3D(Basis(), f.lerp(c, 0.12 + k * 0.14)))

func _make_weapon() -> void:
	var h = _bone_xf("hand_r")
	weapon_pivot = Node3D.new()
	var x = Transform3D(Basis(Vector3.RIGHT, -PI / 2), h.origin + Vector3(-0.03, -0.03, 0.04))
	_attach("hand_r", weapon_pivot, x)
	var w = Node3D.new(); weapon_pivot.add_child(w); w.name = "W"
	if cls == "sword":
		w.add_child(_part(BoxMesh.new(), Vector3(0.05, 0.72, 0.012), Vector3(0, 0.46, 0), game.steel_mat))
		w.add_child(_part(BoxMesh.new(), Vector3(0.2, 0.035, 0.05), Vector3(0, 0.09, 0), game.bronze_mat))
		w.add_child(_part(CylinderMesh.new(), Vector3(0.035, 0.16, 0.035), Vector3(0, 0.0, 0), game.leather_mat))
		w.add_child(_part(SphereMesh.new(), Vector3(0.05, 0.05, 0.05), Vector3(0, -0.09, 0), game.bronze_mat))
	else:
		w.add_child(_part(CylinderMesh.new(), Vector3(0.04, 2.0, 0.04), Vector3(0, 0.35, 0), game.wood_mat))
		var tip = CylinderMesh.new(); tip.top_radius = 0.0; tip.bottom_radius = 0.05; tip.height = 0.3
		var t = _mi(tip, game.steel_mat); t.position = Vector3(0, 1.48, 0); w.add_child(t)

func _part(mesh: PrimitiveMesh, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	if mesh is BoxMesh: mesh.size = size
	elif mesh is CylinderMesh: mesh.top_radius = size.x * 0.5; mesh.bottom_radius = size.x * 0.5; mesh.height = size.y
	elif mesh is SphereMesh: mesh.radius = size.x; mesh.height = size.x * 2
	var m = _mi(mesh, mat); m.position = pos; return m

# ---------- Spiellogik ----------
func reset(p: Vector3, y: float) -> void:
	position = p; yaw = y; hp = 100; sta = 100; st = "idle"; st_t = 0; vel = Vector3.ZERO; push = Vector3.ZERO
	combo = 0; flash = 0; cur_anim = ""
	visible = true

func atk(k: String) -> Dictionary:
	return ATTACKS[cls][k]

func free_now() -> bool:
	return st == "idle" or st == "block"

func use_sta(n: float) -> void:
	sta = max(0.0, sta - n); sta_delay = 0.5

func attack(k: String) -> bool:
	var now: float = game.now
	var cancel = st == "rec" and st_t < atk(act).recover * 0.6
	if not (free_now() or cancel) or (not cancel and now < cd_atk): return false
	var d = atk(k)
	if sta < d.sta * 0.5: return false
	combo = (min(3, combo + 1) if (k != "kick" and now - last_atk < 0.75) else 1)
	last_atk = now
	var sp = 0.8 if combo == 2 else (1.15 if combo == 3 else 1.0)
	act = k; st = "wind"; st_t = d.windup * sp
	cd_atk = now + d.windup * sp + d.recover * 0.55
	use_sta(d.sta)
	_face_foe(4.5)
	game.sfx("swing", 1.0 if k == "slash" or combo == 3 else 0.7)
	game.swing_fx(self, d)
	return true

func dodge(dir: Vector3) -> bool:
	if not free_now() or game.now < cd_dodge or sta < 12: return false
	if dir.length() < 0.1: dir = -Vector3(sin(yaw), 0, cos(yaw))
	dodge_dir = dir.normalized(); st = "dodge"; st_t = 0.42; cd_dodge = game.now + 0.6
	use_sta(18); yaw = atan2(dodge_dir.x, dodge_dir.z)
	return true

func set_block(on: bool) -> void:
	if on and st == "idle" and sta > 5:
		st = "block"; block_since = game.now
	elif not on and st == "block":
		st = "idle"

func _face_foe(maxd: float) -> void:
	if foe and not foe.dead() and position.distance_to(foe.position) < maxd:
		var d = foe.position - position; yaw = atan2(d.x, d.z)

func dead() -> bool:
	return st == "dead"

func _strike() -> void:
	# Treffer prüfen, wenn der Schwung fertig ist
	var d = atk(act)
	st = "rec"; st_t = d.recover
	if not foe or foe.dead(): return
	var to = foe.position - position; to.y = 0
	var dist = to.length()
	if dist > d.range + 0.35: return
	var fwd = Vector3(sin(yaw), 0, cos(yaw))
	var ang = rad_to_deg(fwd.angle_to(to.normalized()))
	if ang > d.arc * 0.5 + 12: return
	var mult = 1.5 if combo == 3 else 1.0
	foe.take_hit(self, act, d.dmg * mult, d.push + (2.5 if combo == 3 else 0.6), d.get("guardbreak", false), combo)

func take_hit(from: Fighter, k: String, dmg: float, pushf: float, guardbreak: bool, c: int) -> void:
	if dead(): return
	var dir = (position - from.position); dir.y = 0; dir = dir.normalized()
	if st == "dodge" and st_t > 0.12:
		return  # unverwundbar beim Ausweichen
	var facing = Vector3(sin(yaw), 0, cos(yaw)).dot(-dir) > -0.1
	if st == "block" and facing:
		if guardbreak:
			st = "stun"; st_t = 0.7; push += dir * pushf; game.float_text(self, "Block gebrochen!", Color(1, 0.85, 0.3))
			game.sfx("hit", 0.6); return
		if game.now - block_since < 0.18:
			from.st = "stun"; from.st_t = 0.8; game.float_text(from, "Pariert!", Color(1, 0.9, 0.4)); game.sfx("clang", 1.2)
			game.sparks(from.position + Vector3(0, 1.3, 0)); return
		use_sta(dmg * 0.8); push += dir * pushf * 0.5
		game.sfx("clang", 1.0); game.sparks(position + Vector3(0, 1.3, 0) - dir * 0.4)
		game.float_text(self, "Geblockt", Color(0.85, 0.9, 1.0))
		if sta <= 0: st = "stun"; st_t = 0.6
		return
	hp = max(0.0, hp - dmg)
	push += dir * pushf
	flash = 0.12
	game.on_hit(self, from, dmg, dir, c)
	if hp <= 0:
		st = "dead"; st_t = 99; game.on_ko(self)
	else:
		st = "hurt"; st_t = 0.28 if dmg < 16 else 0.4

func update(dt: float, move: Vector3, block_held: bool) -> void:
	var now: float = game.now
	if not dead():
		sta_delay -= dt
		if sta_delay <= 0 and st != "block": sta = min(100.0, sta + 30 * dt)
		set_block(block_held)
		if st == "block": sta = max(0.0, sta - 4 * dt)
	st_t -= dt
	if st == "wind" and st_t <= 0: _strike()
	elif st_t <= 0 and st in ["rec", "hurt", "stun", "dodge"]: st = "idle"
	var spd = SPEED
	match st:
		"block": spd *= 0.45
		"wind": spd *= 0.3
		"rec": spd *= 0.45
		"hurt", "stun", "dead": spd = 0
	if st == "dodge":
		position += dodge_dir * (3.3 / 0.42) * dt
		move = Vector3.ZERO
	else:
		var l = move.length()
		if l > 1: move /= l; l = 1
		var fwd = Vector3(sin(yaw), 0, cos(yaw))
		if l > 0.05:
			var fd = move.dot(fwd) / l
			spd *= 0.62 if fd < -0.3 else (0.85 if fd < 0.4 else 1.0)
		var a = 1.0 - exp(-dt * (12.0 if l > 0.05 else 16.0))
		vel = vel.lerp(move * spd, a)
		position += vel * dt
		var lock = foe and not foe.dead() and position.distance_to(foe.position) < 6.5
		if st in ["idle", "block"]:
			if lock:
				var d = foe.position - position
				yaw = lerp_angle(yaw, atan2(d.x, d.z), 1.0 - exp(-dt * 12))
			elif l > 0.05:
				yaw = lerp_angle(yaw, atan2(move.x, move.z), 1.0 - exp(-dt * 14))
	position += push * dt
	push = push.lerp(Vector3.ZERO, 1.0 - exp(-dt * 7))
	# Arena-Rand
	var r = Vector2(position.x, position.z).length()
	if r > 11.6: var n = Vector2(position.x, position.z) / r * 11.6; position.x = n.x; position.z = n.y
	_animate(dt)

func _clip() -> Array:
	# [Name, Tempo, Schleife]
	var armed = true
	match st:
		"dead": return ["Death01", 1.0, false]
		"dodge": return ["Roll", 1.466 / 0.5, false]
		"hurt": return ["Hit_Chest", 1.2, false]
		"stun": return ["Hit_Head", 0.7, false]
		"wind", "rec":
			var n = "Sword_Attack" if act == "slash" else ("Punch_Cross" if act == "stab" else "Sword_Idle")
			if act == "kick": return ["Sword_Idle", 1.0, true]
			var d = atk(act)
			var len = anim.get_animation(n).length
			return [n, (len * HIT_AT[n]) / max(0.08, d.windup * (0.8 if combo == 2 else (1.15 if combo == 3 else 1.0))), false]
	var v = Vector2(vel.x, vel.z).length()
	if v > 3.2:
		return ["Jog_Fwd", clamp(v / 4.8, 0.7, 1.4), true]
	if v > 0.4:
		var fwd = Vector3(sin(yaw), 0, cos(yaw)).dot(vel) / v
		return ["Walk", clamp(v / 1.9, 0.7, 1.5) * (-1.0 if fwd < -0.2 else 1.0), true]
	return ["Sword_Idle" if armed else "Idle", 1.0, true]

func _animate(dt: float) -> void:
	var c = _clip()
	var key = "%s|%s" % [c[0], st + act]
	if key != cur_anim:
		var fresh = not cur_anim.begins_with(c[0] + "|") or not c[2]
		cur_anim = key
		var a = anim.get_animation(c[0])
		a.loop_mode = Animation.LOOP_LINEAR if c[2] else Animation.LOOP_NONE
		if fresh:
			anim.play(c[0], 0.12 if c[2] else 0.08, 1.0)
			if c[1] < 0: anim.seek(a.length, true)
	anim.speed_scale = c[1]
	anim.advance(dt)
	_overlays()
	# Waffe: beim Stich mit Punch_Cross nach vorn drehen
	var want = PI if (cur_anim.begins_with("Punch_Cross")) else 0.0
	weapon_pivot.rotation.x = lerp_angle(weapon_pivot.rotation.x, want, 1.0 - exp(-dt * 25))
	# Körper neigt sich in die Bewegung
	var lx = vel.dot(Vector3(cos(yaw), 0, -sin(yaw)))
	var lz = vel.dot(Vector3(sin(yaw), 0, cos(yaw)))
	var free = st in ["idle", "block"]
	lean = lerp(lean, (-lx * 0.03) if free else 0.0, 1.0 - exp(-dt * 8))
	tilt = lerp(tilt, (lz * 0.022) if free else 0.0, 1.0 - exp(-dt * 8))
	rotation = Vector3(tilt, yaw, lean)
	rotation_order = EULER_ORDER_YXZ
	# Treffer-Aufblitzen
	flash -= dt
	var fl = Color(1, 0.15, 0.1, 0.6) if flash > 0 else (Color(1, 0.3, 0, 0.12) if st == "wind" else Color(0, 0, 0, 0))
	body_sm.set_shader_parameter("flash", fl)

func _rot_bone(n: String, axis: Vector3, ang: float) -> void:
	var i: int = B[n]
	var p = skel.get_bone_parent(i)
	var g = skel.get_bone_global_pose(i)
	var pg = skel.get_bone_global_pose(p) if p >= 0 else Transform3D()
	var nb = Basis(axis.normalized(), ang) * g.basis
	skel.set_bone_pose_rotation(i, (pg.basis.inverse() * nb).get_rotation_quaternion())

func _overlays() -> void:
	# Tritt und Block per Knochen-Drehung (keine fertigen Animationen dafür)
	var right = Vector3(1, 0, 0)  # Modell-Raum: Figur schaut nach +Z
	if act == "kick" and st in ["wind", "rec"]:
		var d = atk("kick")
		var k = 1.0 - clamp(st_t / d.windup, 0.0, 1.0) if st == "wind" else clamp(st_t / d.recover, 0.0, 1.0)
		_rot_bone("thigh_r", right, -1.45 * k)
		_rot_bone("calf_r", right, 0.5 * (1.0 - k))
		_rot_bone("spine_01", right, 0.25 * k)
	elif st == "block":
		_rot_bone("upperarm_r", right, -0.9)
		_rot_bone("lowerarm_r", right, -0.6)
		_rot_bone("upperarm_l", right, -0.7)
		_rot_bone("spine_02", right, 0.12)
