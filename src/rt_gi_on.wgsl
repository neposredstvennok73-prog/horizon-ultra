// Stage-local half-size GI target. RGB = bounded, linear indirect incident
// radiance from actual one-bounce solid-terrain hits. A = contact occlusion
// amount (0 clear, <=0.16). Transparent black is neutral. No history buffer.
// Include rt_on.wgsl as a file of this stage, not as globally shared code.
fn post(input: PostInput) -> vec4<f32> {
    if frame.has_ray_tracing != 1u || rt_mode != 2u || summit_quality < 2u || bounce_strength <= 0.001 {
        return vec4<f32>(0.0);
    }
    let full_size = vec2<i32>(textureDimensions(scene_depth));
    let texel = clamp(vec2<i32>(input.uv * vec2<f32>(full_size)), vec2<i32>(0), full_size - vec2<i32>(1));
    let uv = (vec2<f32>(texel) + vec2<f32>(0.5)) / vec2<f32>(full_size);
    let depth = textureLoad(scene_depth, texel, 0);
    let surface = surface_at(texel);
    // Surface marker is supplied by the solid material stage. Water, sky,
    // particles, non-marked entities and non-solid/foliage are skipped.
    if depth <= 0.0 || !surface.present || surface.data < 0.055 || dot(surface.normal, surface.normal) < 0.5 {
        return vec4<f32>(0.0);
    }
    let p = view_position(uv, depth);
    let radius = select(select(19.0, 30.0, summit_quality >= 3u), 44.0, summit_quality >= 4u);
    let fade = ultra_rt_weight(p, radius);
    if fade <= 0.001 {
        return vec4<f32>(0.0);
    }
    let n = ultra_rt_unit(surface.normal);
    // An orthogonal world-space basis with no changing frame index, screen
    // coordinates or random seed. Four strata for the highest quality.
    let axis = select(vec3<f32>(0.0, 1.0, 0.0), vec3<f32>(1.0, 0.0, 0.0), abs(n.y) > 0.85);
    let t = ultra_rt_unit(cross(n, axis));
    let b = cross(n,t);
    let directions = array<vec2<f32>,4>(
        vec2<f32>(0.75,0.66), vec2<f32>(-0.75,-0.66),
        vec2<f32>(-0.66,0.75), vec2<f32>(0.66,-0.75)
    );
    let samples = select(select(1u,2u,summit_quality>=3u),4u,summit_quality>=4u);
    let reach = min(select(select(5.0,8.0,summit_quality>=3u),12.0,summit_quality>=4u),
                    frame.ray_distance*0.88-max(abs(p.x),abs(p.z)));
    if reach < 0.35 {return vec4<f32>(0.0);}
    let origin = p + n*0.065;
    var radiance = vec3<f32>(0.0);
    var occlusion = 0.0;
    for(var i=0u;i<4u;i+=1u) {
        if i>=samples {break;}
        let azimuth = directions[i];
        // At High one oblique ray; higher profiles sample opposed and
        // rotated strata. Slightly shallower second pair reads nearby walls.
        let vertical = select(0.80,0.56,i>=2u);
        let horizontal = sqrt(max(1.0-vertical*vertical,0.0));
        let ray = ultra_rt_unit(n*vertical+(t*azimuth.x+b*azimuth.y)*horizontal);
        let hit = trace(origin,ray,reach);
        if hit.distance > 0.07 {
            let distance = hit.distance;
            let near_contact = 1.0-smoothstep(0.12,1.65,distance);
            occlusion += near_contact*vertical;
            // Returned hit fields are actual sampled scene texels and lights.
            // A lightweight radiance approximation, not recursive evaluation.
            let incident = ultra_rt_hit_color(hit);
            let emitted = clamp(hit.emission,0.0,1.0);
            let orientation = max(0.13,dot(hit.normal,-ray));
            let range_fade = 1.0-smoothstep(reach*0.60,reach,distance);
            let attenuation = range_fade/(1.0+distance*distance*0.13);
            radiance += incident*vertical*orientation*attenuation*(0.25+0.85*emitted);
        }
    }
    let inv_samples = 1.0/f32(samples);
    // Keep the raw result bounded before reconstruction; this is modest
    // terrain color bleed, not an alternative to the engine's block light.
    let daylight_bounce=select(0.28,mix(0.28,0.40,daylight()),frame.eye_in==0u);
    let indirect = clamp(radiance * inv_samples * fade * daylight_bounce,vec3<f32>(0.0),vec3<f32>(0.18));
    let ao = clamp(occlusion * inv_samples * fade * 0.16,0.0,0.16);
    return vec4<f32>(indirect,ao);
}