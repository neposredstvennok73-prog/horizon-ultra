// Native scene_color is after translucency; opaque_color/depth are before.
// surface_at may still describe the substrate behind a translucent pixel.
// A GI receiver must own the *visible* pixel, not simply have an opaque
// cache record. This protects water, glass and particles without naming a
// specific block sprite or mutating terrain flags.
fn opaque_receiver_weight(input:PostInput)->f32 {
    if input.depth<=0.0 {return 0.0;}
    let size=vec2<i32>(textureDimensions(opaque_color));
    if any(size<=vec2<i32>(1)){return 1.0;}
    let xy=clamp(vec2<i32>(input.uv*vec2<f32>(size)),vec2<i32>(0),size-vec2<i32>(1));
    let z0=textureLoad(opaque_depth,xy,0);
    let z1=textureLoad(scene_depth,xy,0);
    if z0<=0.0 || z1<=0.0 {return 0.0;}
    let diff=abs(z1-z0)/max(0.000001,max(z0,z1));
    let a=display_color(textureLoad(opaque_color,xy,0).rgb);
    let b=display_color(textureLoad(scene_color,xy,0).rgb);
    let color_match=1.0-smoothstep(0.014,0.065,length(a-b));
    return color_match*(1.0-smoothstep(0.002,0.018,diff));
}
// Read rt_indirect (rgba16float) from the half-resolution GI pass.
// Four-tap bilateral reconstruction; compare source full-resolution surfaces
// at each small texel's representative pixel exactly as the GI pass does.
// Caller base and returned value are linear BT.709 light.
// R23j only. This resolver receives actual world-space irradiance and bounded
// source-neighborhood air density from the existing raster GI texture.
override nether_radiance:f32=0.0;
fn nether_radiance_resolve_active()->bool {
    return nether_radiance>0.0 && frame.dimension==-1 && summit_quality>=2u &&
        frame.eye_in==0u && frame.in_water<=0.001 && frame.in_lava<=0.001 &&
        frame.blindness<0.001 && frame.darkness<0.001 && frame.night_vision<0.001;
}
struct UltraGIResolved { color:vec3<f32>, ao:f32, }
fn resolve_ultra_gi_weighted(input: PostInput,base: vec3<f32>,ownership:f32) -> UltraGIResolved {
    if ownership<=0.002 {return UltraGIResolved(base,0.0);}
    let nether_active=nether_radiance_resolve_active();
    if summit_quality < 2u || (!nether_active && bounce_strength <= 0.001) || input.depth <= 0.0 {
        return UltraGIResolved(base,0.0);
    }
    let full_size = vec2<i32>(textureDimensions(scene_depth));
    let center_texel = clamp(vec2<i32>(input.uv*vec2<f32>(full_size)),vec2<i32>(0),full_size-vec2<i32>(1));
    let center = surface_at(center_texel);
    if !center.present || center.data < 0.055 || dot(center.normal,center.normal)<0.5 {
        return UltraGIResolved(base,0.0);
    }
    let center_uv = (vec2<f32>(center_texel)+vec2<f32>(0.5))/vec2<f32>(full_size);
    let center_depth = textureLoad(scene_depth,center_texel,0);
    if center_depth <= 0.0 {return UltraGIResolved(base,0.0);}
    let p = view_position(center_uv,center_depth);
    let n = normalize(center.normal);
    let half_size = vec2<i32>(textureDimensions(rt_indirect));
    let coord = input.uv*vec2<f32>(half_size)-vec2<f32>(0.5);
    let lo = vec2<i32>(floor(coord));
    let f = fract(coord);
    var sum = vec4<f32>(0.0);
    var weight_sum = 0.0;
    for(var i=0i;i<4i;i+=1i) {
        let offset = vec2<i32>(i%2i,i/2i);
        let q = clamp(lo+offset,vec2<i32>(0),half_size-vec2<i32>(1));
        let uv = (vec2<f32>(q)+vec2<f32>(0.5))/vec2<f32>(half_size);
        let source_texel = clamp(vec2<i32>(uv*vec2<f32>(full_size)),vec2<i32>(0),full_size-vec2<i32>(1));
        let source = surface_at(source_texel);
        let depth = textureLoad(scene_depth,source_texel,0);
        if depth <= 0.0 || !source.present || source.data<0.055 || dot(source.normal,source.normal)<0.5 {
            continue;
        }
        let ndot = dot(n,normalize(source.normal));
        if ndot < 0.77 {continue;}
        let sample_uv = (vec2<f32>(source_texel)+vec2<f32>(0.5))/vec2<f32>(full_size);
        let sample_position = view_position(sample_uv,depth);
        let delta = sample_position-p;
        // Normal-plane distance catches foreground/background even if both
        // faces have the same normal. A small allowance scales with distance.
        let tolerance = min(0.26,0.035+length(p)*0.0025);
        let plane = abs(dot(n,delta));
        if plane > tolerance || length(delta)>max(0.65,length(p)*0.012) {
            continue;
        }
        let bilinear = select(1.0-f.x,f.x,offset.x==1i)*select(1.0-f.y,f.y,offset.y==1i);
        let w = bilinear*smoothstep(0.77,0.99,ndot)*(1.0-smoothstep(tolerance*0.25,tolerance,plane));
        sum += textureLoad(rt_indirect,q,0)*w;
        weight_sum += w;
    }
    if weight_sum < 0.04 {return UltraGIResolved(base,0.0);}
    // Leave unmatched weight neutral rather than amplify a single barely
    // accepted sample at silhouettes.
    let gi = sum / max(weight_sum,0.30);
        if nether_active {
        let strength=clamp(nether_radiance,0.0,1.0);
        // Keep actual shaded material much darker in recesses; the source
        // gather only adds local light with compatible depth/normal ownership.
        let receiver=sqrt(clamp(base,vec3<f32>(0.0),vec3<f32>(1.0)));
        let reflected=max(gi.rgb,vec3<f32>(0.0))*mix(vec3<f32>(0.19),receiver,0.81)*strength;
        let density=clamp(gi.a,0.0,0.78)*strength;
        // Modest scattering inside a finite verified emitter neighborhood.
        // The warm emission only affects the actual ray segment; no blur or
        // global cyan/red grade, no alteration of the native lava surface.
        let scatter=vec3<f32>(0.11,0.039,0.010)*density;
        let transported=max(base*(1.0-0.075*density)+reflected+scatter,vec3<f32>(0.0));
        return UltraGIResolved(mix(base,transported,ownership),0.0);
    }
    let strength = clamp(bounce_strength,0.0,2.0);
    let receiver = sqrt(clamp(base,vec3<f32>(0.0),vec3<f32>(1.0)));
    let indirect = max(gi.rgb,vec3<f32>(0.0))*mix(vec3<f32>(0.12),receiver,0.78)*strength;
    let ao = min(0.12,max(0.0,gi.a)*strength*0.70);
    return UltraGIResolved(mix(base,max(base*(1.0-ao)+indirect,vec3<f32>(0.0)),ownership),ao*ownership);
}
fn apply_ultra_gi_weighted(input:PostInput,base:vec3<f32>,ownership:f32)->vec3<f32>{
    return resolve_ultra_gi_weighted(input,base,ownership).color;
}
fn apply_ultra_gi(input:PostInput,base:vec3<f32>)->vec3<f32>{return apply_ultra_gi_weighted(input,base,opaque_receiver_weight(input));}
