extends Node3D
## Gladiatoren-Arena (Godot): Arena, Publikum, Kampf gegen Bot, Effekte, Ton, Bedienung

const CHAR_SCENE: PackedScene = preload("res://models/gladiator.glb")
var ANIM_LIB: AnimationLibrary
var now := 0.0

# Materialien und Netze (einmal gebaut, von beiden Kämpfern genutzt)
var steel_mat: StandardMaterial3D
var bronze_mat: StandardMaterial3D
var leather_mat: StandardMaterial3D
var wood_mat: StandardMaterial3D
var hair_mat: StandardMaterial3D
var blob_mat: StandardMaterial3D
var belt_mesh: TorusMesh
var hair_mesh: SphereMesh
var sole_mesh: BoxMesh
var strap_mesh: TorusMesh
var noise_tex: NoiseTexture2D
var body_mesh: ArrayMesh
var waist_y := 1.0
var hip := Vector2(0.17, 0.13)
var skirt_cache := {}

var cam: Camera3D
var env: Environment
var me: Fighter
var bot: Fighter
var mode := ""            # "" = Menü, "solo"
var bot_mode := "fight"
var my_class := "sword"
var hype := 0.0
var shake := 0.0
var fov_kick := 0.0
var hit_stop_until := 0.0
var slow_until := 0.0
var round_n := 1
var wins := [0, 0]
var round_end := 0.0
var match_over := false
var crowd_mat: ShaderMaterial
var stains: Array[MeshInstance3D] = []
var stain_i := 0
var pools: Array = []
var blood_fx: Array[CPUParticles3D] = []
var blood_i := 0
var spark_fx: CPUParticles3D
var floats: Array = []
var sounds := {}
var players: Array[AudioStreamPlayer] = []
var crowd_player: AudioStreamPlayer
var ai := {"strafe": 1.0, "strafe_t": 0.0, "next": 0.0}
var flames: Array[Node3D] = []
var lights: Array[OmniLight3D] = []

# Bedienung
var joy_id := -1
var joy_origin := Vector2.ZERO
var joy_vec := Vector2.ZERO
var touch_block := false
var ui := {}

func _ready() -> void:
	randomize()
	_load_anims()
	_make_materials()
	_make_env()
	_build_arena()
	_build_crowd()
	_make_fx()
	_make_sounds()
	_bake_body()
	me = _new_fighter("sword", Color(0.2, 0.5, 1.0))
	bot = _new_fighter("spear", Color(1.0, 0.3, 0.24))
	me.foe = bot; bot.foe = me
	me.reset(Vector3(0, 0, 3), PI); bot.visible = false
	_build_ui()
	_show_menu(true)

# ---------------- Laden ----------------
func _load_anims() -> void:
	var s: Node = load("res://models/anims.glb").instantiate()
	var ap: AnimationPlayer = s.find_children("*", "AnimationPlayer", true, false)[0]
	ANIM_LIB = ap.get_animation_library("").duplicate(true)
	for n in ANIM_LIB.get_animation_list():
		var a: Animation = ANIM_LIB.get_animation(n)
		# Wurzel nicht wandern lassen (Bewegung kommt aus dem Spiel)
		for t in range(a.get_track_count() - 1, -1, -1):
			var p := str(a.track_get_path(t))
			if a.track_get_type(t) == Animation.TYPE_POSITION_3D and (p.ends_with(":root")):
				a.remove_track(t)
	s.free()

func _new_fighter(c: String, col: Color) -> Fighter:
	var f := Fighter.new()
	add_child(f)
	f.setup(self, c, col)
	return f

func _std(col: Color, metal := 0.0, rough := 0.7) -> StandardMaterial3D:
	var m := StandardMaterial3D.new(); m.albedo_color = col; m.metallic = metal; m.roughness = rough; return m

func _make_materials() -> void:
	steel_mat = _std(Color(0.75, 0.77, 0.8), 0.85, 0.28)
	bronze_mat = _std(Color(0.72, 0.52, 0.26), 0.8, 0.35)
	leather_mat = _std(Color(0.32, 0.19, 0.1), 0.0, 0.75)
	wood_mat = _std(Color(0.42, 0.27, 0.15), 0.0, 0.7)
	hair_mat = _std(Color(0.08, 0.055, 0.04), 0.0, 0.7)
	noise_tex = NoiseTexture2D.new(); noise_tex.seamless = true; noise_tex.width = 256; noise_tex.height = 256
	var fn := FastNoiseLite.new(); fn.frequency = 0.03; fn.fractal_octaves = 4; noise_tex.noise = fn
	blob_mat = StandardMaterial3D.new(); blob_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blob_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA; blob_mat.albedo_color = Color(0, 0, 0, 0.55)
	var gt := GradientTexture2D.new(); gt.fill = GradientTexture2D.FILL_RADIAL; gt.fill_from = Vector2(0.5, 0.5); gt.fill_to = Vector2(1, 0.5)
	var gr := Gradient.new(); gr.set_color(0, Color(1, 1, 1, 1)); gr.set_color(1, Color(1, 1, 1, 0)); gt.gradient = gr
	blob_mat.albedo_texture = gt
	belt_mesh = TorusMesh.new(); belt_mesh.inner_radius = 0.97; belt_mesh.outer_radius = 1.03; belt_mesh.rings = 28
	hair_mesh = SphereMesh.new(); hair_mesh.radius = 0.112; hair_mesh.height = 0.224; hair_mesh.is_hemisphere = true
	sole_mesh = BoxMesh.new(); sole_mesh.size = Vector3(0.11, 0.018, 0.27)
	strap_mesh = TorusMesh.new(); strap_mesh.inner_radius = 0.05; strap_mesh.outer_radius = 0.062; strap_mesh.rings = 16

