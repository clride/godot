/**************************************************************************/
/*  bridge.mm                                                             */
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

#include "gdextension_interface.h"
#include "renderer.h"

#include <memory>
#include <mutex>

namespace {
GDExtensionInterfaceGetProcAddress lookup;
GDExtensionClassLibraryPtr library;
#define API(Type, name) reinterpret_cast<GDExtensionInterface##Type>(lookup(#name))

constexpr auto floats = GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY;
constexpr auto bytes = GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
constexpr auto names = GDEXTENSION_VARIANT_TYPE_STRING_NAME;
constexpr auto strings = GDEXTENSION_VARIANT_TYPE_STRING;
GDExtensionPtrBuiltInMethod sizeOfFloats, resizeBytes;
std::unique_ptr<MacRayRenderer> renderer;
std::mutex lock;

struct Name {
	void *data;
	Name(const char *s) { API(StringNameNewWithLatin1Chars, string_name_new_with_latin1_chars)(&data, s, false); }
	~Name() { API(VariantGetPtrDestructor, variant_get_ptr_destructor)(names)(&data); }
};

// Godot owns the arrays, including their copy-on-write storage.
struct FloatInput {
	alignas(16) char value[32];
	int64_t count = 0;
	const float *data = nullptr;
	explicit FloatInput(GDExtensionConstVariantPtr arg) {
		API(GetVariantToTypeConstructor, get_variant_to_type_constructor)(floats)(value, const_cast<void *>(arg));
		sizeOfFloats(value, nullptr, &count, 0);
		if (count) {
			data = API(PackedFloat32ArrayOperatorIndexConst, packed_float32_array_operator_index_const)(value, 0);
		}
	}
	~FloatInput() { API(VariantGetPtrDestructor, variant_get_ptr_destructor)(floats)(value); }
};

void call(void *, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr *args,
		GDExtensionInt argc, GDExtensionVariantPtr result, GDExtensionCallError *error) {
	std::lock_guard<std::mutex> guard(lock);
	error->error = GDEXTENSION_CALL_OK;
	@autoreleasepool {
		alignas(16) char out[32];
		API(VariantGetPtrConstructor, variant_get_ptr_constructor)(bytes, 0)(out, nullptr);
		auto run = [&] {
			if (argc == 0) {
				renderer.reset();
				return;
			}
			if (argc > 2) {
				return;
			}
			for (int i = 0; i < argc; ++i) {
				if (API(VariantGetType, variant_get_type)(args[i]) != floats) {
					return;
				}
			}
			FloatInput params(args[0]);
			if (params.count < 32) {
				return;
			}
			if (!renderer) {
				auto r = std::make_unique<MacRayRenderer>();
				if (!r->start()) {
					return;
				}
				renderer = std::move(r);
			}
			if (argc == 2) {
				FloatInput mesh(args[1]);
				if (!renderer->upload(mesh.data, mesh.count)) {
					return;
				}
			}
			if (!renderer->render(params.data, params.count)) {
				return;
			}
			int64_t length = renderer->width * renderer->height * 4, status = 0;
			const void *resizeArgs[] = { &length };
			resizeBytes(out, resizeArgs, &status, 1);
			if (!status) {
				uint8_t *dst = API(PackedByteArrayOperatorIndex, packed_byte_array_operator_index)(out, 0);
				if (dst) {
					memcpy(dst, renderer->pixels.contents, length);
				}
			}
		};
		run();
		API(VariantDestroy, variant_destroy)(result);
		API(GetVariantFromTypeConstructor, get_variant_from_type_constructor)(bytes)(result, out);
		API(VariantGetPtrDestructor, variant_get_ptr_destructor)(bytes)(out);
	}
}

bool registered = false;

bool is_editor() {
	Name cls("Engine"), method("is_editor_hint");
	auto engine = API(GlobalGetSingleton, global_get_singleton)(&cls.data);
	auto bind = API(ClassdbGetMethodBind, classdb_get_method_bind)(&cls.data, &method.data, 36873697);
	GDExtensionBool hint = false;
	if (engine && bind) {
		API(ObjectMethodBindPtrcall, object_method_bind_ptrcall)(bind, engine, nullptr, &hint);
	}
	return hint;
}

void initialize(void *, GDExtensionInitializationLevel level) {
	if (level != GDEXTENSION_INITIALIZATION_SCENE) {
		return;
	}
	// Only the running scene uses this bridge. Avoid late class registration
	// while the editor is scanning extensions during a project's first import.
	if (is_editor()) {
		return;
	}
	Name cls("MacRayMetal"), parent("Object"), method("trace"), empty(""), size("size"), resize("resize");
	auto builtin = API(VariantGetPtrBuiltinMethod, variant_get_ptr_builtin_method);
	sizeOfFloats = builtin(floats, &size.data, 3173160232);
	resizeBytes = builtin(bytes, &resize.data, 848867239);
	GDExtensionClassCreationInfo6 info = {};
	info.is_abstract = true;
	info.is_exposed = true;
	info.free_instance_func = [](void *, void *) {};
	API(ClassdbRegisterExtensionClass6, classdb_register_extension_class6)(library, &cls.data, &parent.data, &info);
	void *blank = nullptr;
	API(StringNewWithLatin1Chars, string_new_with_latin1_chars)(&blank, "");
	GDExtensionPropertyInfo ret = { bytes, &empty.data, &empty.data, 0, &blank, 6 };
	GDExtensionClassMethodInfo m = {};
	m.name = &method.data;
	m.call_func = call;
	m.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC | GDEXTENSION_METHOD_FLAG_VARARG;
	m.has_return_value = true;
	m.return_value_info = &ret;
	API(ClassdbRegisterExtensionClassMethod, classdb_register_extension_class_method)(library, &cls.data, &m);
	API(VariantGetPtrDestructor, variant_get_ptr_destructor)(strings)(&blank);
	registered = true;
}

void shutdown(void *, GDExtensionInitializationLevel level) {
	if (level != GDEXTENSION_INITIALIZATION_SCENE) {
		return;
	}
	if (!registered) {
		return;
	}
	registered = false;
	renderer.reset();
	Name cls("MacRayMetal");
	API(ClassdbUnregisterExtensionClass, classdb_unregister_extension_class)(library, &cls.data);
}
} //namespace

extern "C" GDExtensionBool mac_ray_init(GDExtensionInterfaceGetProcAddress get,
		GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
	library = lib;
	lookup = get;
	init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
	init->initialize = initialize;
	init->deinitialize = shutdown;
	init->userdata = nullptr;
	return true;
}
