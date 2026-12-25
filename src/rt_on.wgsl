// Horizon Shader API 0.2 hardware ray helpers. Include in MATERIAL stage only.
// The engine owns the scene, bindings, ray-query hardware and shader compiler.
// Caller coordinates and directions are camera-relative/world axes, in blocks.
// Colours supplied to/reflected from these helpers are linear BT.709 light.
override rt_mode: u32 = 2u;

// No rays on Low. Fade each quality tier's coverage at its outer edge to PCF,
// SSR / sky or baked ambient lighting. A scene that is absent may be empty.
fn ultra_rt_weight(p: vec3<f32>, limit: f32) -> f32 {
    if frame.has_ray_tracing != 1u || rt_mode == 0u || summit_quality == 0u || frame.ray_distance < 2.0 {
        return 0.0;
    }
    let boundary = min(limit, frame.ray_distance * 0.80);
    let distance = length(p);
    return 1.0 - smoothstep(boundary * 0.72, boundary, distance);
}

fn ultra_rt_unit(v: vec3<f32>) -> vec3<f32> {
    return v * inverseSqrt(max(dot(v, v), 0.000001));
}

// A small origin bias clears the geometric surface; slightly larger at
// grazing angles. Vegetation calls may supply the light direction instead of
// a normal. One solid-terrain visibility ray, no recursion.
// Medium: nearby shadows, High/Ultra: more distant shadows.
fn ultra_rt_shadow_resolve(p: vec3<f32>, offset_dir: vec3<f32>, ndl: f32, map_vis: f32, penumbra:f32, refinement:f32) -> f32 {
    if rt_mode != 2u || ndl <= 0.025 || frame.dimension != 0 {
        return map_vis;
    }
    let limit = select(select(24.0, 46.0, summit_quality >= 2u), 70.0, summit_quality >= 3u);
    let weight = ultra_rt_weight(p, limit);
    let l = ultra_rt_unit(frame.light_direction);
    if weight <= 0.001 || l.y <= 0.012 {
        return map_vis;
    }
    let old_bias = 0.035 + 0.045 * (1.0 - clamp(ndl, 0.0, 1.0));
    let tight_bias=0.024+0.034*(1.0-clamp(ndl,0.0,1.0));
    let bias=mix(old_bias,tight_bias,refinement);
    let origin = p + ultra_rt_unit(offset_dir) * bias + l * mix(0.025,0.018,refinement);
    // A short safety margin at the outer scene edges means a miss cannot
    // incorrectly replace a valid raster shadow due to out-of-scene geometry.
    let ray_reach = min(128.0, frame.ray_distance * 0.88 - max(abs(p.x), abs(p.z)));
    if ray_reach < 6.0 {
        return map_vis;
    }
    let primary_vis = select(1.0, 0.0, trace_any(origin, l, ray_reach));
    var ray_vis = primary_vis;
    // Angular emitter samples near a PCF/RT disagreement or a raster
    // penumbra only. Stable light-space basis, no screen-space noise.
    // High: 1 ray. Ultra: <=2. Cinematic: <=3, limited to nearby geometry.
    let edge = (map_vis > 0.08 && map_vis < 0.92) || abs(primary_vis-map_vis) > 0.22;
    if summit_quality >= 3u && edge && length(p) < 34.0 {
        let axis = select(vec3<f32>(0.0,1.0,0.0),vec3<f32>(1.0,0.0,0.0),abs(l.y)>0.90);
        let tx = ultra_rt_unit(cross(l,axis));
        let ty = cross(l,tx);
        // A modest extended source radius (about half a degree).
        let spread = select(0.008,0.012,summit_quality>=4u)*penumbra;
        let offset = (tx*0.86+ty*0.50)*spread;
        let ray_a = ultra_rt_unit(l+offset);
        let vis_a = select(1.0,0.0,trace_any(origin,ray_a,ray_reach));
        ray_vis = 0.60*primary_vis+0.40*vis_a;
        if summit_quality>=4u {
            let ray_b = ultra_rt_unit(l-offset);
            let vis_b = select(1.0,0.0,trace_any(origin,ray_b,ray_reach));
            ray_vis=0.40*primary_vis+0.30*vis_a+0.30*vis_b;
        }
    }
    // A proven hit is reliable; a miss may be distant occlusion outside BVH.
    // Preserve some raster occlusion and soften shadow joins.
    let confidence = mix(0.94,0.55,ray_vis);
    return mix(map_vis, ray_vis, weight * confidence);
}