# ---------------- Tunika ----------------
const BODY_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 team = vec3(0.2,0.5,1.0);
uniform vec4 flash = vec4(0.0);
void vertex(){ VERTEX += NORMAL * clamp(COLOR.r * 2.0, 0.0, 1.0) * 0.011; }
void fragment(){
	vec3 skin = texture(albedo_tex, UV).rgb * vec3(0.9, 0.8, 0.74);
	float n1 = texture(noise_tex, vec2(UV2.x * 7.0, UV2.y * 0.5)).r;
	float n2 = texture(noise_tex, UV2 * 9.0).r;
	vec3 cloth = vec3(0.86, 0.82, 0.72) * (0.78 + n1 * 0.4) * (0.95 + n2 * 0.08);
	cloth = mix(cloth, team * 0.9 * (0.8 + n1 * 0.3), COLOR.g);
	float cm = smoothstep(0.25, 0.48, COLOR.r);
	ALBEDO = mix(skin, cloth, cm);
	ROUGHNESS = mix(0.58, 0.95, cm);
	NORMAL_MAP = mix(texture(normal_tex, UV).rgb, vec3(0.5, 0.5, 1.0), cm * 0.8);
	RIM = 0.3 * (1.0 - cm); RIM_TINT = 0.6;
	EMISSION = flash.rgb * flash.a;
}
"""
var _body_shader: Shader

func _bake_body() -> void:
	# Maske „Stoff“ in die Vertex-Farbe des Körpernetzes schreiben (Brust, Bauch, Rücken, halbe Oberarme)
	var tmp: Node3D = CHAR_SCENE.instantiate()
	var sk: Skeleton3D = tmp.find_children("*", "Skeleton3D", true, false)[0]
	var mi: MeshInstance3D = tmp.find_child("SuperHero_Male", true, false)
	var bp := func(n: String) -> Vector3: return sk.get_bone_global_rest(sk.find_bone(n)).origin
	var pel: Vector3 = bp.call("pelvis"); var neck: Vector3 = bp.call("neck_01"); var hd: Vector3 = bp.call("Head")
	var sh: Vector3 = bp.call("upperarm_l"); var el: Vector3 = bp.call("lowerarm_l")
	var sx: float = abs(sh.x - pel.x); var arm: float = abs(el.x - sh.x)
	waist_y = pel.y + 0.07
	var collar: float = neck.y + (hd.y - neck.y) * 0.15
	var src: Mesh = mi.mesh
	body_mesh = ArrayMesh.new()
	for si in src.get_surface_count():
		var arr: Array = src.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var cols := PackedColorArray(); cols.resize(vs.size())
		var uv2 := PackedVector2Array(); uv2.resize(vs.size())
		for i in vs.size():
			var w := vs[i]; var dx: float = abs(w.x - pel.x)
			var keep := w.y > waist_y - 0.04 and w.y < collar and dx < sx + arm * 0.5 and (dx < sx - 0.02 or w.y > sh.y - 0.16)
			var soft := w.y > waist_y - 0.08 and w.y < collar + 0.02 and dx < sx + arm * 0.55
			var hem := 1.0 if dx > sx + arm * 0.38 else 0.0
			cols[i] = Color(1.0 if keep else (0.35 if soft else 0.0), hem if keep else 0.0, 0, 1)
			uv2[i] = Vector2(atan2(w.x - pel.x, w.z - pel.z) / PI * 1.5 + (w.x * 2.0 if dx > sx else 0.0), w.y * 1.6)
		arr[Mesh.ARRAY_COLOR] = cols
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		var fmt: int = src.surface_get_format(si)
		body_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fmt & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
	# Hüftmaße für Rock und Gürtel
	var vs0: PackedVector3Array = src.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var rx := 0.0; var rz := 0.0
	for w in vs0:
		if abs(w.y - (waist_y + 0.03)) < 0.03 and abs(w.x - pel.x) < sx:
			rx = max(rx, abs(w.x - pel.x)); rz = max(rz, abs(w.z - pel.z))
	hip = Vector2(rx, rz)
	_skirt_build(vs0, pel, sx, neck, sk, mi)
	_body_shader = Shader.new(); _body_shader.code = BODY_SHADER
	tmp.free()

func dress_body(body: MeshInstance3D, team: Color) -> ShaderMaterial:
	var old: StandardMaterial3D = body.get_active_material(0)
	body.mesh = body_mesh
	var m := ShaderMaterial.new(); m.shader = _body_shader
	m.set_shader_parameter("albedo_tex", old.albedo_texture)
	m.set_shader_parameter("normal_tex", old.normal_texture)
	m.set_shader_parameter("noise_tex", noise_tex)
	m.set_shader_parameter("team", Vector3(team.r, team.g, team.b))
	body.set_surface_override_material(0, m)
	return m

var _skirt_arrays: Array
func _skirt_build(vs: PackedVector3Array, pel: Vector3, sx: float, neck: Vector3, sk: Skeleton3D, mi: MeshInstance3D) -> void:
	var skin: Skin = mi.skin
	var bind_of := func(bn: String) -> int:
		for i in skin.get_bind_count():
			if skin.get_bind_name(i) == bn or (skin.get_bind_bone(i) >= 0 and sk.get_bone_name(skin.get_bind_bone(i)) == bn): return i
		return 0
	var iP: int = bind_of.call("pelvis"); var iL: int = bind_of.call("thigh_l"); var iR: int = bind_of.call("thigh_r")
	var kn: Vector3 = sk.get_bone_global_rest(sk.find_bone("calf_l")).origin
	var thl: Vector3 = sk.get_bone_global_rest(sk.find_bone("thigh_l")).origin
	var lside: float = sign(thl.x - pel.x); if lside == 0: lside = 1
	var SEG := 32; var ROWS := 9; var y0 := waist_y + 0.03; var y1 := kn.y + 0.1
	var fit := func(y: float, band: float) -> PackedFloat32Array:
		var r := PackedFloat32Array(); r.resize(SEG); r.fill(0.1)
		for w in vs:
			if abs(w.y - y) > band or w.y > neck.y: continue
			var dx := w.x - pel.x; var dz := w.z - pel.z
			if abs(dx) > sx: continue
			var b := int(floor((atan2(dz, dx) / TAU + 1.0) * SEG)) % SEG
			r[b] = max(r[b], Vector2(dx, dz).length())
		return r
	var rtop: PackedFloat32Array = fit.call(y0, 0.03)
	for k in 2:
		for b in SEG: rtop[b] = max(rtop[b], (rtop[(b + 1) % SEG] + rtop[(b + SEG - 1) % SEG]) * 0.5)
	var P := PackedVector3Array(); var UV := PackedVector2Array(); var C := PackedColorArray(); var BI := PackedInt32Array(); var WE := PackedFloat32Array(); var IX := PackedInt32Array()
	var prev := PackedFloat32Array(); for b in SEG: prev.append(rtop[b] + 0.022)
	for r in ROWS + 1:
		var t := float(r) / ROWS; var y := lerpf(y0, y1, t)
		var f: PackedFloat32Array = rtop if r == 0 else fit.call(y, 0.04)
		var row := PackedFloat32Array()
		for b in SEG: row.append(max(prev[b] + 0.004, f[b] + 0.03 * (1.0 + t)) + 0.012 * t)
		prev = row
		for b in SEG + 1:
			var a := float(b) / SEG * TAU
			var rr := row[b % SEG] * (1.0 + sin(a * 7.0 + t * 2.0) * 0.03 * t)
			P.append(Vector3(pel.x + cos(a) * rr, y, pel.z + sin(a) * rr * 0.95))
			UV.append(Vector2(float(b) / SEG * 3.0, y * 1.6))
			C.append(Color(1, 1.0 if t > 0.9 else 0.0, 0, 1))
			var side := cos(a) * lside
			var wl: float = t * 0.62 * clamp(0.5 + side * 0.8, 0.0, 1.0); var wr: float = t * 0.62 * clamp(0.5 - side * 0.8, 0.0, 1.0)
			BI.append_array([iP, iL, iR, 0]); WE.append_array([1.0 - wl - wr, wl, wr, 0.0])
	for r in ROWS:
		for b in SEG:
			var a := r * (SEG + 1) + b; var c := a + SEG + 1
			IX.append_array([a, c, a + 1, a + 1, c, c + 1])
	var arr := []; arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = P; arr[Mesh.ARRAY_TEX_UV] = UV; arr[Mesh.ARRAY_TEX_UV2] = UV; arr[Mesh.ARRAY_COLOR] = C
	arr[Mesh.ARRAY_BONES] = BI; arr[Mesh.ARRAY_WEIGHTS] = WE; arr[Mesh.ARRAY_INDEX] = IX
	var st := SurfaceTool.new(); st.create_from_arrays(arr); st.generate_normals()
	_skirt_arrays = st.commit_to_arrays()
	_skirt_arrays[Mesh.ARRAY_BONES] = BI; _skirt_arrays[Mesh.ARRAY_WEIGHTS] = WE

func make_skirt(body: MeshInstance3D, team: Color) -> MeshInstance3D:
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _skirt_arrays)
	var m := MeshInstance3D.new(); m.mesh = am; m.skin = body.skin
	m.name = "Skirt"
	var sm := ShaderMaterial.new(); sm.shader = _body_shader
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8); img.fill(Color(1, 1, 1))
	sm.set_shader_parameter("albedo_tex", ImageTexture.create_from_image(img))
	sm.set_shader_parameter("noise_tex", noise_tex)
	sm.set_shader_parameter("team", Vector3(team.r, team.g, team.b))
	m.material_override = sm
	return m

# ---------------- Umgebung ----------------
func _make_env() -> void:
	var we := WorldEnvironment.new(); env = Environment.new(); we.environment = env; add_child(we)
	var sky := Sky.new(); var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.03, 0.03, 0.08); sm.sky_horizon_color = Color(0.55, 0.25, 0.14)
	sm.ground_bottom_color = Color(0.05, 0.03, 0.03); sm.ground_horizon_color = Color(0.4, 0.2, 0.12)
	sm.sun_angle_max = 30; sm.sky_curve = 0.12
	sky.sky_material = sm; env.sky = sky; env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY; env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_ACES; env.tonemap_exposure = 1.05; env.tonemap_white = 6.0
	env.glow_enabled = true; env.glow_intensity = 0.7; env.glow_bloom = 0.08; env.glow_hdr_threshold = 1.0; env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.fog_enabled = true; env.fog_light_color = Color(0.25, 0.15, 0.13); env.fog_density = 0.012; env.fog_sky_affect = 0.2
	env.adjustment_enabled = true; env.adjustment_contrast = 1.06; env.adjustment_saturation = 1.1
	var sun := DirectionalLight3D.new(); sun.light_color = Color(1.0, 0.84, 0.66); sun.light_energy = 1.15
	sun.shadow_enabled = true; sun.directional_shadow_max_distance = 40; sun.shadow_blur = 1.5
	add_child(sun); sun.look_at_from_position(Vector3(-8, 16, 6), Vector3.ZERO)
	var rim := DirectionalLight3D.new(); rim.light_color = Color(0.5, 0.6, 1.0); rim.light_energy = 0.35
	add_child(rim); rim.look_at_from_position(Vector3(9, 7, -12), Vector3.ZERO)
	cam = Camera3D.new(); cam.fov = 48; cam.far = 200; add_child(cam); cam.current = true

const STONE_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec3 tint = vec3(1.0);
uniform float bh = 0.42;
uniform float bw = 0.85;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
varying vec3 wp; varying vec3 wn;
void vertex(){ wp = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz; wn = normalize((MODEL_MATRIX * vec4(NORMAL,0.0)).xyz); }
float h(vec2 p){ return fract(sin(dot(p, vec2(12.9898,78.233))) * 43758.5453); }
void fragment(){
	float a = atan(wp.z, wp.x); float r = length(wp.xz);
	vec2 p = abs(wn.y) > 0.6 ? vec2(a * r, r * 1.3) : vec2(a * r, wp.y);
	p /= vec2(bw, bh);
	float row = floor(p.y); p.x += mod(row, 2.0) * 0.5;
	vec2 cell = floor(p); vec2 f = fract(p);
	float edge = min(min(f.x, 1.0 - f.x) * bw, min(f.y, 1.0 - f.y) * bh);
	float mortar = smoothstep(0.012, 0.03, edge);
	float n = texture(noise_tex, p * 0.37).r; float n2 = texture(noise_tex, wp.xz * 0.9 + wp.y).r;
	vec3 c = vec3(0.56, 0.47, 0.37) * (0.8 + h(cell) * 0.35) * (0.75 + n * 0.45) * tint;
	c *= 1.0 - (f.y) * 0.12;
	ALBEDO = mix(vec3(0.16, 0.12, 0.09), c, mortar) * (0.9 + n2 * 0.2);
	ROUGHNESS = 0.92;
	NORMAL_MAP = normalize(vec3(0.5 + (n - 0.5) * 0.6, 0.5 + (n2 - 0.5) * 0.6, 1.0)) * mortar + vec3(0.5, 0.5, 1.0) * (1.0 - mortar);
}
"""
const SAND_SHADER := """
shader_type spatial;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
varying vec3 wp;
void vertex(){ wp = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz; }
void fragment(){
	float n = texture(noise_tex, wp.xz * 0.06).r; float n2 = texture(noise_tex, wp.xz * 0.7).r; float n3 = texture(noise_tex, wp.xz * 4.0).r;
	vec3 c = vec3(0.66, 0.5, 0.31) * (0.82 + n * 0.3) * (0.92 + n2 * 0.16) * (0.94 + n3 * 0.12);
	float r = length(wp.xz);
	c *= 1.0 - smoothstep(10.2, 12.6, r) * 0.5;
	ALBEDO = c; ROUGHNESS = 1.0;
	NORMAL_MAP = normalize(vec3(0.5 + (n3 - 0.5) * 0.5, 0.5 + (n2 - 0.5) * 0.5, 1.0));
}
"""
const FLAME_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
uniform vec3 col = vec3(1.0, 0.5, 0.1);
uniform float ph = 0.0;
void vertex(){ float s = 1.0 + sin(TIME*13.0+ph)*0.12 + sin(TIME*29.0+ph)*0.08; VERTEX.y *= s; VERTEX.x += sin(TIME*9.0+ph+VERTEX.y*4.0)*0.03*VERTEX.y; }
void fragment(){ ALBEDO = col * 3.0; ALPHA = 0.85; }
"""
const BANNER_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec3 col = vec3(0.55, 0.06, 0.08);
uniform float ph = 0.0;
void vertex(){ float d = 1.0 - UV.y; VERTEX.z += sin(TIME*2.2 + VERTEX.x*2.5 + VERTEX.y*1.5 + ph) * 0.09 * (1.0 - UV.y * 0.0) * UV.y; }
void fragment(){ ALBEDO = col * (0.85 + 0.15 * sin(UV.y * 40.0)); ROUGHNESS = 0.9; if (UV.y > 0.9 && abs(UV.x - 0.5) > 0.0) { ALBEDO = mix(ALBEDO, vec3(0.85,0.65,0.25), step(0.93, UV.y)); } }
"""

