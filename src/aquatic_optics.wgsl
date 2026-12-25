// 0.6.3 common material/post optics. Linear-light extinction in blocks.
// Only direct lighting uses the two engine shadow maps, never a fictitious
// global ocean height or a painted cyan filter.
const WATER_IOR:f32 = 1.333;
const WATER_ETA:f32 = 0.75018755;
fn aquatic_sigma(clarity:f32)->vec3<f32> {
    return vec3<f32>(0.137,0.054,0.030)*mix(1.68,0.46,clamp(clarity,0.0,1.0));
}
fn aquatic_transmission(distance:f32,clarity:f32)->vec3<f32> {
    return exp(-aquatic_sigma(clarity)*clamp(distance,0.0,96.0));
}
fn aquatic_mix(source:vec3<f32>,water:vec3<f32>,distance:f32,clarity:f32)->vec3<f32> {
    return mix(max(water,vec3<f32>(0.0)),max(source,vec3<f32>(0.0)),aquatic_transmission(distance,clarity));
}
fn aquatic_fresnel(cos_i:f32,eta:f32)->f32 {
    let ci=clamp(cos_i,0.0,1.0);
    let sin_t2=eta*eta*(1.0-ci*ci);
    if sin_t2>=1.0 {return 1.0;}
    let ct=sqrt(max(0.0,1.0-sin_t2));
    let rs=(eta*ci-ct)/max(0.00001,eta*ci+ct);
    let rp=(ci-eta*ct)/max(0.00001,ci+eta*ct);
    return clamp(0.5*(rs*rs+rp*rp),0.0,1.0);
}
fn aquatic_unit(v:vec3<f32>)->vec3<f32>{return v*inverseSqrt(max(0.000001,dot(v,v)));}

