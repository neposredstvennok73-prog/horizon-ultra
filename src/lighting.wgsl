// Light for the material stage: the shadow map, the sky's light and the light of blocks.
// The overrides it reads are declared in material.wgsl.

// A face turned to the noon sun gets SUN + SKY, a little over vanilla's full daylight (1), so
// white blocks stay just under white; one in the shade gets SKY, about half.
const SUN_INTENSITY: f32 = 0.82;
const SKY_INTENSITY: f32 = 0.52;

// The ground one shadow texel covers at camera-relative `p`, in blocks: the map's distortion
// makes texels near the camera small and far ones large.
fn shadow_texel(p: vec3<f32>) -> f32 {
    let k = frame.shadow_distortion;
    let r = length((frame.shadow_view_proj * vec4<f32>(p, 1.0)).xy);
    let d = r * k + 1.0 - k;
    return frame.shadow_center_texel * d * d;
}

// 1 where `p` is lit by `frame.light_direction`, 0 in shadow. `offset_dir` is the direction
// the point is pushed off its surface before the lookup (its normal, or the light for plants),
// and `ndl` how directly the surface faces the light (1 for plants, which face it whichever
// way they turn).
fn sun_shadow_map_profile(p: vec3<f32>, offset_dir: vec3<f32>, ndl: f32, width:f32, refinement:f32) -> f32 {
    if !shadows {return 1.0;}
    if frame.has_shadow==0u {return 1.0;}
    let dist = length(p);
    if dist > frame.shadow_distance {return 1.0;}
    // A surface lit at a slant drops away from the light across each shadow texel and the
    // filter's width: without an offset and a bias that grow with the slant, part of every
    // texel falls behind the surface itself and the ground shows stripes (shadow acne), worst
    // at sunrise and sunset. `zscale` is the map's depth per block.
    let ground = shadow_texel(p);
    let c = clamp(ndl, 0.05, 1.0);
    let slope = min(sqrt(1.0 - c * c) / c, 12.0);
    // Existing geometry normal stays the receiver offset; never a detail
    // normal. Only fine, non-grazing nearby terrain can use the tighter bias.
    // Keep the original offset formula when disabled or too coarse.
    let old_offset=ground*(1.5+min(slope,4.0));
    let tighter=ground*(0.72+0.72*min(slope,2.6));
    var normal_shift=offset_dir*ground*(1.5+min(slope,4.0));
    if refinement>0.0 {normal_shift=offset_dir*mix(old_offset,tighter,refinement);}
    let s = shadow_position(p + normal_shift);
    if any(s.xy <= vec2<f32>(0.0)) || any(s.xy >= vec2<f32>(1.0)) {
        return 1.0;
    }
    let m = frame.shadow_view_proj;
    let zscale = length(vec3<f32>(m[0].z, m[1].z, m[2].z));
    let filter_mode = min(shadow_softness,select(min(summit_quality,1u),2u,summit_quality>=3u));
    let reach = select(select(2.5, 1.5, filter_mode == 1u), 0.5, filter_mode == 0u)*width;
    let old_bias=zscale*ground*(1.0+(1.0+reach)*slope);
    let tight_bias=zscale*ground*(0.72+0.76*(1.0+reach)*slope);
    let z=s.z-mix(old_bias,tight_bias,refinement);

    // Each compare tap is already a bilinear 2 x 2 filter. A fixed grid of them gives a smooth
    // edge with no per-pixel noise, which would crawl over textures without TAA.
    let texel = width / frame.shadow_resolution;
    var lit = 0.0;
    if filter_mode == 0u {
        lit = textureSampleCompareLevel(shadow_map, shadow_sampler, s.xy, z);
    } else if filter_mode == 1u {
        // 2 x 2 taps a texel apart: a 4 x 4 texel tent.
        for (var i = 0; i < 4; i++) {
            let o = vec2<f32>(f32(i & 1), f32(i >> 1u)) * 2.0 - 1.0;
            lit += textureSampleCompareLevel(shadow_map, shadow_sampler, s.xy + o * texel, z);
        }
        lit *= 0.25;
    } else {
        // 3 x 3 taps 1.5 texels apart: twice as wide.
        for (var i = 0; i < 9; i++) {
            let o = vec2<f32>(f32(i % 3), f32(i / 3)) - 1.0;
            lit += textureSampleCompareLevel(shadow_map, shadow_sampler, s.xy + o * 1.5 * texel, z);
        }
        lit /= 9.0;
    }
    // The map's last tenth fades out, so its edge never shows as a line.
    let map_vis=mix(lit,1.0,smoothstep(0.9,1.0,dist/frame.shadow_distance));
    return map_vis;
}