func _shader_mat(code: String) -> ShaderMaterial:
	var s := Shader.new(); s.code = code; var m := ShaderMaterial.new(); m.shader = s
	if "noise_tex" in code: m.set_shader_parameter("noise_tex", noise_tex)
	return m

func _ring(r0: float, r1: float, y: float, seg := 96) -> ArrayMesh:
	var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in seg:
		var a0 := float(i) / seg * TAU; var a1 := float(i + 1) / seg * TAU
		var p := [Vector3(cos(a0) * r0, y, sin(a0) * r0), Vector3(cos(a0) * r1, y, sin(a0) * r1), Vector3(cos(a1) * r1, y, sin(a1) * r1), Vector3(cos(a1) * r0, y, sin(a1) * r0)]
		st.set_normal(Vector3.UP)
		for k in [0, 2, 1, 0, 3, 2]: st.add_vertex(p[k])
	return st.commit()

func _add(mesh: Mesh, mat: Material, pos := Vector3.ZERO, shadow := true) -> MeshInstance3D:
	var m := MeshInstance3D.new(); m.mesh = mesh; m.material_override = mat; m.position = pos
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m); return m

func _cyl(r: float, h: float, open := true, seg := 96) -> CylinderMesh:
	var c := CylinderMesh.new(); c.top_radius = r; c.bottom_radius = r; c.height = h; c.radial_segments = seg
	c.cap_top = not open; c.cap_bottom = not open; return c

const WALL_H := 2.0
const ROWS := 7
const RD := 1.1
const RH := 0.6
const NORTH := -PI / 2

func _on_ring(a: float, r: float, y: float) -> Vector3:
	return Vector3(cos(a) * r, y, sin(a) * r)