// Ordinary geometry stays at the original physical sun-disc width.
fn ultra_rt_shadow(p:vec3<f32>,n:vec3<f32>,ndl:f32,map_vis:f32)->f32 {
    return ultra_rt_shadow_resolve(p,n,ndl,map_vis,1.0,0.0);
}
// Above-water opaque light samples the same solid terrain and same number
// of rays with a slightly larger sun-disc angular radius when needed.
fn ultra_rt_opaque_shadow(p:vec3<f32>,n:vec3<f32>,ndl:f32,map_vis:f32,width:f32)->f32 {
    return ultra_rt_shadow_resolve(p,n,ndl,map_vis,width,0.0);
}
// Existing ray count and edge resolve; only near solid-origin bias changes.
fn ultra_rt_opaque_shadow_refined(p:vec3<f32>,n:vec3<f32>,ndl:f32,map_vis:f32,width:f32,refinement:f32)->f32 {
    return ultra_rt_shadow_resolve(p,n,ndl,map_vis,width,refinement);
}
// The volume at the rough water interface has a broader apparent penumbra;
// same bounded ray count and real occluders as ordinary direct lighting.
fn ultra_rt_water_shadow(p:vec3<f32>,n:vec3<f32>,ndl:f32,map_vis:f32)->f32 {
    return ultra_rt_shadow_resolve(p,n,ndl,map_vis,1.8,0.0);
}
// Lightweight reflected radiance approximation from a *real hardware hit*.
// Not recursive material evaluation or path tracing. It uses packed, linear
// vertex tint to avoid the extra per-quad terrain look memory.
// Light levels are vanilla 0..1; emission is the block emission fraction.
fn ultra_rt_hit_color(hit: RayHit) -> vec3<f32> {
    var albedo = max(hit.albedo.rgb * hit.shaded_tint.rgb, vec3<f32>(0.0));
    // Reflected or bounced real block texels should carry the SAME wet
    // diffuse absorption as the raster material. No additional rays, no
    // recursive gloss/lighting and no expensive hit tint/shade/AO records.
    if max(frame.rain,frame.wetness)>0.001 && hit.fluid==0u &&
       !hit.translucent && hit.emission<=0.001 && !hit.back {
        let wet=surface_wetness(hit.material,hit.position+frame.camera_position,hit.normal,hit.light.y);
        if wet>0.001 {albedo*=wet_absorption(hit.material,wet);}
    }
    let sky = clamp(hit.light.y, 0.0, 1.0);
    let block = clamp(hit.light.x, 0.0, 1.0);
    let sun = smoothstep(-0.12, 0.13, frame.sun_direction.y);
    let daylight_color = mix(vec3<f32>(0.065, 0.095, 0.165), vec3<f32>(0.73, 0.84, 0.98), sun);
    let face = 0.75 + 0.25 * max(0.0, hit.normal.y);
    let outdoor = daylight_color * sky * sky * face * (1.0 - 0.28 * clamp(frame.rain, 0.0, 1.0));
    let lamp = vec3<f32>(1.0, 0.63, 0.33) * block * block * 0.82;
    let illumination = vec3<f32>(0.035) + outdoor + lamp;
    // Real lava hit contributes more emitted energy to the existing reflection
    // and one-bounce contact path. No projected fake point lights.
    let emission_gain=select(1.0,2.25,hit.fluid==2u && hit.emission>0.5);
    return clamp(albedo*illumination+albedo*max(0.0,hit.emission)*emission_gain,vec3<f32>(0.0),vec3<f32>(3.0));
}

// One ray for an off-screen solid surface, with fallback for misses, glass,
// sky, back-facing rays, distant geometry and disabled hardware. Input normal
// must point out of the receiving surface (prefer the geometric normal).
fn ultra_rt_reflect(p: vec3<f32>, n: vec3<f32>, direction: vec3<f32>, fallback: vec3<f32>, reach: f32) -> vec3<f32> {
    let limit = select(select(28.0, 48.0, summit_quality >= 2u), 72.0, summit_quality >= 3u);
    let weight = ultra_rt_weight(p, limit);
    let normal = ultra_rt_unit(n);
    let ray_dir = ultra_rt_unit(direction);
    if weight <= 0.001 || dot(normal, ray_dir) <= 0.012 {
        return fallback;
    }
    let distance_limit = min(min(reach, limit), frame.ray_distance * 0.88 - max(abs(p.x), abs(p.z)));
    if distance_limit < 0.30 {
        return fallback;
    }
    let origin = p + normal * 0.055 + ray_dir * 0.025;
    let hit = trace(origin, ray_dir, distance_limit);
    if hit.distance <= 0.09 {
        return fallback;
    }
    // Fade at far hits and very shallow reflected rays. No temporal random
    // jitter: the hit follows geometry, not a different random ray each frame.
    let far_fade = 1.0 - smoothstep(distance_limit * 0.78, distance_limit, hit.distance);
    let grazing = smoothstep(0.012, 0.10, dot(normal, ray_dir));
    return mix(fallback, ultra_rt_hit_color(hit), weight * far_fade * grazing * 0.90);
}

