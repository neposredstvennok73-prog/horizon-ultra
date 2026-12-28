// R23j Nether Radiance. The existing half-resolution rt_indirect target carries
// ONLY deferred raster diffuse irradiance and local hot-medium density from
// actual visible lava ownership. No invented world lights. Offscreen/occluded
// sources get zero contribution (screen-space approximation, not hardware RT).
override nether_radiance:f32=0.0;
struct NetherScreen {uv:vec2<f32>, valid:bool,}
fn nether_screen(p:vec3<f32>)->NetherScreen {
    let clip=frame.projection*frame.view*vec4<f32>(p,1.0);
    if clip.w<=0.001 {return NetherScreen(vec2<f32>(0.0),false);}
    let ndc=clip.xyz/clip.w;
    let uv=ndc.xy*vec2<f32>(0.5,-0.5)+0.5;
    return NetherScreen(uv,all(uv>vec2<f32>(0.004)) && all(uv<vec2<f32>(0.996)) && ndc.z>=0.0 && ndc.z<=1.0);
}
fn nether_coord(uv:vec2<f32>,dims:vec2<i32>)->vec2<i32>{
    return clamp(vec2<i32>(uv*vec2<f32>(dims)),vec2<i32>(0),dims-vec2<i32>(1));
}
fn nether_pixel_uv(xy:vec2<i32>,dims:vec2<i32>)->vec2<f32>{
    return (vec2<f32>(xy)+vec2<f32>(0.5))/vec2<f32>(dims);
}
fn nether_visible_owner(xy:vec2<i32>,z:f32)->bool {
    if z<=0.0 {return false;}
    let sd=textureLoad(scene_depth,xy,0);
    if sd<=0.0 || abs(sd-z)/max(0.000001,max(sd,z))>0.015 {return false;}
    let a=display_color(textureLoad(opaque_color,xy,0).rgb);
    let b=display_color(textureLoad(scene_color,xy,0).rgb);
    return length(a-b)<0.055;
}
fn nether_segment_clear(a:vec3<f32>,b:vec3<f32>,dims:vec2<i32>)->bool {
    // Conservative actual depth occlusion. Unknown/offscreen/no hit means
    // no inference. Camera-relative segment midpoint is checked in real
    // reconstructed world distance, not a screen blur or emissive dilation.
    for(var i=0u;i<2u;i+=1u){
        let p=mix(a,b,0.31+0.37*f32(i));
        let uv=nether_screen(p);
        if !uv.valid {return false;}
        let xy=nether_coord(uv.uv,dims);
        let depth=textureLoad(opaque_depth,xy,0);
        if depth<=0.0 {return false;}
        let hit=view_position(nether_pixel_uv(xy,dims),depth);
        let allowance=min(0.36,0.14+0.0035*length(p));
        if length(hit)+allowance<length(p) {return false;}
    }
    return true;
}
fn post(input:PostInput)->vec4<f32>{
    if nether_radiance<=0.0 || frame.dimension != -1 || summit_quality<2u ||
       frame.eye_in!=0u || frame.in_water>0.001 || frame.in_lava>0.001 ||
       frame.blindness>0.001 || frame.darkness>0.001 || frame.night_vision>0.001 ||
       input.depth<=0.0 {return vec4<f32>(0.0);}
    let dims=vec2<i32>(textureDimensions(opaque_depth));
    if any(dims<=vec2<i32>(1)) || any(vec2<i32>(textureDimensions(scene_depth))!=dims) ||
       any(vec2<i32>(textureDimensions(opaque_color))!=dims) || any(vec2<i32>(textureDimensions(scene_color))!=dims) {return vec4<f32>(0.0);}
    let center_xy=nether_coord(input.uv,dims);
    let receiver=surface_at(center_xy);
    let z=textureLoad(opaque_depth,center_xy,0);
    if !receiver.present || receiver.data<0.055 || dot(receiver.normal,receiver.normal)<0.5 ||
       !nether_visible_owner(center_xy,z) {return vec4<f32>(0.0);}
    let p=view_position(nether_pixel_uv(center_xy,dims),z);
    let distance=length(p);
    if distance<0.7 || distance>56.0 {return vec4<f32>(0.0);}
    let n=normalize(receiver.normal);
    let ray=p/max(distance,0.0001);
    let right=normalize((frame.view_inverse*vec4<f32>(1.0,0.0,0.0,0.0)).xyz);
    let up=normalize((frame.view_inverse*vec4<f32>(0.0,1.0,0.0,0.0)).xyz);
    let dirs=array<vec2<f32>,8>(vec2<f32>(1.0,0.0),vec2<f32>(0.7071068,0.7071068),
        vec2<f32>(0.0,1.0),vec2<f32>(-0.7071068,0.7071068),vec2<f32>(-1.0,0.0),
        vec2<f32>(-0.7071068,-0.7071068),vec2<f32>(0.0,-1.0),vec2<f32>(0.7071068,-0.7071068));
    let radii=array<f32,4>(0.90,2.25,4.65,8.0);
    var sum=vec3<f32>(0.0);
    var haze=0.0;
    // 12 taps at Medium, 16 taps at High/Ultra. These projected positions are
    // only query locations. Each source must reconstruct actual lava depth,
    // source normal, and the exact native lava surface marker (-1.0).
    let count=select(12u,16u,summit_quality>=3u);
    for(var i=0u;i<count;i+=1u){
        let ring=i/4u;
        let dir=dirs[(i%4u)*2u+ring%2u];
        let probe=p+(right*dir.x+up*dir.y)*radii[ring];
        let screen=nether_screen(probe);
        if !screen.valid {continue;}
        let xy=nether_coord(screen.uv,dims);
        let source=surface_at(xy);
        if !source.present || source.data>=-0.8 || dot(source.normal,source.normal)<0.5 {continue;}
        let depth=textureLoad(opaque_depth,xy,0);
        if !nether_visible_owner(xy,depth) {continue;}
        let q=view_position(nether_pixel_uv(xy,dims),depth);
        let delta=q-p;
        let d=length(delta);
        if d<0.26 || d>10.0 {continue;}
        let direction=delta/d;
        let sn=normalize(source.normal);
        let irradiance=max(0.0,dot(n,direction))*max(0.0,dot(sn,-direction));
        let fade=(1.0-smoothstep(5.0,10.0,d)) / (1.0+0.18*d*d);
        // Sample ACTUAL visible native lava radiance. Limit the transported
        // spectrum at the source to warm emissive power; this is a transport
        // guard, not a modification of the visible lava texel.
        let raw=textureLoad(opaque_color,xy,0).rgb;
        let emission=vec3<f32>(max(0.0,raw.r),min(max(0.0,raw.g),raw.r*0.48),min(max(0.0,raw.b),raw.r*0.17));
        if emission.r<=0.025 {continue;}
        let bias_a=p+n*0.11;
        let bias_b=q+sn*0.11;
        if irradiance>0.015 && nether_segment_clear(bias_a,bias_b,dims){
            sum+=emission*(irradiance*fade*0.76);
        }
        // True local atmospheric path: intersect the finite camera-to-surface
        // ray with a small (8 block) neighborhood around the actual lava
        // source. The source-to-air segment must also pass actual depth.
        // There is no screen radial glow and no strength in unlit sky.
        let along=clamp(dot(q,ray),0.35,max(0.35,distance-0.28));
        let air=ray*along;
        let air_delta=air-q;
        let gap=length(air_delta);
        let cos_air=max(0.0,dot(sn,air_delta/max(gap,0.0001)));
        let density=(1.0-smoothstep(1.0,8.0,gap))*smoothstep(0.5,3.0,along)*cos_air;
        if gap>0.16 && density>0.02 && nether_segment_clear(bias_b,air,dims){
            haze+=clamp(emission.r,0.0,1.0)*density*fade*0.45;
        }
    }
    let dist_fade=1.0-smoothstep(37.0,56.0,distance);
    return vec4<f32>(min(max(sum,vec3<f32>(0.0)),vec3<f32>(0.15,0.071,0.025))*dist_fade,
        clamp(haze,0.0,0.78)*dist_fade);
}