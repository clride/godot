#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

struct Triangle {
    float4 a,b,c, na,nb,nc;
    float4 baseMetal, lightRough;
};
struct PointLight {
    float4 positionRange;
    float4 powerRadius;
};
struct View {
    float4 frame; // width, height, previous samples, max secondary rays
    float4 eye;   // position and tan(vertical fov / 2)
    float4 right, up, forward;
    float4 sun;   // direction to source, angular radius
    float4 power; // sun irradiance and exposure
    float4 sky;   // sky radiance and denoise flag
    PointLight lights[8];
};

float rand01(thread uint &s) {
    s = s * 747796405u + 2891336453u;
    uint v = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return float((v >> 22u) ^ v) * 2.3283064e-10f;
}

float3 sample_lobe(float3 axis, float radius, thread uint &rng) {
    float3 t = normalize(cross(abs(axis.y)<0.95f ? float3(0,1,0) : float3(1,0,0),axis));
    float a = rand01(rng) * 6.2831853f;
    float r = sqrt(rand01(rng))*radius;
    return axis*sqrt(max(0.f,1.f-r*r)) + r*(cos(a)*t + sin(a)*cross(axis,t));
}

kernel void integrate(primitive_acceleration_structure scene [[buffer(0)]],
                      device const Triangle *mesh [[buffer(1)]],
                      constant View &v [[buffer(2)]],
                      device float4 *history [[buffer(3)]],
                      device float4 *guide [[buffer(4)]],
                      uint2 xy [[thread_position_in_grid]]) {
    uint i = xy.y*uint(v.frame.x)+xy.x;
    uint rng = i ^ (uint(v.frame.z+1)*0x9E3779B9u);
    float2 jitter = float2(rand01(rng),rand01(rng));
    float2 uv = (2.f*(float2(xy)+jitter)-v.frame.xy)*v.eye.w/v.frame.y;
    float3 d = normalize(v.forward.xyz + uv.x*v.right.xyz - uv.y*v.up.xyz);
    float3 o = v.eye.xyz;
    float3 radiance = 0, weight = 1;
    intersector<triangle_data> tracer;
    tracer.assume_geometry_type(geometry_type::triangle);
    tracer.force_opacity(forced_opacity::opaque);
    guide[i] = float4(0,0,0,1e5f);
    uint limit = uint(clamp(v.frame.w,0.f,6.f));
    for (uint bounce=0; bounce<=limit; ++bounce) {
        tracer.accept_any_intersection(false);
        auto hit = tracer.intersect(ray(o,d,0.0003f,1e5f),scene);
        if (hit.type == intersection_type::none) {
            radiance += weight*v.sky.xyz*(1.f-0.45f*d.y);
            break;
        }
        device const Triangle &m = mesh[hit.primitive_id];
        float2 bc = hit.triangle_barycentric_coord;
        float3 n = normalize(m.na.xyz*(1.f-bc.x-bc.y)+m.nb.xyz*bc.x+m.nc.xyz*bc.y);
        float3 face = normalize(cross(m.b.xyz-m.a.xyz,m.c.xyz-m.a.xyz));
        if (dot(face,d)>0) face = -face;
        if (dot(n,face)<0) n = -n;
        if (dot(n,d)>0) n = face;
        o += d*hit.distance + face*0.0007f;
        if (bounce==0) guide[i] = float4(n,hit.distance);
        float3 base = m.baseMetal.xyz;
        float metal = m.baseMetal.w, rough = max(0.035f,m.lightRough.w);
        radiance += weight*m.lightRough.xyz;

        // A sun disk and up to eight spherical lights, sampled once per path vertex.
        tracer.accept_any_intersection(true);
        for (uint j=0; j<=uint(v.right.w); ++j) {
            float3 L, energy;
            float distance = 1e5f;
            if (j==0) {
                L = sample_lobe(v.sun.xyz,v.sun.w,rng);
                energy = v.power.xyz;
            } else {
                constant PointLight &light = v.lights[j-1];
                float3 toLight = light.positionRange.xyz-o;
                distance = length(toLight);
                if (distance>=light.positionRange.w || distance<0.001f) continue;
                float r = light.powerRadius.w;
                L = sample_lobe(toLight/distance,min(0.99f,r/distance),rng);
                float attenuation = 1.f-powr(distance/light.positionRange.w,4.f);
                energy = light.powerRadius.xyz*attenuation*attenuation/max(0.01f,distance*distance+r*r);
            }
            float nl = dot(n,L);
            if (nl<=0 || dot(face,L)<=0 || all(energy<=0)) continue;
            if (tracer.intersect(ray(o,L,0.0003f,distance),scene).type!=intersection_type::none) continue;
            float3 h = normalize(L-d);
            float nh = saturate(dot(n,h));
            float a2 = max(0.003f,powr(rough,4.f));
            float q = nh*nh*(a2-1.f)+1.f;
            float spec = min(16.f,a2/(4.f*q*q*max(0.15f,-dot(d,n))*nl));
            float3 brdf = base*(1.f-metal) + mix(float3(0.04f),base,metal)*spec;
            radiance += weight * energy * nl * brdf / M_PI_F;
        }
        if (bounce==limit) break;

        // Cosine-weighted diffuse paths or rough reflections.
        float fresnel = 0.04f+0.96f*powr(saturate(1.f+dot(d,n)),5.f);
        float p = mix(fresnel,1.f,metal);
        if (rand01(rng)<p) {
            d = sample_lobe(reflect(d,n),rough*rough,rng);
            weight *= mix(float3(1),base,metal/max(p,0.001f));
        } else {
            d = sample_lobe(n,1.f,rng);
            weight *= base;
        }
        if (dot(face,d)<=0) break;
    }
    float3 color = min(radiance,float3(24));
    if (v.frame.z>0) color = mix(history[i].xyz,color,1.f/(v.frame.z+1.f));
    history[i] = float4(color,1);
}

kernel void resolve(constant View &v [[buffer(2)]],
                    device const float4 *history [[buffer(3)]],
                    device const float4 *guide [[buffer(4)]],
                    device uchar4 *pixels [[buffer(5)]],
                    uint2 xy [[thread_position_in_grid]]) {
    uint i = xy.y*uint(v.frame.x)+xy.x;
    float3 c = history[i].xyz;
    if (v.sky.w>0 && v.frame.z<2048 && v.frame.w>0) {
        float4 g = guide[i];
        float strength = 1.f;
        int radius = v.frame.z<12 ? 2 : 1;
        for (int y=-radius;y<=radius;y++) for (int x=-radius;x<=radius;x++) {
            int2 pos = int2(xy)+int2(x,y);
            if (any(pos<0) || any(pos>=int2(v.frame.xy)) || (x==0 && y==0)) continue;
            uint j = uint(pos.y)*uint(v.frame.x)+uint(pos.x);
            float4 k = guide[j];
            if (dot(k.xyz,g.xyz)<0.95f || abs(k.w-g.w)>0.025f*g.w) continue;
            float contrast = length(history[i].xyz-history[j].xyz);
            float edge = 1.f + min(v.frame.z,128.f)*contrast*contrast;
            float w = 1.f/(edge+0.22f*float(x*x+y*y)+0.002f*v.frame.z);
            c += w*history[j].xyz;
            strength += w;
        }
        c /= strength;
    }
    c *= v.power.w;
    c = saturate((c*(2.51f*c+0.03f))/(c*(2.43f*c+0.59f)+0.14f));
    pixels[i] = uchar4(uchar3(powr(c,float3(1.f/2.2f))*255.f+0.5f),255);
}
