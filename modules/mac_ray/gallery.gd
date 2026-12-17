extends Node3D

const MacRay = preload("res://addons/mac_ray/mac_ray.gd")
var view := MacRay.new()
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var lamp := OmniLight3D.new()
var status := Label.new()
var angle := 0.0
var preset := 0
var ui := CanvasLayer.new()

func _ready() -> void:
	_build_gallery()
	add_child(camera)
	camera.fov = 49
	_go_to(0)
	add_child(sun)
	sun.light_energy = 5.2
	sun.light_color = Color(1.0, 0.9, 0.76)
	sun.light_angular_distance = 2.2
	sun.shadow_enabled = true
	_update_sun()
	add_child(lamp)
	lamp.position = Vector3(2.9, 2.3, -1.4)
	lamp.light_color = Color("ff9754")
	lamp.light_energy = 9.0
	lamp.light_size = 0.28
	lamp.omni_range = 9.0
	lamp.visible = false
	var canvas := CanvasLayer.new()
	add_child(canvas)
	canvas.add_child(view)
	view.setup(self, camera, sun)
	_hud()
	if "--capture" in OS.get_cmdline_user_args():
		_capture()

func _go_to(index: int) -> void:
	preset = index
	var spots := [Vector3(0,1.58,5.25), Vector3(3.2,1.28,2.4), Vector3(-2.9,1.67,1.1)]
	var targets := [Vector3(0,1.6,-2), Vector3(-1,1.08,-1.3), Vector3(0.35,1.42,-2.8)]
	camera.position = spots[index]
	camera.look_at(targets[index])

func _update_sun() -> void:
	var direction := Vector3(-1,0.83,0.48).rotated(Vector3.UP,angle).normalized()
	sun.look_at(-direction)

func _process(delta: float) -> void:
	var move := Vector3(float(Input.is_key_pressed(KEY_D))-float(Input.is_key_pressed(KEY_A)),
		float(Input.is_key_pressed(KEY_E))-float(Input.is_key_pressed(KEY_Q)),
		float(Input.is_key_pressed(KEY_S))-float(Input.is_key_pressed(KEY_W)))
	camera.position += camera.basis * move.normalized() * minf(delta,0.05) * 2.8
	var turn := float(Input.is_key_pressed(KEY_RIGHT))-float(Input.is_key_pressed(KEY_LEFT))
	if turn:
		angle += turn * delta
		_update_sun()
	status.text = "METAL RT     /     %d SAMPLES     /     %d BOUNCES" % [view.samples,view.bounces]
	if view.failed:
		status.text = "METAL RT NICHT VERFÜGBAR    /    GODOT 3D"

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		camera.rotation.y -= event.relative.x * 0.004
		camera.rotation.x = clampf(camera.rotation.x - event.relative.y*0.004,-1.5,1.5)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1, KEY_2, KEY_3: _go_to(event.keycode-KEY_1)
			KEY_G: view.bounces = 3 if view.bounces == 0 else 0
			KEY_L: lamp.visible = not lamp.visible
			KEY_H: ui.visible = not ui.visible
			KEY_F: view.denoise = not view.denoise
			KEY_R: view.render_size = Vector2i(1280,720) if view.render_size.x == 960 else Vector2i(960,540)
			KEY_ESCAPE: get_tree().quit()

func _hud() -> void:
	ui.layer = 2
	add_child(ui)
	ui.add_child(status)
	status.position = Vector2(26,22)
	var hint := Label.new()
	ui.add_child(hint)
	hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hint.position = Vector2(26, -48)
	hint.text = "1–3  Kamera      WASD + QE  Bewegen      Ziehen  Blick      ← →  Sonne      L  Lampe      G  Bounce      F  Filter      R  Auflösung      H  HUD"
	for label in [status,hint]:
		label.add_theme_font_size_override("font_size",15)
		label.add_theme_constant_override("outline_size",5)
		label.add_theme_color_override("font_outline_color",Color(0,0,0,0.48))

func _material(hex: String, metal := 0.0, rough := 0.7) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(hex)
	m.metallic = metal
	m.roughness = rough
	return m

func _put(mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)
	mi.position = pos
	return mi

