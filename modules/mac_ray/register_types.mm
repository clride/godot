/**************************************************************************/
/*  register_types.mm                                                     */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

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
