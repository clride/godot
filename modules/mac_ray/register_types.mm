#include "register_types.h"

#include "native/renderer.h"

#include "core/object/class_db.h"
#include "core/os/mutex.h"

namespace {
Mutex render_mutex;
MacRayRenderer *renderer = nullptr;

void release_renderer() {
	if (renderer) {
		memdelete(renderer);
		renderer = nullptr;
	}
}
} // namespace

// Kept separate from RenderingDevice: the normal Metal renderer and its
// reported Vulkan ray-query capabilities are left unchanged.
class MacRayBackend : public Object {
	GDCLASS(MacRayBackend, Object);

protected:
	static void _bind_methods() {
		ClassDB::bind_static_method("MacRayBackend", D_METHOD("trace", "view", "triangles"), &MacRayBackend::trace, DEFVAL(PackedFloat32Array()), DEFVAL(PackedFloat32Array()));
	}

public:
	static PackedByteArray trace(const PackedFloat32Array &p_view, const PackedFloat32Array &p_triangles) {
		MutexLock guard(render_mutex);
		@autoreleasepool {
			if (p_view.is_empty()) {
				release_renderer();
				return {};
			}
			ERR_FAIL_COND_V(p_view.size() < 32, PackedByteArray());
			if (!renderer) {
				renderer = memnew(MacRayRenderer);
				if (!renderer->start()) {
					release_renderer();
					return {};
				}
			}
			if (!p_triangles.is_empty() && !renderer->upload(p_triangles.ptr(), p_triangles.size())) {
				return {};
			}
			if (!renderer->render(p_view.ptr(), p_view.size())) {
				return {};
			}
			PackedByteArray out;
			const size_t length = renderer->width * renderer->height * 4;
			if (out.resize(length) != OK) {
				return {};
			}
			memcpy(out.ptrw(), renderer->pixels.contents, length);
			return out;
		}
	}
};

void initialize_mac_ray_module(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		GDREGISTER_ABSTRACT_CLASS(MacRayBackend);
	}
}

void uninitialize_mac_ray_module(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		release_renderer();
	}
}