// Original filtered helper remains the only path for liquid and volume.
fn sun_shadow_map_filtered(p:vec3<f32>,offset_dir:vec3<f32>,ndl:f32,width:f32)->f32 {
    return sun_shadow_map_profile(p,offset_dir,ndl,width,0.0);
}
fn sun_shadow_map(p:vec3<f32>, offset_dir:vec3<f32>, ndl:f32)->f32 {
    return sun_shadow_map_filtered(p,offset_dir,ndl,1.0);
}
// Preserve the original opaque shadow result and single RT resolve.
fn sun_shadow(p:vec3<f32>, offset_dir:vec3<f32>, ndl:f32, eligible:bool)->f32 {
    if !shadows {return 1.0;}
    let old_width=select(1.0,1.20,summit_quality>=2u && frame.eye_in==0u);
    var refinement=0.0;
    var width=old_width;
    if contact_shadow_refine>0.0 && eligible && frame.has_shadow!=0u &&
        summit_quality>0u && frame.eye_in==0u && length(p)<40.0 {
        let ground=shadow_texel(p);
        // Adaptive footprint, not blocker-distance PCSS: no new shadow
        // reads. Avoid lowered bias on grazing slopes / coarse shadow maps.
        refinement=clamp(contact_shadow_refine,0.0,1.0)*
            (1.0-smoothstep(14.0,40.0,length(p)))*
            smoothstep(0.18,0.55,ndl)*(1.0-smoothstep(0.075,0.22,ground));
        let target_width=mix(0.78,old_width,smoothstep(0.040,0.16,ground));
        width=mix(old_width,target_width,refinement);
    }
    let map_vis=sun_shadow_map_profile(p,offset_dir,ndl,width,refinement);
    return ultra_rt_opaque_shadow_refined(p,offset_dir,ndl,map_vis,width,refinement);
}

// The light falling on a surface of normal `n` at `p`, except the direct light's.
// `light` is the vanilla block and sky light, 0..1; `colored` the frame's coloured lights there.
fn ambient_light(p: vec3<f32>, n: vec3<f32>, light: vec2<f32>, colored: vec3<f32>) -> vec3<f32> {
    let day = daylight();
    // Cool open-sky radiance. Sun warmth is applied only in the direct term.
    // Keep enough daylight in shadows to read actual texture hue and relief.
    let old_sky_hue = mix(vec3<f32>(0.79,0.89,1.0),vec3<f32>(0.77,0.84,0.99),sun_low()*0.65);
    // Atmosphere influences diffuse chromaticity, not exposure. Preserve the
    // approved natural daylight and the geometry-bounded shadow contrast.
    let sky_hue = atmosphere_sky_ambient();
    let day_sky = mix(old_sky_hue,sky_hue,0.20*clamp(sky_style,0.0,1.0))*SKY_INTENSITY;
    let lunar_fill=mix(0.40,1.0,lunar_phase_fraction())*smoothstep(-0.06,0.18,frame.moon_direction.y);
    let night_sky = vec3<f32>(0.128,0.188,0.31)*mix(0.44,1.0,clamp(moonlight*lunar_fill,0.0,1.0));
    var sky = mix(night_sky,day_sky,day);
    sky = mix(sky,vec3<f32>(luminance(sky)),max(frame.rain,frame.thunder)*0.46);
    // Hemisphere diffuse: vertical faces receive less sky than horizontal tops;
    // undersides primarily receive restrained reflected light.
    let facing = clamp(0.80+0.20*n.y+0.019*n.x-0.012*n.z,0.56,1.0);
    let sky_level = clamp(light.y,0.0,1.0);
    let openness = mix(pow(sky_level,1.16),pow(sky_level,0.72),day);
    // Local sky grid only. Do not brighten a cave solely because it is high above sea level.
    let bounce_access = smoothstep(0.006,0.28,sky_level);
    let reflected_day = mix(vec3<f32>(0.12,0.16,0.20),vec3<f32>(0.26,0.31,0.35),bounce_access);
    let reflected_night = vec3<f32>(0.040,0.065,0.11)*moonlight*mix(0.32,1.0,lunar_fill);
    let bounce = mix(reflected_night,reflected_day,day)*(1.0-openness)*bounce_access;
    let from_sky = (sky*openness*facing + bounce*(0.88-0.12*n.y))*ambient_strength;
    // A torch hardly shows in daylight, as in vanilla, which takes the brighter of the two
    // lights rather than their sum: under the open daytime sky, block light (a torch in hand
    // above all) only fills in a little.
    let daylit = light.y * day;
    let from_blocks = block_light(p, light.x, colored) * (1.0 - 0.8 * daylit);

    return from_sky + from_blocks + darkest();
}