func _build_arena() -> void:
	var sand := _shader_mat(SAND_SHADER)
	var floor := _add(_cyl(12.6, 0.02, false, 96), sand, Vector3(0, -0.01, 0), false)
	var stone := _shader_mat(STONE_SHADER)
	_add(_cyl(12.6, WALL_H), stone, Vector3(0, WALL_H / 2, 0))
	var lip_m := stone.duplicate(); lip_m.set_shader_parameter("tint", Vector3(1.25, 1.2, 1.1))
	_add(_cyl(12.5, 0.22), lip_m, Vector3(0, WALL_H - 0.05, 0))
	for i in ROWS:
		var r0 := 12.6 + i * RD; var r1 := r0 + RD; var y := WALL_H + i * RH
		var tm := stone.duplicate(); tm.set_shader_parameter("tint", Vector3(1.15, 1.1, 1.05) if i % 2 else Vector3(1.05, 1.0, 0.95))
		_add(_ring(r0, r1, y), tm, Vector3.ZERO, false)
		var rm := stone.duplicate(); rm.set_shader_parameter("tint", Vector3(0.75, 0.7, 0.66))
		_add(_cyl(r1, RH), rm, Vector3(0, y + RH / 2, 0), false)
	var top := WALL_H + ROWS * RH; var ro := 12.6 + ROWS * RD
	var om := stone.duplicate(); om.set_shader_parameter("tint", Vector3(0.95, 0.9, 0.82))
	_add(_cyl(ro, 3.4), om, Vector3(0, top + 1.7, 0), false)
	var dark := _std(Color(0.05, 0.03, 0.03), 0.0, 1.0); dark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Säulen und Bögen oben
	var colm := MultiMesh.new(); colm.transform_format = MultiMesh.TRANSFORM_3D
	var cm := CylinderMesh.new(); cm.top_radius = 0.22; cm.bottom_radius = 0.26; cm.height = 3.2; colm.mesh = cm; colm.instance_count = 36
	var holes := MultiMesh.new(); holes.transform_format = MultiMesh.TRANSFORM_3D; var hq := QuadMesh.new(); hq.size = Vector2(1.5, 2.3); holes.mesh = hq; holes.instance_count = 36
	for i in 36:
		var a := float(i) / 36 * TAU
		colm.set_instance_transform(i, Transform3D(Basis(), _on_ring(a, ro - 0.3, top + 1.6)))
		var b := a + PI / 36; var p := _on_ring(b, ro - 0.05, top + 1.45)
		holes.set_instance_transform(i, Transform3D(Basis(Vector3.UP, atan2(-p.x, -p.z)), p))
	var cmi := MultiMeshInstance3D.new(); cmi.multimesh = colm; var colmat := stone.duplicate(); colmat.set_shader_parameter("tint", Vector3(1.3, 1.25, 1.15)); cmi.material_override = colmat; add_child(cmi)
	var hmi := MultiMeshInstance3D.new(); hmi.multimesh = holes; hmi.material_override = dark; add_child(hmi)
	# Tore mit Gittern
	var bars := MultiMesh.new(); bars.transform_format = MultiMesh.TRANSFORM_3D; var bm := BoxMesh.new(); bm.size = Vector3(0.05, 1.45, 0.05); bars.mesh = bm; bars.instance_count = 72
	var iron := _std(Color(0.16, 0.15, 0.14), 0.85, 0.42)
	for i in 12:
		var a := float(i) / 12 * TAU + 0.13
		var p := _on_ring(a, 12.56, 0.62)
		var g := MeshInstance3D.new(); var gq := QuadMesh.new(); gq.size = Vector2(1.1, 1.24); g.mesh = gq; g.material_override = dark
		g.transform = Transform3D(Basis(Vector3.UP, atan2(-p.x, -p.z)), p); add_child(g)
		var arch := MeshInstance3D.new(); var ac := CylinderMesh.new(); ac.top_radius = 0.55; ac.bottom_radius = 0.55; ac.height = 0.01; arch.mesh = ac; arch.material_override = dark
		var pa := _on_ring(a, 12.56, 1.24); arch.transform = Transform3D(Basis(Vector3.UP, atan2(-p.x, -p.z)) * Basis(Vector3.RIGHT, PI / 2), pa); add_child(arch)
		for k in 6:
			var ta := a + (k - 2.5) * 0.19 / 12.5
			bars.set_instance_transform(i * 6 + k, Transform3D(Basis(), _on_ring(ta, 12.5, 0.73)))
	var bmi := MultiMeshInstance3D.new(); bmi.multimesh = bars; bmi.material_override = iron; add_child(bmi)
	# Eisenspitzen auf der Mauer
	var sp := MultiMesh.new(); sp.transform_format = MultiMesh.TRANSFORM_3D; var cone := CylinderMesh.new(); cone.top_radius = 0; cone.bottom_radius = 0.035; cone.height = 0.34; cone.radial_segments = 6
	sp.mesh = cone; sp.instance_count = 200
	for i in 200:
		var a := float(i) / 200 * TAU; var p := _on_ring(a, 12.48, WALL_H + 0.2)
		sp.set_instance_transform(i, Transform3D(Basis(Vector3.UP, atan2(-p.x, -p.z)) * Basis(Vector3.RIGHT, 0.35), p))
	var smi := MultiMeshInstance3D.new(); smi.multimesh = sp; smi.material_override = iron; add_child(smi)
	# Kaiserloge
	var red := _std(Color(0.42, 0.03, 0.04), 0.0, 0.85); var gold := _std(Color(0.85, 0.65, 0.3), 0.85, 0.3)
	var loge := Node3D.new(); add_child(loge)
	var lp := _on_ring(NORTH, 13.6, WALL_H); loge.transform = Transform3D(Basis(Vector3.UP, atan2(-lp.x, -lp.z)), lp)
	var lb := MeshInstance3D.new(); var lbm := BoxMesh.new(); lbm.size = Vector3(3.6, 1.7, 2.4); lb.mesh = lbm; lb.material_override = colmat; lb.position.y = 0.85; loge.add_child(lb)
	var dr := MeshInstance3D.new(); var drm := QuadMesh.new(); drm.size = Vector2(3.2, 1.1); dr.mesh = drm; dr.material_override = red; dr.position = Vector3(0, 0.95, 1.21); loge.add_child(dr)
	for x in [-1.65, 1.65]:
		var c := MeshInstance3D.new(); var ccm := CylinderMesh.new(); ccm.top_radius = 0.1; ccm.bottom_radius = 0.12; ccm.height = 1.9; c.mesh = ccm; c.material_override = gold; c.position = Vector3(x, 2.65, 1); loge.add_child(c)
	var roof := MeshInstance3D.new(); var rfm := BoxMesh.new(); rfm.size = Vector3(3.9, 0.18, 2.6); roof.mesh = rfm; roof.material_override = red; roof.position = Vector3(0, 3.65, 0.1); loge.add_child(roof)
	# Löwen
	for s in [-1, 1]:
		var L := _make_lion(colmat)
		var p := _on_ring(NORTH + s * 0.4, 13.25, WALL_H); L.transform = Transform3D(Basis(Vector3.UP, atan2(-p.x, -p.z)).scaled(Vector3.ONE * 1.9), p)
		add_child(L)
	# Fackeln, Feuerschalen, Fahnen
	for i in 8:
		var a := float(i) / 8 * TAU + 0.2
		var p := _on_ring(a, 12.9, 1.9)
		var pil := MeshInstance3D.new(); var pb := BoxMesh.new(); pb.size = Vector3(0.6, 3.8, 0.6); pil.mesh = pb; pil.material_override = colmat; pil.position = p; add_child(pil)
		_fire(p + Vector3(0, 1.95, 0), 1.0, i % 2 == 0)
		var b := a + PI / 8; var bp := _on_ring(b, 12.5, WALL_H - 0.02)
		var ban := MeshInstance3D.new(); var pm := PlaneMesh.new(); pm.size = Vector2(1.0, 1.75); pm.orientation = PlaneMesh.FACE_Z; pm.subdivide_width = 6; pm.subdivide_depth = 10
		ban.mesh = pm; var bmat := _shader_mat(BANNER_SHADER); bmat.set_shader_parameter("ph", float(i)); ban.material_override = bmat
		ban.transform = Transform3D(Basis(Vector3.UP, atan2(-bp.x, -bp.z)), bp - Vector3(0, 0.875, 0)); add_child(ban)
	for s in [-1, 1]:
		var p := _on_ring(NORTH + s * 0.22, 13.0, WALL_H)
		var bowl := MeshInstance3D.new(); var bw := CylinderMesh.new(); bw.top_radius = 0.42; bw.bottom_radius = 0.2; bw.height = 0.35; bowl.mesh = bw; bowl.material_override = iron; bowl.position = p + Vector3(0, 1.1, 0); add_child(bowl)
		var stn := MeshInstance3D.new(); var sm := CylinderMesh.new(); sm.top_radius = 0.06; sm.bottom_radius = 0.12; sm.height = 1.0; stn.mesh = sm; stn.material_override = iron; stn.position = p + Vector3(0, 0.5, 0); add_child(stn)
		_fire(p + Vector3(0, 1.3, 0), 1.5, true)

func _fire(p: Vector3, size: float, light: bool) -> void:
	var cols := [Color(1, 0.42, 0.08), Color(1, 0.65, 0.2), Color(1, 0.9, 0.6)]
	for k in 3:
		var f := MeshInstance3D.new(); var c := CylinderMesh.new(); c.top_radius = 0.0; c.bottom_radius = (0.2 - k * 0.05) * size; c.height = (0.6 - k * 0.12) * size; c.radial_segments = 7
		f.mesh = c; var m := _shader_mat(FLAME_SHADER); m.set_shader_parameter("col", Vector3(cols[k].r, cols[k].g, cols[k].b)); m.set_shader_parameter("ph", randf() * 9.0)
		f.material_override = m; f.position = p + Vector3(0, c.height * 0.5 + k * 0.03, 0); f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; add_child(f)
	var em := CPUParticles3D.new(); em.amount = 10; em.lifetime = 1.8; em.position = p + Vector3(0, 0.4 * size, 0)
	em.direction = Vector3.UP; em.spread = 18; em.gravity = Vector3(0, 0.8, 0); em.initial_velocity_min = 0.4; em.initial_velocity_max = 1.0
	var q := QuadMesh.new(); q.size = Vector2(0.05, 0.05); em.mesh = q
	var emm := StandardMaterial3D.new(); emm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; emm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	emm.albedo_color = Color(1, 0.55, 0.15); emm.emission_enabled = true; emm.emission = Color(1, 0.5, 0.1); emm.emission_energy_multiplier = 4
	emm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD; em.material_override = emm; em.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE; em.emission_sphere_radius = 0.12 * size
	add_child(em)
	if light:
		var L := OmniLight3D.new(); L.light_color = Color(1, 0.55, 0.2); L.light_energy = 2.2; L.omni_range = 9; L.position = p * Vector3(0.93, 1, 0.93) + Vector3(0, 0.5, 0)
		add_child(L); lights.append(L)