// Contact AO is local and deliberately subtle. Call only after rejecting
// translucent surfaces, fluids, foliage and tiny/alpha-cutout geometry.
// One fixed hemisphere sample on High, two mirrored samples on Ultra.
// Stable world-axis basis, no screen/time randomness and no history buffer.
fn ultra_rt_contact(p: vec3<f32>, n: vec3<f32>, base: vec3<f32>) -> vec3<f32> {
    if rt_mode != 2u || summit_quality < 2u || dot(n,n) < 0.5 {
        return base;
    }
    let distance_limit = select(16.0, 24.0, summit_quality >= 3u);
    let weight = ultra_rt_weight(p, distance_limit);
    if weight <= 0.001 {
        return base;
    }
    let normal = ultra_rt_unit(n);
    let axis = select(vec3<f32>(0.0, 1.0, 0.0), vec3<f32>(1.0, 0.0, 0.0), abs(normal.y) > 0.85);
    let tangent = ultra_rt_unit(cross(normal, axis));
    let bitangent = cross(normal, tangent);
    let d1 = ultra_rt_unit(normal * 0.84 + tangent * 0.43 + bitangent * 0.32);
    let d2 = ultra_rt_unit(normal * 0.84 - tangent * 0.43 - bitangent * 0.32);
    let origin = p + normal * 0.060;
    let ao_reach = select(1.15, 1.65, summit_quality >= 3u);
    var occlusion = select(0.0, 1.0, trace_any(origin, d1, ao_reach));
    if summit_quality >= 3u {
        occlusion = (occlusion + select(0.0, 1.0, trace_any(origin, d2, ao_reach))) * 0.5;
    }
    return base * (1.0 - occlusion * weight * 0.18);
}
fn ultra_flow_thickness(p:vec3<f32>,geom:vec3<f32>,ray:vec3<f32>,fallback:f32)->f32 {
    if summit_quality<2u || frame.has_ray_tracing!=1u || rt_mode==0u ||
        length(p)>22.0 || dot(ray,geom)>-0.04 ||
        frame.ray_distance-max(abs(p.x),abs(p.z))<8.0 {return fallback;}
    let origin=p+ray*0.05;
    let hit=trace_layers(origin,ray,5.5,RAY_TRANSLUCENT|RAY_SOLID);
    if hit.distance>0.04 && hit.fluid==1u && hit.back {
        return clamp(hit.distance+0.05,0.05,5.5);
    }
    // A nearby opaque hit may be the wall immediately beside the sheet.
    if hit.distance>0.02 && !hit.translucent {return min(fallback,hit.distance+0.05);}
    return fallback;
}

fn ultra_flow_contact(p:vec3<f32>,geom:vec3<f32>)->f32{
    if summit_quality<2u || frame.has_ray_tracing!=1u || rt_mode==0u || length(p)>16.0 ||
        frame.ray_distance-max(abs(p.x),abs(p.z))<3.0 {return 0.0;}
    // Actual receiving water/solid face below the falling side, not a fake
    // white contour on every voxel. Sample outside the vertical column.
    let origin=p+geom*0.065;
    let hit=trace_layers(origin,vec3<f32>(0.0,-1.0,0.0),0.95,RAY_SOLID|RAY_TRANSLUCENT);
    if hit.distance>0.015 && hit.normal.y>0.55 && !hit.translucent && hit.fluid==0u{
        return 1.0-smoothstep(0.08,0.80,hit.distance);
    }
    return 0.0;
}

// Close diffuse contact from genuine alpha-cut grass surfaces in the BVH.
// A hit with the plant material and a nonzero distance is mandatory.
fn ultra_rt_grass_contact(p:vec3<f32>,n:vec3<f32>,plant:bool)->f32 {
    if summit_quality<4u || frame.has_ray_tracing!=1u || rt_mode!=2u || length(p)>16.0 || frame.ray_distance<8.0 {return 1.0;}
    let weight=ultra_rt_weight(p,16.0);
    if weight<=0.001 {return 1.0;}
    let side=ultra_rt_unit(vec3<f32>(n.x,0.0,n.z)+vec3<f32>(0.0001,0.0,0.0001));
    let tangent=ultra_rt_unit(vec3<f32>(-side.z,0.0,side.x));
    let d1=select(ultra_rt_unit(vec3<f32>(0.78,0.52,0.35)),ultra_rt_unit(side*0.62+tangent*0.55+vec3<f32>(0.0,0.28,0.0)),plant);
    let d2=select(ultra_rt_unit(vec3<f32>(-0.38,0.63,-0.69)),ultra_rt_unit(side*0.62-tangent*0.55+vec3<f32>(0.0,0.28,0.0)),plant);
    let offset=select(vec3<f32>(0.0,0.025,0.0),side*0.075,plant);
    let a=trace_layers(p+offset+d1*0.035,d1,0.92,RAY_SOLID);
    let b=trace_layers(p+offset+d2*0.035,d2,0.92,RAY_SOLID);
    let w1=select(0.0,1.0-smoothstep(0.06,0.92,a.distance),a.distance>0.035 && a.material>=2u && a.material<=4u);
    let w2=select(0.0,1.0-smoothstep(0.06,0.92,b.distance),b.distance>0.035 && b.material>=2u && b.material<=4u);
    return 1.0-weight*min(0.32,0.23*(w1+w2));
}

fn ultra_rt_enabled()->bool{return frame.has_ray_tracing==1u;}