func _box(pos: Vector3, size: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_put(mesh, pos, mat)

func _build_gallery() -> void:
	var ivory := _material("e4dccb")
	var stone := _material("b6b1a6")
	var clay := _material("be5736")
	var charcoal := _material("333536")
	var bronze := _material("b98552",0.85,0.26)
	var oak := _material("855234")
	_box(Vector3(0,-0.13,0), Vector3(16,0.2,20), charcoal)
	for x in range(-4,4):
		for z in range(-6,5):
			var tile := _material(["969690","9e9c96","a09f99","a4a39e"][posmod(x*17+z*13+x*z,4)],0.0,0.36)
			_box(Vector3(1.5*x+0.75,-0.03,1.5*z+0.75), Vector3(1.492,0.06,1.492), tile)
	_box(Vector3(0,4.7,1), Vector3(9,0.3,9),ivory)
	_box(Vector3(4.5,2.25,1), Vector3(0.25,4.6,12),charcoal)
	for i in 77:
		_box(Vector3(4.31,2.26,-4.3+i*0.14),Vector3(0.18,4.52,0.096),oak)
	for i in 10:
		_box(Vector3(-4.3,2.25,-3.6+i*1.1), Vector3(0.48,4.55,0.32),ivory)
	_box(Vector3(0,2.3,6.6),Vector3(9,4.6,0.3),ivory)
	_box(Vector3(0,1.8,-8.8),Vector3(14,3.6,0.3),ivory)
	_box(Vector3(0,0.18,-5.7),Vector3(9,0.36,5.15),stone)
	for i in 3:
		_box(Vector3(1.15,0.06+i*0.12,-2.23-i*0.36), Vector3(3.6,0.12,0.36),ivory)
	_portal(clay)
	var ball := SphereMesh.new()
	ball.radius = 0.88
	ball.height = 1.76
	_put(ball, Vector3(-1.3,1.32,-0.72), _material("e8e4de",1.0,0.115))
	for i in 2:
		var plinth := CylinderMesh.new()
		plinth.top_radius = 1.02 - 0.03*i
		plinth.bottom_radius = plinth.top_radius
		plinth.height = 0.08 if i==0 else 0.36
		_put(plinth, Vector3(-1.3,0.04 if i==0 else 0.26,-0.72), bronze if i==0 else charcoal)
	var ring := TorusMesh.new()
	ring.inner_radius = 0.55
	ring.outer_radius = 0.93
	ring.rings = 80
	_put(ring,Vector3(1.27,1.78,-5.72),bronze).rotation_degrees = Vector3(90,-24,0)
	_box(Vector3(1.27,0.61,-5.72),Vector3(1.05,0.5,1.05),charcoal)

func _portal(mat: Material) -> void:
	# A solid wall with a circular aperture and a deep reveal.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0xffffffff)
	var center := Vector3(1.1,2.07,-3.52)
	var back := Vector3(0,0,-0.34)
	for i in 128:
		var a := TAU*i/128.0
		var b := TAU*(i+1)/128.0
		var u := Vector3(cos(a),sin(a),0)
		var v := Vector3(cos(b),sin(b),0)
		var p := center + u*1.71
		var q := center + v*1.71
		var r := center + u*2.7/maxf(absf(u.x),absf(u.y))
		var s := center + v*2.7/maxf(absf(v.x),absf(v.y))
		for point in [p,q,r,q,s,r, p+back,r+back,q+back,q+back,r+back,s+back,
				p,p+back,q,q,p+back,q+back]:
			st.add_vertex(point)
	st.generate_normals()
	_put(st.commit(),Vector3.ZERO,mat)
	_box(Vector3(-3.1,2.3,-3.69),Vector3(3.0,4.6,0.34),mat)
	_box(Vector3(4.15,2.3,-3.69),Vector3(0.7,4.6,0.34),mat)

func _capture() -> void:
	view.render_size = Vector2i(1280,720)
	view.max_samples = 512
	var start := Time.get_ticks_msec()
	for count in [0,3]:
		view.bounces = count
		var n := 64 if count==0 else 512
		for i in n:
			view.render_sample()
			if view.failed:
				get_tree().quit(1)
				return
		var path := "user://gallery-%d.png" % count
		var err := view.frame.save_png(path)
		print(ProjectSettings.globalize_path(path), " samples=", view.samples, " triangles=", view.triangles,
			" ms=", Time.get_ticks_msec()-start)
		if err != OK:
			get_tree().quit(2)
			return
		start = Time.get_ticks_msec()
	get_tree().quit()