// Resolve three capillary modes with finite analytic derivatives. These
// bend light rather than displace the block geometry. The same phases
// drive the optical normal and focusing pattern; all repeat continuously
// at Horizon's 3600-second clock wrap.
fn aquatic_wave_phase(q:vec2<f32>,k:vec2<f32>,speed:f32,offset:f32)->f32 {
    return dot(q,k)+round(speed/WEATHER_OMEGA)*WEATHER_OMEGA*weather_time()+offset;
}
fn aquatic_capillary(q:vec2<f32>,footprint:f32)->vec2<f32> {
    let k1=vec2<f32>(4.31,2.98);let k2=vec2<f32>(-3.02,8.21);let k3=vec2<f32>(10.9,-8.02);
    let a=0.012*cos(aquatic_wave_phase(q,k1,2.0,0.3))*(1.0-smoothstep(0.30,0.60,footprint));
    let b=0.0065*cos(aquatic_wave_phase(q,k2,-3.2,1.8))*(1.0-smoothstep(0.18,0.36,footprint));
    let c=0.0035*cos(aquatic_wave_phase(q,k3,4.3,2.4))*(1.0-smoothstep(0.12,0.23,footprint));
    return k1*a+k2*b+k3*c;
}
// Runtime parameters isolate curvature expressions from the override
// specialization engine's duplicate constant emission.
fn aquatic_curvature(q:vec2<f32>,fp:f32,k:vec2<f32>,amplitude:f32,speed:f32,offset:f32,edges:vec2<f32>)->vec3<f32> {
    let phase=aquatic_wave_phase(q,k,speed,offset);
    let bend=-amplitude*sin(phase)*(1.0-smoothstep(edges.x,edges.y,fp));
    return bend*vec3<f32>(k.x*k.x,k.y*k.y,k.x*k.y);
}
fn aquatic_focus(q:vec2<f32>,depth:f32,footprint:f32)->f32 {
    var h=vec3<f32>(0.0);
    h+=aquatic_curvature(q,footprint,vec2<f32>(4.31,2.98),0.012,2.0,0.3,vec2<f32>(0.30,0.60));
    h+=aquatic_curvature(q,footprint,vec2<f32>(-3.02,8.21),0.0065,-3.2,1.8,vec2<f32>(0.18,0.36));
    h+=aquatic_curvature(q,footprint,vec2<f32>(10.9,-8.02),0.0035,4.3,2.4,vec2<f32>(0.12,0.23));
    h*=min(depth,4.0)*(1.0-WATER_ETA);
    let det=(1.0+h.x)*(1.0+h.y)-h.z*h.z;
    let focus=clamp(1.0/max(0.48,abs(det)),0.68,2.05);
    let clear=1.0-0.76*storm_strength();
    return mix(1.0,focus,(1.0-smoothstep(3.0,8.0,depth))*clear);
}
struct AquaticSun {
    visibility:f32,
    depth:f32,
    entry:vec2<f32>,
}
fn aquatic_sun_probe_filtered(p:vec3<f32>,bias_normal:vec3<f32>,soften:f32)->AquaticSun {
    // Documented API: solid shadow depth, nearest translucent depth,
    // alpha=1 for fluid, <=.99 other translucent materials. A clear
    // texel is also white, so require a genuine nearer depth and BOTH
    // visibility conditions. The use of an unrefracted shadow map for
    // occlusion is conservative, not a refracted multi-bounce solver.
    let empty=AquaticSun(0.0,0.0,vec2<f32>(0.0));
    if summit_quality==0u || frame.has_shadow==0u || frame.shadow_resolution<2.0 ||
       frame.sun_direction.y<=0.075 || dot(frame.light_direction,frame.sun_direction)<0.98 ||
       length(p)>frame.shadow_distance*0.94 || storm_strength()>0.88 {return empty;}
    let zscale=length(vec3<f32>(frame.shadow_view_proj[0].z,frame.shadow_view_proj[1].z,frame.shadow_view_proj[2].z));
    if zscale<0.0000001 {return empty;}
    let s=shadow_position(p+bias_normal*0.045+frame.sun_direction*0.035);
    let edge=1.0/frame.shadow_resolution;
    let border=min(s.xy,vec2<f32>(1.0)-s.xy);
    let coverage=smoothstep(edge*3.0,edge*9.0,min(border.x,border.y));
    if coverage<0.005 || s.z<=0.0 || s.z>=1.0 {return empty;}
    let dims=vec2<i32>(textureDimensions(shadow_color));
    let depths=vec2<i32>(textureDimensions(shadow_map_translucent));
    if any(dims<=vec2<i32>(1)) || any(depths!=dims) {return empty;}
    let texel=clamp(vec2<i32>(s.xy*vec2<f32>(dims)),vec2<i32>(0),dims-vec2<i32>(1));
    let z=textureLoad(shadow_map_translucent,texel,0);
    if z>=0.99999 || z<=0.0 || z>=s.z-zscale*0.055 {return empty;}
    let solid_dims=vec2<i32>(textureDimensions(shadow_map));
    if any(solid_dims!=dims){return empty;}
    let solid_depth=textureLoad(shadow_map,texel,0);
    // No translucency in this texel: the two depth maps coincide,
    // even though the blank shadow-color texture is white with alpha 1.
    if solid_depth-z<zscale*0.15{return empty;}
    let medium=textureLoad(shadow_color,texel,0);
    if medium.a<0.995 {return empty;} // glass or ice cannot produce a water caustic
    let solid=textureSampleCompareLevel(shadow_map,shadow_sampler,s.xy,s.z-zscale*0.075);
    let translucent=textureSampleCompareLevel(shadow_map_translucent,shadow_sampler,s.xy,s.z-zscale*0.058);
    var v=solid*(1.0-translucent);
    if soften>0.0 {
        // Stable world light-space soft kernel. Use the actual pair of
        // shadow maps, not an unoccluded noise-based light column.
        let off=vec2<f32>(edge*soften,edge*soften*0.71);
        let uv0=clamp(s.xy+off,vec2<f32>(edge),vec2<f32>(1.0-edge));
        let uv1=clamp(s.xy-off,vec2<f32>(edge),vec2<f32>(1.0-edge));
        let a=textureSampleCompareLevel(shadow_map,shadow_sampler,uv0,s.z-zscale*0.075)
            *(1.0-textureSampleCompareLevel(shadow_map_translucent,shadow_sampler,uv0,s.z-zscale*0.058));
        let b=textureSampleCompareLevel(shadow_map,shadow_sampler,uv1,s.z-zscale*0.075)
            *(1.0-textureSampleCompareLevel(shadow_map_translucent,shadow_sampler,uv1,s.z-zscale*0.058));
        v=0.52*v+0.24*(a+b);
    }
    v*=coverage;
    let depth=clamp((s.z-z)/zscale*frame.sun_direction.y,0.0,30.0);
    let sun_water=refract(-frame.sun_direction,vec3<f32>(0.0,1.0,0.0),WATER_ETA);
    let entry=p.xz+frame.camera_position.xz-sun_water.xz*(depth/max(0.35,-sun_water.y));
    let gates=smoothstep(0.06,0.22,depth)*(1.0-smoothstep(18.0,30.0,depth));
    return AquaticSun(v*gates,depth,entry);
}
fn aquatic_sun_probe(p:vec3<f32>,bias_normal:vec3<f32>)->AquaticSun {return aquatic_sun_probe_filtered(p,bias_normal,0.0);}
// Physical underwater light source is local sky/biome tinted, not a
// camera-facing teal veneer. RGB represents radiance at long optical paths.
fn aquatic_scatter(day:f32,biome:vec3<f32>)->vec3<f32>{
    let tint=clamp(biome/max(0.03,max(biome.r,max(biome.g,biome.b))),vec3<f32>(0.08),vec3<f32>(1.0));
    let dusk=vec3<f32>(0.0025,0.0075,0.016);
    let diffuse=vec3<f32>(0.013,0.073,0.115)*mix(vec3<f32>(1.0),tint,0.30);
    return mix(dusk,diffuse,clamp(day,0.0,1.0));
}

// The camera medium rendering is art-calibrated fresh-water clarity,
// rather than the previous blue-heavy in-scattering veil. Red still
// extinguishes faster than green and blue; material surfaces remain unchanged.
fn underwater_sigma(clarity:f32)->vec3<f32>{
    return vec3<f32>(0.090,0.040,0.030)*mix(1.60,0.43,clamp(clarity,0.0,1.0));
}
fn underwater_transmission(distance:f32,clarity:f32)->vec3<f32>{
    return exp(-underwater_sigma(clarity)*clamp(distance,0.0,96.0));
}
fn underwater_scatter(day:f32,biome:vec3<f32>)->vec3<f32>{
    let tint=clamp(biome/max(0.03,max(biome.r,max(biome.g,biome.b))),vec3<f32>(0.12),vec3<f32>(1.0));
    let dark=vec3<f32>(0.002,0.0045,0.008);
    let diffuse=vec3<f32>(0.012,0.059,0.071)*mix(vec3<f32>(1.0),tint,0.16);
    return mix(dark,diffuse,clamp(day,0.0,1.0));
}