func _make_lion(stone: Material) -> Node3D:
	var g := Node3D.new()
	var br := _std(Color(0.62, 0.43, 0.22), 0.75, 0.34); br.emission_enabled = true; br.emission = Color(0.1, 0.05, 0.02)
	var S := SphereMesh.new(); S.radius = 1; S.height = 2; S.radial_segments = 16; S.rings = 10
	var add := func(mesh: Mesh, m: Material, pos: Vector3, sc := Vector3.ONE, rx := 0.0) -> MeshInstance3D:
		var o := MeshInstance3D.new(); o.mesh = mesh; o.material_override = m; o.transform = Transform3D(Basis(Vector3.RIGHT, rx).scaled(sc), pos); g.add_child(o); return o
	var ped := BoxMesh.new(); ped.size = Vector3(1.1, 0.55, 1.6); add.call(ped, stone, Vector3(0, 0.27, 0))
	add.call(S, br, Vector3(0, 0.92, -0.35), Vector3(0.4, 0.36, 0.46))
	add.call(S, br, Vector3(0, 1.2, 0), Vector3(0.32, 0.5, 0.36), 0.4)
	add.call(S, br, Vector3(0, 1.38, 0.2), Vector3(0.3, 0.36, 0.3))
	var leg := CylinderMesh.new(); leg.top_radius = 0.085; leg.bottom_radius = 0.07; leg.height = 0.8
	for x in [-0.15, 0.15]:
		add.call(leg, br, Vector3(x, 0.98, 0.33)); add.call(S, br, Vector3(x, 0.64, 0.4), Vector3(0.1, 0.06, 0.15))
	for x in [-0.27, 0.27]: add.call(S, br, Vector3(x, 0.64, 0.02), Vector3(0.11, 0.06, 0.17))
	add.call(S, br, Vector3(0, 1.64, 0.3), Vector3(0.36, 0.38, 0.3))
	var cone := CylinderMesh.new(); cone.top_radius = 0.0; cone.bottom_radius = 0.075; cone.height = 0.34; cone.radial_segments = 6
	for i in 24:
		var f := float(i) / 24 * TAU; var d := Vector3(cos(f), sin(f) * 1.05, -0.35).normalized()
		var o := MeshInstance3D.new(); o.mesh = cone; o.material_override = br
		o.transform = Transform3D(Basis(Quaternion(Vector3.UP, d)), Vector3(d.x * 0.3, 1.64 + d.y * 0.3, 0.36 + d.z * 0.3)); g.add_child(o)
	add.call(S, br, Vector3(0, 1.64, 0.5), Vector3(0.2, 0.21, 0.22))
	add.call(S, br, Vector3(0, 1.57, 0.68), Vector3(0.12, 0.1, 0.13))
	var jaw := BoxMesh.new(); jaw.size = Vector3(0.19, 0.05, 0.2); add.call(jaw, br, Vector3(0, 1.43, 0.63), Vector3.ONE, 0.45)
	var bone := _std(Color(0.93, 0.88, 0.78), 0.0, 0.4); var fang := CylinderMesh.new(); fang.top_radius = 0.0; fang.bottom_radius = 0.02; fang.height = 0.1
	for x in [-0.05, 0.05]:
		add.call(fang, bone, Vector3(x, 1.48, 0.76), Vector3.ONE, PI); add.call(fang, bone, Vector3(x, 1.41, 0.72))
	var eye := StandardMaterial3D.new(); eye.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; eye.albedo_color = Color(1, 0.25, 0.05); eye.emission_enabled = true; eye.emission = Color(1, 0.2, 0.05); eye.emission_energy_multiplier = 3
	var es := SphereMesh.new(); es.radius = 0.035; es.height = 0.07
	for x in [-0.085, 0.085]: add.call(es, eye, Vector3(x, 1.69, 0.67))
	return g

# ---------------- Publikum ----------------
const CROWD_SHADER := """
shader_type spatial;
uniform float hype = 0.0;
varying vec3 vcol;
void vertex(){
	float ph = INSTANCE_CUSTOM.r * 20.0; float armk = INSTANCE_CUSTOM.g; float jmp = INSTANCE_CUSTOM.b; float th = INSTANCE_CUSTOM.a;
	float selfc = step(th, sin(TIME * (0.3 + fract(ph) * 0.5) + ph));
	float c = clamp(hype * 1.3 + selfc * 0.75 + 0.05, 0.0, 1.0);
	float part = COLOR.a;
	if (part > 0.6) {
		float side = part > 0.9 ? 1.0 : -1.0;
		vec3 shp = vec3(0.2 * side, 0.6, 0.0); vec3 p = VERTEX - shp;
		float a = (0.12 + c * armk + sin(TIME * 12.0 + ph) * 0.35 * c) * side * (side > 0.0 || armk > 2.0 ? 1.0 : 0.4);
		p = vec3(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a), p.z);
		VERTEX = p + shp;
	}
	VERTEX.y += max(0.0, sin(TIME * 10.0 + ph)) * 0.17 * c * jmp;
	VERTEX.x += sin(TIME * 1.4 + ph) * 0.03 * VERTEX.y;
	vcol = part > 0.2 ? vec3(0.62, 0.42, 0.3) : COLOR.rgb;
}
void fragment(){ ALBEDO = vcol; ROUGHNESS = 0.85; }
"""

func _prim_arrays(m: PrimitiveMesh, xf: Transform3D, part: float, out: Array) -> void:
	var a := m.get_mesh_arrays()
	var base: int = out[0].size()
	for v in a[Mesh.ARRAY_VERTEX]: out[0].append(xf * v)
	for n in a[Mesh.ARRAY_NORMAL]: out[1].append((xf.basis * n).normalized())
	for i in a[Mesh.ARRAY_VERTEX].size(): out[2].append(Color(1, 1, 1, part))
	for i in a[Mesh.ARRAY_INDEX]: out[3].append(base + i)

func _build_crowd() -> void:
	var out := [PackedVector3Array(), PackedVector3Array(), PackedColorArray(), PackedInt32Array()]
	var torso := CylinderMesh.new(); torso.top_radius = 0.15; torso.bottom_radius = 0.2; torso.height = 0.6; torso.radial_segments = 7; torso.rings = 1
	var head := SphereMesh.new(); head.radius = 0.12; head.height = 0.24; head.radial_segments = 8; head.rings = 5
	var arm := BoxMesh.new(); arm.size = Vector3(0.075, 0.42, 0.075)
	_prim_arrays(torso, Transform3D(Basis(), Vector3(0, 0.35, 0)), 0.0, out)
	_prim_arrays(head, Transform3D(Basis(), Vector3(0, 0.79, 0)), 0.4, out)
	_prim_arrays(arm, Transform3D(Basis(), Vector3(-0.2, 0.4, 0)), 0.75, out)
	_prim_arrays(arm, Transform3D(Basis(), Vector3(0.2, 0.4, 0)), 1.0, out)
	var arr := []; arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = out[0]; arr[Mesh.ARRAY_NORMAL] = out[1]; arr[Mesh.ARRAY_COLOR] = out[2]; arr[Mesh.ARRAY_INDEX] = out[3]
	var pm := ArrayMesh.new(); pm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var seats := []
	for i in ROWS:
		var R := 12.6 + i * RD + 0.5; var y := WALL_H + i * RH; var n := int(TAU * R / 0.5)
		for k in n:
			var a := float(k) / n * TAU + (i % 2) * 0.012
			if randf() < 0.1: continue
			var da: float = wrapf(a - NORTH, -PI, PI)
			if i < 4 and abs(da) < 0.72: continue
			seats.append([a, R, y])
	var mm := MultiMesh.new(); mm.transform_format = MultiMesh.TRANSFORM_3D; mm.use_colors = true; mm.use_custom_data = true; mm.mesh = pm
	mm.instance_count = seats.size()
	var cols := [Color(0.55, 0.17, 0.17), Color(0.2, 0.33, 0.5), Color(0.79, 0.64, 0.35), Color(0.33, 0.44, 0.25), Color(0.42, 0.27, 0.5), Color(0.85, 0.8, 0.72), Color(0.69, 0.38, 0.18), Color(0.91, 0.88, 0.82), Color(0.29, 0.23, 0.16)]
	for i in seats.size():
		var s: Array = seats[i]; var p := _on_ring(s[0], s[1], s[2])
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, atan2(-p.x, -p.z)), p))
		mm.set_instance_color(i, cols[i % cols.size()])
		mm.set_instance_custom_data(i, Color(randf(), 2.7 if randf() < 0.6 else 1.4, 0.4 + randf() * 0.8, 0.55 + randf() * 0.4))
	var mmi := MultiMeshInstance3D.new(); mmi.multimesh = mm
	crowd_mat = _shader_mat(CROWD_SHADER); mmi.material_override = crowd_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

