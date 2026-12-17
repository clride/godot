/**************************************************************************/
/*  renderer.h                                                            */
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

#pragma once
#import <Metal/Metal.h>

#include <cmath>
#include <cstring>

// One renderer per process. Geometry is uploaded only on scene changes.
struct MacRayRenderer {
	id<MTLDevice> device;
	id<MTLCommandQueue> queue;
	id<MTLComputePipelineState> trace, resolve;
	id<MTLAccelerationStructure> scene;
	id<MTLBuffer> triangles, history, guide, pixels;
	unsigned width = 0, height = 0;
	// View header followed by up to eight point lights (two float4s each).
	static constexpr size_t max_params = 32 + 8 * 8;
	float previous[max_params] = {};
	unsigned samples = 0;

	bool start() {
		device = MTLCreateSystemDefaultDevice();
		if (!device.supportsRaytracing) {
			NSLog(@"MacRay: this Metal device does not support ray tracing");
			return false;
		}
		queue = [device newCommandQueue];
		NSError *err = nil;
		const char *src =
#include "shader.gen.h"
				;
		auto lib = [device newLibraryWithSource:[NSString stringWithUTF8String:src] options:nil error:&err];
		if (!lib) {
			NSLog(@"MacRay: %@", err);
			return false;
		}
		trace = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"integrate"] error:&err];
		if (!trace) {
			NSLog(@"MacRay: %@", err);
			return false;
		}
		resolve = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"resolve"] error:&err];
		if (!resolve || !queue) {
			NSLog(@"MacRay: %@", err);
			return false;
		}
		NSLog(@"MacRay: Metal ray tracing active on %@", device.name);
		return true;
	}

	bool finish(id<MTLCommandBuffer> cmd) {
		[cmd commit];
		[cmd waitUntilCompleted];
		if (cmd.status == MTLCommandBufferStatusCompleted) {
			return true;
		}
		NSLog(@"MacRay: GPU command failed: %@", cmd.error);
		return false;
	}

	bool upload(const float *data, size_t count) {
		if (!count || count % 32 || count > device.maxBufferLength / sizeof(float)) {
			return false;
		}
		for (size_t i = 0; i < count; ++i) {
			if (!std::isfinite(data[i])) {
				return false;
			}
		}
		const size_t n = count / 32;
		auto verts = [device newBufferWithLength:n * 48 options:MTLResourceStorageModeShared];
		auto tris = [device newBufferWithBytes:data length:count * 4 options:MTLResourceStorageModeShared];
		if (!verts || !tris) {
			return false;
		}
		for (size_t i = 0; i < n; ++i) {
			memcpy((float *)verts.contents + i * 12, data + i * 32, 48);
		}
		auto geo = [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
		geo.vertexBuffer = verts;
		geo.vertexStride = 16;
		geo.vertexFormat = MTLAttributeFormatFloat3;
		geo.triangleCount = n;
		geo.opaque = YES;
		auto desc = [MTLPrimitiveAccelerationStructureDescriptor descriptor];
		desc.geometryDescriptors = @[ geo ];
		auto sizes = [device accelerationStructureSizesWithDescriptor:desc];
		auto accel = [device newAccelerationStructureWithSize:sizes.accelerationStructureSize];
		auto scratch = [device newBufferWithLength:sizes.buildScratchBufferSize options:MTLResourceStorageModePrivate];
		if (!accel || !scratch) {
			return false;
		}
		auto cmd = [queue commandBuffer];
		auto enc = [cmd accelerationStructureCommandEncoder];
		[enc buildAccelerationStructure:accel descriptor:desc scratchBuffer:scratch scratchBufferOffset:0];
		[enc endEncoding];
		if (!finish(cmd)) {
			return false;
		}
		triangles = tris;
		scene = accel;
		samples = 0;
		return true;
	}

	bool render(const float *params, size_t count) {
		if (count < 32 || count > max_params || (count - 32) % 8) {
			return false;
		}
		if (!scene) {
			return false;
		}
		for (size_t i = 0; i < count; ++i) {
			if (!std::isfinite(params[i])) {
				return false;
			}
		}
		if (params[0] < 1 || params[0] > 4096 || params[1] < 1 || params[1] > 4096) {
			return false;
		}
		unsigned w = params[0], h = params[1];
		if (w != params[0] || h != params[1]) {
			return false;
		}
		if (width != w || height != h) {
			width = height = 0;
			history = [device newBufferWithLength:w * h * 16 options:MTLResourceStorageModePrivate];
			guide = [device newBufferWithLength:w * h * 16 options:MTLResourceStorageModePrivate];
			pixels = [device newBufferWithLength:w * h * 4 options:MTLResourceStorageModeShared];
			if (!history || !guide || !pixels) {
				return false;
			}
			width = w;
			height = h;
			samples = 0;
		}
		float uniforms[max_params] = {};
		memcpy(uniforms, params, sizeof(float) * count);
		uniforms[11] = float((count - 32) / 8);
		if (memcmp(uniforms, previous, sizeof(previous))) {
			memcpy(previous, uniforms, sizeof(previous));
			samples = 0;
		}
		uniforms[2] = float(samples);
		auto cmd = [queue commandBuffer];
		auto enc = [cmd computeCommandEncoder];
		[enc setComputePipelineState:trace];
		[enc setAccelerationStructure:scene atBufferIndex:0];
		[enc setBuffer:triangles offset:0 atIndex:1];
		[enc setBytes:uniforms length:sizeof(uniforms) atIndex:2];
		[enc setBuffer:history offset:0 atIndex:3];
		[enc setBuffer:guide offset:0 atIndex:4];
		auto grid = MTLSizeMake(w, h, 1), group = MTLSizeMake(16, 8, 1);
		[enc dispatchThreads:grid threadsPerThreadgroup:group];
		[enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
		[enc setComputePipelineState:resolve];
		[enc setBuffer:pixels offset:0 atIndex:5];
		[enc dispatchThreads:grid threadsPerThreadgroup:group];
		[enc endEncoding];
		if (!finish(cmd)) {
			samples = 0;
			return false;
		}
		++samples;
		return true;
	}
};
