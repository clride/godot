extends SceneTree

const MacRay = preload("res://addons/mac_ray/mac_ray.gd")
var errors := 0

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		errors += 1

func _run() -> void:
	var scene := Node3D.new()
	root.add_child(scene)
	var sun := DirectionalLight3D.new()
	scene.add_child(sun)
	sun.light_energy = 4
	var lamp := OmniLight3D.new()
	scene.add_child(lamp)
	lamp.position.z = 1.5
	lamp.light_energy = 8
	lamp.visible = false
	var camera := Camera3D.new()
	scene.add_child(camera)
	camera.position.z = 2
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color.RED
	box.material_override = mat
	scene.add_child(box)

	var view := MacRay.new()
	scene.add_child(view)
	view.render_size = Vector2i(96,54)
	view.bounces = 0
	view.setup(scene,camera,sun)
	view.render_sample()
	if view.failed or not view.frame:
		quit(2)
		return
	var initial := view.frame.get_data()
	var center := view.frame.get_pixel(48,27)
	var sky := view.frame.get_pixel(1,1)
	_check(view.triangles==12 and center.r>center.g and sky.b>sky.r, "Geometry, material or sky failed")
	view.render_sample()
	_check(view.samples==2, "Accumulation failed")
	sun.rotation.y = PI
	view.render_sample()
	_check(view.samples==1 and view.frame.get_pixel(48,27).r<0.01, "Sun change failed")
	lamp.visible = true
	view.render_sample()
	_check(view.samples==1 and view.frame.get_pixel(48,27).r>0.5, "OmniLight3D failed")
	lamp.visible = false
	sun.rotation.y = 0
	view.render_sample()
	_check(view.frame.get_data()==initial, "Light changes left stale history")
	camera.position.x = 5
	view.render_sample()
	_check(view.samples==1 and view.frame.get_pixel(48,27).b>center.b, "Camera change failed")
	box.position.x = 5
	view.rebuild()
	view.render_sample()
	_check(view.samples==1 and view.frame.get_pixel(48,27).r>0.8, "Mesh rebuild failed")
	view.render_size = Vector2i(49,33)
	view.render_sample()
	_check(view.frame.get_size()==view.render_size, "Odd-sized output failed")
	sun.visible = false
	view.bounces = 2
	for i in 16:
		view.render_sample()
	_check(view.frame.get_pixel(24,16).r>0.2, "Indirect sky lighting failed")
	view.free()
	_check(not root.disable_3d, "Viewport state not restored")
	print("MacRay checks: ",errors," failures")
	quit(1 if errors else 0)
