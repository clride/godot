extends TextureRect
## A single progressive Metal view. Call setup() after building the scene.
## Camera and sunlight are live. Call rebuild() after geometry/material changes.

@export_range(0, 6) var bounces := 3
@export_range(0.01, 10.0) var exposure := 1.0
@export var sky_radiance := Color(0.44, 0.62, 0.91)
@export var denoise := true
@export_range(1, 4096) var max_samples := 256
@export var render_size := Vector2i(960, 540)
var frame: Image
var samples := 0
var triangles := 0
var failed := false
var _backend: StringName
var _root: Node
var _camera: Camera3D
var _sun: DirectionalLight3D
var _lights: Array[OmniLight3D] = []
var _pending := PackedFloat32Array()
var _last := PackedFloat32Array()
var _active := false
var _previous_disable := false

func setup(root: Node, camera: Camera3D, sun: DirectionalLight3D) -> void:
	_root = root
	_camera = camera
	_sun = sun
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backend = &"MacRayBackend" if ClassDB.class_exists(&"MacRayBackend") else &"MacRayMetal"
	if not ClassDB.class_exists(_backend):
		_fail("MacRayMetal fehlt. Godot 4.8 verwenden und das Projekt zuerst importieren.")
		return
	rebuild()

func rebuild() -> void:
	_pending.clear()
	_lights.clear()
	for light in _root.find_children("*", "OmniLight3D", true, false):
		if _lights.size() == 8:
			push_warning("MacRay unterstützt bis zu acht OmniLight3D.")
			break
		_lights.append(light)
	var instances := _root.find_children("*", "MeshInstance3D", true, false)
	if _root is MeshInstance3D:
		instances.append(_root)
	for instance: MeshInstance3D in instances:
		if not instance.is_visible_in_tree() or instance.mesh == null or not (instance.layers & _camera.cull_mask):
			continue
		var xf := instance.global_transform
		if is_zero_approx(xf.basis.determinant()):
			continue
		var normal_xf := xf.basis.inverse().transposed()
		for surface in instance.mesh.get_surface_count():
			if instance.mesh is ArrayMesh and instance.mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var mat := instance.get_active_material(surface) as BaseMaterial3D
			if not mat:
				mat = StandardMaterial3D.new()
			var base := mat.albedo_color.srgb_to_linear()
			var glow := Color.BLACK
			if mat.emission_enabled:
				glow = mat.emission.srgb_to_linear() * mat.emission_energy_multiplier
			var arrays := instance.mesh.surface_get_arrays(surface)
			var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals = arrays[Mesh.ARRAY_NORMAL]
			var idx = arrays[Mesh.ARRAY_INDEX]
			var count: int = idx.size() if idx != null else pos.size()
			for i in range(0, count - 2, 3):
				var a: int = idx[i] if idx != null else i
				var b: int = idx[i+1] if idx != null else i+1
				var c: int = idx[i+2] if idx != null else i+2
				var p := xf * pos[a]
				var q := xf * pos[b]
				var r := xf * pos[c]
				var face := (q-p).cross(r-p).normalized()
				if face.is_zero_approx():
					continue
				for point: Vector3 in [p, q, r]:
					_push_vector(point)
				for k in [a, b, c]:
					var normal: Vector3 = (normal_xf * normals[k]).normalized() if normals != null else face
					_push_vector(face if normal.is_zero_approx() else normal)
				_pending.append_array(PackedFloat32Array([base.r, base.g, base.b, mat.metallic,
					glow.r, glow.g, glow.b, mat.roughness]))
	triangles = _pending.size() >> 5
	samples = 0
	if triangles == 0:
		_fail("Keine sichtbaren Dreiecke gefunden.")

func _push_vector(v: Vector3) -> void:
	_pending.push_back(v.x)
	_pending.push_back(v.y)
	_pending.push_back(v.z)
	_pending.push_back(0.0)

func _params() -> PackedFloat32Array:
	var eye := _camera.global_position
	var basis := _camera.global_basis.orthonormalized()
	var light := _sun.global_basis.z.normalized()
	var energy := _sun.light_color.srgb_to_linear() * _sun.light_energy
	if not _sun.is_visible_in_tree():
		energy = Color.BLACK
	var f := tan(deg_to_rad(_camera.fov) * 0.5)
	if _camera.keep_aspect == Camera3D.KEEP_WIDTH:
		f *= float(render_size.y) / render_size.x
	var params := PackedFloat32Array([
		render_size.x, render_size.y, 0, bounces,
		eye.x, eye.y, eye.z, f,
		basis.x.x, basis.x.y, basis.x.z, 0,
		basis.y.x, basis.y.y, basis.y.z, 0,
		-basis.z.x, -basis.z.y, -basis.z.z, 0,
		light.x, light.y, light.z, sin(deg_to_rad(_sun.light_angular_distance * 0.5)),
		energy.r, energy.g, energy.b, exposure,
		sky_radiance.r, sky_radiance.g, sky_radiance.b, float(denoise)])
	for lamp in _lights:
		if not is_instance_valid(lamp) or not lamp.is_visible_in_tree():
			continue
		var p := lamp.global_position
		var color := lamp.light_color.srgb_to_linear() * lamp.light_energy
		params.append_array(PackedFloat32Array([p.x, p.y, p.z, lamp.omni_range,
			color.r, color.g, color.b, lamp.light_size]))
	return params

func _process(_delta: float) -> void:
	if not failed and _camera and visible:
		render_sample()

func render_sample() -> void:
	if failed:
		return
	var params := _params()
	if params != _last:
		samples = 0
		_last = params
	if samples >= max_samples:
		return
	var rgba: PackedByteArray
	if not _pending.is_empty():
		rgba = ClassDB.class_call_static(_backend, "trace", params, _pending)
		_pending = PackedFloat32Array()
	else:
		rgba = ClassDB.class_call_static(_backend, "trace", params)
	if rgba.size() != render_size.x * render_size.y * 4 or rgba.is_empty():
		_fail("Keine Metal-Ausgabe. GPU-Unterstützung und Godot-Protokoll prüfen.")
		return
	frame = Image.create_from_data(render_size.x, render_size.y, false, Image.FORMAT_RGBA8, rgba)
	if texture == null or texture.get_size() != Vector2(render_size):
		texture = ImageTexture.create_from_image(frame)
	else:
		texture.update(frame)
	if not _active:
		_previous_disable = get_viewport().disable_3d
		get_viewport().disable_3d = true
		_active = true
	samples += 1

func _fail(reason: String) -> void:
	push_error(reason)
	failed = true
	hide()
	_release()

func _release() -> void:
	if _active:
		get_viewport().disable_3d = _previous_disable
		ClassDB.class_call_static(_backend, "trace")
		_active = false

func _exit_tree() -> void:
	_release()
