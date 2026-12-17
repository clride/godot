#!/bin/sh
set -eu
cd "$(dirname "$0")"
godot --headless --log-file "${TMPDIR:-/tmp}/macray-header.log" --dump-gdextension-interface
# Embed source for Metal's runtime compiler. No offline Metal toolchain required.
{ echo 'R"METAL('; cat trace.metal; echo ')METAL"'; } > shader.gen.h
out=../addons/mac_ray/libmacray.dylib
clang++ -std=c++17 -arch arm64 -mmacosx-version-min=14.0 -O3 -fobjc-arc \
  -dynamiclib -framework Metal -framework Foundation bridge.mm -o "$out.new"
mv "$out.new" "$out"
cp mac_ray.gdextension.in ../addons/mac_ray/mac_ray.gdextension