// The light of blocks at `p` for vanilla block light `level` (0..1): a warm falloff, in its
// source's colour where the manifest gives one. Horizon's dynamic lights (a torch in hand)
// already raise `level`; `colored` is their smooth, per-pixel part, in the item's colour.
fn block_light(p: vec3<f32>, level: f32, colored: vec3<f32>) -> vec3<f32> {
    // Torches, lanterns, fire, glowstone and lava: the warm light most of the world has. They
    // are not in `[[lights]]` (which only lists light of another colour), so Horizon has fewer
    // sources to spread each time the grid moves or a lamp switches.
    var tint = vec3<f32>(1.0, 0.668, 0.377);
    // Most of the world has no block light: skip the 3D texture read there.
    if colored_lights && level > 0.0 {
        let c = block_light_color(p);
        tint = mix(tint, display_color(c.rgb), clamp(c.a, 0.0, 1.0));
    }
    return (tint * pow(level, 1.9) * 1.45 + colored) * block_light_strength;
}

// A cool floor, so caves are dark but never black; the Brightness option lifts it.
fn darkest() -> vec3<f32> {
    return vec3<f32>(0.85, 0.9, 1.0) * 0.021 * (1.0 + 2.0 * frame.brightness);
}

// The Nether's and the End's light, which have no sun or sky: an ambient glow in the colour of
// the biome's fog (crimson red, warped teal, soul valley blue, basalt grey, the End's purple),
// under the light of blocks, which carries most of the picture.
fn underworld_light(p: vec3<f32>, light: vec2<f32>, colored: vec3<f32>) -> vec3<f32> {
    let fog = display_color(frame.fog_color);
    let hue = fog / max(max(fog.r, max(fog.g, fog.b)), 0.02);
    let strength = select(0.2, 0.3, frame.dimension == 1);
    let glow = mix(vec3<f32>(1.0), hue, 0.55) * strength * ambient_strength;
    return glow + block_light(p, light.x, colored) * 1.1 + darkest();
}

// Vanilla face shade
fn face_shade(n: vec3<f32>) -> f32 {
    let a = abs(n);
    if a.y > 0.99 {
        return select(0.5, 1.0, n.y > 0.0);
    }
    if a.z > 0.99 {
        return 0.8;
    }
    if a.x > 0.99 {
        return 0.6;
    }
    return 1.0;
}

// Optional Cinematic grass: smaller, actual alpha-tested shadow-map footprint
// for close thin contours. Keep existing broad penumbra elsewhere. The native
// visible/shadow vertex path applies identical gusts. Never stamp a fake mask.
fn grass_shadow_visibility(p:vec3<f32>,offset_dir:vec3<f32>,ndl:f32,base:f32)->f32 {
    if !shadows || frame.has_shadow==0u || frame.light_direction.y<=0.025 || length(p)>18.0 {return base;}
    let l=frame.light_direction;
    let ground=shadow_texel(p);
    let c=clamp(ndl,0.08,1.0);
    let slope=min(sqrt(1.0-c*c)/c,5.0);
    let normal=normalize(offset_dir);
    let pos=shadow_position(p+normal*max(0.012,ground*0.32)+l*0.012);
    if any(pos.xy<=vec2<f32>(0.0)) || any(pos.xy>=vec2<f32>(1.0)) {return base;}
    let m=frame.shadow_view_proj;
    let zscale=length(vec3<f32>(m[0].z,m[1].z,m[2].z));
    let z=pos.z-zscale*ground*(0.34+0.48*slope);
    let texel=0.74/frame.shadow_resolution;
    var vis=0.0;
    for(var i=0;i<4;i++){
        let o=vec2<f32>(f32(i&1),f32(i>>1u))*2.0-1.0;
        vis+=textureSampleCompareLevel(shadow_map,shadow_sampler,pos.xy+o*texel,z)*0.25;
    }
    let fade=1.0-smoothstep(10.0,18.0,length(p));
    return mix(base,min(base,vis),fade*0.72);
}