# ---------------- Effekte ----------------
var blood_mat: StandardMaterial3D
var stain_mat: StandardMaterial3D
func _make_fx() -> void:
	blood_mat = _std(Color(0.38, 0.0, 0.01), 0.0, 0.2)
	var drop := SphereMesh.new(); drop.radius = 0.03; drop.height = 0.06; drop.radial_segments = 6; drop.rings = 3
	for i in 6:
		var p := CPUParticles3D.new(); p.emitting = false; p.one_shot = true; p.amount = 46; p.lifetime = 0.9; p.explosiveness = 0.95
		p.mesh = drop; p.material_override = blood_mat; p.gravity = Vector3(0, -11, 0)
		p.initial_velocity_min = 2.0; p.initial_velocity_max = 6.0; p.spread = 38; p.scale_amount_min = 0.5; p.scale_amount_max = 1.6
		p.local_coords = false; add_child(p); blood_fx.append(p)
	spark_fx = CPUParticles3D.new(); spark_fx.emitting = false; spark_fx.one_shot = true; spark_fx.amount = 24; spark_fx.lifetime = 0.35; spark_fx.explosiveness = 1
	var q := QuadMesh.new(); q.size = Vector2(0.03, 0.03); spark_fx.mesh = q
	var sm := StandardMaterial3D.new(); sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; sm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	sm.albedo_color = Color(1, 0.85, 0.4); sm.emission_enabled = true; sm.emission = Color(1, 0.7, 0.2); sm.emission_energy_multiplier = 6; spark_fx.material_override = sm
	spark_fx.spread = 180; spark_fx.initial_velocity_min = 2; spark_fx.initial_velocity_max = 6; spark_fx.gravity = Vector3(0, -6, 0); add_child(spark_fx)
	stain_mat = StandardMaterial3D.new(); stain_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA; stain_mat.albedo_color = Color(0.3, 0.0, 0.01, 0.85)
	stain_mat.roughness = 0.25
	var gt := GradientTexture2D.new(); gt.fill = GradientTexture2D.FILL_RADIAL; gt.fill_from = Vector2(0.5, 0.5); gt.fill_to = Vector2(1, 0.5)
	var gr := Gradient.new(); gr.offsets = PackedFloat32Array([0.0, 0.6, 1.0]); gr.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.9), Color(1, 1, 1, 0)]); gt.gradient = gr
	stain_mat.albedo_texture = gt
	for i in 160:
		var s := MeshInstance3D.new(); var sq := QuadMesh.new(); sq.size = Vector2(1, 1); s.mesh = sq; s.material_override = stain_mat
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; s.visible = false; add_child(s); stains.append(s)

func bleed(pos: Vector3, dir: Vector3, amount: float) -> void:
	var p := blood_fx[blood_i % blood_fx.size()]; blood_i += 1
	p.global_position = pos; p.direction = (dir + Vector3(0, 0.6, 0)).normalized(); p.amount = int(clamp(amount, 12, 80)); p.restart(); p.emitting = true
	var n := int(clamp(amount / 6.0, 3, 12))
	for i in n:
		var s := stains[stain_i % stains.size()]; stain_i += 1
		var d := randf_range(0.3, 2.2)
		var sp := pos + dir * d + Vector3(randf_range(-0.5, 0.5), 0, randf_range(-0.5, 0.5))
		var sz := randf_range(0.08, 0.32)
		s.transform = Transform3D(Basis(Vector3.UP, randf() * TAU) * Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3(sz * randf_range(0.7, 1.6), sz, 1)), Vector3(sp.x, 0.012 + stain_i * 0.00002, sp.z))
		s.visible = false
		get_tree().create_timer(0.2 + d * 0.12, false).timeout.connect(func(): s.visible = true)

func sparks(p: Vector3) -> void:
	spark_fx.global_position = p; spark_fx.restart(); spark_fx.emitting = true

func swing_fx(_f: Fighter, _d: Dictionary) -> void:
	pass

func float_text(f: Fighter, t: String, c: Color) -> void:
	var l := Label3D.new(); l.text = t; l.modulate = c; l.font_size = 64; l.outline_size = 12; l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.pixel_size = 0.004; l.no_depth_test = true; l.position = f.position + Vector3(0, 2.3, 0); add_child(l)
	floats.append([l, 0.0])

func on_hit(v: Fighter, from: Fighter, dmg: float, dir: Vector3, c: int) -> void:
	sfx("hit", min(1.2, 0.5 + dmg / 25.0))
	bleed(v.position + Vector3(0, 1.2, 0), dir, dmg * 2.2)
	hype = min(1.0, hype + 0.45)
	shake = min(0.35, shake + dmg * 0.014)
	fov_kick = min(6.0, dmg * 0.28)
	hit_stop_until = Time.get_ticks_msec() / 1000.0 + (0.11 if dmg >= 18 else 0.065)
	if c >= 2: float_text(from, "KOMBO x3!" if c == 3 else "Kombo x2", Color(1, 0.83, 0.3))
	if v == me: ui.hurt.color.a = min(0.6, ui.hurt.color.a + 0.25)

func on_ko(v: Fighter) -> void:
	slow_until = Time.get_ticks_msec() / 1000.0 + 1.6
	sfx("roar", 1.0); hype = 1.0
	bleed(v.position + Vector3(0, 1.0, 0), Vector3(randf() - 0.5, 0, randf() - 0.5), 80)
	var pool := MeshInstance3D.new(); var q := QuadMesh.new(); q.size = Vector2(1, 1); pool.mesh = q; pool.material_override = stain_mat
	pool.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3(v.position.x, 0.014, v.position.z)); pool.scale = Vector3.ONE * 0.05
	add_child(pool); pools.append([pool, 0.0])

