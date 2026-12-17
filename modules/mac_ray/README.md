# MacRay for Godot

MacRay is an experimental Metal path tracer for ray-tracing-capable Apple silicon Macs. It uses Metal triangle acceleration structures and ray intersectors directly. The same renderer runs as an optional engine module or as a GDExtension for stock Godot. It leaves the standard renderer and RenderingDevice feature flags unchanged.

## Run with stock Godot 4.8

Use the arm64 editor, macOS 14 or newer and Xcode command line tools. The build looks for `godot` and `clang++` on PATH. It generates the C ABI header from the local editor, embeds the Metal source, and builds an arm64 dynamic library. Metal compiles the shaders at runtime.

From this directory, run

```sh
./native/build.sh
godot --headless --import
godot --headless -s smoke.gd
godot
```

The generated library and extension manifest stay local. For a different project, copy the built `addons/mac_ray` directory and import that project. Rebuild the extension after changing native sources.

## Build into this fork

From the engine root, enable the optional module when building a macOS editor. Use the same flag for export templates.

```sh
scons platform=macos arch=arm64 target=editor metal=yes vulkan=no module_mac_ray_enabled=yes
bin/godot.macos.editor.arm64 --path modules/mac_ray --headless -s smoke.gd
bin/godot.macos.editor.arm64 --path modules/mac_ray
```

A built-in `MacRayBackend` takes precedence over the extension. The module needs only the GDScript adapter in `addons/mac_ray/mac_ray.gd`. The two builds share `native/renderer.h` and `native/trace.metal`. This module is disabled by default.

## Gallery

| Key | Action |
| --- | --- |
| 1, 2, 3 | Camera presets |
| Drag with left mouse | Look around |
| WASD, Q/E | Fly, descend and ascend |
| Left and right arrows | Rotate sunlight |
| L | Toggle warm point light |
| G | Switch between direct light and three secondary rays |
| F | Toggle spatial filtering |
| R | Switch between 960×540 and 1280×720 |
| H, Esc | Toggle HUD, exit |

Run `godot --headless -- --capture` in this directory to write `user://gallery-0.png` and `user://gallery-3.png`. Both images use the same camera and sun. Direct mode cuts all secondary rays, including reflections. The console prints the absolute paths. Headless rendering still needs a Metal device.

## Use in a scene

Add one full-screen view after creating the meshes, camera and sunlight. The adapter temporarily disables the viewport's usual 3D pass while it displays the ray-traced texture. Use a higher CanvasLayer for the HUD. Free the view to return to the original 3D pass.

```gdscript
const MacRay = preload("res://addons/mac_ray/mac_ray.gd")

func _ready() -> void:
    var layer := CanvasLayer.new()
    add_child(layer)
    var view := MacRay.new()
    layer.add_child(view)
    view.setup(self, $Camera3D, $DirectionalLight3D)
```

The adapter extracts visible triangle meshes, including indexed surfaces. It uses transformed vertex normals, constant albedo, metallic, roughness and emission from BaseMaterial3D. A perspective camera, a directional light, sky radiance and up to eight OmniLight3D nodes drive lighting. Direct illumination uses shadow rays. Secondary rays sample approximate rough reflections and diffuse bounces. The filter uses surface normals, depth and color.

## Current limits

- One view per process. Geometry is a snapshot. Call `view.rebuild()` after changing mesh transforms, materials, visibility, camera layers or scene membership. Camera motion and existing light changes update automatically.
- Textures, custom material shaders, skeleton deformation, transparency, spotlights and environment maps are unsupported. Light energies are approximate. Emissive geometry contributes when a ray hits it.
- Output is an LDR texture. The current path waits for the GPU and copies pixels through CPU memory each sample. Motion restarts accumulation and can look noisy. A stationary view stops at `max_samples`.
- This does not implement Unreal Lumen or Vulkan ray-query compatibility. Existing Forward+ projects need the adapter to use this renderer. Hardware support is checked at runtime. If startup fails, the normal 3D viewport stays enabled.