# ---------------- Ton (selbst erzeugt) ----------------
func _wav(samples: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var w := AudioStreamWAV.new(); w.format = AudioStreamWAV.FORMAT_16_BITS; w.mix_rate = 22050; w.stereo = false
	var b := PackedByteArray(); b.resize(samples.size() * 2)
	for i in samples.size(): b.encode_s16(i * 2, int(clamp(samples[i], -1.0, 1.0) * 32000))
	w.data = b
	if loop: w.loop_mode = AudioStreamWAV.LOOP_FORWARD; w.loop_end = samples.size()
	return w

func _make_sounds() -> void:
	var R := 22050
	var mk := func(dur: float, f: Callable) -> PackedFloat32Array:
		var s := PackedFloat32Array(); s.resize(int(dur * R)); var st := {"lp": 0.0, "bp": 0.0, "ph": 0.0}
		for i in s.size(): s[i] = f.call(float(i) / R, st)
		return s
	sounds.swing = _wav(mk.call(0.25, func(t, st):
		var n := randf() * 2 - 1; var k: float = 0.08 + t * 1.6; st.lp += (n - st.lp) * min(1.0, k); var env: float = min(t / 0.06, 1.0) * exp(-max(0, t - 0.06) * 18); return (n - st.lp) * env * 0.6))
	sounds.hit = _wav(mk.call(0.3, func(t, st):
		var n := randf() * 2 - 1; st.lp += (n - st.lp) * 0.25; st.ph += TAU * (120.0 * exp(-t * 5)) / 22050.0
		return (st.lp * 1.4 + sin(st.ph) * 0.8) * exp(-t * 14)))
	sounds.clang = _wav(mk.call(0.5, func(t, st):
		return (sin(TAU * 520 * t) + sin(TAU * 1435 * t) * 0.5 + sin(TAU * 2808 * t) * 0.3) * exp(-t * 9) * 0.45))
	sounds.roar = _wav(mk.call(2.5, func(t, st):
		var n := randf() * 2 - 1; st.lp += (n - st.lp) * 0.12; st.bp += (st.lp - st.bp) * 0.03
		return (st.lp - st.bp) * 2.5 * min(t / 0.4, 1.0) * exp(-max(0, t - 0.4) * 1.4)))
	sounds.crowd = _wav(mk.call(4.0, func(t, st):
		var n := randf() * 2 - 1; st.lp += (n - st.lp) * 0.1; st.bp += (st.lp - st.bp) * 0.03
		return (st.lp - st.bp) * 2.0 * (1.0 + 0.3 * sin(t * 3.0))), true)
	for i in 8:
		var p := AudioStreamPlayer.new(); add_child(p); players.append(p)
	crowd_player = AudioStreamPlayer.new(); crowd_player.stream = sounds.crowd; crowd_player.volume_db = -22; add_child(crowd_player)

var _pi := 0
func sfx(name: String, v := 1.0) -> void:
	var p := players[_pi % players.size()]; _pi += 1
	p.stream = sounds[name]; p.volume_db = linear_to_db(clamp(v, 0.05, 1.5)) - 4; p.pitch_scale = randf_range(0.92, 1.08); p.play()
	if not crowd_player.playing: crowd_player.play()

# ---------------- Oberfläche ----------------
func _style(bg: Color, rad := 10) -> StyleBoxFlat:
	var s := StyleBoxFlat.new(); s.bg_color = bg; s.set_corner_radius_all(rad); s.content_margin_left = 14; s.content_margin_right = 14; s.content_margin_top = 8; s.content_margin_bottom = 8; return s

func _btn(t: String, bg: Color, fg := Color.WHITE) -> Button:
	var b := Button.new(); b.text = t; b.add_theme_font_size_override("font_size", 22)
	for k in ["normal", "hover", "pressed", "focus"]: b.add_theme_stylebox_override(k, _style(bg if k != "pressed" else bg.darkened(0.2), 14))
	b.add_theme_color_override("font_color", fg); b.add_theme_color_override("font_hover_color", fg); b.add_theme_color_override("font_pressed_color", fg)
	b.custom_minimum_size = Vector2(300, 56); b.focus_mode = Control.FOCUS_NONE; return b

func _bar(c: Color, w: float, h: float) -> ProgressBar:
	var p := ProgressBar.new(); p.show_percentage = false; p.custom_minimum_size = Vector2(w, h); p.max_value = 100; p.value = 100
	p.add_theme_stylebox_override("background", _style(Color(0, 0, 0, 0.45), 6)); p.add_theme_stylebox_override("fill", _style(c, 6)); return p

func _build_ui() -> void:
	var cl := CanvasLayer.new(); add_child(cl)
	var root := Control.new(); root.set_anchors_preset(Control.PRESET_FULL_RECT); root.mouse_filter = Control.MOUSE_FILTER_IGNORE; cl.add_child(root)
	ui.root = root
	var hurt := ColorRect.new(); hurt.set_anchors_preset(Control.PRESET_FULL_RECT); hurt.color = Color(0.6, 0, 0, 0); hurt.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(hurt); ui.hurt = hurt
	# HUD oben
	var hud := HBoxContainer.new(); hud.set_anchors_preset(Control.PRESET_TOP_WIDE); hud.offset_left = 16; hud.offset_right = -16; hud.offset_top = 12; hud.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(hud); ui.hud = hud
	for side in [0, 1]:
		var v := VBoxContainer.new(); v.size_flags_horizontal = Control.SIZE_EXPAND_FILL; v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := Label.new(); l.text = "Du" if side == 0 else "Bot"; l.add_theme_font_size_override("font_size", 18); l.add_theme_color_override("font_outline_color", Color.BLACK); l.add_theme_constant_override("outline_size", 6)
		if side == 1: l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		v.add_child(l)
		var hp := _bar(Color(0.25, 0.55, 1.0) if side == 0 else Color(1, 0.3, 0.25), 300, 14); var stb := _bar(Color(0.95, 0.8, 0.4), 300, 6)
		if side == 1: hp.fill_mode = ProgressBar.FILL_END_TO_BEGIN; stb.fill_mode = ProgressBar.FILL_END_TO_BEGIN
		v.add_child(hp); v.add_child(stb); ui["hp%d" % side] = hp; ui["st%d" % side] = stb
		hud.add_child(v)
		if side == 0:
			var mid := Label.new(); mid.text = "0 : 0"; mid.add_theme_font_size_override("font_size", 40); mid.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			mid.custom_minimum_size = Vector2(160, 0); mid.add_theme_color_override("font_outline_color", Color.BLACK); mid.add_theme_constant_override("outline_size", 8); hud.add_child(mid); ui.score = mid
	var ban := Label.new(); ban.set_anchors_preset(Control.PRESET_CENTER); ban.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; ban.grow_horizontal = Control.GROW_DIRECTION_BOTH
	ban.add_theme_font_size_override("font_size", 64); ban.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8)); ban.add_theme_constant_override("outline_size", 14); ban.position.y -= 120
	root.add_child(ban); ui.banner = ban; ui.banner_t = 0.0
	# Menü
	var menu := PanelContainer.new(); menu.set_anchors_preset(Control.PRESET_FULL_RECT); menu.add_theme_stylebox_override("panel", _style(Color(0.08, 0.04, 0.05, 0.72), 0)); root.add_child(menu); ui.menu = menu
	var cc := CenterContainer.new(); menu.add_child(cc)
	var vb := VBoxContainer.new(); vb.add_theme_constant_override("separation", 12); cc.add_child(vb)
	var title := Label.new(); title.text = "Gladiatoren-Arena"; title.add_theme_font_size_override("font_size", 56); title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; title.add_theme_color_override("font_color", Color(1, 0.92, 0.8)); vb.add_child(title)
	var sub := Label.new(); sub.text = "Godot-Version · 1 gegen 1 im Sand, wer zuerst 2 Runden gewinnt"; sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; sub.add_theme_color_override("font_color", Color(0.9, 0.82, 0.75)); vb.add_child(sub)
	var cls_row := HBoxContainer.new(); cls_row.add_theme_constant_override("separation", 10); cls_row.alignment = BoxContainer.ALIGNMENT_CENTER; vb.add_child(cls_row)
	var bs := _btn("Schwertkämpfer", Color(0.35, 0.22, 0.12)); var bsp := _btn("Speerkämpfer", Color(0.25, 0.17, 0.12)); bs.custom_minimum_size.x = 220; bsp.custom_minimum_size.x = 220
	cls_row.add_child(bs); cls_row.add_child(bsp)
	var pick := func(c: String): my_class = c; bs.modulate = Color(1, 1, 1) if c == "sword" else Color(0.6, 0.6, 0.6); bsp.modulate = Color(1, 1, 1) if c == "spear" else Color(0.6, 0.6, 0.6)
	bs.pressed.connect(func(): pick.call("sword")); bsp.pressed.connect(func(): pick.call("spear")); pick.call("sword")
	var start := _btn("Training gegen Bot", Color(0.91, 0.76, 0.42), Color(0.15, 0.1, 0.05)); start.custom_minimum_size.x = 450; vb.add_child(start); start.pressed.connect(_start_solo)
	var bm := OptionButton.new(); bm.add_item("Bot kämpft"); bm.add_item("Bot blockt nur"); bm.add_item("Bot steht still"); bm.add_theme_font_size_override("font_size", 20); bm.focus_mode = Control.FOCUS_NONE
	bm.item_selected.connect(func(i): bot_mode = ["fight", "block", "idle"][i]); vb.add_child(bm)
	var help := Label.new(); help.text = "Tastatur: WASD laufen · J Stechen · K Schlagen · L Treten · Umschalt Block · Leertaste Ausweichen\nHandy: links ziehen = laufen, Knöpfe rechts"
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; help.add_theme_font_size_override("font_size", 15); help.add_theme_color_override("font_color", Color(0.85, 0.78, 0.7)); vb.add_child(help)
	# Touch-Knöpfe
	var pad := Control.new(); pad.set_anchors_preset(Control.PRESET_FULL_RECT); pad.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(pad); ui.pad = pad
	var defs := [["Stechen", "stab", Vector2(-120, -120), Color(0.8, 0.2, 0.18), 96], ["Schlagen", "slash", Vector2(-230, -90), Color(0.85, 0.45, 0.15), 78], ["Treten", "kick", Vector2(-110, -235), Color(0.45, 0.27, 0.17), 72],
		["Block", "block", Vector2(-215, -200), Color(0.35, 0.42, 0.55), 72], ["Aus-\nweichen", "dodge", Vector2(-325, -80), Color(0.15, 0.55, 0.55), 70]]
	for d in defs:
		var b := Button.new(); b.text = d[0]; b.add_theme_font_size_override("font_size", 16); b.focus_mode = Control.FOCUS_NONE
		var sb := _style(d[3], int(d[4] / 2)); b.add_theme_stylebox_override("normal", sb); b.add_theme_stylebox_override("hover", sb); b.add_theme_stylebox_override("pressed", _style(d[3].lightened(0.25), int(d[4] / 2)))
		b.size = Vector2(d[4], d[4]); b.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT); b.position = Vector2(0, 0); b.anchor_left = 1; b.anchor_top = 1; b.anchor_right = 1; b.anchor_bottom = 1
		b.offset_left = d[2].x - d[4] / 2.0; b.offset_top = d[2].y - d[4] / 2.0; b.offset_right = d[2].x + d[4] / 2.0; b.offset_bottom = d[2].y + d[4] / 2.0
		var act: String = d[1]
		b.button_down.connect(func(): _press(act, true)); b.button_up.connect(func(): _press(act, false))
		pad.add_child(b)
	var mb := _btn("Menü", Color(0.2, 0.12, 0.1, 0.8)); mb.custom_minimum_size = Vector2(90, 40); mb.add_theme_font_size_override("font_size", 16)
	mb.set_anchors_preset(Control.PRESET_BOTTOM_LEFT); mb.offset_left = 12; mb.offset_top = -52; mb.offset_right = 102; mb.offset_bottom = -12; mb.pressed.connect(func(): _show_menu(true)); root.add_child(mb); ui.menubtn = mb
	pad.visible = DisplayServer.is_touchscreen_available()

func _press(a: String, down: bool) -> void:
	if not mode: return
	match a:
		"block": touch_block = down
		"dodge": if down: me.dodge(_move_vec())
		_: if down: _queue(a)

var buf := {}
func _queue(k: String) -> void:
	if not me.attack(k): buf = {"k": k, "t": now}

func _show_menu(on: bool) -> void:
	ui.menu.visible = on; ui.hud.visible = not on; ui.menubtn.visible = not on
	ui.pad.visible = (not on) and DisplayServer.is_touchscreen_available()
	if on:
		mode = ""; bot.visible = false; me.reset(Vector3(0, 0, 0), 0)

func banner(t: String, dur := 1.6) -> void:
	ui.banner.text = t; ui.banner.modulate.a = 1; ui.banner_t = dur

func _start_solo() -> void:
	sfx("swing", 0.01)
	me.queue_free(); bot.queue_free()
	me = _new_fighter(my_class, Color(0.2, 0.5, 1.0))
	bot = _new_fighter("spear" if my_class == "sword" else "sword", Color(1.0, 0.3, 0.24))
	me.foe = bot; bot.foe = me
	mode = "solo"; _show_menu(false); wins = [0, 0]; round_n = 1; match_over = false
	_reset_round()

func _reset_round() -> void:
	for s in stains: s.visible = false
	for p in pools: p[0].queue_free()
	pools.clear()
	me.reset(Vector3(0, 0, 3.5), PI); bot.reset(Vector3(0, 0, -3.5), 0)
	round_end = 0; banner("Runde %d" % round_n); ui.score.text = "%d : %d" % wins

# ---------------- Eingabe ----------------
func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and mode:
		match e.physical_keycode:
			KEY_J: _queue("stab")
			KEY_K: _queue("slash")
			KEY_L: _queue("kick")
			KEY_SPACE: me.dodge(_move_vec())
			KEY_ESCAPE: _show_menu(true)
	if e is InputEventScreenTouch:
		if e.pressed and e.position.x < get_viewport().get_visible_rect().size.x * 0.45 and joy_id < 0:
			joy_id = e.index; joy_origin = e.position; joy_vec = Vector2.ZERO
		elif not e.pressed and e.index == joy_id:
			joy_id = -1; joy_vec = Vector2.ZERO
	if e is InputEventScreenDrag and e.index == joy_id:
		joy_vec = ((e.position - joy_origin) / 70.0).limit_length(1.0)

func _move_vec() -> Vector3:
	var v := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W): v.y -= 1
	if Input.is_physical_key_pressed(KEY_S): v.y += 1
	if Input.is_physical_key_pressed(KEY_A): v.x -= 1
	if Input.is_physical_key_pressed(KEY_D): v.x += 1
	if joy_id >= 0: v = joy_vec
	return Vector3(v.x, 0, v.y)  # Kamera schaut nach -Z

# ---------------- Bot ----------------
func _bot_think(dt: float) -> Vector3:
	var b := bot; var o := me
	if bot_mode != "fight" or b.dead() or o.dead() or round_end > 0:
		b.set_block(bot_mode == "block"); return Vector3.ZERO
	var to := o.position - b.position; to.y = 0; var d := to.length(); var dir: Vector3 = to / max(d, 0.01)
	if now > ai.strafe_t: ai.strafe = -1.0 if randf() < 0.5 else 1.0; ai.strafe_t = now + 1.0 + randf() * 2.0
	var rng: float = b.atk("stab").range
	var mv := Vector3.ZERO
	if d > rng - 0.2: mv = dir + dir.cross(Vector3.UP) * ai.strafe * 0.35
	elif d < rng * 0.55: mv = -dir * 0.7 + dir.cross(Vector3.UP) * ai.strafe * 0.5
	else: mv = dir.cross(Vector3.UP) * ai.strafe * 0.6
	var threat := o.st == "wind" and d < 3.5
	b.set_block(threat and randf() < 0.6 * dt * 30 and b.sta > 20)
	if threat and randf() < 0.02 and b.sta > 25: b.dodge(-dir.cross(Vector3.UP) * ai.strafe)
	if d < rng + 0.2 and now > ai.next and b.free_now():
		var r := randf()
		var k := "stab" if r < 0.5 else ("slash" if r < 0.85 else "kick")
		if o.st == "block" and randf() < 0.6: k = "kick"
		if b.attack(k): ai.next = now + randf_range(0.45, 1.1)
	return mv

# ---------------- Hauptschleife ----------------
func _process(rdt: float) -> void:
	var real := Time.get_ticks_msec() / 1000.0
	var dt: float = min(rdt, 0.05)
	if real < hit_stop_until: dt *= 0.06
	elif real < slow_until: dt *= 0.35
	now += dt
	if mode:
		if buf and now - buf.t < 0.4:
			if me.attack(buf.k): buf = {}
		elif buf: buf = {}
		me.update(dt, _move_vec(), Input.is_physical_key_pressed(KEY_SHIFT) or touch_block)
		bot.update(dt, _bot_think(dt), bot.st == "block" and bot_mode != "idle")
		# Körper nicht ineinander laufen lassen
		var d := bot.position - me.position; d.y = 0; var l := d.length()
		if l < 0.75 and l > 0.001: var push := d / l * (0.75 - l) * 0.5; me.position -= push; bot.position += push
		_rounds()
	else:
		me.update(dt, Vector3.ZERO, false)
	_camera(dt)
	_fx_update(dt, rdt)
	_hud()

func _rounds() -> void:
	if round_end == 0 and (me.dead() or bot.dead()):
		if bot.dead() and not me.dead(): wins[0] += 1; banner("Runde gewonnen!")
		elif me.dead() and not bot.dead(): wins[1] += 1; banner("Runde verloren")
		ui.score.text = "%d : %d" % wins
		round_end = now + 3.0
		if wins[0] >= 2 or wins[1] >= 2:
			match_over = true; round_end = now + 4.5
			get_tree().create_timer(1.4).timeout.connect(func(): banner("Sieg!" if wins[0] >= 2 else "Niederlage", 2.5))
	elif round_end > 0 and now > round_end:
		if match_over: _show_menu(true)
		else: round_n += 1; _reset_round()

func _camera(dt: float) -> void:
	var tgt := me.position
	var zoom := 1.7
	if mode:
		tgt = me.position * 0.6 + bot.position * 0.4
		zoom = clamp(me.position.distance_to(bot.position) / 5.0, 1.15, 1.7)
	else:
		tgt = Vector3(sin(now * 0.15) * 3, 0, cos(now * 0.15) * 3)
	var k := 1.0 - exp(-dt * 5)
	if not has_meta("look"): set_meta("look", tgt); set_meta("zoom", zoom)
	var look: Vector3 = get_meta("look").lerp(tgt, k); set_meta("look", look)
	var z: float = lerpf(get_meta("zoom"), zoom, k); set_meta("zoom", z)
	var asp := get_viewport().get_visible_rect().size.aspect()
	var f := 1.5 if asp < 1 else 1.0
	var want := Vector3(look.x, 4.9 * f * z, look.z + 7.4 * f * z)
	cam.position = cam.position.lerp(want, 1.0 - exp(-dt * 9)) if mode else cam.position.lerp(want, 0.05)
	cam.look_at(Vector3(look.x, 1.3, look.z - 1.2))
	if shake > 0.001:
		cam.position += Vector3(randf() - 0.5, randf() - 0.5, 0) * shake; shake *= exp(-dt * 9)
	cam.fov = 48 - fov_kick; fov_kick *= exp(-dt * 10)

func _fx_update(dt: float, rdt: float) -> void:
	hype = max(0.0, hype - dt * 0.35)
	crowd_mat.set_shader_parameter("hype", hype)
	crowd_player.volume_db = linear_to_db(0.06 + hype * 0.25) - 4
	for L in lights: L.light_energy = 2.1 + sin(now * 17 + L.position.x) * 0.25 + sin(now * 41 + L.position.z) * 0.12
	for i in range(floats.size() - 1, -1, -1):
		var f: Array = floats[i]; f[1] += rdt
		f[0].position.y += rdt * 0.8; f[0].modulate.a = 1.0 - f[1] / 1.1
		if f[1] > 1.1: f[0].queue_free(); floats.remove_at(i)
	for p in pools:
		p[1] += dt; p[0].scale = Vector3.ONE * lerpf(0.05, 2.4, clamp(p[1] / 3.0, 0, 1))
	ui.hurt.color.a = max(0.0, ui.hurt.color.a - rdt * 0.5)
	if ui.banner_t > 0:
		ui.banner_t -= rdt
		if ui.banner_t < 0.3: ui.banner.modulate.a = max(0.0, ui.banner_t / 0.3)

func _hud() -> void:
	ui.hp0.value = me.hp; ui.st0.value = me.sta; ui.hp1.value = bot.hp; ui.st1.value = bot.sta
